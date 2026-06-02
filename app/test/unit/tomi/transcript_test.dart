import 'package:flutter_test/flutter_test.dart';
import 'package:omi/tomi/capture/transcript.dart';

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
}
