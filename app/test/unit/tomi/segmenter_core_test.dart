import 'package:flutter_test/flutter_test.dart';
import 'package:omi/tomi/capture/segmenter_core.dart';
import 'package:omi/tomi/capture/vad_boundary.dart';

SegmentDecision feed(SegmenterCore s, {required bool speech, required int ms}) =>
    s.onFrame(VadFrame(isSpeech: speech, frameMs: ms));

void main() {
  group('SegmenterCore', () {
    test('continues while speaking under the cap', () {
      final s = SegmenterCore();
      final d = feed(s, speech: true, ms: 5000);
      expect(d.finalize, isFalse);
    });

    test('finalizes on a 120s trailing-silence gap, marks hadSpeech', () {
      final s = SegmenterCore();
      feed(s, speech: true, ms: 3000);
      SegmentDecision? last;
      for (var t = 0; t < 120000; t += 1000) {
        last = feed(s, speech: false, ms: 1000);
      }
      expect(last!.finalize, isTrue);
      expect(last.reason, FinalizeReason.silenceGap);
      expect(last.hadSpeech, isTrue);
    });

    test('does not finalize silence-gap if no speech ever (returns continue)', () {
      final s = SegmenterCore(const SegmenterConfig(conversationGapMs: 5000));
      SegmentDecision? last;
      for (var t = 0; t < 6000; t += 1000) {
        last = feed(s, speech: false, ms: 1000);
      }
      expect(last!.finalize, isFalse); // pure silence -> nothing to transcribe
    });

    test('force-splits at maxCap, choosing the most recent micro-silence', () {
      final s = SegmenterCore(const SegmenterConfig(
          maxCapMs: 10000, microSilenceMs: 700, conversationGapMs: 120000));
      feed(s, speech: true, ms: 4000);
      feed(s, speech: false, ms: 1000); // micro-silence ends at 5000ms
      final d1 = feed(s, speech: true, ms: 4000); // now at 9000ms, no finalize
      expect(d1.finalize, isFalse);
      final d2 = feed(s, speech: true, ms: 2000); // crosses 10000ms cap
      expect(d2.finalize, isTrue);
      expect(d2.reason, FinalizeReason.maxCap);
      expect(d2.splitAtMs, 5000);
    });

    test('maxCap with no micro-silence splits at the chunk length', () {
      final s = SegmenterCore(const SegmenterConfig(maxCapMs: 6000, microSilenceMs: 700));
      feed(s, speech: true, ms: 5000);
      final d = feed(s, speech: true, ms: 2000); // 7000 > 6000, never paused
      expect(d.finalize, isTrue);
      expect(d.reason, FinalizeReason.maxCap);
      expect(d.splitAtMs, 7000);
    });

    test('onMute finalizes immediately with hadSpeech', () {
      final s = SegmenterCore();
      feed(s, speech: true, ms: 2000);
      final d = s.onMute();
      expect(d.finalize, isTrue);
      expect(d.reason, FinalizeReason.mute);
      expect(d.hadSpeech, isTrue);
    });

    test('resets after finalize (new chunk starts clean)', () {
      final s = SegmenterCore();
      feed(s, speech: true, ms: 2000);
      s.onMute();
      final d = feed(s, speech: true, ms: 1000);
      expect(d.finalize, isFalse);
    });
  });
}
