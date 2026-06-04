import 'package:flutter_test/flutter_test.dart';
import 'package:omi/tomi/capture/transcript.dart';
import 'package:omi/tomi/capture/upload_decider.dart';

Transcript t({
  UploadStatus status = UploadStatus.pending,
  String text = 'hello',
  required DateTime finishedAt,
}) =>
    Transcript(
      id: 'x', deviceId: 'd', startedAt: finishedAt, finishedAt: finishedAt,
      language: 'en', text: text, status: status,
    );

void main() {
  const decider = UploadDecider(UploadConfig(graceDelay: Duration(minutes: 10)));
  final now = DateTime.utc(2026, 6, 3, 20, 0);

  group('UploadDecider.isDue', () {
    test('pending past the grace delay is due', () {
      expect(decider.isDue(t(finishedAt: now.subtract(const Duration(minutes: 11))), now), isTrue);
    });
    test('pending within the grace delay is not due', () {
      expect(decider.isDue(t(finishedAt: now.subtract(const Duration(minutes: 9))), now), isFalse);
    });
    test('exactly at the grace boundary is due', () {
      expect(decider.isDue(t(finishedAt: now.subtract(const Duration(minutes: 10))), now), isTrue);
    });
    test('held is never due', () {
      expect(decider.isDue(t(status: UploadStatus.held, finishedAt: now.subtract(const Duration(hours: 1))), now), isFalse);
    });
    test('uploaded is never due', () {
      expect(decider.isDue(t(status: UploadStatus.uploaded, finishedAt: now.subtract(const Duration(hours: 1))), now), isFalse);
    });
    test('errored is not auto-due (manual retry only)', () {
      expect(decider.isDue(t(status: UploadStatus.errored, finishedAt: now.subtract(const Duration(hours: 1))), now), isFalse);
    });
    test('empty-text transcript is never due', () {
      expect(decider.isDue(t(text: '   ', finishedAt: now.subtract(const Duration(hours: 1))), now), isFalse);
    });
  });
}
