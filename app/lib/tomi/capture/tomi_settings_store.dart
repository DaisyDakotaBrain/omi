/// Persisted T-Omi capture-control settings: button gesture→action mappings and
/// the daily sync time. Interface + SharedPreferences impl; mirrors PrefsMuteStore.
library;

import 'package:omi/tomi/capture/button_actions.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Default daily sync time = 22:00 (minutes since midnight).
const int kDefaultSyncMinutes = 1320;

abstract class TomiSettingsStore {
  Future<int> readSingleTapAction(); // ButtonAction.index
  Future<void> writeSingleTapAction(int i);
  Future<int> readDoubleTapAction();
  Future<void> writeDoubleTapAction(int i);
  Future<int> readSyncTimeMinutes(); // minutes since midnight
  Future<void> writeSyncTimeMinutes(int m);
  Future<bool> readKeepAudio(); // keep the WAV after transcribe (default false)
  Future<void> writeKeepAudio(bool v);
}

class PrefsTomiSettingsStore implements TomiSettingsStore {
  static const _kSingle = 'tomiSingleTapAction';
  static const _kDouble = 'tomiDoubleTapAction';
  static const _kSync = 'tomiSyncTime';
  static const _kKeepAudio = 'tomiKeepAudio';

  @override
  Future<int> readSingleTapAction() async =>
      (await SharedPreferences.getInstance()).getInt(_kSingle) ?? ButtonAction.muteToggle.index;
  @override
  Future<void> writeSingleTapAction(int i) async =>
      (await SharedPreferences.getInstance()).setInt(_kSingle, i);

  @override
  Future<int> readDoubleTapAction() async =>
      (await SharedPreferences.getInstance()).getInt(_kDouble) ?? ButtonAction.markMoment.index;
  @override
  Future<void> writeDoubleTapAction(int i) async =>
      (await SharedPreferences.getInstance()).setInt(_kDouble, i);

  @override
  Future<int> readSyncTimeMinutes() async =>
      (await SharedPreferences.getInstance()).getInt(_kSync) ?? kDefaultSyncMinutes;
  @override
  Future<void> writeSyncTimeMinutes(int m) async =>
      (await SharedPreferences.getInstance()).setInt(_kSync, m);

  @override
  Future<bool> readKeepAudio() async =>
      (await SharedPreferences.getInstance()).getBool(_kKeepAudio) ?? false;
  @override
  Future<void> writeKeepAudio(bool v) async =>
      (await SharedPreferences.getInstance()).setBool(_kKeepAudio, v);
}
