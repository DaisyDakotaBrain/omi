"""Unit tests for the realtime omni relay (routers/omni_relay.py).

Covers the upstream config helper and the relay's failure surfacing — the hardening
that makes the desktop able to tell a relay failure (close 1011) from a clean end
(1000), so its Deepgram fallback fires deterministically. A config error or a failed
upstream handshake must reach the client as a 1011 close *after* accept (closing
before accept would become an HTTP rejection the client can't read).
"""

import asyncio
import os
import sys
import types
import unittest
from unittest.mock import AsyncMock, MagicMock, patch

os.environ.setdefault(
    "ENCRYPTION_SECRET",
    "omi_ZwB2ZNqB2HHpMK6wStk7sTpavJiPTFg7gXUHnc4tFABPU6pZ2c2DKgehtfgi4RZv",
)

# Stub the auth dependency module so importing the relay doesn't pull Redis/Firebase/
# byok/executors. The route accepts the socket itself, so the dependency only needs to
# yield a uid. Expose both auth symbols so the stub is shared cleanly when this module
# is collected alongside other router tests in one process.
_endpoints = sys.modules.get("utils.other.endpoints") or types.ModuleType("utils.other.endpoints")
_endpoints.get_current_user_uid = lambda: "test-uid"
_endpoints.get_current_user_uid_ws_listen = lambda: "test-uid"
sys.modules["utils.other.endpoints"] = _endpoints

from fastapi import FastAPI, WebSocket, Depends  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402
from starlette.websockets import WebSocketDisconnect  # noqa: E402

from routers import omni_relay  # noqa: E402


def _make_client():
    app = FastAPI()
    app.include_router(omni_relay.router)
    return TestClient(app)


class _FakeUpstream:
    """Async context-manager + iterator standing in for a websockets connection.

    Forwards client sends into `sent` and yields each message in `to_client` to the
    relay (which relays them on to the client), then ends.
    """

    def __init__(self, to_client=None):
        self.sent = []
        self._to_client = list(to_client or [])

    async def __aenter__(self):
        return self

    async def __aexit__(self, *a):
        return False

    async def send(self, data):
        self.sent.append(data)

    def __aiter__(self):
        return self

    async def __anext__(self):
        if self._to_client:
            return self._to_client.pop(0)
        raise StopAsyncIteration


class TestUpstreamConfig(unittest.TestCase):
    def test_gemini_requires_key(self):
        with patch.dict(os.environ, {}, clear=False):
            os.environ.pop("GEMINI_API_KEY", None)
            cfg, err = omni_relay._upstream("gemini", None)
        self.assertIsNone(cfg)
        self.assertIn("GEMINI_API_KEY", err)

    def test_gemini_url_carries_key(self):
        with patch.dict(os.environ, {"GEMINI_API_KEY": "secret-key"}, clear=False):
            (url, headers), err = omni_relay._upstream("gemini", None)
        self.assertIsNone(err)
        self.assertIn("key=secret-key", url)
        self.assertEqual(headers, {})

    def test_openai_requires_key(self):
        with patch.dict(os.environ, {}, clear=False):
            os.environ.pop("OPENAI_API_KEY", None)
            cfg, err = omni_relay._upstream("openai", None)
        self.assertIsNone(cfg)
        self.assertIn("OPENAI_API_KEY", err)

    def test_openai_sets_auth_header_and_default_model(self):
        with patch.dict(os.environ, {"OPENAI_API_KEY": "sk-test"}, clear=False):
            (url, headers), err = omni_relay._upstream("openai", None)
        self.assertIsNone(err)
        self.assertEqual(headers["Authorization"], "Bearer sk-test")
        self.assertIn("model=gpt-realtime-2", url)

    def test_openai_model_is_url_encoded(self):
        # A client-supplied model must not be able to inject extra query params.
        with patch.dict(os.environ, {"OPENAI_API_KEY": "sk-test"}, clear=False):
            (url, headers), err = omni_relay._upstream("openai", "evil&foo=bar")
        self.assertIsNone(err)
        self.assertNotIn("&foo=bar", url)
        self.assertIn("evil%26foo%3Dbar", url)

    def test_unsupported_provider(self):
        cfg, err = omni_relay._upstream("anthropic", None)
        self.assertIsNone(cfg)
        self.assertIn("unsupported provider", err)


class TestRelayFailureSurfacing(unittest.TestCase):
    def test_config_error_closes_1011_after_accept(self):
        client = _make_client()
        with patch.dict(os.environ, {}, clear=False):
            os.environ.pop("GEMINI_API_KEY", None)
            with self.assertRaises(WebSocketDisconnect) as ctx:
                with client.websocket_connect("/v1/omni/relay?provider=gemini") as ws:
                    ws.receive_text()
        self.assertEqual(ctx.exception.code, 1011)

    def test_unsupported_provider_closes_1011(self):
        client = _make_client()
        with self.assertRaises(WebSocketDisconnect) as ctx:
            with client.websocket_connect("/v1/omni/relay?provider=anthropic") as ws:
                ws.receive_text()
        self.assertEqual(ctx.exception.code, 1011)

    def test_upstream_connect_failure_closes_1011(self):
        client = _make_client()
        with patch.dict(os.environ, {"GEMINI_API_KEY": "k"}, clear=False), patch.object(
            omni_relay.websockets, "connect", side_effect=ConnectionError("boom")
        ):
            with self.assertRaises(WebSocketDisconnect) as ctx:
                with client.websocket_connect("/v1/omni/relay?provider=gemini") as ws:
                    ws.receive_text()
        self.assertEqual(ctx.exception.code, 1011)


class _FakeEchoUpstream:
    """Upstream that stays open and echoes each client send back through the relay.

    `send` records the frame and queues it; the relay's reader pulls it and the echo
    flows back to the client — so a full client->upstream->client round trip is
    observable deterministically. With no client sends, the reader blocks (the
    connection stays open), which is exactly what the idle-timeout test needs.
    """

    def __init__(self):
        self.sent = []
        self._q = asyncio.Queue()

    async def __aenter__(self):
        return self

    async def __aexit__(self, *a):
        return False

    async def send(self, data):
        self.sent.append(data)
        await self._q.put(data)

    def __aiter__(self):
        return self

    async def __anext__(self):
        data = await self._q.get()
        return f"echo:{data}" if isinstance(data, str) else data


class TestRelayHappyPath(unittest.TestCase):
    def test_upstream_message_is_relayed_to_client(self):
        client = _make_client()
        fake = _FakeUpstream(to_client=["server-msg-1"])
        with patch.dict(os.environ, {"GEMINI_API_KEY": "k"}, clear=False), patch.object(
            omni_relay.websockets, "connect", AsyncMock(return_value=fake)
        ):
            with client.websocket_connect("/v1/omni/relay?provider=gemini") as ws:
                self.assertEqual(ws.receive_text(), "server-msg-1")

    def test_client_frame_is_forwarded_upstream(self):
        client = _make_client()
        fake = _FakeEchoUpstream()
        with patch.dict(os.environ, {"GEMINI_API_KEY": "k"}, clear=False), patch.object(
            omni_relay.websockets, "connect", AsyncMock(return_value=fake)
        ):
            with client.websocket_connect("/v1/omni/relay?provider=gemini") as ws:
                ws.send_text("ping")
                self.assertEqual(ws.receive_text(), "echo:ping")
        self.assertIn("ping", fake.sent)


class TestRelayIdleTimeout(unittest.TestCase):
    def test_idle_client_is_reaped_with_clean_close(self):
        # An idle but live upstream (reader blocks) must not keep the relay open —
        # the client receive timeout reaps it. A reap is a clean end (1000), not 1011.
        client = _make_client()
        fake = _FakeEchoUpstream()
        with patch.dict(os.environ, {"GEMINI_API_KEY": "k"}, clear=False), patch.object(
            omni_relay, "WS_RECEIVE_TIMEOUT", 0.2
        ), patch.object(omni_relay.websockets, "connect", AsyncMock(return_value=fake)):
            with self.assertRaises(WebSocketDisconnect) as ctx:
                with client.websocket_connect("/v1/omni/relay?provider=gemini") as ws:
                    ws.receive_text()  # blocks until the server idle-times-out and closes
        self.assertEqual(ctx.exception.code, 1000)


if __name__ == "__main__":
    unittest.main()
