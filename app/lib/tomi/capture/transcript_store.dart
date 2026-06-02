/// Local persistence for finalized transcripts — one JSON file per transcript in
/// a given directory. Empty transcripts are discarded (never persisted). The real
/// app passes the app documents dir; tests pass a temp dir.
library;

import 'dart:convert';
import 'dart:io';

import 'package:omi/tomi/capture/transcript.dart';

class TranscriptStore {
  TranscriptStore(this.dir);
  final Directory dir;

  File _file(String id) => File('${dir.path}/$id.json');

  /// Persist a transcript as `<id>.json`. No-op for empty transcripts.
  Future<void> save(Transcript t) async {
    if (t.isEmpty) return;
    if (!dir.existsSync()) dir.createSync(recursive: true);
    await _file(t.id).writeAsString(jsonEncode(t.toJson()));
  }

  /// All stored transcripts, newest-first by startedAt.
  Future<List<Transcript>> loadAll() async {
    if (!dir.existsSync()) return [];
    final out = <Transcript>[];
    for (final e in dir.listSync()) {
      if (e is File && e.path.endsWith('.json')) {
        try {
          out.add(Transcript.fromJson(jsonDecode(await e.readAsString()) as Map<String, dynamic>));
        } catch (_) {
          // skip corrupt files rather than fail the whole list
        }
      }
    }
    out.sort((a, b) => b.startedAt.compareTo(a.startedAt));
    return out;
  }

  Future<void> delete(String id) async {
    final f = _file(id);
    if (f.existsSync()) await f.delete();
  }
}
