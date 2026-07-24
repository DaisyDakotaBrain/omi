/// Minimal write-ahead log for the **open** capture chunk, for crash recovery.
///
/// Each reassembled Opus frame of the in-progress chunk is appended length-
/// prefixed (4-byte LE length + bytes). On finalize the WAL is [reset] (deleted).
/// On app start, if the file exists and parses to frames, `CaptureService`
/// enqueues them as a recovered chunk so a force-kill mid-capture doesn't lose
/// the in-flight conversation. Writes are synchronous appends (tiny, ~50/s) so
/// every frame is handed to the OS before [append] returns — no async sink
/// state to race (an unawaited IOSink.flush() used to bind the sink and made
/// same-batch appends throw "StreamSink is bound to a stream", dropping frames
/// from decode and duplicating them in the open chunk).
library;

import 'dart:io';
import 'dart:typed_data';

class ChunkWal {
  ChunkWal(this.path);
  final String path;

  RandomAccessFile? _raf;

  void append(Uint8List frame) {
    _raf ??= File(path).openSync(mode: FileMode.append);
    final header = ByteData(4)..setUint32(0, frame.length, Endian.little);
    _raf!
      ..writeFromSync(header.buffer.asUint8List())
      ..writeFromSync(frame);
  }

  /// Close the file handle without deleting (e.g. service stop, tests).
  void close() {
    _raf?.closeSync();
    _raf = null;
  }

  /// Close + delete the WAL (call after a chunk is finalized).
  Future<void> reset() async {
    _raf?.closeSync();
    _raf = null;
    final f = File(path);
    if (f.existsSync()) await f.delete();
  }

  /// Parse any persisted open chunk into its frames (empty if none/corrupt).
  Future<List<Uint8List>> readFrames() async {
    final f = File(path);
    if (!f.existsSync()) return [];
    final bytes = await f.readAsBytes();
    final out = <Uint8List>[];
    var o = 0;
    while (o + 4 <= bytes.length) {
      final len = ByteData.sublistView(bytes, o, o + 4).getUint32(0, Endian.little);
      o += 4;
      if (len <= 0 || o + len > bytes.length) break; // truncated tail
      out.add(Uint8List.fromList(bytes.sublist(o, o + len)));
      o += len;
    }
    return out;
  }
}
