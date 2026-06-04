"""Unit tests for integration token encryption at the storage boundary.

database.users.set_integration / get_integration encrypt/decrypt OAuth token fields
via these helpers, so every integration (Calendar, Gmail, Todoist, MS Tasks, X, Drive)
gets tokens encrypted at rest, backward-compatible with legacy plaintext.
"""

import os
import unittest

os.environ.setdefault(
    "ENCRYPTION_SECRET",
    "omi_ZwB2ZNqB2HHpMK6wStk7sTpavJiPTFg7gXUHnc4tFABPU6pZ2c2DKgehtfgi4RZv",
)

from utils import encryption  # noqa: E402


class TestTokenFieldEncryption(unittest.TestCase):
    def test_round_trip_encrypts_only_token_fields(self):
        data = {"access_token": "at", "refresh_token": "rt", "connected": True, "transcripts_folder_id": "f1"}
        enc = encryption.encrypt_token_fields("u", dict(data))
        self.assertTrue(enc["access_token"].startswith("enc::"))
        self.assertTrue(enc["refresh_token"].startswith("enc::"))
        self.assertNotIn("at", enc["access_token"])
        # Non-token fields are left untouched.
        self.assertEqual(enc["connected"], True)
        self.assertEqual(enc["transcripts_folder_id"], "f1")
        # And it decrypts back.
        dec = encryption.decrypt_token_fields("u", enc)
        self.assertEqual(dec["access_token"], "at")
        self.assertEqual(dec["refresh_token"], "rt")

    def test_decrypt_passes_through_legacy_plaintext(self):
        dec = encryption.decrypt_token_fields("u", {"access_token": "legacy", "refresh_token": "legacy2"})
        self.assertEqual(dec["access_token"], "legacy")
        self.assertEqual(dec["refresh_token"], "legacy2")

    def test_encrypt_is_idempotent(self):
        once = encryption.encrypt_token_fields("u", {"access_token": "at"})
        twice = encryption.encrypt_token_fields("u", dict(once))
        self.assertEqual(once["access_token"], twice["access_token"])

    def test_missing_token_fields_ok(self):
        out = encryption.encrypt_token_fields("u", {"connected": True})
        self.assertEqual(out, {"connected": True})

    def test_per_user_key_isolation(self):
        # A token encrypted for one user must not decrypt to plaintext for another.
        enc = encryption.encrypt_token_fields("user-a", {"access_token": "secret"})
        dec = encryption.decrypt_token_fields("user-b", dict(enc))
        self.assertNotEqual(dec["access_token"], "secret")

    def test_empty_values(self):
        self.assertIsNone(encryption.encrypt_token("u", None))
        self.assertIsNone(encryption.decrypt_token("u", None))
        self.assertEqual(encryption.encrypt_token("u", ""), "")


if __name__ == "__main__":
    unittest.main()
