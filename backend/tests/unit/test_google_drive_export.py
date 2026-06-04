"""Unit tests for the Google Drive transcript export (utils/conversations/google_drive_export.py).

Covers the JSON schema rendering, the multipart upload body, the folder caching, and
the export gating (skip when not connected / paused / locked / empty). No network or
Firestore — all stubbed.
"""

import os
import sys
import unittest
from datetime import datetime, timezone
from unittest.mock import AsyncMock, MagicMock, patch

os.environ.setdefault(
    "ENCRYPTION_SECRET",
    "omi_ZwB2ZNqB2HHpMK6wStk7sTpavJiPTFg7gXUHnc4tFABPU6pZ2c2DKgehtfgi4RZv",
)

# Stub database.users / database.conversations wholesale — their real import chains
# pull firestore/stripe/cachetools/etc. The export module only calls a couple of
# functions on them, which are patched per-test.
sys.modules["database.users"] = MagicMock()
sys.modules["database.conversations"] = MagicMock()
sys.modules["database.redis_db"] = MagicMock()

from models.conversation import Conversation  # noqa: E402
from utils.google_oauth import decrypt_token, encrypt_token  # noqa: E402
from models.structured import Structured  # noqa: E402
from models.transcript_segment import TranscriptSegment  # noqa: E402
from utils.conversations import google_drive_export as ge  # noqa: E402


def _make_conversation(segments=None, **overrides):
    base = dict(
        id="conv123",
        created_at=datetime(2026, 6, 1, 12, 0, 0, tzinfo=timezone.utc),
        started_at=datetime(2026, 6, 1, 12, 0, 0, tzinfo=timezone.utc),
        finished_at=datetime(2026, 6, 1, 12, 5, 0, tzinfo=timezone.utc),
        structured=Structured(title="My Chat"),
        transcript_segments=(
            segments
            if segments is not None
            else [
                TranscriptSegment(text="Hello there", speaker="SPEAKER_00", is_user=True, start=0.0, end=2.0),
                TranscriptSegment(text="Hi, how are you?", speaker="SPEAKER_01", is_user=False, start=2.0, end=5.0),
            ]
        ),
    )
    base.update(overrides)
    return Conversation(**base)


class TestConversationToJson(unittest.TestCase):
    def test_schema_fields(self):
        payload = ge.conversation_to_drive_json(_make_conversation())
        self.assertEqual(payload["schema_version"], ge.SCHEMA_VERSION)
        self.assertEqual(payload["source"], "omi")
        self.assertEqual(payload["conversation_id"], "conv123")
        self.assertEqual(payload["title"], "My Chat")
        self.assertEqual(payload["duration_seconds"], 300.0)
        self.assertEqual(payload["created_at"], "2026-06-01T12:00:00+00:00")

    def test_speakers_deduped_in_first_seen_order(self):
        payload = ge.conversation_to_drive_json(_make_conversation())
        self.assertEqual(payload["speakers"], ["User", "Speaker 1"])

    def test_segments_and_transcript_text(self):
        payload = ge.conversation_to_drive_json(_make_conversation())
        self.assertEqual(len(payload["segments"]), 2)
        self.assertEqual(
            payload["segments"][0],
            {
                "speaker": "User",
                "is_user": True,
                "start": 0.0,
                "end": 2.0,
                "text": "Hello there",
            },
        )
        self.assertIn("User: Hello there", payload["transcript_text"])
        self.assertIn("Speaker 1: Hi, how are you?", payload["transcript_text"])

    def test_duration_falls_back_to_last_segment_end(self):
        conv = _make_conversation(started_at=None, finished_at=None)
        payload = ge.conversation_to_drive_json(conv)
        self.assertEqual(payload["duration_seconds"], 5.0)


class TestMultipartBody(unittest.TestCase):
    def test_body_contains_metadata_and_payload(self):
        boundary = "testboundary"
        body = ge._build_multipart_body({"name": "conv123.json", "parents": ["f1"]}, {"hello": "world"}, boundary)
        text = body.decode("utf-8")
        self.assertIn(f"--{boundary}", text)
        self.assertIn(f"--{boundary}--", text)  # closing delimiter
        self.assertIn('"name": "conv123.json"', text)
        self.assertIn('"parents": ["f1"]', text)
        self.assertIn('"hello": "world"', text)
        self.assertIn("application/json", text)


class TestEnsureFolder(unittest.IsolatedAsyncioTestCase):
    async def test_uses_cached_folder_without_api_call(self):
        integration = {"transcripts_folder_id": "cached-folder"}
        with patch.object(ge, "google_api_request", AsyncMock()) as api:
            folder_id = await ge._ensure_transcripts_folder("u", integration, "token")
        self.assertEqual(folder_id, "cached-folder")
        api.assert_not_called()

    async def test_creates_and_caches_folder(self):
        integration = {}
        with patch.object(ge, "google_api_request", AsyncMock(return_value={"id": "new-folder"})) as api, patch.object(
            ge.users_db, "set_integration"
        ) as set_int:
            folder_id = await ge._ensure_transcripts_folder("u", integration, "token")
        self.assertEqual(folder_id, "new-folder")
        api.assert_awaited_once()
        self.assertEqual(integration["transcripts_folder_id"], "new-folder")
        set_int.assert_called_once_with("u", "google_drive", {"transcripts_folder_id": "new-folder"})


class TestExportGating(unittest.IsolatedAsyncioTestCase):
    def _patch_pipeline(self):
        # Patch the network steps so only gating decides whether upload happens.
        return (
            patch.object(ge, "refresh_google_token", AsyncMock(return_value="fresh-token")),
            patch.object(ge, "_ensure_transcripts_folder", AsyncMock(return_value="folder1")),
            patch.object(ge, "_upload_transcript_file", AsyncMock(return_value={"id": "file1"})),
        )

    async def _run(self, integration, conversation=None):
        conversation = conversation or _make_conversation()
        p_refresh, p_folder, p_upload = self._patch_pipeline()
        with patch.object(
            ge.users_db, "get_integration", return_value=integration
        ), p_refresh, p_folder, p_upload as upload:
            await ge.export_conversation_to_drive("u", conversation)
        return upload

    async def test_skips_when_not_connected(self):
        upload = await self._run(None)
        upload.assert_not_awaited()

    async def test_skips_when_connected_false(self):
        upload = await self._run({"connected": False})
        upload.assert_not_awaited()

    async def test_skips_when_export_disabled(self):
        upload = await self._run({"connected": True, "export_enabled": False, "refresh_token": "r"})
        upload.assert_not_awaited()

    async def test_skips_when_locked(self):
        conv = _make_conversation(is_locked=True)
        upload = await self._run({"connected": True, "refresh_token": "r"}, conv)
        upload.assert_not_awaited()

    async def test_skips_when_no_segments(self):
        conv = _make_conversation(segments=[])
        upload = await self._run({"connected": True, "refresh_token": "r"}, conv)
        upload.assert_not_awaited()

    async def test_uploads_when_connected_and_enabled(self):
        upload = await self._run({"connected": True, "refresh_token": "r", "access_token": "old"})
        upload.assert_awaited_once()
        # Filename is deterministic per conversation id.
        args = upload.await_args.args
        self.assertEqual(args[2], "conv123.json")

    async def test_failure_is_swallowed(self):
        # An upload exception must not propagate out of the fire-and-forget export.
        p_refresh, p_folder, _ = self._patch_pipeline()
        with patch.object(
            ge.users_db, "get_integration", return_value={"connected": True, "refresh_token": "r"}
        ), p_refresh, p_folder, patch.object(ge, "_upload_transcript_file", AsyncMock(side_effect=Exception("boom"))):
            await ge.export_conversation_to_drive("u", _make_conversation())  # should not raise


class TestBackfill(unittest.IsolatedAsyncioTestCase):
    async def test_not_connected_returns_status(self):
        with patch.object(ge.users_db, "get_integration", return_value=None), patch.object(
            ge, "_upload_transcript_file", AsyncMock()
        ) as upload:
            result = await ge.backfill_conversations_to_drive("u")
        self.assertEqual(result["status"], "not_connected")
        upload.assert_not_awaited()

    async def test_exports_only_exportable_conversations(self):
        rows = [
            _make_conversation(id="c1"),  # exportable
            _make_conversation(id="c2", is_locked=True),  # skipped
            _make_conversation(id="c3", segments=[]),  # skipped (empty)
            _make_conversation(id="c4"),  # exportable
        ]
        with patch.object(
            ge.users_db, "get_integration", return_value={"connected": True, "refresh_token": "r"}
        ), patch.object(ge, "refresh_google_token", AsyncMock(return_value="tok")), patch.object(
            ge, "_ensure_transcripts_folder", AsyncMock(return_value="folder1")
        ), patch.object(
            ge.conversations_db, "get_conversations", return_value=rows
        ), patch.object(
            ge, "_upload_transcript_file", AsyncMock(return_value={"id": "f"})
        ) as upload:
            result = await ge.backfill_conversations_to_drive("u", limit=10)
        self.assertEqual(result, {"status": "ok", "exported": 2, "skipped": 2})
        self.assertEqual(upload.await_count, 2)
        uploaded_names = sorted(call.args[2] for call in upload.await_args_list)
        self.assertEqual(uploaded_names, ["c1.json", "c4.json"])

    async def test_one_failure_does_not_abort_rest(self):
        rows = [_make_conversation(id="c1"), _make_conversation(id="c2")]
        with patch.object(
            ge.users_db, "get_integration", return_value={"connected": True, "refresh_token": "r"}
        ), patch.object(ge, "refresh_google_token", AsyncMock(return_value="tok")), patch.object(
            ge, "_ensure_transcripts_folder", AsyncMock(return_value="folder1")
        ), patch.object(
            ge.conversations_db, "get_conversations", return_value=rows
        ), patch.object(
            ge, "_upload_transcript_file", AsyncMock(side_effect=[Exception("boom"), {"id": "f"}])
        ):
            result = await ge.backfill_conversations_to_drive("u")
        self.assertEqual(result, {"status": "ok", "exported": 1, "skipped": 1})


class TestStatus(unittest.IsolatedAsyncioTestCase):
    async def test_not_connected(self):
        with patch.object(ge.users_db, "get_integration", return_value=None):
            status = await ge.get_drive_export_status("u")
        self.assertEqual(
            status, {"connected": False, "export_enabled": False, "transcript_count": 0, "last_modified": None}
        )

    async def test_connected_but_never_exported(self):
        with patch.object(ge.users_db, "get_integration", return_value={"connected": True}):
            status = await ge.get_drive_export_status("u")
        self.assertTrue(status["connected"])
        self.assertEqual(status["transcript_count"], 0)
        self.assertIsNone(status["folder_id"])

    async def test_connected_reports_live_count(self):
        integration = {"connected": True, "refresh_token": "r", "transcripts_folder_id": "f1"}
        with patch.object(ge.users_db, "get_integration", return_value=integration), patch.object(
            ge, "refresh_google_token", AsyncMock(return_value="tok")
        ), patch.object(ge, "_count_files_in_folder", AsyncMock(return_value=(7, "2026-06-01T12:00:00.000Z"))):
            status = await ge.get_drive_export_status("u")
        self.assertEqual(status["transcript_count"], 7)
        self.assertEqual(status["last_modified"], "2026-06-01T12:00:00.000Z")
        self.assertEqual(status["folder_id"], "f1")

    async def test_list_failure_reports_error(self):
        integration = {"connected": True, "refresh_token": "r", "transcripts_folder_id": "f1"}
        with patch.object(ge.users_db, "get_integration", return_value=integration), patch.object(
            ge, "refresh_google_token", AsyncMock(return_value="tok")
        ), patch.object(ge, "_count_files_in_folder", AsyncMock(side_effect=Exception("boom"))):
            status = await ge.get_drive_export_status("u")
        self.assertEqual(status["error"], "list_failed")
        self.assertIsNone(status["transcript_count"])


class TestUpsertIdempotency(unittest.IsolatedAsyncioTestCase):
    async def test_updates_in_place_when_file_exists(self):
        with patch.object(ge, "_find_file_id", AsyncMock(return_value="existing-id")), patch.object(
            ge, "_create_transcript_file", AsyncMock()
        ) as create, patch.object(
            ge, "_update_transcript_file", AsyncMock(return_value={"id": "existing-id"})
        ) as update:
            await ge._upload_transcript_file("tok", "folder", "c1.json", {"x": 1})
        update.assert_awaited_once()
        create.assert_not_awaited()
        self.assertEqual(update.await_args.args[1], "existing-id")

    async def test_creates_when_file_absent(self):
        with patch.object(ge, "_find_file_id", AsyncMock(return_value=None)), patch.object(
            ge, "_create_transcript_file", AsyncMock(return_value={"id": "new"})
        ) as create, patch.object(ge, "_update_transcript_file", AsyncMock()) as update:
            await ge._upload_transcript_file("tok", "folder", "c1.json", {"x": 1})
        create.assert_awaited_once()
        update.assert_not_awaited()


class TestBackfillLock(unittest.IsolatedAsyncioTestCase):
    async def test_skips_when_lock_held(self):
        with patch.object(ge.redis_db, "try_acquire_google_drive_backfill_lock", return_value=False), patch.object(
            ge.users_db, "get_integration"
        ) as get_int:
            result = await ge.backfill_conversations_to_drive("u")
        self.assertEqual(result["status"], "already_running")
        get_int.assert_not_called()  # bailed before doing any work

    async def test_releases_lock_after_run(self):
        with patch.object(ge.redis_db, "try_acquire_google_drive_backfill_lock", return_value=True), patch.object(
            ge.redis_db, "release_google_drive_backfill_lock"
        ) as release, patch.object(ge.users_db, "get_integration", return_value=None):
            await ge.backfill_conversations_to_drive("u")
        release.assert_called_once_with("u")


class TestTokenEncryption(unittest.TestCase):
    def test_round_trip(self):
        enc = encrypt_token("uid-1", "secret-refresh-token")
        self.assertTrue(enc.startswith("enc::"))
        self.assertNotIn("secret-refresh-token", enc)
        self.assertEqual(decrypt_token("uid-1", enc), "secret-refresh-token")

    def test_encrypt_is_idempotent(self):
        enc = encrypt_token("uid-1", "tok")
        self.assertEqual(encrypt_token("uid-1", enc), enc)  # already encrypted -> unchanged

    def test_decrypt_passes_through_plaintext(self):
        # Legacy plaintext tokens (no marker) are returned unchanged.
        self.assertEqual(decrypt_token("uid-1", "legacy-plaintext"), "legacy-plaintext")

    def test_empty_values(self):
        self.assertIsNone(encrypt_token("uid-1", None))
        self.assertIsNone(decrypt_token("uid-1", None))


class TestCountFilesPaging(unittest.IsolatedAsyncioTestCase):
    async def test_counts_across_pages_and_tracks_latest(self):
        pages = [
            {
                "files": [
                    {"id": "a", "modifiedTime": "2026-06-01T10:00:00Z"},
                    {"id": "b", "modifiedTime": "2026-06-02T10:00:00Z"},
                ],
                "nextPageToken": "p2",
            },
            {"files": [{"id": "c", "modifiedTime": "2026-06-01T09:00:00Z"}]},
        ]
        with patch.object(ge, "google_api_request", AsyncMock(side_effect=pages)) as api:
            count, latest = await ge._count_files_in_folder("tok", "f1")
        self.assertEqual(count, 3)
        self.assertEqual(latest, "2026-06-02T10:00:00Z")
        self.assertEqual(api.await_count, 2)  # paged twice


if __name__ == "__main__":
    unittest.main()
