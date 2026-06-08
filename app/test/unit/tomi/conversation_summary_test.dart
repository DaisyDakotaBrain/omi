import 'package:flutter_test/flutter_test.dart';
import 'package:omi/tomi/capture/conversation_summary.dart';

void main() {
  group('transcriptTitle', () {
    test('empty / whitespace -> Untitled', () {
      expect(transcriptTitle(''), 'Untitled');
      expect(transcriptTitle('   '), 'Untitled');
    });
    test('takes the first sentence, stripped of terminal punctuation', () {
      expect(transcriptTitle('Hello there. Second sentence.'), 'Hello there');
    });
    test('no terminator -> whole (short) text', () {
      expect(transcriptTitle('No terminator here just words'), 'No terminator here just words');
    });
    test('long first sentence is truncated with an ellipsis', () {
      final t = transcriptTitle(
          'This is a very long opening sentence that clearly runs well beyond the title limit');
      expect(t.endsWith('…'), isTrue);
      expect(t.length, lessThanOrEqualTo(49)); // 48 + ellipsis
    });
  });

  group('extractActionItems', () {
    test('pulls sentences with action cues', () {
      expect(
        extractActionItems('I need to call mom. The weather is nice.'),
        ['I need to call mom.'],
      );
    });
    test('catches multiple cues', () {
      final items = extractActionItems("Remember to buy milk. Also follow up with Debs tomorrow.");
      expect(items.length, 2);
    });
    test('no cues -> empty', () {
      expect(extractActionItems('Just chatting about nothing in particular.'), isEmpty);
      expect(extractActionItems(''), isEmpty);
    });
    test('does not false-match substrings (shoulder != should)', () {
      expect(extractActionItems('He tapped my shoulder gently.'), isEmpty);
    });
  });

  group('dayHeading', () {
    final now = DateTime(2026, 6, 8, 14, 0);
    test('same calendar day -> Today', () {
      expect(dayHeading(DateTime(2026, 6, 8, 9, 0), now), 'Today');
    });
    test('previous day -> Yesterday', () {
      expect(dayHeading(DateTime(2026, 6, 7, 23, 30), now), 'Yesterday');
    });
    test('older -> abbreviated date', () {
      expect(dayHeading(DateTime(2026, 6, 3, 9, 0), now), 'Jun 3');
    });
  });
}
