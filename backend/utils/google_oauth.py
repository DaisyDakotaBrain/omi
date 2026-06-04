"""
Shared, lightweight Google OAuth helpers (token refresh + authenticated API
requests), used by every Google integration (Calendar, Gmail, Drive).

This lives at the top of `utils/` — not under `utils/retrieval/tools/` — so that
non-chat features (e.g. the conversation post-processing Drive export) can refresh
tokens without importing the heavy agentic-chat tools package. The old import path
`utils.retrieval.tools.google_utils` still works via re-export.
"""

import os
from typing import Optional

import database.users as users_db
from utils import encryption
from utils.http_client import get_auth_client
import logging

logger = logging.getLogger(__name__)

# Marker prefixing an encrypted token at rest. Tokens without it are legacy plaintext,
# so decrypt is backward-compatible and writes upgrade tokens to encrypted on next save.
_ENC_PREFIX = 'enc::'


def encrypt_token(uid: str, value: Optional[str]) -> Optional[str]:
    """Encrypt a token string for storage (idempotent: won't double-encrypt)."""
    if not value or value.startswith(_ENC_PREFIX):
        return value
    return _ENC_PREFIX + encryption.encrypt(value, uid)


def decrypt_token(uid: str, value: Optional[str]) -> Optional[str]:
    """Decrypt a stored token; pass through legacy plaintext unchanged."""
    if isinstance(value, str) and value.startswith(_ENC_PREFIX):
        return encryption.decrypt(value[len(_ENC_PREFIX) :], uid)
    return value


def encrypt_integration_tokens(uid: str, data: dict) -> dict:
    """Encrypt access/refresh tokens in an integration payload in place (for storage)."""
    for k in ('access_token', 'refresh_token'):
        if data.get(k):
            data[k] = encrypt_token(uid, data[k])
    return data


async def refresh_google_token(uid: str, integration: dict, app_key: str = 'google_calendar') -> Optional[str]:
    """
    Refresh a Google access token using the stored refresh token.

    All Google integrations share the same OAuth client (GOOGLE_CLIENT_ID/SECRET);
    `app_key` selects which integration document the refreshed token is written back
    to (defaults to 'google_calendar' for backward compatibility with existing callers).

    Tokens for app_key 'google_drive' are stored encrypted at rest; this transparently
    decrypts the refresh token for use and re-encrypts the new access token on write.

    Args:
        uid: User ID
        integration: Integration dict containing refresh_token
        app_key: Integration key to persist the refreshed access token under

    Returns:
        New (plaintext) access token or None if refresh failed
    """
    refresh_token = decrypt_token(uid, integration.get('refresh_token'))
    if not refresh_token:
        return None

    client_id = os.getenv('GOOGLE_CLIENT_ID')
    client_secret = os.getenv('GOOGLE_CLIENT_SECRET')

    if not all([client_id, client_secret]):
        return None

    try:
        client = get_auth_client()
        response = await client.post(
            'https://oauth2.googleapis.com/token',
            data={
                'client_id': client_id,
                'client_secret': client_secret,
                'refresh_token': refresh_token,
                'grant_type': 'refresh_token',
            },
        )

        if response.status_code == 200:
            token_data = response.json()
            new_access_token = token_data.get('access_token')

            if new_access_token:
                # Persist (encrypted for Drive); return the plaintext token for immediate use.
                integration['access_token'] = (
                    encrypt_token(uid, new_access_token) if app_key == 'google_drive' else new_access_token
                )
                users_db.set_integration(uid, app_key, integration)
                return new_access_token
    except Exception as e:
        logger.error(f"Error refreshing Google token: {e}")

    return None


async def google_api_request(
    method: str,
    url: str,
    access_token: str,
    params: dict | None = None,
    body: dict | None = None,
    allow_204: bool = False,
):
    logger.info(f"🌐 Google API {method.upper()} {url}")

    client = get_auth_client()
    r = await client.request(
        method=method,
        url=url,
        headers={"Authorization": f"Bearer {access_token}"},
        json=body,
        params=params,
    )

    logger.info(f"🔎 Status {r.status_code}")

    if allow_204 and r.status_code == 204:
        return None

    if r.status_code != 200:
        snippet = r.text[:200] if r.text else "No error body"
        raise Exception(f"Google API error {r.status_code}: {snippet}")

    return r.json()
