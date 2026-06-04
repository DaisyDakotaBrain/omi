/// T-Omi capture home — device connect/status, a big green/red mute toggle bound
/// to [CaptureService], and the recent-captures list. Deliberately plain; the
/// Omi-look reskin is a later sub-project.
library;

import 'package:flutter/material.dart';

import 'package:omi/backend/schema/bt_device/bt_device.dart';
import 'package:omi/tomi/capture/capture_service.dart';
import 'package:omi/tomi/capture/transcript_detail_screen.dart';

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
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _MuteToggle(
                  connected: s.connected,
                  muted: muted,
                  onTap: s.connected ? s.toggleMute : null,
                ),
                const SizedBox(height: 16),
                Text(s.status, textAlign: TextAlign.center),
                const SizedBox(height: 16),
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
        ? Colors.grey.shade800
        : (muted ? Colors.red.shade700 : Colors.green.shade600);
    final String label = !connected
        ? 'Not connected'
        : (muted ? 'Muted — tap to record' : 'Recording — tap to mute');
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 160,
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(20)),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(muted ? Icons.mic_off : Icons.mic, size: 48, color: Colors.white),
              const SizedBox(height: 8),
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
        const SizedBox(height: 8),
        Expanded(
          child: ListView(
            children: [
              for (final BtDevice d in service.devices)
                ListTile(
                  leading: const Icon(Icons.bluetooth),
                  title: Text(d.name.isEmpty ? '(unnamed)' : d.name),
                  subtitle: Text(d.id),
                  onTap: () => service.connect(d),
                ),
            ],
          ),
        ),
      ],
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
            const Icon(Icons.watch, size: 18),
            const SizedBox(width: 8),
            Text(service.deviceName ?? 'Pendant'),
          ],
        ),
        const Divider(),
        const Text('Recent captures', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Expanded(
          child: recent.isEmpty
              ? const Center(child: Text('No captures yet'))
              : ListView.builder(
                  itemCount: recent.length,
                  itemBuilder: (context, i) {
                    final t = recent[i];
                    return ListTile(
                      title: Text(t.text, maxLines: 2, overflow: TextOverflow.ellipsis),
                      subtitle: Text(t.startedAt.toLocal().toString()),
                      trailing: UploadStatusBadge(status: t.status),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => TranscriptDetailScreen(service: service, transcript: t),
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
