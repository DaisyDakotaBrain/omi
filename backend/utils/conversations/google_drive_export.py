"""
Export completed conversation transcripts to the user's Google Drive.

Runs as fire-and-forget post-processing when a conversation finishes (see
process_conversation). Gated on the user having connected the `google_drive`
integration and left export enabled. Writes one JSON file per conversation into an
"omi Transcripts" folder, in a stable, versioned schema a downstream dashboard can
parse.

Scope: we request the least-privilege `drive.file` scope, so omi can only see/manage
the files it creates — never the user's other Drive files.
"""

import json
import logging
import uuid
from typing import List, Optional

import database.conversations as conversations_db
import database.redis_db as redis_db
import database.users as users_db
from models.conversation import Conversation
from models.transcript_segment import TranscriptSegment
from utils.conversations.factory import deserialize_conversation
from utils.executors import db_executor, run_blocking
from utils.google_oauth import decrypt_token, google_api_request, refresh_google_token
from utils.http_client import get_auth_client
from utils.log_sanitizer import sanitize

logger = logging.getLogger(__name__)

APP_KEY = 'google_drive'
TRANSCRIPTS_FOLDER_NAME = 'omi Transcripts'
SCHEMA_VERSION = 1

DRIVE_FILES_URL = 'https://www.googleapis.com/drive/v3/files'
DRIVE_UPLOAD_URL = 'https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id'
FOLDER_MIME = 'application/vnd.google-apps.folder'


def _iso(dt) -> Optional[str]:
    return dt.isoformat() if dt else None


def _segment_speaker(segment: TranscriptSegment) -> str:
    """Human-readable speaker label, matching the plain-text transcript naming."""
    if segment.is_user:
        return 'User'
    return f'Speaker {segment.speaker_id if segment.speaker_id is not None else 0}'


def _duration_seconds(conversation: Conversation, segments: List[TranscriptSegment]) -> Optional[float]:
    if conversation.started_at and conversation.finished_at:
        return max(0.0, (conversation.finished_at - conversation.started_at).total_seconds())
    if segments:
        return max((s.end for s in segments), default=0.0)
    return None


def conversation_to_drive_json(conversation: Conversation) -> dict:
    """Render a conversation into the stable JSON schema written to Drive."""
    segments = conversation.transcript_segments or []
    duration = _duration_seconds(conversation, segments)
    # Preserve first-appearance order of speakers without duplicates.
    speakers: List[str] = []
    for s in segments:
        label = _segment_speaker(s)
        if label not in speakers:
            speakers.append(label)
    return {
        'schema_version': SCHEMA_VERSION,
        'source': 'omi',
        'conversation_id': conversation.id,
        'title': conversation.structured.title if conversation.structured else '',
        'category': (
            conversation.structured.category.value
            if conversation.structured and conversation.structured.category
            else None
        ),
        'language': conversation.language or 'en',
        'created_at': _iso(conversation.created_at),
        'started_at': _iso(conversation.started_at),
        'finished_at': _iso(conversation.finished_at),
        'duration_seconds': round(duration, 2) if duration is not None else None,
        'speakers': speakers,
        'segments': [
            {
                'speaker': _segment_speaker(s),
                'is_user': s.is_user,
                'start': s.start,
                'end': s.end,
                'text': s.text,
            }
            for s in segments
        ],
        'transcript_text': conversation.get_transcript(include_timestamps=False),
    }


async def _ensure_transcripts_folder(uid: str, integration: dict, access_token: str) -> Optional[str]:
    """Return the Drive folder id for transcripts, creating + caching it once."""
    folder_id = integration.get('transcripts_folder_id')
    if folder_id:
        return folder_id
    resp = await google_api_request(
        'POST',
        DRIVE_FILES_URL,
        access_token,
        body={'name': TRANSCRIPTS_FOLDER_NAME, 'mimeType': FOLDER_MIME},
    )
    folder_id = (resp or {}).get('id')
    if folder_id:
        # Cache on the integration doc so we don't recreate the folder every export.
        integration['transcripts_folder_id'] = folder_id
        users_db.set_integration(uid, APP_KEY, {'transcripts_folder_id': folder_id})
    return folder_id


def _build_multipart_body(metadata: dict, payload: dict, boundary: str) -> bytes:
    """Drive multipart/related upload: JSON metadata part + JSON content part."""
    body_json = json.dumps(payload, ensure_ascii=False, indent=2)
    parts = (
        f'--{boundary}\r\n'
        'Content-Type: application/json; charset=UTF-8\r\n\r\n'
        f'{json.dumps(metadata)}\r\n'
        f'--{boundary}\r\n'
        'Content-Type: application/json; charset=UTF-8\r\n\r\n'
        f'{body_json}\r\n'
        f'--{boundary}--'
    )
    return parts.encode('utf-8')


def _escape_drive_query_value(value: str) -> str:
    """Escape backslashes and single quotes for a Drive query string literal."""
    return value.replace('\\', '\\\\').replace("'", "\\'")


async def _find_file_id(access_token: str, folder_id: str, name: str) -> Optional[str]:
    """Return the id of an existing {name} file in the folder, or None."""
    safe_name = _escape_drive_query_value(name)
    params = {
        'q': f"name='{safe_name}' and '{folder_id}' in parents and trashed=false",
        'fields': 'files(id)',
        'pageSize': 1,
    }
    resp = await google_api_request('GET', DRIVE_FILES_URL, access_token, params=params)
    files = (resp or {}).get('files', [])
    return files[0]['id'] if files else None


async def _create_transcript_file(access_token: str, folder_id: str, name: str, payload: dict) -> dict:
    boundary = 'omi_' + uuid.uuid4().hex
    metadata = {'name': name, 'parents': [folder_id]}
    body = _build_multipart_body(metadata, payload, boundary)
    client = get_auth_client()
    r = await client.post(
        DRIVE_UPLOAD_URL,
        headers={
            'Authorization': f'Bearer {access_token}',
            'Content-Type': f'multipart/related; boundary={boundary}',
        },
        content=body,
    )
    if r.status_code not in (200, 201):
        snippet = r.text[:200] if r.text else 'No error body'
        raise Exception(f'Drive create failed {r.status_code}: {snippet}')
    return r.json()


async def _update_transcript_file(access_token: str, file_id: str, payload: dict) -> dict:
    url = f'https://www.googleapis.com/upload/drive/v3/files/{file_id}?uploadType=media&fields=id'
    client = get_auth_client()
    r = await client.patch(
        url,
        headers={'Authorization': f'Bearer {access_token}', 'Content-Type': 'application/json; charset=UTF-8'},
        content=json.dumps(payload, ensure_ascii=False, indent=2).encode('utf-8'),
    )
    if r.status_code not in (200, 201):
        snippet = r.text[:200] if r.text else 'No error body'
        raise Exception(f'Drive update failed {r.status_code}: {snippet}')
    return r.json()


async def _upload_transcript_file(access_token: str, folder_id: str, name: str, payload: dict) -> dict:
    """Idempotent upsert: overwrite the existing {name} file in place, else create it.

    Drive doesn't dedupe by filename, so without the lookup a re-export would create
    duplicate files. Filenames are deterministic ({conversation_id}.json).
    """
    existing_id = await _find_file_id(access_token, folder_id, name)
    if existing_id:
        return await _update_transcript_file(access_token, existing_id, payload)
    return await _create_transcript_file(access_token, folder_id, name, payload)


async def export_conversation_to_drive(uid: str, conversation: Conversation) -> None:
    """Best-effort export of one finished conversation's transcript to Drive."""
    try:
        if not _exportable(conversation):
            return  # locked, discarded, or no transcript — nothing to export

        integration = users_db.get_integration(uid, APP_KEY)
        if not integration or not integration.get('connected'):
            return
        if not integration.get('export_enabled', True):
            return

        # Refresh up front: access tokens are short-lived and conversations can be
        # hours apart, so the stored token is usually stale by export time.
        access_token = await refresh_google_token(uid, integration, APP_KEY)
        if not access_token:
            access_token = decrypt_token(uid, integration.get('access_token'))
        if not access_token:
            logger.warning(f'google_drive_export: no usable token (uid={uid})')
            return

        folder_id = await _ensure_transcripts_folder(uid, integration, access_token)
        if not folder_id:
            logger.warning(f'google_drive_export: could not resolve transcripts folder (uid={uid})')
            return

        payload = conversation_to_drive_json(conversation)
        await _upload_transcript_file(access_token, folder_id, f'{conversation.id}.json', payload)
        logger.info(f'google_drive_export: uploaded {conversation.id}.json (uid={uid})')
    except Exception as e:
        logger.error(f'google_drive_export failed (uid={uid}): {sanitize(str(e))}')


def _exportable(conversation: Conversation) -> bool:
    return not conversation.is_locked and not conversation.discarded and bool(conversation.transcript_segments or [])


async def backfill_conversations_to_drive(uid: str, limit: int = 200) -> dict:
    """Export the user's existing completed conversations to Drive (most recent first).

    Resolves the access token + folder once, then uploads each conversation. Best-effort
    per item — one failure doesn't abort the rest. A per-user lock prevents overlapping
    runs (which would waste API calls). Returns a small summary dict.
    """
    if not redis_db.try_acquire_google_drive_backfill_lock(uid):
        return {'status': 'already_running', 'exported': 0, 'skipped': 0}
    try:
        integration = users_db.get_integration(uid, APP_KEY)
        if not integration or not integration.get('connected'):
            return {'status': 'not_connected', 'exported': 0, 'skipped': 0}
        if not integration.get('export_enabled', True):
            return {'status': 'disabled', 'exported': 0, 'skipped': 0}

        access_token = await refresh_google_token(uid, integration, APP_KEY)
        if not access_token:
            access_token = decrypt_token(uid, integration.get('access_token'))
        if not access_token:
            return {'status': 'no_token', 'exported': 0, 'skipped': 0}

        folder_id = await _ensure_transcripts_folder(uid, integration, access_token)
        if not folder_id:
            return {'status': 'no_folder', 'exported': 0, 'skipped': 0}

        rows = await run_blocking(db_executor, conversations_db.get_conversations, uid, limit, 0, False, ['completed'])

        exported = 0
        skipped = 0
        for row in rows or []:
            try:
                conversation = deserialize_conversation(row)
                if not _exportable(conversation):
                    skipped += 1
                    continue
                payload = conversation_to_drive_json(conversation)
                await _upload_transcript_file(access_token, folder_id, f'{conversation.id}.json', payload)
                exported += 1
            except Exception as e:
                skipped += 1
                logger.error(f'google_drive_export backfill: one conversation failed (uid={uid}): {sanitize(str(e))}')

        logger.info(f'google_drive_export backfill: uid={uid} exported={exported} skipped={skipped}')
        return {'status': 'ok', 'exported': exported, 'skipped': skipped}
    finally:
        redis_db.release_google_drive_backfill_lock(uid)


async def _count_files_in_folder(access_token: str, folder_id: str) -> tuple:
    """Return (count, latest_modified_time) for files in the transcripts folder."""
    count = 0
    latest = None
    page_token = None
    while True:
        params = {
            'q': f"'{folder_id}' in parents and trashed=false",
            'fields': 'nextPageToken,files(id,modifiedTime)',
            'pageSize': 1000,
        }
        if page_token:
            params['pageToken'] = page_token
        resp = await google_api_request('GET', DRIVE_FILES_URL, access_token, params=params)
        files = (resp or {}).get('files', [])
        count += len(files)
        for f in files:
            mt = f.get('modifiedTime')
            if mt and (latest is None or mt > latest):
                latest = mt
        page_token = (resp or {}).get('nextPageToken')
        if not page_token:
            break
    return count, latest


async def get_drive_export_status(uid: str) -> dict:
    """Report Drive export status + a live count of exported transcripts (for sanity checks)."""
    integration = users_db.get_integration(uid, APP_KEY)
    if not integration or not integration.get('connected'):
        return {'connected': False, 'export_enabled': False, 'transcript_count': 0, 'last_modified': None}

    export_enabled = bool(integration.get('export_enabled', True))
    folder_id = integration.get('transcripts_folder_id')
    base = {'connected': True, 'export_enabled': export_enabled, 'folder_id': folder_id}
    if not folder_id:
        # Never exported yet — no folder created.
        return {**base, 'transcript_count': 0, 'last_modified': None}

    access_token = await refresh_google_token(uid, integration, APP_KEY)
    if not access_token:
        access_token = decrypt_token(uid, integration.get('access_token'))
    if not access_token:
        return {**base, 'transcript_count': None, 'last_modified': None, 'error': 'no_token'}

    try:
        count, latest = await _count_files_in_folder(access_token, folder_id)
    except Exception as e:
        logger.error(f'google_drive_export status failed (uid={uid}): {sanitize(str(e))}')
        return {**base, 'transcript_count': None, 'last_modified': None, 'error': 'list_failed'}
    return {**base, 'transcript_count': count, 'last_modified': latest}
