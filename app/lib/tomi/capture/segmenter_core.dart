/// Pure decision state machine for the T-Omi capture segmenter.
///
/// Given a stream of per-frame VAD verdicts (speech/silence) it decides when to
/// finalize the current conversation chunk: on a long trailing-silence gap, on a
/// hard max-length cap (force-split at the most recent micro-silence), or on mute.
/// No I/O, no audio handling — fully unit-testable. The caller owns the audio
/// buffer and uses `splitAtMs` to cut a max-cap chunk.
library;

import 'package:omi/tomi/capture/vad_boundary.dart';

enum FinalizeReason { silenceGap, maxCap, mute }

class SegmenterConfig {
  /// Finalize a chunk after this much continuous trailing silence (conversation boundary).
  final int conversationGapMs;

  /// Hard cap: force-split a chunk once it reaches this length (bounds whisper).
  final int maxCapMs;

  /// Trailing silence that qualifies as a usable force-split point.
  final int microSilenceMs;

  const SegmenterConfig({
    this.conversationGapMs = 120000,
    this.maxCapMs = 600000,
    this.microSilenceMs = 700,
  });
}

class SegmentDecision {
  final bool finalize;
  final FinalizeReason? reason;

  /// For [FinalizeReason.maxCap]: where to cut the chunk (most recent micro-silence,
  /// else the full chunk length).
  final int? splitAtMs;

  /// Whether the chunk contained any speech. If false the caller should discard it
  /// (don't transcribe pure silence).
  final bool hadSpeech;

  const SegmentDecision(this.finalize, {this.reason, this.splitAtMs, this.hadSpeech = false});
}

class SegmenterCore {
  SegmenterCore([this.config = const SegmenterConfig()]);
  final SegmenterConfig config;

  int _chunkMs = 0;
  int _trailingSilenceMs = 0;
  int _lastMicroSilenceEndMs = 0;
  bool _hadSpeech = false;

  /// Feed one VAD frame (call only while recording/green). Returns whether to finalize.
  SegmentDecision onFrame(VadFrame f) {
    _chunkMs += f.frameMs;
    if (f.isSpeech) {
      _trailingSilenceMs = 0;
      _hadSpeech = true;
    } else {
      _trailingSilenceMs += f.frameMs;
      if (_trailingSilenceMs >= config.microSilenceMs) {
        _lastMicroSilenceEndMs = _chunkMs;
      }
    }

    // Conversation-gap boundary.
    if (_trailingSilenceMs >= config.conversationGapMs) {
      if (!_hadSpeech) {
        // Pure-silence stretch: nothing to transcribe — discard and keep waiting.
        reset();
        return const SegmentDecision(false);
      }
      final d = SegmentDecision(true, reason: FinalizeReason.silenceGap, hadSpeech: _hadSpeech);
      reset();
      return d;
    }

    // Hard max-length cap (force-split).
    if (_chunkMs >= config.maxCapMs) {
      final split = _lastMicroSilenceEndMs > 0 ? _lastMicroSilenceEndMs : _chunkMs;
      final d = SegmentDecision(true, reason: FinalizeReason.maxCap, splitAtMs: split, hadSpeech: _hadSpeech);
      reset();
      return d;
    }

    return const SegmentDecision(false);
  }

  /// Mute toggled — finalize the open chunk immediately.
  SegmentDecision onMute() {
    final d = SegmentDecision(true, reason: FinalizeReason.mute, hadSpeech: _hadSpeech);
    reset();
    return d;
  }

  void reset() {
    _chunkMs = 0;
    _trailingSilenceMs = 0;
    _lastMicroSilenceEndMs = 0;
    _hadSpeech = false;
  }
}
