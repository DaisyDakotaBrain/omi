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
      final created = DateTime.utc(2026, 6, 3, 14); // 2pm
      expect(nextSyncBoundary(created, syncTime), DateTime.utc(2026, 6, 3, 22));
    });
    test('created after the daily time → next day at the time', () {
      final created = DateTime.utc(2026, 6, 3, 23); // 11pm
      expect(nextSyncBoundary(created, syncTime), DateTime.utc(2026, 6, 4, 22));
    });
  });

  group('UploadDecider.isDue (scheduled)', () {
    test('pending, now past today\'s sync time → due', () {
      expect(decider.isDue(t(startedAt: DateTime.utc(2026, 6, 3, 14)), DateTime.utc(2026, 6, 3, 23)), isTrue);
    });
    test('pending, now before today\'s sync time → not due', () {
      expect(decider.isDue(t(startedAt: DateTime.utc(2026, 6, 3, 14)), DateTime.utc(2026, 6, 3, 21)), isFalse);
    });
    test('exactly at the boundary → due', () {
      expect(decider.isDue(t(startedAt: DateTime.utc(2026, 6, 3, 14)), DateTime.utc(2026, 6, 3, 22)), isTrue);
    });
    test('created after 10pm waits for the NEXT night', () {
      final late = t(startedAt: DateTime.utc(2026, 6, 3, 23));
      expect(decider.isDue(late, DateTime.utc(2026, 6, 4, 21)), isFalse); // next-day 9pm
      expect(decider.isDue(late, DateTime.utc(2026, 6, 4, 22)), isTrue);  // next-day 10pm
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
