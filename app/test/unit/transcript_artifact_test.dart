import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:omi/utils/spike/transcript_artifact.dart';

void main() {
  // The artifact must match what Cadence's live adapter (ingest/omi_drive.py)
  // already parses: filename '<YYYY-MM-DD_HHMM>_omi_<id>.md' (listed by
  // name-contains '_omi_'), flat key:value frontmatter with id/source/started_at/
  // finished_at/transcription_engine/language. Mirrors the proven drive_spike.py sample.
  group('buildTranscriptArtifact', () {
    final art = buildTranscriptArtifact(
      id: 'spike-0001',
      deviceId: 'D7:4D:3B:38:84:43',
      startedAt: DateTime.utc(2026, 6, 1, 9, 0, 0),
      finishedAt: DateTime.utc(2026, 6, 1, 9, 0, 23),
      transcript: '  One, two, three.  ',
    );

    test('filename uses the YYYY-MM-DD_HHMM_omi_<id>.md stem', () {
      expect(art.filename, '2026-06-01_0900_omi_spike-0001.md');
    });

    test('filename satisfies the adapter is_transcript_file rule', () {
      expect(art.filename.endsWith('.md'), isTrue);
      expect(art.filename.contains('_omi_'), isTrue);
    });

    test('content is a frontmatter block then body', () {
      expect(art.content.startsWith('---\n'), isTrue);
      expect('---\n'.allMatches(art.content).length, greaterThanOrEqualTo(2));
    });

    test('frontmatter carries the contract keys the adapter reads', () {
      expect(art.content, contains('id: spike-0001'));
      expect(art.content, contains('source: omi-fork'));
      expect(art.content, contains('device_id: D7:4D:3B:38:84:43'));
      expect(art.content, contains('started_at: 2026-06-01T09:00:00Z'));
      expect(art.content, contains('finished_at: 2026-06-01T09:00:23Z'));
      expect(art.content, contains('transcription_engine: whisper-small-ondevice'));
      expect(art.content, contains('language: en'));
    });

    test('UTC timestamps render with Z and no milliseconds', () {
      expect(art.content, contains('started_at: 2026-06-01T09:00:00Z'));
      expect(art.content, isNot(contains('.000')));
    });

    test('body is the trimmed transcript', () {
      expect(art.content.trimRight().endsWith('One, two, three.'), isTrue);
    });

    test('language defaults can be overridden', () {
      final es = buildTranscriptArtifact(
        id: 'x',
        deviceId: 'd',
        startedAt: DateTime.utc(2026, 1, 2, 3, 4),
        finishedAt: DateTime.utc(2026, 1, 2, 3, 5),
        transcript: 'hola',
        language: 'es',
      );
      expect(es.content, contains('language: es'));
      expect(es.filename, '2026-01-02_0304_omi_x.md');
    });

    test('driveMultipartBody wraps the name metadata + markdown with the boundary', () {
      final s = utf8.decode(driveMultipartBody(art, boundary: 'BDRY'));
      expect(s.startsWith('--BDRY\r\n'), isTrue);
      expect(s, contains('Content-Type: application/json'));
      expect(s, contains('"name":"2026-06-01_0900_omi_spike-0001.md"'));
      expect(s, contains('Content-Type: text/markdown'));
      expect(s, contains('source: omi-fork')); // artifact body present
      expect(s.endsWith('--BDRY--'), isTrue);
    });
  });
}
