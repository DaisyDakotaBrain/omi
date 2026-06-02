/// Authoritative, persisted mute state for T-Omi capture.
///
/// Single source of truth read by both the status-bar notification and the in-app
/// UI. Green (not muted) ingests audio; red (muted) drops it at the source. The
/// real store is SharedPreferences; tests inject a fake.
library;

abstract class MuteStore {
  Future<bool> readMuted();
  Future<void> writeMuted(bool muted);
}

class MuteController {
  MuteController(this._store);
  final MuteStore _store;

  bool _muted = false;

  bool get isMuted => _muted;
  bool get isRecording => !_muted;

  /// Green ingests frames; red drops them.
  bool shouldIngest() => !_muted;

  /// Load the persisted state at startup (defaults to recording/green).
  Future<void> load() async {
    _muted = await _store.readMuted();
  }

  Future<void> setMuted(bool muted) async {
    _muted = muted;
    await _store.writeMuted(muted);
  }

  Future<void> toggle() => setMuted(!_muted);
}
