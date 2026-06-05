/// T-Omi capture home — a compact connect/record status header bound to
/// [CaptureService], plus the recent-captures list. Omi-look (Tier-2): the
/// status header, transcript cards, and empty states adopt the Omi design system.
library;

import 'package:flutter/material.dart';

import 'package:omi/backend/schema/bt_device/bt_device.dart';
import 'package:omi/tomi/capture/capture_service.dart';
import 'package:omi/tomi/capture/capture_status_header.dart';
import 'package:omi/tomi/capture/tomi_settings_screen.dart';
import 'package:omi/tomi/capture/transcript_card.dart';
import 'package:omi/tomi/capture/transcript_detail_screen.dart';
import 'package:omi/ui/molecules/omi_empty_state.dart';
import 'package:omi/utils/responsive/responsive_helper.dart';
import 'package:omi/utils/ui_guidelines.dart';

/// Centers [child] but lets it scroll instead of overflowing when the pane is
/// short (e.g. landscape) — [OmiEmptyState] is taller than a landscape pane.
Widget _scrollableCenter(Widget child, {Key? key}) => LayoutBuilder(
      key: key,
      builder: (context, c) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: c.maxHeight),
          child: child,
        ),
      ),
    );

class CaptureHome extends StatelessWidget {
  const CaptureHome({super.key, required this.service});

  final CaptureService service;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final s = service;
        return Scaffold(
          appBar: AppBar(
            title: const Text('T-Omi Capture'),
            actions: [
              IconButton(
                icon: const Icon(Icons.settings),
                tooltip: 'Settings',
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => TomiSettingsScreen(service: service)),
                ),
              ),
            ],
          ),
          body: Padding(
            padding: const EdgeInsets.all(AppStyles.spacingL),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CaptureStatusHeader(
                  connected: s.connected,
                  muted: s.isMuted,
                  deviceName: s.deviceName,
                  onTap: s.connected ? s.toggleMute : null,
                ),
                const SizedBox(height: AppStyles.spacingS),
                Text(
                  s.status,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: ResponsiveHelper.textTertiary, fontSize: 12),
                ),
                const SizedBox(height: AppStyles.spacingL),
                if (!s.connected)
                  Expanded(child: _ScanAndDevices(service: s))
                else
                  Expanded(child: _ConnectedView(service: s)),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ScanAndDevices extends StatelessWidget {
  const _ScanAndDevices({required this.service});

  final CaptureService service;

  @override
  Widget build(BuildContext context) {
    final devices = service.devices;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.icon(
          onPressed: service.scan,
          icon: const Icon(Icons.bluetooth_searching),
          label: const Text('Scan for pendant'),
        ),
        const SizedBox(height: AppStyles.spacingS),
        Expanded(
          child: devices.isEmpty
              ? _scrollableCenter(
                  const OmiEmptyState(
                    icon: Icons.bluetooth_searching,
                    title: 'Looking for your pendant',
                    message: 'Make sure it\'s nearby and powered on.',
                  ),
                )
              : ListView(
                  children: [
                    for (final BtDevice d in devices)
                      Padding(
                        padding: const EdgeInsets.only(bottom: AppStyles.spacingS),
                        child: _OmiTile(
                          leading: const Icon(Icons.bluetooth, color: ResponsiveHelper.purplePrimary),
                          title: d.name.isEmpty ? '(unnamed)' : d.name,
                          subtitle: d.id,
                          onTap: () => service.connect(d),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

/// A single Omi-style device tile: an elevated near-black surface with rounded
/// corners, a title + meta-text hierarchy, and a leading icon. Used for the
/// scan results list. (Recent captures use [TranscriptCard].)
class _OmiTile extends StatelessWidget {
  const _OmiTile({
    required this.title,
    required this.subtitle,
    this.leading,
    this.onTap,
  });

  final String title;
  final String subtitle;
  final Widget? leading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: ResponsiveHelper.backgroundSecondary,
      borderRadius: BorderRadius.circular(AppStyles.radiusLarge),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppStyles.radiusLarge),
        child: Padding(
          padding: const EdgeInsets.all(AppStyles.spacingL),
          child: Row(
            children: [
              if (leading != null) ...[
                leading!,
                const SizedBox(width: AppStyles.spacingM),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: ResponsiveHelper.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: AppStyles.spacingXS),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: ResponsiveHelper.textQuaternary, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ConnectedView extends StatelessWidget {
  const _ConnectedView({required this.service});

  final CaptureService service;

  @override
  Widget build(BuildContext context) {
    final recent = service.recent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Recent captures', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: AppStyles.spacingS),
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            child: recent.isEmpty
                ? _scrollableCenter(
                    const OmiEmptyState(
                      icon: Icons.graphic_eq,
                      title: 'No captures yet',
                      message: 'Recordings from your pendant will appear here.',
                    ),
                    key: const ValueKey('empty'),
                  )
                : ListView.builder(
                    key: ValueKey('list-${recent.length}'),
                    itemCount: recent.length,
                    itemBuilder: (context, i) {
                      final t = recent[i];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: AppStyles.spacingS),
                        child: TranscriptCard(
                          transcript: t,
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => TranscriptDetailScreen(service: service, transcript: t),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }
}
