/// Sequential on-device transcription queue for T-Omi Capture Core.
///
/// `CaptureService` hands a finalized chunk's reassembled Opus frames here; the
/// queue decodes → WAV → trims trailing silence → whisper-small (on-device) →
/// strips hallucinations → persists a [Transcript]. Processing is **sequential**
/// (one whisper at a time, context kept warm) and **never blocks the capture
/// loop**: `enqueue` returns immediately and draining runs in the background.
///
/// This is the proven spike transcribe path (`spike_capture_screen.dart`)
/// extracted into a reusable, always-on component. The whisper model
/// (`ggml-small.bin`) lives in [modelDir] (an external dir adb can push to), the
/// same place temp WAVs are written.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:whisper_flutter_new/whisper_flutter_new.dart';

import 'package:omi/backend/schema/bt_device/bt_device.dart';
import 'package:omi/utils/audio/audio_transcoder.dart';
import 'package:omi/utils/audio/wav_bytes.dart';
import 'package:omi/utils/spike/silence_guard.dart';
import 'package:omi/tomi/capture/transcript.dart';
import 'package:omi/tomi/capture/transcript_store.dart';

/// One unit of work: a finalized chunk's clean (reassembled, header-stripped)
/// Opus frames plus its capture metadata.
class TranscriptionJob {
  final String id;
  final String deviceId;
  final DateTime startedAt;
  final DateTime finishedAt;
  final List<Uint8List> frames;
  const TranscriptionJob({
    required this.id,
    required this.deviceId,
    required this.startedAt,
    required this.finishedAt,
    required this.frames,
  });
}

class TranscriptionQueue {
  TranscriptionQueue({
    required this.store,
    required this.modelDir,
    required this.codec,
    this.language = 'en',
    this.shouldKeepAudio,
  });

  /// Where finalized transcripts are persisted.
  final TranscriptStore store;

  /// External dir holding `ggml-small.bin` and temp WAVs.
  final String modelDir;

  /// Source codec of the pendant frames (for the WAV transcoder).
  final BleAudioCodec codec;

  /// Whisper transcription language.
  final String language;

  /// Retention seam: when provided and it resolves `true`, a successfully
  /// transcribed chunk's WAV is moved to `<modelDir>/audio/<id>.wav` instead of
  /// being deleted (the "keep audio" option). Read per-job so the setting takes
  /// effect live. Default (null) = delete after transcribe (privacy-first).
  final Future<bool> Function()? shouldKeepAudio;

  final Queue<TranscriptionJob> _queue = Queue<TranscriptionJob>();
  final StreamController<Transcript> _completed =
      StreamController<Transcript>.broadcast();
  bool _processing = false;
  Whisper? _whisper; // kept warm across chunks

  /// Successfully stored transcripts, as they finish (drives the home list).
  Stream<Transcript> get completed => _completed.stream;

  /// Jobs waiting (excludes the one in flight).
  int get pending => _queue.length;

  /// Queue a finalized chunk. Returns immediately; the capture loop is never
  /// blocked on transcription. A chunk with no frames is ignored.
  void enqueue(
    List<Uint8List> frames, {
    required String id,
    required String deviceId,
    required DateTime startedAt,
    required DateTime finishedAt,
  }) {
    if (frames.isEmpty) return;
    debugPrint('TOMI: enqueue id=$id frames=${frames.length}');
    _queue.add(TranscriptionJob(
      id: id,
      deviceId: deviceId,
      startedAt: startedAt,
      finishedAt: finishedAt,
      frames: frames,
    ));
    unawaited(_drain());
  }

  Future<void> _drain() async {
    if (_processing) return;
    _processing = true;
    try {
      while (_queue.isNotEmpty) {
        final job = _queue.removeFirst();
        try {
          await _process(job);
        } catch (e, st) {
          // Never let one bad chunk stall the queue. The WAV is kept on disk
          // (renamed .errored.wav) for offline recovery / debugging.
          debugPrint('TranscriptionQueue: job ${job.id} failed: $e\n$st');
          // T-1: a failed job must leave a visible record, not vanish. Persist
          // an errored placeholder so the home list shows what failed and the
          // .errored.wav on disk stays discoverable. status=errored is never
          // auto-uploaded (UploadDecider requires pending).
          try {
            final placeholder = Transcript(
              id: job.id,
              deviceId: job.deviceId,
              startedAt: job.startedAt,
              finishedAt: job.finishedAt,
              language: language,
              text: '(transcription failed — audio kept as '
                  'tomi_${job.id}.errored.wav)',
              status: UploadStatus.errored,
              note: 'transcription error: ${e.toString().length > 200 ? e.toString().substring(0, 200) : e}',
            );
            await store.save(placeholder);
            if (!_completed.isClosed) _completed.add(placeholder);
          } catch (e2) {
            debugPrint('TranscriptionQueue: could not persist error record for ${job.id}: $e2');
          }
        }
      }
    } finally {
      _processing = false;
    }
  }

  Future<void> _process(TranscriptionJob job) async {
    final wavPath = '$modelDir/tomi_${job.id}.wav';
    try {
      // 1. Decode reassembled Opus frames -> 16kHz mono WAV bytes.
      final transcoder = AudioTranscoderFactory.createToWav(
        sourceCodec: codec,
        sampleRate: 16000,
      );
      final wavBytes = transcoder.transcodeFrames(job.frames);

      // 2. Trim the trailing silence that triggers whisper tail-hallucination.
      final trimmed = trimTrailingSilence(wavPcm16Samples(wavBytes));
      final trimmedWav = WavBytesUtil.getUInt8ListBytes(trimmed, 16000);
      await File(wavPath).writeAsBytes(trimmedWav);

      // 3. On-device whisper-small (warm instance), then strip hallucinations.
      final whisper = _whisper ??=
          Whisper(model: WhisperModel.small, modelDir: modelDir);
      final res = await whisper.transcribe(
        transcribeRequest: TranscribeRequest(
          audio: wavPath,
          language: language,
          threads: 4,
        ),
      );
      final text = stripHallucinations(res.text);
      debugPrint('TOMI: whisper ${job.id} raw="${res.text}" -> "$text" (${text.length} chars)');

      // 4. Persist (TranscriptStore drops empty transcripts).
      final transcript = Transcript(
        id: job.id,
        deviceId: job.deviceId,
        startedAt: job.startedAt,
        finishedAt: job.finishedAt,
        language: language,
        text: text,
      );
      await store.save(transcript);
      if (!transcript.isEmpty && !_completed.isClosed) {
        _completed.add(transcript);
      }

      // 5. Success — keep or drop the WAV per the retention seam.
      final f = File(wavPath);
      if (f.existsSync()) {
        if (await (shouldKeepAudio?.call() ?? Future<bool>.value(false))) {
          final audioDir = Directory('$modelDir/audio');
          if (!audioDir.existsSync()) await audioDir.create(recursive: true);
          await f.rename('${audioDir.path}/${job.id}.wav');
        } else {
          await f.delete();
        }
      }
    } catch (e) {
      // Keep the WAV for offline recovery; mark it errored, then rethrow so the
      // drainer logs it and moves on.
      final f = File(wavPath);
      if (f.existsSync()) {
        try {
          await f.rename('$modelDir/tomi_${job.id}.errored.wav');
        } catch (_) {/* best-effort */}
      }
      rethrow;
    }
  }

  Future<void> dispose() async {
    _queue.clear();
    if (!_completed.isClosed) await _completed.close();
  }
}
