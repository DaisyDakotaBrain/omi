/// Leg 3b: upload a transcript artifact to the daisy.dakota.brain Google Drive
/// via web-OAuth (Option A). Uses the existing daisy Desktop OAuth client and
/// `clientViaUserConsent`, which runs a loopback HttpServer to catch the browser
/// redirect — no native sign-in, no SHA-1, daisy is never made a device account.
/// Scope: drive.file (the app can only see/write files it created).
library;

import 'dart:convert';

import 'package:googleapis_auth/auth_io.dart';

import 'package:omi/utils/spike/spike_drive_secrets.dart';
import 'package:omi/utils/spike/transcript_artifact.dart';

const _scopes = ['https://www.googleapis.com/auth/drive.file'];

class DriveUploadResult {
  final String id;
  final String name;
  final String? webViewLink;
  const DriveUploadResult({required this.id, required this.name, this.webViewLink});
}

/// Authorizes (browser consent via [onPrompt]) then uploads [art] to Drive.
/// [onPrompt] receives the consent URL — the caller opens it (e.g. url_launcher).
Future<DriveUploadResult> uploadTranscriptToDrive(
  TranscriptArtifact art, {
  required void Function(String authUrl) onPrompt,
}) async {
  final clientId = ClientId(spikeDriveClientId, spikeDriveClientSecret);
  final client = await clientViaUserConsent(clientId, _scopes, onPrompt);
  try {
    const boundary = 'omiSpikeBoundary7MA4YWxkTrZu0gW';
    final resp = await client.post(
      Uri.parse('https://www.googleapis.com/upload/drive/v3/files'
          '?uploadType=multipart&fields=id,name,webViewLink'),
      headers: {'Content-Type': 'multipart/related; boundary=$boundary'},
      body: driveMultipartBody(art, boundary: boundary),
    );
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw Exception('Drive upload HTTP ${resp.statusCode}: ${resp.body}');
    }
    final j = jsonDecode(resp.body) as Map<String, dynamic>;
    return DriveUploadResult(
      id: j['id'] as String,
      name: j['name'] as String,
      webViewLink: j['webViewLink'] as String?,
    );
  } finally {
    client.close();
  }
}
