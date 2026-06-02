import 'dart:math' as math;
import 'dart:typed_data';

/// On-device silence/hallucination guard for the pendant-capture spike.
///
/// Ports the portable half of AudioMixer's `transcribe.py`: a trailing-silence
/// trim on the PCM (the main defense against Whisper hallucinating on a quiet
/// tail, bug-060) plus a text heuristic for the classic repeated-phrase
/// artifact. The per-segment `no_speech_prob`/`avg_logprob` drop from the Python
/// side is intentionally NOT ported — `whisper_flutter_new` exposes only
/// from_ts/to_ts/text per segment, no confidence fields.

/// Decode a 16-bit mono PCM WAV (canonical 44-byte RIFF header) into samples.
Int16List wavPcm16Samples(Uint8List wav) {
  if (wav.length <= 44) return Int16List(0);
  final view = ByteData.sublistView(wav, 44);
  final n = view.lengthInBytes ~/ 2;
  final out = Int16List(n);
  for (var i = 0; i < n; i++) {
    out[i] = view.getInt16(i * 2, Endian.little);
  }
  return out;
}

/// Cut trailing near-silence so Whisper never sees the quiet tail that triggers
/// hallucination. Keeps everything up to the last frame above [threshDb] plus a
/// short pad; internal pauses are preserved. Returns the input unchanged if no
/// frame is voiced (never trims to nothing). Mirrors `trim_trailing_silence`.
Int16List trimTrailingSilence(
  Int16List pcm, {
  int sampleRate = 16000,
  int frameMs = 30,
  double threshDb = -45.0,
  int padMs = 500,
}) {
  if (pcm.isEmpty) return pcm;
  final frame = math.max(1, sampleRate * frameMs ~/ 1000);
  final frameCount = (pcm.length + frame - 1) ~/ frame;
  var lastVoiced = -1;
  for (var i = 0; i < frameCount; i++) {
    final start = i * frame;
    final end = math.min(start + frame, pcm.length);
    var sumSq = 0.0;
    for (var j = start; j < end; j++) {
      final x = pcm[j] / 32768.0;
      sumSq += x * x;
    }
    final rms = math.sqrt(sumSq / (end - start)) + 1e-12;
    if (20 * (math.log(rms) / math.ln10) > threshDb) lastVoiced = i;
  }
  if (lastVoiced < 0) return pcm;
  final endSample = math.min(pcm.length, (lastVoiced + 1) * frame + sampleRate * padMs ~/ 1000);
  return Int16List.sublistView(pcm, 0, endSample);
}

/// Collapse the classic silence-tail artifact: the same sentence emitted many
/// times in a row. Conservative — only a run of [minRun]+ consecutive identical
/// (case/punctuation-insensitive) sentences is collapsed to a single one, so
/// genuine repetition (e.g. "Okay. Okay.") is preserved.
String stripHallucinations(String text, {int minRun = 3}) {
  // whisper.cpp emits literal square-bracket non-speech markers on quiet
  // stretches ([BLANK_AUDIO], [ Silence ], [MUSIC], …) — its analogue to
  // OpenAI-Whisper's no_speech_prob. Strip them and normalize the whitespace.
  final cleaned = text
      .replaceAll(RegExp(r'\[[^\]]*\]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (cleaned.isEmpty) return '';
  final sentences = cleaned.split(RegExp(r'(?<=[.!?])\s+'));
  String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  final out = <String>[];
  var i = 0;
  while (i < sentences.length) {
    var j = i + 1;
    while (j < sentences.length && norm(sentences[j]) == norm(sentences[i])) {
      j++;
    }
    if (j - i >= minRun) {
      out.add(sentences[i]); // collapse the whole run to its first occurrence
    } else {
      out.addAll(sentences.sublist(i, j));
    }
    i = j;
  }
  return out.join(' ').trim();
}
