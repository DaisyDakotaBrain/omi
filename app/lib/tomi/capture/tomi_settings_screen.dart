import 'package:flutter/material.dart';
import 'package:omi/tomi/capture/button_actions.dart';
import 'package:omi/tomi/capture/capture_service.dart';
import 'package:omi/tomi/capture/tomi_settings_store.dart';

String _actionLabel(ButtonAction a) {
  switch (a) {
    case ButtonAction.none:
      return 'Off';
    case ButtonAction.muteToggle:
      return 'Mute / unmute';
    case ButtonAction.markMoment:
      return 'Mark a moment';
    case ButtonAction.quickTag:
      return 'Quick-tag last as "todo"';
  }
}

/// Time picker for the daily sync time. The [builder] pins viewInsets to
/// zero so the soft keyboard (input mode) can't shrink the dialog below the
/// Material time picker's fixed 216px minimum height, which red-screened
/// with "BoxConstraints has non-normalized height constraints".
Future<TimeOfDay?> showSyncTimePicker(
  BuildContext context,
  TimeOfDay initial, {
  TimePickerEntryMode entryMode = TimePickerEntryMode.dial,
}) =>
    showTimePicker(
      context: context,
      initialTime: initial,
      initialEntryMode: entryMode,
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(viewInsets: EdgeInsets.zero),
        child: child!,
      ),
    );

class TomiSettingsScreen extends StatefulWidget {
  const TomiSettingsScreen({super.key, required this.service});
  final CaptureService service;

  @override
  State<TomiSettingsScreen> createState() => _TomiSettingsScreenState();
}

class _TomiSettingsScreenState extends State<TomiSettingsScreen> {
  final TomiSettingsStore _store = PrefsTomiSettingsStore();
  ButtonAction _single = ButtonAction.muteToggle;
  ButtonAction _double = ButtonAction.markMoment;
  int _syncMinutes = kDefaultSyncMinutes;
  bool _keepAudio = false;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = actionFromIndex(await _store.readSingleTapAction());
    final d = actionFromIndex(await _store.readDoubleTapAction());
    final m = await _store.readSyncTimeMinutes();
    final keep = await _store.readKeepAudio();
    setState(() {
      _single = s;
      _double = d;
      _syncMinutes = m;
      _keepAudio = keep;
      _loaded = true;
    });
  }

  Future<void> _pickAction(String title, ButtonAction current, ValueChanged<ButtonAction> onPick) async {
    final chosen = await showModalBottomSheet<ButtonAction>(
      context: context,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(padding: const EdgeInsets.all(16), child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
            for (final a in ButtonAction.values)
              ListTile(
                title: Text(_actionLabel(a)),
                trailing: a == current ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(context, a),
              ),
          ],
        ),
      ),
    );
    if (chosen != null) onPick(chosen);
  }

  String _fmt(int minutes) {
    final t = TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60);
    return t.format(context);
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return Scaffold(
      appBar: AppBar(title: const Text('T-Omi Settings')),
      body: ListView(
        children: [
          const Padding(padding: EdgeInsets.fromLTRB(16, 16, 16, 4), child: Text('Pendant button')),
          ListTile(
            title: const Text('Single tap'),
            subtitle: Text(_actionLabel(_single)),
            onTap: () => _pickAction('Single tap', _single, (a) async {
              await _store.writeSingleTapAction(a.index);
              setState(() => _single = a);
            }),
          ),
          ListTile(
            title: const Text('Double tap'),
            subtitle: Text(_actionLabel(_double)),
            onTap: () => _pickAction('Double tap', _double, (a) async {
              await _store.writeDoubleTapAction(a.index);
              setState(() => _double = a);
            }),
          ),
          const Divider(),
          const Padding(padding: EdgeInsets.fromLTRB(16, 8, 16, 4), child: Text('Sync')),
          ListTile(
            title: const Text('Daily sync time'),
            subtitle: Text('Transcripts upload once a day at ${_fmt(_syncMinutes)}'),
            onTap: () async {
              final picked = await showSyncTimePicker(
                context,
                TimeOfDay(hour: _syncMinutes ~/ 60, minute: _syncMinutes % 60),
              );
              if (picked != null) {
                final mins = picked.hour * 60 + picked.minute;
                await widget.service.setSyncTime(Duration(minutes: mins));
                setState(() => _syncMinutes = mins);
              }
            },
          ),
          const Divider(),
          const Padding(padding: EdgeInsets.fromLTRB(16, 8, 16, 4), child: Text('Audio')),
          SwitchListTile(
            title: const Text('Keep audio recordings'),
            subtitle: const Text(
                'Off: audio is deleted after transcribing (only text is kept). On: saved on-device for archive / re-transcribe.'),
            value: _keepAudio,
            onChanged: (v) async {
              await _store.writeKeepAudio(v);
              setState(() => _keepAudio = v);
            },
          ),
        ],
      ),
    );
  }
}
