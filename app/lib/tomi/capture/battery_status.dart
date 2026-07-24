/// Pendant battery warning level from a percentage. Pure — so the thresholds are
/// unit-tested and the UI just maps the level to a colour/label. A heads-up here
/// is the software remedy for "pendant died unexpectedly" (the drain can't be
/// fixed in the app, but the surprise can).
library;

enum BatteryWarning { none, low, critical }

/// Map a battery percentage (or null = unknown) to a warning level.
BatteryWarning batteryWarning(int? percent) {
  if (percent == null) return BatteryWarning.none;
  if (percent <= 10) return BatteryWarning.critical;
  if (percent <= 25) return BatteryWarning.low;
  return BatteryWarning.none;
}
