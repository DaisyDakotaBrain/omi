import 'package:flutter/material.dart';

import 'package:omi/backend/http/api/integrations.dart';
import 'package:omi/services/google_drive_service.dart';
import 'package:omi/utils/logger.dart';

// NOTE: strings here are hardcoded English for now. Before shipping to all locales,
// move user-facing text to l10n (context.l10n.*) per app/CLAUDE.md.
class GoogleDriveSettingsPage extends StatefulWidget {
  const GoogleDriveSettingsPage({super.key});

  @override
  State<GoogleDriveSettingsPage> createState() => _GoogleDriveSettingsPageState();
}

class _GoogleDriveSettingsPageState extends State<GoogleDriveSettingsPage> with WidgetsBindingObserver {
  final _service = GoogleDriveService();

  bool _loading = true;
  bool _connected = false;
  bool _exportEnabled = false;
  int? _transcriptCount;
  String? _lastModified;
  bool _backfilling = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Reload after returning from the external browser OAuth.
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    try {
      final export = await getGoogleDriveExport();
      final connected = export?.connected ?? false;
      int? count;
      String? lastModified;
      if (connected) {
        final status = await getGoogleDriveStatus();
        count = status?.transcriptCount;
        lastModified = status?.lastModified;
      }
      if (!mounted) return;
      setState(() {
        _connected = connected;
        _exportEnabled = export?.exportEnabled ?? false;
        _transcriptCount = count;
        _lastModified = lastModified;
        _loading = false;
      });
    } catch (e) {
      Logger.debug('GoogleDrive settings load error: $e');
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _connect() async {
    final ok = await _service.authenticate();
    if (!ok && mounted) {
      _snack('Could not open Google sign-in. Check your connection and try again.');
    }
    // Success is detected when the app resumes (didChangeAppLifecycleState).
  }

  Future<void> _disconnect() async {
    final ok = await _service.disconnect();
    if (ok && mounted) {
      setState(() {
        _connected = false;
        _exportEnabled = false;
        _transcriptCount = null;
        _lastModified = null;
      });
    }
  }

  Future<void> _toggleExport(bool value) async {
    setState(() => _exportEnabled = value);
    final ok = await setGoogleDriveExportEnabled(value);
    if (!ok && mounted) {
      setState(() => _exportEnabled = !value); // revert on failure
      _snack('Could not update the export setting.');
    }
  }

  Future<void> _backfill() async {
    setState(() => _backfilling = true);
    final ok = await backfillGoogleDrive(limit: 200);
    if (!mounted) return;
    setState(() => _backfilling = false);
    _snack(ok ? 'Exporting your existing conversations… this can take a few minutes.' : 'Backfill failed to start.');
  }

  void _snack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF000000),
      appBar: AppBar(
        backgroundColor: const Color(0xFF000000),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text(
          'Google Drive',
          style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600),
        ),
        centerTitle: true,
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  const Text(
                    'Automatically save each conversation transcript to your Google Drive as a JSON file in an "omi Transcripts" folder.',
                    style: TextStyle(color: Color(0xFF8E8E93), fontSize: 13),
                  ),
                  const SizedBox(height: 24),
                  if (!_connected) ...[
                    _primaryButton('Connect Google Drive', _connect),
                  ] else ...[
                    _toggleRow(
                      title: 'Export transcripts',
                      description: 'Save new conversations to Drive automatically',
                      value: _exportEnabled,
                      onChanged: _toggleExport,
                    ),
                    const SizedBox(height: 8),
                    _statusCard(),
                    const SizedBox(height: 16),
                    _secondaryButton(
                      _backfilling ? 'Starting…' : 'Export existing conversations',
                      _backfilling ? null : _backfill,
                    ),
                    const SizedBox(height: 8),
                    _secondaryButton('Disconnect', _disconnect, danger: true),
                  ],
                ],
              ),
            ),
    );
  }

  Widget _statusCard() {
    final count = _transcriptCount;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: const Color(0xFF1C1C1E), borderRadius: BorderRadius.circular(12)),
      child: Row(
        children: [
          const Icon(Icons.cloud_done_outlined, color: Color(0xFF22C55E), size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  count == null ? 'Connected' : '$count transcript${count == 1 ? '' : 's'} in Drive',
                  style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w500),
                ),
                if (_lastModified != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text('Last updated $_lastModified',
                        style: const TextStyle(color: Color(0xFF8E8E93), fontSize: 12)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _toggleRow({
    required String title,
    required String description,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(color: const Color(0xFF1C1C1E), borderRadius: BorderRadius.circular(12)),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w500)),
                const SizedBox(height: 2),
                Text(description, style: const TextStyle(color: Color(0xFF8E8E93), fontSize: 12)),
              ],
            ),
          ),
          Switch(value: value, onChanged: onChanged, activeColor: const Color(0xFF22C55E)),
        ],
      ),
    );
  }

  Widget _primaryButton(String label, VoidCallback onTap) {
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton(
        onPressed: onTap,
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.white,
          foregroundColor: Colors.black,
          padding: const EdgeInsets.symmetric(vertical: 14),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        child: Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
      ),
    );
  }

  Widget _secondaryButton(String label, VoidCallback? onTap, {bool danger = false}) {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          foregroundColor: danger ? const Color(0xFFEF4444) : Colors.white,
          side: BorderSide(color: danger ? const Color(0xFFEF4444) : Colors.grey.shade700),
          padding: const EdgeInsets.symmetric(vertical: 14),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        child: Text(label, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
      ),
    );
  }
}
