# Google Drive transcript export

Exports each finished conversation's transcript to the user's Google Drive as a
versioned JSON file, so an external dashboard can pull and parse them.

```
omi backend  ──(drive.file)──►  Google Drive: "omi Transcripts"/{conversation_id}.json  ──►  your dashboard
```

- **Scope:** `https://www.googleapis.com/auth/drive.file` (least privilege — omi can
  only see/manage the files it creates, never your other Drive files).
- **What's exported:** completed conversations with at least one transcript segment.
  Locked / discarded / empty conversations are skipped.
- **Trigger:** automatically when a conversation finishes (post-processing), plus a
  one-time backfill endpoint for existing conversations.

---

## 1. One-time backend / Google Cloud setup

This reuses omi's existing Google OAuth client (the one used for Calendar), so no new
credentials — but you must add the Drive redirect URI and scope to it.

**Environment variables** (already required for Google Calendar):

| Var | Purpose |
|-----|---------|
| `GOOGLE_CLIENT_ID` | OAuth client id |
| `GOOGLE_CLIENT_SECRET` | OAuth client secret |
| `BASE_API_URL` | Public base URL of your backend, e.g. `https://api.yourdomain.com` |

**In Google Cloud Console → APIs & Services:**

1. **Enable the Google Drive API** for the project (APIs & Services → Library → Drive API → Enable).
2. **OAuth client → Authorized redirect URIs** — add:
   ```
   {BASE_API_URL}/v2/integrations/google-drive/callback
   ```
3. **OAuth consent screen → Scopes** — add `.../auth/drive.file`.
   `drive.file` is a **non-sensitive** scope, so no Google security assessment is
   required. While your consent screen is in **Testing**, add the Google account(s)
   you'll connect as **Test users**.

Then deploy the backend (your fork's normal deploy). The new routes are:

| Method | Route | Purpose |
|--------|-------|---------|
| `GET` | `/v1/integrations/google_drive/oauth-url` | Get the URL to open for consent |
| `GET` | `/v2/integrations/google-drive/callback` | OAuth callback (Google calls this) |
| `GET` | `/v1/integrations/google-drive/export` | `{connected, export_enabled}` |
| `PUT` | `/v1/integrations/google-drive/export` | `{export_enabled: bool}` toggle |
| `POST`| `/v1/integrations/google-drive/backfill` | export existing convos `{limit?}` |

---

## 2. Connect Drive (per user)

All calls need the user's auth header (`Authorization: Bearer <firebase_id_token>`,
or `Authorization: Bearer ADMIN_KEY<uid>` in a dev backend with `ADMIN_KEY` set).

1. **Get the consent URL:**
   ```bash
   curl -H "Authorization: Bearer $TOKEN" \
     "$BASE_API_URL/v1/integrations/google_drive/oauth-url"
   # -> {"auth_url": "https://accounts.google.com/o/oauth2/v2/auth?..."}
   ```
2. **Open `auth_url` in a browser and sign in as the correct Google account**
   (e.g. `daisy.dakota.brain@gmail.com`), then approve. Google redirects back to the
   callback, which stores the access + refresh tokens server-side.

   > ⚠️ Sign in as the account whose Drive you want the files in. If the browser is
   > already logged into a different Google account it may auto-pick it — switch
   > accounts at the Google screen first.

3. **Confirm it's connected:**
   ```bash
   curl -H "Authorization: Bearer $TOKEN" \
     "$BASE_API_URL/v1/integrations/google-drive/export"
   # -> {"connected": true, "export_enabled": true}
   ```
   Export is **on by default** once connected. To pause without disconnecting:
   ```bash
   curl -X PUT -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
     -d '{"export_enabled": false}' \
     "$BASE_API_URL/v1/integrations/google-drive/export"
   ```

From here, **every new conversation** is exported automatically when it finishes.

---

## 3. Backfill existing conversations

```bash
curl -X POST -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"limit": 200}' \
  "$BASE_API_URL/v1/integrations/google-drive/backfill"
# -> {"status": "started", "limit": 200}
```
Runs in the background (newest first, up to `limit`, max 1000). Re-running re-exports
the same `{conversation_id}.json` filenames.

---

## 4. Verify

In the connected Google account's Drive, open the **`omi Transcripts`** folder — you
should see `{conversation_id}.json` files appear.

---

## 5. How your dashboard reads the files

Because we use `drive.file`, omi's files are owned by the user and visible in their
Drive UI, but a **separate** app (your dashboard) doesn't automatically get API access
to files another app created. Two ways to let your dashboard pull them:

- **Same Google account, your own OAuth** — your dashboard authenticates as the same
  Google account with `drive.readonly` (or `drive.file` + the Picker) and lists the
  `omi Transcripts` folder. For personal/own-account use, an unverified app works fine.
- **Service account** — share the `omi Transcripts` folder with a service account your
  dashboard uses, then list/read it via the Drive API.

Find the folder, then list + read JSON:
```
GET https://www.googleapis.com/drive/v3/files?q=name='omi Transcripts' and mimeType='application/vnd.google-apps.folder'
GET https://www.googleapis.com/drive/v3/files?q='<folderId>' in parents and trashed=false&fields=files(id,name,modifiedTime)
GET https://www.googleapis.com/drive/v3/files/<fileId>?alt=media   # downloads the JSON
```

---

## 6. JSON schema (`schema_version: 1`)

```json
{
  "schema_version": 1,
  "source": "omi",
  "conversation_id": "abc123",
  "title": "Standup with the team",
  "category": "business",
  "language": "en",
  "created_at": "2026-06-01T12:00:00+00:00",
  "started_at": "2026-06-01T12:00:00+00:00",
  "finished_at": "2026-06-01T12:05:00+00:00",
  "duration_seconds": 300.0,
  "speakers": ["User", "Speaker 1"],
  "segments": [
    {"speaker": "User", "is_user": true, "start": 0.0, "end": 2.0, "text": "Hello there"},
    {"speaker": "Speaker 1", "is_user": false, "start": 2.0, "end": 5.0, "text": "Hi, how are you?"}
  ],
  "transcript_text": "User: Hello there\n\nSpeaker 1: Hi, how are you?"
}
```

Parse against `schema_version` so future additions don't break your dashboard. Files
are named `{conversation_id}.json`, so a re-export overwrites in place rather than
creating duplicates.
