/// T-Omi capture home — device connect/status, a big green/red mute toggle bound
/// to [CaptureService], and the recent-captures list. Deliberately plain; the
/// Omi-look reskin is a later sub-project.
library;

import 'package:flutter/material.dart';

import 'package:omi/backend/schema/bt_device/bt_device.dart';
import 'package:omi/tomi/capture/capture_service.dart';
import 'package:omi/tomi/capture/transcript_detail_screen.dart';
import 'package:omi/utils/responsive/responsive_helper.dart';
import 'package:omi/utils/ui_guidelines.dart';

class CaptureHome extends StatelessWidget {
  const CaptureHome({super.key, required this.service});

  final CaptureService service;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final s = service;
        final muted = s.isMuted;
        return Scaffold(
          appBar: AppBar(title: const Text('T-Omi Capture')),
          body: Padding(
            padding: const EdgeInsets.all(AppStyles.spacingXL),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _MuteToggle(
                  connected: s.connected,
                  muted: muted,
                  onTap: s.connected ? s.toggleMute : null,
                ),
                const SizedBox(height: AppStyles.spacingL),
                Text(
                  s.status,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: ResponsiveHelper.textTertiary),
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

class _MuteToggle extends StatelessWidget {
  const _MuteToggle({required this.connected, required this.muted, this.onTap});

  final bool connected;
  final bool muted;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final Color color = !connected
        ? ResponsiveHelper.backgroundTertiary
        : (muted ? ResponsiveHelper.errorColor : ResponsiveHelper.successColor);
    final String label = !connected
        ? 'Not connected'
        : (muted ? 'Muted — tap to record' : 'Recording — tap to mute');
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 160,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(AppStyles.radiusLarge),
        ),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(muted ? Icons.mic_off : Icons.mic, size: 48, color: Colors.white),
              const SizedBox(height: AppStyles.spacingS),
              Text(
                label,
                style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ScanAndDevices extends StatelessWidget {
  const _ScanAndDevices({required this.service});

  final CaptureService service;

  @override
  Widget build(BuildContext context) {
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
          child: ListView(
            children: [
              for (final BtDevice d in service.devices)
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

/// A single Omi-style conversation tile: an elevated near-black surface with
/// rounded corners, a title + meta-text hierarchy, and an optional leading icon
/// / trailing widget. Used for both the device list and the recent-captures list.
class _OmiTile extends StatelessWidget {
  const _OmiTile({
    required this.title,
    required this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
  });

  final String title;
  final String subtitle;
  final Widget? leading;
  final Widget? trailing;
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
              if (trailing != null) ...[
                const SizedBox(width: AppStyles.spacingM),
                trailing!,
              ],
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
        Row(
          children: [
            const Icon(Icons.watch, size: 18, color: ResponsiveHelper.textTertiary),
            const SizedBox(width: AppStyles.spacingS),
            Text(
              service.deviceName ?? 'Pendant',
              style: const TextStyle(color: ResponsiveHelper.textSecondary),
            ),
          ],
        ),
        const Divider(color: ResponsiveHelper.backgroundQuaternary),
        Text('Recent captures', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: AppStyles.spacingS),
        Expanded(
          child: recent.isEmpty
              ? const Center(
                  child: Text('No captures yet', style: TextStyle(color: ResponsiveHelper.textQuaternary)),
                )
              : ListView.builder(
                  itemCount: recent.length,
                  itemBuilder: (context, i) {
                    final t = recent[i];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: AppStyles.spacingS),
                      child: _OmiTile(
                        title: t.text,
                        subtitle: t.startedAt.toLocal().toString(),
                        trailing: UploadStatusBadge(status: t.status),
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
      ],
    );
  }
}
