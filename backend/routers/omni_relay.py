import asyncio
import logging
import os
from urllib.parse import quote

import websockets
from fastapi import APIRouter, Depends, WebSocket, WebSocketDisconnect

from utils.log_sanitizer import sanitize
from utils.other.endpoints import get_current_user_uid_ws_listen

router = APIRouter()
logger = logging.getLogger(__name__)

# Reap a presumed-dead client after this long with no frames. Realtime audio streams
# continuously while recording, so a gap this large means the client is gone (matches
# the no-data timeout on /v4/listen + pusher). Without it a silently-dropped client
# would block client_to_upstream forever and leak the upstream provider connection.
WS_RECEIVE_TIMEOUT = 300.0
# Fail fast if the provider handshake stalls, so the desktop falls back to Deepgram
# instead of hanging on a dead relay.
UPSTREAM_OPEN_TIMEOUT = 10.0

# Realtime "omni" relay.
#
# The desktop floating bar connects here (authenticated, like /v4/listen) and we
# pipe every frame, verbatim, to the chosen provider's realtime WebSocket. This
# exists because:
#   1) Apple's WebSocket stacks (URLSessionWebSocketTask / Network.framework)
#      cannot hold a direct connection to Gemini's Live endpoint (Google's
#      frontend resets them); a server-side `websockets` client connects fine.
#   2) Provider API keys stay server-side instead of shipping in the client.
#
# Protocol is provider-native and opaque to the relay — the desktop speaks raw
# OpenAI Realtime / Gemini Live JSON; we just forward bytes both ways.

GEMINI_URL = (
    "wss://generativelanguage.googleapis.com/ws/"
    "google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent?key={key}"
)
OPENAI_URL = "wss://api.openai.com/v1/realtime?model={model}"


def _upstream(provider: str, model: str | None):
    """Return (url, headers) for the chosen provider, or (None, reason)."""
    if provider == "gemini":
        key = os.getenv("GEMINI_API_KEY")
        if not key:
            return None, "GEMINI_API_KEY not configured"
        return (GEMINI_URL.format(key=key), {}), None
    if provider == "openai":
        key = os.getenv("OPENAI_API_KEY")
        if not key:
            return None, "OPENAI_API_KEY not configured"
        # URL-encode the client-supplied model so it can't inject extra query params.
        url = OPENAI_URL.format(model=quote(model or "gpt-realtime-2", safe=""))
        return (url, {"Authorization": f"Bearer {key}"}), None
    return None, f"unsupported provider: {provider}"


async def _safe_close(websocket: WebSocket, code: int, reason: str):
    try:
        await websocket.close(code=code, reason=reason)
    except Exception:
        pass


@router.websocket("/v1/omni/relay")
async def omni_relay(websocket: WebSocket, uid: str = Depends(get_current_user_uid_ws_listen)):
    provider = websocket.query_params.get("provider", "gemini")
    model = websocket.query_params.get("model")
    upstream_cfg, err = _upstream(provider, model)

    # Accept first, then surface failures as a close frame with a reason. Closing
    # *before* accept turns into an HTTP handshake rejection, so the desktop can't
    # read why — and can't tell it apart from a network drop when deciding whether to
    # fall back to Deepgram. Code 1011 (= "relay failed") is the deterministic signal.
    await websocket.accept()

    if err:
        logger.info(f"omni relay rejected (uid={uid}, provider={provider}): {err}")
        await _safe_close(websocket, 1011, err)
        return
    url, headers = upstream_cfg

    try:
        upstream = await websockets.connect(
            url,
            extra_headers=headers or None,
            max_size=None,
            ping_interval=20,
            ping_timeout=20,
            open_timeout=UPSTREAM_OPEN_TIMEOUT,
        )
    except Exception as e:
        # Never echo the exception text to the client or logs: the Gemini upstream URL
        # carries the API key in its query string and can surface in connection errors.
        # The class name is enough to debug; the client just needs to know it failed.
        logger.warning(f"omni relay upstream connect failed (uid={uid}, provider={provider}): {type(e).__name__}")
        await _safe_close(websocket, 1011, f"omni upstream unavailable ({provider})")
        return

    try:
        async with upstream:

            async def client_to_upstream():
                while True:
                    try:
                        msg = await asyncio.wait_for(websocket.receive(), timeout=WS_RECEIVE_TIMEOUT)
                    except asyncio.TimeoutError:
                        logger.info(f"omni relay idle timeout (uid={uid}, provider={provider})")
                        return
                    if msg.get("type") == "websocket.disconnect":
                        return
                    if (text := msg.get("text")) is not None:
                        await upstream.send(text)
                    elif (data := msg.get("bytes")) is not None:
                        await upstream.send(data)

            async def upstream_to_client():
                async for message in upstream:
                    if isinstance(message, (bytes, bytearray)):
                        await websocket.send_bytes(message)
                    else:
                        await websocket.send_text(message)

            t1 = asyncio.create_task(client_to_upstream(), name=f"ws:{uid}:omni_c2u")
            t2 = asyncio.create_task(upstream_to_client(), name=f"ws:{uid}:omni_u2c")
            done, pending = await asyncio.wait({t1, t2}, return_when=asyncio.FIRST_COMPLETED)
            for t in pending:
                t.cancel()
            for t in done:
                if t.exception():
                    logger.warning(f"omni relay task ended (uid={uid}): {sanitize(str(t.exception()))}")
    except WebSocketDisconnect:
        pass
    except Exception as e:
        logger.error(f"omni relay error (uid={uid}, provider={provider}): {sanitize(str(e))}")
    finally:
        await _safe_close(websocket, 1000, "")
