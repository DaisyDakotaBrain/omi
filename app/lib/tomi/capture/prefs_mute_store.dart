/// SharedPreferences-backed [MuteStore] — the authoritative, persisted mute
/// state for T-Omi capture (survives app restarts).
library;

import 'package:shared_preferences/shared_preferences.dart';

import 'package:omi/tomi/capture/mute_controller.dart';

class PrefsMuteStore implements MuteStore {
  static const _key = 'tomi_muted';

  @override
  Future<bool> readMuted() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_key) ?? false;
  }

  @override
  Future<void> writeMuted(bool muted) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_key, muted);
  }
}
