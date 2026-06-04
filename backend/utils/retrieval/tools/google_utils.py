"""
Shared utilities for Google OAuth integrations (Calendar, Gmail, etc.).

The implementations now live in `utils.google_oauth` (a lightweight module that
doesn't pull in the agentic-chat tools package); they're re-exported here so the
existing `utils.retrieval.tools.google_utils` import path keeps working.
"""

from utils.google_oauth import refresh_google_token, google_api_request  # noqa: F401
