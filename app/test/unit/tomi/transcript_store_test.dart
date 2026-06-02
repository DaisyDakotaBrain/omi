import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:omi/tomi/capture/transcript.dart';
import 'package:omi/tomi/capture/transcript_store.dart';

void main() {
  late Directory dir;
  late TranscriptStore store;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('tomi_store_test');
    store = TranscriptStore(dir);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Transcript make(String id, DateTime started, {String text = 'hi'}) => Transcript(
        id: id,
        deviceId: 'dev',
        startedAt: started,
        finishedAt: started.add(const Duration(minutes: 1)),
        language: 'en',
        text: text,
      );

  group('TranscriptStore', () {
    test('save + loadAll round-trips a transcript', () async {
      final t = make('cap-1', DateTime.utc(2026, 6, 1, 9, 0));
      await store.save(t);
      final all = await store.loadAll();
      expect(all.length, 1);
      expect(all.first.id, 'cap-1');
      expect(all.first.text, 'hi');
    });

    test('does not persist an empty transcript', () async {
      await store.save(make('cap-empty', DateTime.utc(2026, 6, 1, 9, 0), text: '   '));
      expect((await store.loadAll()).isEmpty, isTrue);
    });

    test('loadAll returns newest-first by startedAt', () async {
      await store.save(make('old', DateTime.utc(2026, 6, 1, 8, 0)));
      await store.save(make('new', DateTime.utc(2026, 6, 1, 10, 0)));
      await store.save(make('mid', DateTime.utc(2026, 6, 1, 9, 0)));
      final ids = (await store.loadAll()).map((t) => t.id).toList();
      expect(ids, ['new', 'mid', 'old']);
    });

    test('delete removes a transcript', () async {
      await store.save(make('cap-1', DateTime.utc(2026, 6, 1, 9, 0)));
      await store.delete('cap-1');
      expect((await store.loadAll()).isEmpty, isTrue);
    });
  });
}
