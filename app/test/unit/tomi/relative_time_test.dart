import 'package:flutter_test/flutter_test.dart';
import 'package:omi/tomi/capture/relative_time.dart';

void main() {
  final now = DateTime(2026, 6, 7, 20, 0); // local

  group('relativeTime', () {
    test('under a minute is "just now"', () {
      expect(relativeTime(now.subtract(const Duration(seconds: 30)), now), 'just now');
    });

    test('minutes ago', () {
      expect(relativeTime(now.subtract(const Duration(minutes: 5)), now), '5m ago');
    });

    test('hours ago', () {
      expect(relativeTime(now.subtract(const Duration(hours: 3)), now), '3h ago');
    });

    test('one day ago is "yesterday"', () {
      expect(relativeTime(now.subtract(const Duration(hours: 26)), now), 'yesterday');
    });

    test('older than two days is an abbreviated date', () {
      expect(relativeTime(DateTime(2026, 6, 3, 9, 0), now), 'Jun 3');
    });
  });
}
