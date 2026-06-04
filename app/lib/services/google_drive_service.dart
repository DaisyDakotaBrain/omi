import 'package:omi/services/base_integration_service.dart';

/// Google Drive integration. The OAuth + token storage reuse omi's shared Google
/// flow; `appKey` must be the underscore form `google_drive` (the backend's
/// AUTH_PROVIDERS key and where tokens are stored). The export/backfill/status
/// endpoints use hyphenated literal paths and are called directly from the API layer.
class GoogleDriveService extends BaseIntegrationService {
  static const String _appKey = 'google_drive';
  static const String _prefKey = 'google_drive_connected';

  GoogleDriveService() : super(appKey: _appKey, prefKey: _prefKey);
}
