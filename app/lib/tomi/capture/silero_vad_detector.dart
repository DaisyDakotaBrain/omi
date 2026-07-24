/// Silero-v5 implementation of [VadBoundaryDetector] for T-Omi Capture Core.
///
/// Wraps the `vad` package's [VadHandler], fed externally with PCM16 / 16 kHz /
/// mono audio decoded from the **BLE pendant** (NOT the device mic) via
/// [addPcm]. Each Silero-v5 frame is 512 samples = 32 ms; the per-frame speech
/// probability is converted to a stable speech/silence verdict using 0.5 / 0.35
/// hysteresis and emitted as a [VadFrame] for `SegmenterCore`.
///
/// The Silero v5 ONNX is bundled as an asset (`assets/models/`) so the first
/// capture needs no network — the package would otherwise fetch it from a CDN.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:vad/vad.dart';

import 'package:omi/tomi/capture/vad_boundary.dart';

class SileroVadDetector implements VadBoundaryDetector {
  SileroVadDetector({
    this.positiveSpeechThreshold = 0.5,
    this.negativeSpeechThreshold = 0.35,
    this.modelAssetPath = 'assets/models/',
  });

  /// Probability at/above which a frame enters the speaking state.
  final double positiveSpeechThreshold;

  /// Probability below which the speaking state ends (hysteresis floor).
  final double negativeSpeechThreshold;

  /// Asset directory holding `silero_vad_v5.onnx` (bundled; no runtime download).
  final String modelAssetPath;

  // Silero v5 fixed frame geometry @ 16 kHz.
  static const int _frameSamples = 512;
  static const int _frameMs = _frameSamples * 1000 ~/ 16000; // 32 ms

  final VadHandler _handler = VadHandler.create();
  final StreamController<Uint8List> _pcm = StreamController<Uint8List>();
  final StreamController<VadFrame> _frames =
      StreamController<VadFrame>.broadcast();
  StreamSubscription<({double isSpeech, double notSpeech, List<double> frame})>?
      _frameSub;
  StreamSubscription<String>? _errSub;
  bool _speaking = false;

  @override
  Stream<VadFrame> get frames => _frames.stream;

  /// Feed decoded PCM16 (16 kHz, mono, little-endian) from the capture loop.
  /// Chunks may be any length; the VAD buffers and re-frames to 512 samples.
  void addPcm(Uint8List pcm) {
    if (!_pcm.isClosed) _pcm.add(pcm);
  }

  @override
  Future<void> start() async {
    _frameSub ??= _handler.onFrameProcessed.listen((e) {
      // Hysteresis: enter speech at >= positive, stay until < negative.
      if (e.isSpeech >= positiveSpeechThreshold) {
        _speaking = true;
      } else if (e.isSpeech < negativeSpeechThreshold) {
        _speaking = false;
      }
      if (!_frames.isClosed) {
        _frames.add(VadFrame(isSpeech: _speaking, frameMs: _frameMs));
      }
    });
    // T-2: a broken VAD silently drops ALL audio downstream — never swallow.
    _errSub ??= _handler.onError.listen((e) {
      debugPrint('TOMI: VAD ERROR - voice detection degraded, segments may be lost: $e');
    });
    await _handler.startListening(
      model: 'v5',
      positiveSpeechThreshold: positiveSpeechThreshold,
      negativeSpeechThreshold: negativeSpeechThreshold,
      baseAssetPath: modelAssetPath,
      audioStream: _pcm.stream,
    );
  }

  @override
  Future<void> stop() async {
    await _handler.stopListening();
  }

  /// Release the VAD model and close streams. After dispose, create a new
  /// instance to capture again (the PCM stream is single-subscription).
  Future<void> dispose() async {
    await _frameSub?.cancel();
    await _errSub?.cancel();
    await _handler.dispose();
    if (!_pcm.isClosed) await _pcm.close();
    if (!_frames.isClosed) await _frames.close();
  }
}
