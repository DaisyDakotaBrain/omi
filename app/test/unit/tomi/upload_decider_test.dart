import 'package:flutter_test/flutter_test.dart';
import 'package:omi/tomi/capture/transcript.dart';
import 'package:omi/tomi/capture/upload_decider.dart';

Transcript t({
  UploadStatus status = UploadStatus.pending,
  String text = 'hello',
  required DateTime startedAt,
}) =>
    Transcript(
      id: 'x', deviceId: 'd', startedAt: startedAt, finishedAt: startedAt,
      language: 'en', text: text, status: status,
    );

void main() {
  const syncTime = Duration(hours: 22); // 10:00 PM
  const decider = UploadDecider(UploadConfig(syncTimeOfDay: syncTime));

  group('nextSyncBoundary', () {
    test('created before the daily time → that same day at the time', () {
      final created = DateTime(2026, 6, 3, 14); // 2pm local
      expect(nextSyncBoundary(created, syncTime), DateTime(2026, 6, 3, 22));
    });
    test('created after the daily time → next day at the time', () {
      final created = DateTime(2026, 6, 3, 23); // 11pm local
      expect(nextSyncBoundary(created, syncTime), DateTime(2026, 6, 4, 22));
    });
    test('UTC-stored createdAt is judged on the LOCAL calendar', () {
      // Live bug (2026-07-22 pendant verify): the store persists startedAt in
      // UTC; computing the boundary on the UTC calendar pushed an 11:22 PM
      // local capture's boundary ~19h out, so the 11:30 PM sync never fired.
      final startedLocal = DateTime(2026, 7, 22, 23, 22);
      expect(
        nextSyncBoundary(startedLocal.toUtc(), const Duration(hours: 23, minutes: 30)),
        DateTime(2026, 7, 22, 23, 30),
      );
    });
  });

  group('UploadDecider.isDue (scheduled)', () {
    test('pending, now past today\'s sync time → due', () {
      expect(decider.isDue(t(startedAt: DateTime(2026, 6, 3, 14)), DateTime(2026, 6, 3, 23)), isTrue);
    });
    test('pending, now before today\'s sync time → not due', () {
      expect(decider.isDue(t(startedAt: DateTime(2026, 6, 3, 14)), DateTime(2026, 6, 3, 21)), isFalse);
    });
    test('exactly at the boundary → due', () {
      expect(decider.isDue(t(startedAt: DateTime(2026, 6, 3, 14)), DateTime(2026, 6, 3, 22)), isTrue);
    });
    test('created after 10pm waits for the NEXT night', () {
      final late = t(startedAt: DateTime(2026, 6, 3, 23));
      expect(decider.isDue(late, DateTime(2026, 6, 4, 21)), isFalse); // next-day 9pm
      expect(decider.isDue(late, DateTime(2026, 6, 4, 22)), isTrue);  // next-day 10pm
    });
    test('UTC-stored startedAt, local now: due at tonight\'s LOCAL sync time', () {
      // Exact repro of the live failure: capture 11:22 PM local (stored UTC),
      // sync 11:30 PM, swept 11:32 PM local — must upload tonight.
      const nightSync = UploadDecider(UploadConfig(syncTimeOfDay: Duration(hours: 23, minutes: 30)));
      final capture = t(startedAt: DateTime(2026, 7, 22, 23, 22).toUtc());
      expect(nightSync.isDue(capture, DateTime(2026, 7, 22, 23, 32)), isTrue);
    });
    test('held is never due', () {
      expect(decider.isDue(t(status: UploadStatus.held, startedAt: DateTime.utc(2026, 6, 1)), DateTime.utc(2026, 6, 4)), isFalse);
    });
    test('uploaded is never due', () {
      expect(decider.isDue(t(status: UploadStatus.uploaded, startedAt: DateTime.utc(2026, 6, 1)), DateTime.utc(2026, 6, 4)), isFalse);
    });
    test('errored is not auto-due (manual retry only)', () {
      expect(decider.isDue(t(status: UploadStatus.errored, startedAt: DateTime.utc(2026, 6, 1)), DateTime.utc(2026, 6, 4)), isFalse);
    });
    test('empty-text transcript is never due', () {
      expect(decider.isDue(t(text: '   ', startedAt: DateTime.utc(2026, 6, 1)), DateTime.utc(2026, 6, 4)), isFalse);
    });
  });
}
