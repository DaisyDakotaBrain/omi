/// Abstraction over a voice-activity detector for the T-Omi capture segmenter.
///
/// `SegmenterCore` depends only on this interface, so the pure decision logic is
/// unit-testable off-device; the real Silero-VAD implementation
/// (`silero_vad_detector.dart`) plugs in at runtime.
library;

/// One VAD verdict for a fixed-duration audio frame.
class VadFrame {
  final bool isSpeech;
  final int frameMs;
  const VadFrame({required this.isSpeech, required this.frameMs});
}

/// Streams speech/silence verdicts for incoming PCM frames.
abstract class VadBoundaryDetector {
  Stream<VadFrame> get frames;
  Future<void> start();
  Future<void> stop();
}
