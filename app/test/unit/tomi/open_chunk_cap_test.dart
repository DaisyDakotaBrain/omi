import 'package:flutter_test/flutter_test.dart';
import 'package:omi/tomi/capture/open_chunk_cap.dart';

void main() {
  group('openChunkCapDecision', () {
    final t0 = DateTime(2026, 1, 1, 12, 0, 0);
    const cap = 660000; // 11 min

    test('none when nothing buffered', () {
      expect(
        openChunkCapDecision(
          hasFrames: false,
          startedAt: t0,
          now: t0.add(const Duration(hours: 2)),
          hadSpeech: true,
          maxOpenMs: cap,
        ),
        OpenChunkCapAction.none,
      );
    });

    test('none when startedAt is null', () {
      expect(
        openChunkCapDecision(
          hasFrames: true,
          startedAt: null,
          now: t0,
          hadSpeech: false,
          maxOpenMs: cap,
        ),
        OpenChunkCapAction.none,
      );
    });

    test('none while under the cap (even with frames + speech)', () {
      expect(
        openChunkCapDecision(
          hasFrames: true,
          startedAt: t0,
          now: t0.add(const Duration(minutes: 10)),
          hadSpeech: true,
          maxOpenMs: cap,
        ),
        OpenChunkCapAction.none,
      );
    });

    test('finalize when past the cap and the chunk had speech', () {
      expect(
        openChunkCapDecision(
          hasFrames: true,
          startedAt: t0,
          now: t0.add(const Duration(minutes: 12)),
          hadSpeech: true,
          maxOpenMs: cap,
        ),
        OpenChunkCapAction.finalize,
      );
    });

    test('drop when past the cap with no speech the whole window (bug-049)', () {
      expect(
        openChunkCapDecision(
          hasFrames: true,
          startedAt: t0,
          now: t0.add(const Duration(hours: 16)), // the 228MB-WAL scenario
          hadSpeech: false,
          maxOpenMs: cap,
        ),
        OpenChunkCapAction.drop,
      );
    });

    test('fires exactly at the cap boundary (>=)', () {
      expect(
        openChunkCapDecision(
          hasFrames: true,
          startedAt: t0,
          now: t0.add(const Duration(milliseconds: cap)),
          hadSpeech: false,
          maxOpenMs: cap,
        ),
        OpenChunkCapAction.drop,
      );
    });
  });
}
