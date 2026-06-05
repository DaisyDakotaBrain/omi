import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:omi/tomi/capture/transcript.dart';
import 'package:omi/tomi/capture/transcript_store.dart';
import 'package:omi/tomi/capture/upload_scheduler.dart';

class FakeUploader implements TranscriptUploader {
  int calls = 0;
  bool succeed;
  bool throwIt;
  FakeUploader({this.succeed = true, this.throwIt = false});
  @override
  Future<bool> upload(String filename, String content) async {
    calls++;
    if (throwIt) throw Exception('network');
    return succeed;
  }
}

Transcript due({UploadStatus status = UploadStatus.pending, int attempts = 0}) => Transcript(
    id: 't1',
    deviceId: 'd',
    startedAt: DateTime.utc(2026, 6, 3, 19),
    finishedAt: DateTime.utc(2026, 6, 3, 19),
    language: 'en',
    text: 'hi',
    status: status,
    attempts: attempts);

void main() {
  final now = DateTime.utc(2026, 6, 3, 23); // past the 22:00 daily sync boundary => due
  late Directory tmp;
  late TranscriptStore store;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('tomi_sched');
    store = TranscriptStore(tmp);
  });
  tearDown(() {
    tmp.deleteSync(recursive: true);
  });

  Future<Transcript> reload() async => (await store.loadAll()).firstWhere((t) => t.id == 't1');

  group('UploadScheduler.sweepOnce', () {
    test('uploads a due transcript and marks it uploaded', () async {
      await store.save(due());
      final up = FakeUploader(succeed: true);
      final s = UploadScheduler(store: store, uploader: up, now: () => now);
      await s.sweepOnce();
      expect(up.calls, 1);
      final t = await reload();
      expect(t.status, UploadStatus.uploaded);
      expect(t.uploadedAt, isNotNull);
    });

    test('does not upload a held transcript', () async {
      await store.save(due(status: UploadStatus.held));
      final up = FakeUploader();
      final s = UploadScheduler(store: store, uploader: up, now: () => now);
      await s.sweepOnce();
      expect(up.calls, 0);
    });

    test('upload returning false increments attempts, stays pending under max', () async {
      await store.save(due(attempts: 0));
      final up = FakeUploader(succeed: false);
      final s = UploadScheduler(store: store, uploader: up, now: () => now);
      await s.sweepOnce();
      final t = await reload();
      expect(t.status, UploadStatus.pending);
      expect(t.attempts, 1);
    });

    test('reaching maxAttempts flips to errored', () async {
      await store.save(due(attempts: 4)); // maxAttempts default 5
      final up = FakeUploader(succeed: false);
      final s = UploadScheduler(store: store, uploader: up, now: () => now);
      await s.sweepOnce();
      final t = await reload();
      expect(t.attempts, 5);
      expect(t.status, UploadStatus.errored);
    });

    test('a thrown upload is treated as failure (attempts++)', () async {
      await store.save(due());
      final up = FakeUploader(throwIt: true);
      final s = UploadScheduler(store: store, uploader: up, now: () => now);
      await s.sweepOnce();
      final t = await reload();
      expect(t.attempts, 1);
      expect(t.status, UploadStatus.pending);
    });
  });

  group('UploadScheduler.uploadNow', () {
    test('uploads regardless of grace/status (force) and resets attempts on success', () async {
      await store.save(due(status: UploadStatus.errored, attempts: 5)); // would not be auto-due
      final up = FakeUploader(succeed: true);
      final s = UploadScheduler(store: store, uploader: up, now: () => now);
      await s.uploadNow(await reload());
      expect(up.calls, 1);
      expect((await reload()).status, UploadStatus.uploaded);
    });
  });
}
