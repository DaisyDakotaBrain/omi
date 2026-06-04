import 'package:flutter_test/flutter_test.dart';
import 'package:omi/tomi/capture/transcript.dart';

Transcript _base() => Transcript(
      id: 'abc',
      deviceId: 'dev1',
      startedAt: DateTime.utc(2026, 6, 3, 19, 0),
      finishedAt: DateTime.utc(2026, 6, 3, 19, 5),
      language: 'en',
      text: 'hello world',
    );

void main() {
  group('Transcript', () {
    final t = Transcript(
      id: 'cap-1',
      deviceId: 'D7:4D:3B:38:84:43',
      startedAt: DateTime.utc(2026, 6, 1, 9, 0, 0),
      finishedAt: DateTime.utc(2026, 6, 1, 9, 3, 20),
      language: 'en',
      text: 'Hello world.',
    );

    test('toJson/fromJson round-trips all fields', () {
      final back = Transcript.fromJson(t.toJson());
      expect(back.id, t.id);
      expect(back.deviceId, t.deviceId);
      expect(back.language, t.language);
      expect(back.text, t.text);
      expect(back.startedAt, t.startedAt);
      expect(back.finishedAt, t.finishedAt);
    });

    test('timestamps serialize as ISO-8601 UTC', () {
      final j = t.toJson();
      expect(j['startedAt'], '2026-06-01T09:00:00.000Z');
      expect(j['finishedAt'], '2026-06-01T09:03:20.000Z');
    });

    test('isEmpty is true for whitespace-only text', () {
      expect(t.copyWith(text: '   ').isEmpty, isTrue);
      expect(t.copyWith(text: '').isEmpty, isTrue);
      expect(t.isEmpty, isFalse);
    });
  });

  group('Transcript upload fields', () {
    test('new transcript defaults to pending, empty tags, null note', () {
      final t = _base();
      expect(t.status, UploadStatus.pending);
      expect(t.tags, isEmpty);
      expect(t.note, isNull);
      expect(t.uploadedAt, isNull);
      expect(t.attempts, 0);
    });

    test('round-trips all new fields through JSON', () {
      final t = _base().copyWith(
        status: UploadStatus.uploaded,
        tags: const ['meeting', 'idea'],
        note: 'follow up with Sam',
        uploadedAt: DateTime.utc(2026, 6, 3, 19, 20),
        attempts: 2,
      );
      final back = Transcript.fromJson(t.toJson());
      expect(back.status, UploadStatus.uploaded);
      expect(back.tags, ['meeting', 'idea']);
      expect(back.note, 'follow up with Sam');
      expect(back.uploadedAt, DateTime.utc(2026, 6, 3, 19, 20));
      expect(back.attempts, 2);
    });

    test('backward-compatible: legacy JSON without new keys loads as pending', () {
      final legacy = {
        'id': 'abc',
        'deviceId': 'dev1',
        'startedAt': DateTime.utc(2026, 6, 3, 19, 0).toIso8601String(),
        'finishedAt': DateTime.utc(2026, 6, 3, 19, 5).toIso8601String(),
        'language': 'en',
        'text': 'hello world',
      };
      final t = Transcript.fromJson(legacy);
      expect(t.status, UploadStatus.pending);
      expect(t.tags, isEmpty);
      expect(t.note, isNull);
      expect(t.attempts, 0);
    });

    test('copyWith changes only the named field', () {
      final t = _base();
      final h = t.copyWith(status: UploadStatus.held);
      expect(h.status, UploadStatus.held);
      expect(h.id, t.id);
      expect(h.text, t.text);
    });
  });
}
