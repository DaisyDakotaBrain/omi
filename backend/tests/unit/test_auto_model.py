"""Unit tests for the Auto realtime-voice model picker (routers/auto_model.py).

Covers the quality/speed score, the Artificial Analysis fetch/scoring (including the
no-key and no-match fallbacks), and the /v1/auto/model-pick health signal
(source/degraded) that lets a client tell a live benchmark pick from the Gemini
default.
"""

import asyncio
import os
import sys
import time
import types
import unittest
from unittest.mock import MagicMock, patch

os.environ.setdefault(
    "ENCRYPTION_SECRET",
    "omi_ZwB2ZNqB2HHpMK6wStk7sTpavJiPTFg7gXUHnc4tFABPU6pZ2c2DKgehtfgi4RZv",
)

# Stub Firestore + firebase so importing the module stays lightweight.
_mock_client = types.ModuleType("database._client")
_mock_client.db = MagicMock()
sys.modules["database._client"] = _mock_client
_fb = types.ModuleType("firebase_admin")
_fb.auth = MagicMock()
sys.modules["firebase_admin"] = _fb
sys.modules["firebase_admin.auth"] = _fb.auth

# Stub the auth dependency module (the endpoint takes uid via Depends; tests call it
# directly). Expose both auth symbols so the stub is shared cleanly when this module is
# collected alongside other router tests in one process.
_endpoints = sys.modules.get("utils.other.endpoints") or types.ModuleType("utils.other.endpoints")
_endpoints.get_current_user_uid = lambda: "test-uid"
_endpoints.get_current_user_uid_ws_listen = lambda: "test-uid"
sys.modules["utils.other.endpoints"] = _endpoints

from routers import auto_model  # noqa: E402


class _FakeResponse:
    def __init__(self, payload):
        self._payload = payload

    def raise_for_status(self):
        pass

    def json(self):
        return self._payload


class _FakeAsyncClient:
    """Minimal async context-manager stand-in for httpx.AsyncClient."""

    def __init__(self, payload):
        self._payload = payload

    def __call__(self, *args, **kwargs):
        return self

    async def __aenter__(self):
        return self

    async def __aexit__(self, *a):
        return False

    async def get(self, *args, **kwargs):
        return _FakeResponse(self._payload)


def _aa_models(gemini_q, gemini_s, gpt_q, gpt_s):
    """Two AA model rows matching the PROXY substrings."""
    return {
        "data": [
            {
                "slug": "gemini-3-5-flash",
                "evaluations": {"artificial_analysis_intelligence_index": gemini_q},
                "median_output_tokens_per_second": gemini_s,
            },
            {
                "slug": "gpt-5",
                "evaluations": {"artificial_analysis_intelligence_index": gpt_q},
                "median_output_tokens_per_second": gpt_s,
            },
        ]
    }


def _reset_cache():
    auto_model._cache.update(provider=None, ts=0.0, detail={})


class TestScore(unittest.TestCase):
    def test_weights_sum_to_one(self):
        self.assertAlmostEqual(auto_model.QUALITY_WEIGHT + auto_model.SPEED_WEIGHT, 1.0)

    def test_higher_quality_scores_higher(self):
        self.assertGreater(auto_model._score(90, 100), auto_model._score(50, 100))

    def test_higher_speed_scores_higher(self):
        self.assertGreater(auto_model._score(80, 200), auto_model._score(80, 50))

    def test_inputs_are_clamped(self):
        # Out-of-range inputs must not push the score outside [0, 1].
        self.assertLessEqual(auto_model._score(999, 9999), 1.0)
        self.assertGreaterEqual(auto_model._score(-50, -50), 0.0)


class TestFetchAndScore(unittest.IsolatedAsyncioTestCase):
    async def test_no_key_defaults_to_gemini(self):
        with patch.dict(os.environ, {}, clear=False):
            os.environ.pop("ARTIFICIALANALYSIS_API_KEY", None)
            provider, detail = await auto_model._fetch_and_score()
        self.assertEqual(provider, "geminiFlashLive")
        self.assertEqual(detail["source"], "default")

    async def test_picks_higher_scoring_provider(self):
        # GPT clearly wins on quality at equal speed -> gptRealtime2.
        payload = _aa_models(gemini_q=40, gemini_s=120, gpt_q=95, gpt_s=120)
        with patch.dict(os.environ, {"ARTIFICIALANALYSIS_API_KEY": "k"}, clear=False), patch.object(
            auto_model, "httpx", MagicMock(AsyncClient=_FakeAsyncClient(payload))
        ):
            provider, detail = await auto_model._fetch_and_score()
        self.assertEqual(provider, "gptRealtime2")
        self.assertEqual(detail["source"], "benchmark")
        self.assertIn("gptRealtime2", detail["scores"])

    async def test_no_matching_models_defaults(self):
        with patch.dict(os.environ, {"ARTIFICIALANALYSIS_API_KEY": "k"}, clear=False), patch.object(
            auto_model, "httpx", MagicMock(AsyncClient=_FakeAsyncClient({"data": []}))
        ):
            provider, detail = await auto_model._fetch_and_score()
        self.assertEqual(provider, "geminiFlashLive")
        self.assertEqual(detail["source"], "default")

    async def test_rows_missing_metrics_are_skipped(self):
        payload = {
            "data": [
                {"slug": "gemini-3-5-flash", "evaluations": {}},  # no quality/speed -> skipped
                {
                    "slug": "gpt-5",
                    "evaluations": {"artificial_analysis_intelligence_index": 80},
                    "median_output_tokens_per_second": 100,
                },
            ]
        }
        with patch.dict(os.environ, {"ARTIFICIALANALYSIS_API_KEY": "k"}, clear=False), patch.object(
            auto_model, "httpx", MagicMock(AsyncClient=_FakeAsyncClient(payload))
        ):
            provider, detail = await auto_model._fetch_and_score()
        self.assertEqual(provider, "gptRealtime2")
        self.assertEqual(detail["source"], "benchmark")
        self.assertNotIn("geminiFlashLive", detail["scores"])


class TestModelPickEndpoint(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        _reset_cache()

    async def asyncTearDown(self):
        _reset_cache()

    async def test_benchmark_pick_is_not_degraded(self):
        payload = _aa_models(gemini_q=95, gemini_s=120, gpt_q=40, gpt_s=120)
        with patch.dict(os.environ, {"ARTIFICIALANALYSIS_API_KEY": "k"}, clear=False), patch.object(
            auto_model, "httpx", MagicMock(AsyncClient=_FakeAsyncClient(payload))
        ):
            result = await auto_model.auto_model_pick(uid="test-uid")
        self.assertEqual(result["provider"], "geminiFlashLive")
        self.assertEqual(result["source"], "benchmark")
        self.assertFalse(result["degraded"])
        self.assertEqual(result["attribution"], "https://artificialanalysis.ai/")

    async def test_no_key_is_degraded_default(self):
        with patch.dict(os.environ, {}, clear=False):
            os.environ.pop("ARTIFICIALANALYSIS_API_KEY", None)
            result = await auto_model.auto_model_pick(uid="test-uid")
        self.assertEqual(result["provider"], "geminiFlashLive")
        self.assertEqual(result["source"], "default")
        self.assertTrue(result["degraded"])

    async def test_fetch_error_falls_back_and_is_degraded(self):
        boom = MagicMock()
        boom.AsyncClient.side_effect = RuntimeError("network down")
        with patch.dict(os.environ, {"ARTIFICIALANALYSIS_API_KEY": "k"}, clear=False), patch.object(
            auto_model, "httpx", boom
        ):
            result = await auto_model.auto_model_pick(uid="test-uid")
        self.assertEqual(result["provider"], "geminiFlashLive")
        self.assertTrue(result["degraded"])


class TestCaching(unittest.IsolatedAsyncioTestCase):
    """The pick is daily-cached and a cache miss must fire exactly one AA fetch."""

    async def asyncSetUp(self):
        _reset_cache()

    async def asyncTearDown(self):
        _reset_cache()

    async def test_pick_is_cached_within_ttl(self):
        fetch = MagicMock()

        async def _fetch():
            fetch()
            return "gptRealtime2", {"source": "benchmark"}

        with patch.object(auto_model, "_fetch_and_score", _fetch):
            first = await auto_model.auto_model_pick(uid="u")
            second = await auto_model.auto_model_pick(uid="u")
        self.assertEqual(first["provider"], "gptRealtime2")
        self.assertEqual(second["provider"], "gptRealtime2")
        fetch.assert_called_once()  # second call served from cache

    async def test_expired_cache_refetches(self):
        fetch = MagicMock()

        async def _fetch():
            fetch()
            return "gptRealtime2", {"source": "benchmark"}

        with patch.object(auto_model, "_fetch_and_score", _fetch):
            await auto_model.auto_model_pick(uid="u")
            # Age the cache past its TTL -> next call must refetch.
            auto_model._cache["ts"] = time.time() - auto_model.TTL_SECONDS - 1
            await auto_model.auto_model_pick(uid="u")
        self.assertEqual(fetch.call_count, 2)

    async def test_concurrent_misses_fire_single_fetch(self):
        fetch = MagicMock()

        async def _slow_fetch():
            fetch()
            await asyncio.sleep(0.05)  # hold the lock so the second caller waits
            return "gptRealtime2", {"source": "benchmark"}

        with patch.object(auto_model, "_fetch_and_score", _slow_fetch):
            await asyncio.gather(
                auto_model.auto_model_pick(uid="u"),
                auto_model.auto_model_pick(uid="u"),
            )
        fetch.assert_called_once()


if __name__ == "__main__":
    unittest.main()
