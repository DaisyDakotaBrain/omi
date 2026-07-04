/// Leg 3b: upload a transcript artifact to the daisy.dakota.brain Google Drive,
/// SILENTLY, using a pre-minted refresh token (drive.file scope). No on-device
/// browser/consent — the multi-account in-app web-OAuth flow proved fragile
/// (authuser=unknown). The refresh token was minted once on the laptop via
/// spike-drive/mint_refresh_token.py and lives in the gitignored secrets file.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import 'package:omi/utils/spike/spike_drive_secrets.dart';
import 'package:omi/utils/spike/transcript_artifact.dart';

class DriveUploadResult {
  final String id;
  final String name;
  final String? webViewLink;
  const DriveUploadResult({required this.id, required this.name, this.webViewLink});
}

/// T-5: auth death is a distinct, terminal failure — the compile-time refresh
/// token is expired/revoked and NO retry can succeed until it is re-minted
/// (spike-drive/mint_refresh_token.py) and the app rebuilt. Callers treat this
/// differently from transient network/HTTP errors.
class DriveAuthException implements Exception {
  final String message;
  const DriveAuthException(this.message);
  @override
  String toString() => 'DriveAuthException: $message';
}

/// Exchange the refresh token for a short-lived access token.
Future<String> _accessToken() async {
  final resp = await http.post(
    Uri.parse('https://oauth2.googleapis.com/token'),
    body: {
      'client_id': spikeDriveClientId,
      'client_secret': spikeDriveClientSecret,
      'refresh_token': spikeDriveRefreshToken,
      'grant_type': 'refresh_token',
    },
  );
  if (resp.statusCode == 400 || resp.statusCode == 401) {
    throw DriveAuthException(
        'refresh token rejected (HTTP ${resp.statusCode}) — re-mint via '
        'spike-drive/mint_refresh_token.py and rebuild: ${resp.body}');
  }
  if (resp.statusCode != 200) {
    throw Exception('Token refresh HTTP ${resp.statusCode}: ${resp.body}');
  }
  final token = (jsonDecode(resp.body) as Map<String, dynamic>)['access_token'];
  if (token is! String || token.isEmpty) {
    throw DriveAuthException('token endpoint returned no access_token: ${resp.body}');
  }
  return token;
}

/// Uploads [art] to daisy's Drive (multipart/related). No user interaction.
Future<DriveUploadResult> uploadTranscriptToDrive(TranscriptArtifact art) async {
  final token = await _accessToken();
  const boundary = 'omiSpikeBoundary7MA4YWxkTrZu0gW';
  final resp = await http.post(
    Uri.parse('https://www.googleapis.com/upload/drive/v3/files'
        '?uploadType=multipart&fields=id,name,webViewLink'),
    headers: {
      'Authorization': 'Bearer $token',
      'Content-Type': 'multipart/related; boundary=$boundary',
    },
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
}
