/// Lightweight, on-device (no-LLM) derivations over a transcript's text: a short
/// title and a conservative action-item list. Pure + unit-tested. The heavy
/// summarization still lives on the laptop (Cadence); this is just enough for an
/// in-app conversation view that works offline.
library;

const int _titleMax = 48;

/// A short title for a transcript: its first sentence (terminal punctuation
/// stripped), truncated with an ellipsis if long. Empty text → 'Untitled'.
String transcriptTitle(String text) {
  final t = text.trim();
  if (t.isEmpty) return 'Untitled';
  final m = RegExp(r'[.!?]').firstMatch(t);
  var title = (m != null ? t.substring(0, m.start) : t).trim();
  if (title.length > _titleMax) {
    title = '${title.substring(0, _titleMax).trimRight()}…';
  }
  return title.isEmpty ? 'Untitled' : title;
}

/// Cue phrases that mark a sentence as an action item. Conservative — better to
/// miss one than to flood the list with false positives. Space-padded where a
/// bare word would substring-match (e.g. 'should ' so it won't hit 'shoulder').
const List<String> _cues = [
  'need to',
  'have to',
  'remember to',
  "don't forget",
  'follow up',
  'remind me',
  'make sure',
  "let's",
  'should ',
  'todo',
  'to-do',
  'action item',
];

/// Extract likely action items (whole sentences containing a cue phrase),
/// in order. Pure.
List<String> extractActionItems(String text) {
  final items = <String>[];
  for (final s in text.split(RegExp(r'(?<=[.!?])\s+'))) {
    final sentence = s.trim();
    if (sentence.isEmpty) continue;
    final low = sentence.toLowerCase();
    if (_cues.any(low.contains)) items.add(sentence);
  }
  return items;
}

const List<String> _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// Section heading for grouping the captures list by calendar day:
/// 'Today' / 'Yesterday' / 'MMM d'. Pure.
String dayHeading(DateTime when, DateTime now) {
  final w = DateTime(when.year, when.month, when.day);
  final today = DateTime(now.year, now.month, now.day);
  final diff = today.difference(w).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  return '${_months[when.month - 1]} ${when.day}';
}
