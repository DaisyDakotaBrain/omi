import 'dart:convert';

import 'package:omi/backend/http/shared.dart';
import 'package:omi/env/env.dart';
import 'package:omi/utils/logger.dart';

/// Response model for integration
class IntegrationResponse {
  final bool connected;
  final String appKey;

  IntegrationResponse({required this.connected, required this.appKey});

  factory IntegrationResponse.fromJson(Map<String, dynamic> json) {
    return IntegrationResponse(
      connected: json['connected'] as bool? ?? false,
      appKey: json['app_key'] as String? ?? '',
    );
  }
}

/// Get integration connection status
Future<IntegrationResponse?> getIntegration(String appKey) async {
  var response = await makeApiCall(
    url: '${Env.apiBaseUrl}v1/integrations/$appKey',
    headers: {},
    method: 'GET',
    body: '',
  );

  if (response == null) return null;

  if (response.statusCode == 200) {
    var body = utf8.decode(response.bodyBytes);
    return IntegrationResponse.fromJson(jsonDecode(body));
  } else {
    Logger.debug('getIntegration error ${response.statusCode}');
    return null;
  }
}

/// Save integration connection details
Future<bool> saveIntegration(String appKey, Map<String, dynamic> details) async {
  var response = await makeApiCall(
    url: '${Env.apiBaseUrl}v1/integrations/$appKey',
    headers: {},
    method: 'PUT',
    body: jsonEncode(details),
  );

  if (response == null) return false;

  if (response.statusCode == 200) {
    return true;
  } else {
    Logger.debug('saveIntegration error ${response.statusCode}');
    return false;
  }
}

/// Delete integration connection
Future<bool> deleteIntegration(String appKey) async {
  var response = await makeApiCall(
    url: '${Env.apiBaseUrl}v1/integrations/$appKey',
    headers: {},
    method: 'DELETE',
    body: '',
  );

  if (response == null) return false;

  if (response.statusCode == 204 || response.statusCode == 200) {
    return true;
  } else {
    Logger.debug('deleteIntegration error ${response.statusCode}');
    return false;
  }
}

/// Get OAuth URL for an integration
Future<String?> getIntegrationOAuthUrl(String appKey) async {
  var response = await makeApiCall(
    url: '${Env.apiBaseUrl}v1/integrations/$appKey/oauth-url',
    headers: {},
    method: 'GET',
    body: '',
  );

  if (response == null) return null;

  if (response.statusCode == 200) {
    var body = utf8.decode(response.bodyBytes);
    var data = jsonDecode(body);
    return data['auth_url'] as String?;
  } else {
    Logger.debug('getIntegrationOAuthUrl error ${response.statusCode}');
    return null;
  }
}

/// Status of the Google Drive transcript export (connected + enabled, plus a live
/// count from the backend status endpoint).
class GoogleDriveExportStatus {
  final bool connected;
  final bool exportEnabled;
  final int? transcriptCount;
  final String? lastModified;
  final String? folderId;

  GoogleDriveExportStatus({
    required this.connected,
    required this.exportEnabled,
    this.transcriptCount,
    this.lastModified,
    this.folderId,
  });

  factory GoogleDriveExportStatus.fromJson(Map<String, dynamic> json) {
    return GoogleDriveExportStatus(
      connected: json['connected'] as bool? ?? false,
      exportEnabled: json['export_enabled'] as bool? ?? false,
      transcriptCount: json['transcript_count'] as int?,
      lastModified: json['last_modified'] as String?,
      folderId: json['folder_id'] as String?,
    );
  }
}

/// GET /v1/integrations/google-drive/export — connected + export_enabled.
Future<GoogleDriveExportStatus?> getGoogleDriveExport() async {
  var response = await makeApiCall(
    url: '${Env.apiBaseUrl}v1/integrations/google-drive/export',
    headers: {},
    method: 'GET',
    body: '',
  );
  if (response == null || response.statusCode != 200) return null;
  return GoogleDriveExportStatus.fromJson(jsonDecode(utf8.decode(response.bodyBytes)));
}

/// PUT /v1/integrations/google-drive/export — enable/pause transcript export.
Future<bool> setGoogleDriveExportEnabled(bool enabled) async {
  var response = await makeApiCall(
    url: '${Env.apiBaseUrl}v1/integrations/google-drive/export',
    headers: {},
    method: 'PUT',
    body: jsonEncode({'export_enabled': enabled}),
  );
  return response?.statusCode == 200;
}

/// POST /v1/integrations/google-drive/backfill — export existing conversations.
Future<bool> backfillGoogleDrive({int limit = 200}) async {
  var response = await makeApiCall(
    url: '${Env.apiBaseUrl}v1/integrations/google-drive/backfill',
    headers: {},
    method: 'POST',
    body: jsonEncode({'limit': limit}),
  );
  return response?.statusCode == 200;
}

/// GET /v1/integrations/google-drive/status — live count of exported transcripts.
Future<GoogleDriveExportStatus?> getGoogleDriveStatus() async {
  var response = await makeApiCall(
    url: '${Env.apiBaseUrl}v1/integrations/google-drive/status',
    headers: {},
    method: 'GET',
    body: '',
  );
  if (response == null || response.statusCode != 200) return null;
  return GoogleDriveExportStatus.fromJson(jsonDecode(utf8.decode(response.bodyBytes)));
}

/// Sync Apple Health data to backend
/// This sends health data collected from HealthKit to the server
Future<bool> syncAppleHealthData(Map<String, dynamic> healthData) async {
  var response = await makeApiCall(
    url: '${Env.apiBaseUrl}v1/integrations/apple-health/sync',
    headers: {},
    method: 'PUT',
    body: jsonEncode(healthData),
  );

  if (response == null) return false;

  if (response.statusCode == 200) {
    Logger.debug('Apple Health data synced successfully');
    return true;
  } else {
    Logger.debug('syncAppleHealthData error ${response.statusCode}');
    return false;
  }
}
