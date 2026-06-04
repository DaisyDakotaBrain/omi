/// Builds the canonical transcript file the T-Omi fork uploads to Drive, shaped
/// to match Cadence's live adapter (`ingest/omi_drive.py`): filename
/// `YYYY-MM-DD_HHMM_omi_<id>.md` (the adapter lists by name-contains `_omi_`) and
/// flat `key: value` frontmatter it reads (`id`/`file_md5`, `started_at`/`date`,
/// `source`, `transcription_engine`, `language`). Mirrors the proven
/// `spike-drive/drive_spike.py` sample so the cross-app round-trip stays valid.
library;

import 'dart:convert';

class TranscriptArtifact {
  final String filename;
  final String content;
  const TranscriptArtifact(this.filename, this.content);
}

String _two(int n) => n.toString().padLeft(2, '0');
String _four(int n) => n.toString().padLeft(4, '0');

/// ISO-8601 with explicit zone and no milliseconds. UTC → `...Z`; local → `±HH:MM`.
String _iso8601(DateTime dt) {
  final stamp =
      '${_four(dt.year)}-${_two(dt.month)}-${_two(dt.day)}T${_two(dt.hour)}:${_two(dt.minute)}:${_two(dt.second)}';
  if (dt.isUtc) return '${stamp}Z';
  final off = dt.timeZoneOffset;
  final sign = off.isNegative ? '-' : '+';
  return '$stamp$sign${_two(off.inHours.abs())}:${_two(off.inMinutes.abs() % 60)}';
}

String _stem(DateTime dt) =>
    '${_four(dt.year)}-${_two(dt.month)}-${_two(dt.day)}_${_two(dt.hour)}${_two(dt.minute)}';

TranscriptArtifact buildTranscriptArtifact({
  required String id,
  required String deviceId,
  required DateTime startedAt,
  required DateTime finishedAt,
  required String transcript,
  String language = 'en',
  List<String> tags = const [],
  String? note,
}) {
  final filename = '${_stem(startedAt)}_omi_$id.md';
  final tagsLine = tags.isEmpty ? '' : 'tags: ${tags.join(', ')}\n';
  final noteText = note?.replaceAll(RegExp(r'\s*\n\s*'), ' ').trim() ?? '';
  final noteLine = noteText.isEmpty ? '' : 'note: $noteText\n';
  final content = '---\n'
      'id: $id\n'
      'source: omi-fork\n'
      'device_id: $deviceId\n'
      'started_at: ${_iso8601(startedAt)}\n'
      'finished_at: ${_iso8601(finishedAt)}\n'
      'transcription_engine: whisper-small-ondevice\n'
      'language: $language\n'
      '$tagsLine'
      '$noteLine'
      '---\n'
      '${transcript.trim()}\n';
  return TranscriptArtifact(filename, content);
}

/// Encode [art] as a Google Drive `multipart/related` upload body (one JSON
/// metadata part with the filename, one `text/markdown` media part). Returns
/// UTF-8 bytes; the caller sets `Content-Type: multipart/related; boundary=...`.
List<int> driveMultipartBody(TranscriptArtifact art, {required String boundary}) {
  final s = '--$boundary\r\n'
      'Content-Type: application/json; charset=UTF-8\r\n\r\n'
      '${jsonEncode({'name': art.filename})}\r\n'
      '--$boundary\r\n'
      'Content-Type: text/markdown; charset=UTF-8\r\n\r\n'
      '${art.content}\r\n'
      '--$boundary--';
  return utf8.encode(s);
}
