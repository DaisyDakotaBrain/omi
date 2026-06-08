/// Compact capture-status header: a tight tappable row (replacing the old 160px
/// colored slab) showing connection/record state via a tinted icon, a label +
/// meta line, and a pulsing live-dot while recording. Tapping toggles mute when
/// connected. Pure presentation; state comes from [CaptureService].
library;

import 'package:flutter/material.dart';

import 'package:omi/tomi/capture/battery_status.dart';
import 'package:omi/utils/responsive/responsive_helper.dart';
import 'package:omi/utils/ui_guidelines.dart';

class CaptureStatusHeader extends StatelessWidget {
  const CaptureStatusHeader({
    super.key,
    required this.connected,
    required this.muted,
    required this.deviceName,
    this.batteryPercent,
    this.onTap,
  });

  final bool connected;
  final bool muted;
  final String? deviceName;
  final int? batteryPercent;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final recording = connected && !muted;
    final Color tint = !connected
        ? ResponsiveHelper.textTertiary
        : (muted ? ResponsiveHelper.errorColor : ResponsiveHelper.successColor);
    final String label = !connected ? 'Not connected' : (muted ? 'Muted' : 'Recording');
    final warn = batteryWarning(connected ? batteryPercent : null);
    final String meta = !connected
        ? 'Scan to find your pendant'
        : [
            deviceName ?? 'Pendant',
            muted ? 'tap to record' : 'tap to mute',
            if (batteryPercent != null) '$batteryPercent%',
          ].join(' · ');

    return Material(
      color: ResponsiveHelper.backgroundSecondary,
      borderRadius: BorderRadius.circular(AppStyles.radiusLarge),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppStyles.radiusLarge),
        child: Padding(
          padding: const EdgeInsets.all(AppStyles.spacingM),
          child: Row(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: tint.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(AppStyles.radiusMedium),
                ),
                child: Icon(muted || !connected ? Icons.mic_off : Icons.mic, size: 17, color: tint),
              ),
              const SizedBox(width: AppStyles.spacingM),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: const TextStyle(
                        color: ResponsiveHelper.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: ResponsiveHelper.textTertiary, fontSize: 12),
                    ),
                  ],
                ),
              ),
              if (warn != BatteryWarning.none) ...[
                const SizedBox(width: AppStyles.spacingS),
                Icon(
                  Icons.battery_alert,
                  size: 18,
                  color: warn == BatteryWarning.critical
                      ? ResponsiveHelper.errorColor
                      : ResponsiveHelper.warningColor,
                ),
              ],
              if (recording) ...[
                const SizedBox(width: AppStyles.spacingS),
                const _LiveDot(),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A small green dot with a slow expanding-halo pulse, shown while recording.
class _LiveDot extends StatefulWidget {
  const _LiveDot();

  @override
  State<_LiveDot> createState() => _LiveDotState();
}

class _LiveDotState extends State<_LiveDot> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1800))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) {
        final t = _c.value;
        return SizedBox(
          width: 16,
          height: 16,
          child: Center(
            child: Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  width: 8 + 8 * t,
                  height: 8 + 8 * t,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: ResponsiveHelper.successColor.withValues(alpha: (1 - t) * 0.4),
                  ),
                ),
                Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: ResponsiveHelper.successColor,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
