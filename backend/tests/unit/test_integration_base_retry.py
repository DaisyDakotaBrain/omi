"""Unit tests for the async retry_on_auth helper (utils/retrieval/tools/integration_base.py).

This guards the Gmail-tools fix: retry_on_auth must AWAIT the async call_fn and
refresh_fn (Google API helpers). Before the fix it was sync and returned un-awaited
coroutines, so the Gmail tool never actually fetched anything.

The module is loaded by file path to avoid importing the heavy utils.retrieval.tools
package __init__ (which pulls langchain).
"""

import importlib.util
import os
import sys
import unittest
from pathlib import Path
from unittest.mock import MagicMock

os.environ.setdefault(
    "ENCRYPTION_SECRET",
    "omi_ZwB2ZNqB2HHpMK6wStk7sTpavJiPTFg7gXUHnc4tFABPU6pZ2c2DKgehtfgi4RZv",
)

# integration_base imports database.users at top; stub it.
sys.modules["database.users"] = MagicMock()

_PATH = Path(__file__).resolve().parents[2] / "utils" / "retrieval" / "tools" / "integration_base.py"
_spec = importlib.util.spec_from_file_location("intbase_under_test", _PATH)
intbase = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(intbase)
retry_on_auth = intbase.retry_on_auth


class TestRetryOnAuth(unittest.IsolatedAsyncioTestCase):
    async def test_returns_result_from_async_call_fn(self):
        async def call_fn(access_token):
            return [{"id": "1"}]

        async def refresh_fn(uid, integration):
            return "new"

        result, err = await retry_on_auth(call_fn, {"access_token": "t"}, refresh_fn, "u", {}, "expired")
        self.assertIsNone(err)
        # If retry_on_auth didn't await call_fn, result would be a coroutine, not the list.
        self.assertEqual(result, [{"id": "1"}])

    async def test_refreshes_and_retries_on_auth_error(self):
        calls = []

        async def call_fn(access_token):
            calls.append(access_token)
            if access_token == "old":
                raise Exception("401 Authentication failed")
            return ["ok"]

        async def refresh_fn(uid, integration):
            return "fresh"

        result, err = await retry_on_auth(call_fn, {"access_token": "old"}, refresh_fn, "u", {}, "expired")
        self.assertIsNone(err)
        self.assertEqual(result, ["ok"])
        self.assertEqual(calls, ["old", "fresh"])  # retried with the refreshed token

    async def test_returns_expired_when_refresh_yields_nothing(self):
        async def call_fn(access_token):
            raise Exception("401")

        async def refresh_fn(uid, integration):
            return None

        result, err = await retry_on_auth(call_fn, {"access_token": "old"}, refresh_fn, "u", {}, "expired-msg")
        self.assertIsNone(result)
        self.assertEqual(err, "expired-msg")

    async def test_non_auth_error_is_returned_without_refresh(self):
        refreshed = []

        async def call_fn(access_token):
            raise Exception("some other failure")

        async def refresh_fn(uid, integration):
            refreshed.append(True)
            return "x"

        result, err = await retry_on_auth(call_fn, {"access_token": "t"}, refresh_fn, "u", {}, "expired")
        self.assertIsNone(result)
        self.assertIn("some other failure", err)
        self.assertEqual(refreshed, [])  # non-auth error must not trigger a refresh


if __name__ == "__main__":
    unittest.main()
