import 'package:flutter_test/flutter_test.dart';
import 'package:omi/tomi/capture/battery_status.dart';

void main() {
  group('batteryWarning', () {
    test('unknown level -> none', () {
      expect(batteryWarning(null), BatteryWarning.none);
    });
    test('healthy -> none', () {
      expect(batteryWarning(100), BatteryWarning.none);
      expect(batteryWarning(26), BatteryWarning.none);
    });
    test('low band (<=25)', () {
      expect(batteryWarning(25), BatteryWarning.low);
      expect(batteryWarning(11), BatteryWarning.low);
    });
    test('critical band (<=10)', () {
      expect(batteryWarning(10), BatteryWarning.critical);
      expect(batteryWarning(0), BatteryWarning.critical);
    });
  });
}
