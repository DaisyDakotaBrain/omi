import 'package:omi/tomi/capture/transcript.dart';

class UploadConfig {
  /// Time-of-day (since midnight) of the daily batch sync. Default 22:00.
  final Duration syncTimeOfDay;
  final int maxAttempts;
  const UploadConfig({this.syncTimeOfDay = const Duration(hours: 22), this.maxAttempts = 5});
}

/// The first daily sync boundary at or after [createdAt], on the LOCAL
/// calendar. [syncTimeOfDay] is the user's wall clock, and the store persists
/// timestamps in UTC — so [createdAt] must be converted to local before
/// picking its day, or an evening capture's boundary lands on the UTC day and
/// the sync fires up to a day late.
DateTime nextSyncBoundary(DateTime createdAt, Duration syncTimeOfDay) {
  final local = createdAt.toLocal();
  final midnight = DateTime(local.year, local.month, local.day);
  final todays = midnight.add(syncTimeOfDay);
  return todays.isBefore(local) ? todays.add(const Duration(days: 1)) : todays;
}

/// True iff [t] should auto-upload by [now] under a daily sync at [syncTimeOfDay]:
/// pending, non-empty, and now is at/after its first sync boundary.
bool isDueAtScheduledTime(Transcript t, DateTime now, Duration syncTimeOfDay) =>
    t.status == UploadStatus.pending &&
    !t.isEmpty &&
    !now.isBefore(nextSyncBoundary(t.startedAt, syncTimeOfDay));

class UploadDecider {
  const UploadDecider([this.config = const UploadConfig()]);
  final UploadConfig config;

  /// True iff this transcript should be auto-uploaded on this sweep.
  bool isDue(Transcript t, DateTime now) => isDueAtScheduledTime(t, now, config.syncTimeOfDay);
}
