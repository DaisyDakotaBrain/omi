/// Pure model for the pendant's physical-button control.
///
/// The firmware notifies a 4-byte little-endian gesture code on the button
/// characteristic (see Design-Capture-Controls.md): 1 = single tap, 2 = double
/// tap. Long-press (3/5 on some firmware) powers the device off — reserved by
/// hardware, never an app action. All gesture→action mapping is app-side.
library;

import 'dart:typed_data';

/// App-bindable button gestures.
enum ButtonGesture { single, double }

/// Actions a gesture can trigger. Index order is persisted as the prefs value,
/// so do NOT reorder existing entries.
enum ButtonAction { none, muteToggle, markMoment, quickTag }

/// What each bindable gesture does.
class ButtonConfig {
  final ButtonAction onSingle;
  final ButtonAction onDouble;
  const ButtonConfig({required this.onSingle, required this.onDouble});
}

/// Parse a raw button-characteristic payload into a bindable gesture, or null
/// if it isn't one we bind (short payload, or a code other than 1/2). Mirrors
/// the stock app's parse (reverse first 4 bytes → big-endian uint32 == reading
/// them little-endian).
ButtonGesture? buttonGestureFromBytes(List<int> bytes) {
  if (bytes.length < 4) return null;
  final code = ByteData.sublistView(Uint8List.fromList(bytes.sublist(0, 4)))
      .getUint32(0, Endian.little);
  switch (code) {
    case 1:
      return ButtonGesture.single;
    case 2:
      return ButtonGesture.double;
    default:
      return null;
  }
}

/// Safe enum lookup for a persisted index (corrupt/old prefs → none).
ButtonAction actionFromIndex(int i) =>
    (i >= 0 && i < ButtonAction.values.length) ? ButtonAction.values[i] : ButtonAction.none;

/// The action a gesture maps to under [config].
ButtonAction resolveButtonAction(ButtonGesture g, ButtonConfig config) =>
    g == ButtonGesture.single ? config.onSingle : config.onDouble;
