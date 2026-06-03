/// Minimal write-ahead log for the **open** capture chunk, for crash recovery.
///
/// Each reassembled Opus frame of the in-progress chunk is appended length-
/// prefixed (4-byte LE length + bytes). On finalize the WAL is [reset] (deleted).
/// On app start, if the file exists and parses to frames, `CaptureService`
/// enqueues them as a recovered chunk so a force-kill mid-capture doesn't lose
/// the in-flight conversation. Buffered writes are flushed every [_flushEvery]
/// frames to bound crash loss to a fraction of a second.
library;

import 'dart:io';
import 'dart:typed_data';

class ChunkWal {
  ChunkWal(this.path);
  final String path;

  IOSink? _sink;
  int _sinceFlush = 0;
  static const int _flushEvery = 25; // ~0.5s at 50 fps

  void append(Uint8List frame) {
    _sink ??= File(path).openWrite(mode: FileMode.append);
    final header = ByteData(4)..setUint32(0, frame.length, Endian.little);
    _sink!.add(header.buffer.asUint8List());
    _sink!.add(frame);
    if (++_sinceFlush >= _flushEvery) {
      _sinceFlush = 0;
      _sink!.flush();
    }
  }

  /// Close + delete the WAL (call after a chunk is finalized).
  Future<void> reset() async {
    await _sink?.flush();
    await _sink?.close();
    _sink = null;
    _sinceFlush = 0;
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
