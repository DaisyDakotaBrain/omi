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

# Re-exported for callers/tests; token encryption now happens transparently at the
# integration storage boundary (database.users.set_integration / get_integration).
from utils.encryption import decrypt_token, encrypt_token  # noqa: F401
from utils.http_client import get_auth_client
import logging

logger = logging.getLogger(__name__)


async def refresh_google_token(uid: str, integration: dict, app_key: str = 'google_calendar') -> Optional[str]:
    """
    Refresh a Google access token using the stored refresh token.

    All Google integrations share the same OAuth client (GOOGLE_CLIENT_ID/SECRET);
    `app_key` selects which integration document the refreshed token is written back to
    (defaults to 'google_calendar' for backward compatibility with existing callers).

    The `integration` dict is expected to hold plaintext tokens (get_integration decrypts
    on read); the new access token is persisted via set_integration, which re-encrypts.

    Args:
        uid: User ID
        integration: Integration dict containing refresh_token (plaintext)
        app_key: Integration key to persist the refreshed access token under

    Returns:
        New access token or None if refresh failed
    """
    refresh_token = integration.get('refresh_token')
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
                # Store the new token (set_integration encrypts at rest) and return it.
                integration['access_token'] = new_access_token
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
