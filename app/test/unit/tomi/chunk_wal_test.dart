import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:omi/tomi/capture/chunk_wal.dart';

void main() {
  late Directory tmp;
  late String path;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('chunk_wal_test');
    path = '${tmp.path}${Platform.pathSeparator}open_chunk.wal';
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Uint8List frame(int seed, [int len = 40]) =>
      Uint8List.fromList(List.generate(len, (i) => (seed + i) & 0xff));

  group('ChunkWal', () {
    test('a synchronous burst of appends past the flush threshold does not throw', () {
      final wal = ChunkWal(path);
      // A BLE reconnect flood delivers many frames in one event-loop batch.
      // bug: the unawaited flush() bound the sink, so append #26 threw
      // "Bad state: StreamSink is bound to a stream".
      expect(() {
        for (var i = 0; i < 60; i++) {
          wal.append(frame(i));
        }
      }, returnsNormally);
      wal.close();
    });

    test('every appended frame is durable and readable back immediately', () async {
      final wal = ChunkWal(path);
      final frames = List.generate(60, (i) => frame(i));
      for (final f in frames) {
        wal.append(f);
      }
      wal.close();
      // Crash-recovery contract: a hard kill after append returns must not
      // lose frames, so a fresh reader sees all of them with no flush step.
      final read = await ChunkWal(path).readFrames();
      expect(read.length, frames.length);
      for (var i = 0; i < frames.length; i++) {
        expect(read[i], frames[i]);
      }
    });

    test('reset deletes the file and appends can start a new chunk', () async {
      final wal = ChunkWal(path);
      wal.append(frame(1));
      await wal.reset();
      expect(File(path).existsSync(), isFalse);
      wal.append(frame(2));
      wal.close();
      final read = await ChunkWal(path).readFrames();
      expect(read.length, 1);
      expect(read.single, frame(2));
    });
  });
}
