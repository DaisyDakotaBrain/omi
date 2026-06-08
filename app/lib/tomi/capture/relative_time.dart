/// Compact relative-time label for capture timestamps ("5m ago", "3h ago",
/// "yesterday", or an abbreviated date for anything older). Pure + injectable
/// [now] so it's unit-testable without a clock.
library;

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String relativeTime(DateTime when, DateTime now) {
  final d = now.difference(when);
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes}m ago';
  if (d.inHours < 24) return '${d.inHours}h ago';
  if (d.inHours < 48) return 'yesterday';
  return '${_months[when.month - 1]} ${when.day}';
}
