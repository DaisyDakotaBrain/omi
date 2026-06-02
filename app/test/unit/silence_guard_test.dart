import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:omi/utils/spike/silence_guard.dart';

void main() {
  // The capture screen produces a canonical 44-byte-header 16-bit mono LE WAV;
  // this decodes its PCM payload back to samples for the silence trim.
  group('wavPcm16Samples', () {
    test('decodes little-endian 16-bit PCM after the 44-byte header', () {
      final wav = Uint8List(44 + 8);
      final pcm = ByteData.sublistView(wav, 44)
        ..setInt16(0, 0, Endian.little)
        ..setInt16(2, 100, Endian.little)
        ..setInt16(4, -100, Endian.little)
        ..setInt16(6, 32767, Endian.little);
      final samples = wavPcm16Samples(wav);
      expect(samples, [0, 100, -100, 32767]);
      // silence the unused-var lint without changing behavior
      expect(pcm.lengthInBytes, 8);
    });

    test('a header-only WAV yields no samples', () {
      expect(wavPcm16Samples(Uint8List(44)).length, 0);
    });
  });

  // Mirrors transcribe.py trim_trailing_silence: 30ms frames, -45dB on
  // normalized samples, 500ms pad, never trims to nothing. Defaults assume
  // 16kHz mono 16-bit PCM (what the pendant capture produces).
  group('trimTrailingSilence', () {
    // Voiced = amplitude 8000 (~-12 dBFS, well above -45). Silence = 0.
    Int16List filled(int n, int v) => Int16List.fromList(List.filled(n, v));

    test('cuts a long silent tail but keeps voiced region plus 500ms pad', () {
      // 1s voiced + 2s silence @16kHz. last voiced frame=33 ((33+1)*480=16320),
      // + 8000-sample pad = 24320.
      final pcm = Int16List.fromList([...filled(16000, 8000), ...filled(32000, 0)]);
      final out = trimTrailingSilence(pcm);
      expect(out.length, 24320);
      expect(out.length, lessThan(pcm.length));
    });

    test('all-silence input is returned unchanged (never trims to nothing)', () {
      final pcm = filled(16000, 0);
      final out = trimTrailingSilence(pcm);
      expect(out.length, 16000);
    });

    test('empty input returns empty', () {
      expect(trimTrailingSilence(Int16List(0)).length, 0);
    });

    test('fully-voiced input is not over-trimmed when pad exceeds remainder', () {
      final pcm = filled(16000, 8000);
      final out = trimTrailingSilence(pcm);
      expect(out.length, 16000);
    });

    test('internal pauses are preserved (only the trailing tail is cut)', () {
      // voiced .5s | silence .5s | voiced .5s | silence 1s  (= 40000 samples)
      // last voiced frame=49 ((49+1)*480=24000) + 8000 pad = 32000.
      final pcm = Int16List.fromList([
        ...filled(8000, 8000),
        ...filled(8000, 0),
        ...filled(8000, 8000),
        ...filled(16000, 0),
      ]);
      final out = trimTrailingSilence(pcm);
      expect(out.length, 32000);
      expect(out.length, greaterThan(24000)); // internal silence still present
    });
  });

  // whisper_flutter_new exposes no no_speech_prob/avg_logprob, so we can't drop
  // low-confidence segments. This text heuristic collapses the classic silence-
  // tail artifact: the same sentence repeated many times in a row.
  group('stripHallucinations', () {
    test('collapses a run of 3+ identical sentences to one', () {
      expect(
        stripHallucinations('Thank you. Thank you. Thank you. Thank you.'),
        'Thank you.',
      );
    });

    test('collapses a repeated run in the middle, keeps the surrounding text', () {
      expect(
        stripHallucinations('Hi. Stop. Stop. Stop. Stop. Bye.'),
        'Hi. Stop. Bye.',
      );
    });

    test('leaves distinct sentences unchanged', () {
      const s = 'Hello there. How are you? I am fine.';
      expect(stripHallucinations(s), s);
    });

    test('is conservative: a sentence repeated only twice is kept', () {
      expect(stripHallucinations('Okay. Okay.'), 'Okay. Okay.');
    });

    test('trims surrounding whitespace', () {
      expect(stripHallucinations('  Hello world.  '), 'Hello world.');
    });

    test('empty input returns empty', () {
      expect(stripHallucinations(''), '');
    });

    // whisper.cpp emits a literal [BLANK_AUDIO] token on silent stretches
    // (its analogue to OpenAI-Whisper's no_speech_prob). Strip these and the
    // related square-bracket non-speech markers.
    test('removes a trailing [BLANK_AUDIO] token', () {
      expect(stripHallucinations('Hello world. [BLANK_AUDIO]'), 'Hello world.');
    });

    test('removes a lowercase [blank_audio] and cleans the spacing', () {
      expect(stripHallucinations('One. [blank_audio] Two.'), 'One. Two.');
    });

    test('removes a run of repeated [BLANK_AUDIO] markers', () {
      expect(
        stripHallucinations('Done. [BLANK_AUDIO] [BLANK_AUDIO] [BLANK_AUDIO]'),
        'Done.',
      );
    });

    test('removes other square-bracket non-speech markers like [ Silence ]', () {
      expect(stripHallucinations('[ Silence ] Real text.'), 'Real text.');
    });

    test('a transcript that is only blank markers becomes empty', () {
      expect(stripHallucinations('[BLANK_AUDIO] [BLANK_AUDIO]'), '');
    });
  });
}
