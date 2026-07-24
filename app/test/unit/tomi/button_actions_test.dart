import 'package:flutter_test/flutter_test.dart';
import 'package:omi/tomi/capture/button_actions.dart';

void main() {
  group('buttonGestureFromBytes', () {
    test('code 1 (single tap) → single', () {
      expect(buttonGestureFromBytes([1, 0, 0, 0]), ButtonGesture.single);
    });
    test('code 2 (double tap) → double', () {
      expect(buttonGestureFromBytes([2, 0, 0, 0]), ButtonGesture.double);
    });
    test('code 3 (long-press, reserved for power) → null', () {
      expect(buttonGestureFromBytes([3, 0, 0, 0]), isNull);
    });
    test('empty / short payload → null', () {
      expect(buttonGestureFromBytes([]), isNull);
      expect(buttonGestureFromBytes([1, 0]), isNull);
    });
  });

  group('actionFromIndex', () {
    test('valid index → that action', () {
      expect(actionFromIndex(ButtonAction.markMoment.index), ButtonAction.markMoment);
    });
    test('out-of-range index → none (corrupt pref safety)', () {
      expect(actionFromIndex(99), ButtonAction.none);
      expect(actionFromIndex(-1), ButtonAction.none);
    });
  });

  group('resolveButtonAction', () {
    const cfg = ButtonConfig(onSingle: ButtonAction.muteToggle, onDouble: ButtonAction.markMoment);
    test('single → configured single action', () {
      expect(resolveButtonAction(ButtonGesture.single, cfg), ButtonAction.muteToggle);
    });
    test('double → configured double action', () {
      expect(resolveButtonAction(ButtonGesture.double, cfg), ButtonAction.markMoment);
    });
  });
}
