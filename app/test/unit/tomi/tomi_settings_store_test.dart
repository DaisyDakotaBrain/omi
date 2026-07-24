import 'package:flutter_test/flutter_test.dart';
import 'package:omi/tomi/capture/button_actions.dart';
import 'package:omi/tomi/capture/tomi_settings_store.dart';

/// In-memory store mirroring PrefsTomiSettingsStore's defaults.
class FakeTomiSettingsStore implements TomiSettingsStore {
  int single = ButtonAction.muteToggle.index;
  int double_ = ButtonAction.markMoment.index;
  int sync = kDefaultSyncMinutes;
  bool keepAudio = false;
  @override Future<int> readSingleTapAction() async => single;
  @override Future<void> writeSingleTapAction(int i) async => single = i;
  @override Future<int> readDoubleTapAction() async => double_;
  @override Future<void> writeDoubleTapAction(int i) async => double_ = i;
  @override Future<int> readSyncTimeMinutes() async => sync;
  @override Future<void> writeSyncTimeMinutes(int m) async => sync = m;
  @override Future<bool> readKeepAudio() async => keepAudio;
  @override Future<void> writeKeepAudio(bool v) async => keepAudio = v;
}

void main() {
  test('default sync time is 22:00 (1320 minutes)', () {
    expect(kDefaultSyncMinutes, 1320);
  });
  test('fake store round-trips values', () async {
    final s = FakeTomiSettingsStore();
    expect(await s.readSingleTapAction(), ButtonAction.muteToggle.index);
    await s.writeDoubleTapAction(ButtonAction.quickTag.index);
    expect(await s.readDoubleTapAction(), ButtonAction.quickTag.index);
    await s.writeSyncTimeMinutes(1290);
    expect(await s.readSyncTimeMinutes(), 1290);
  });

  test('keep-audio defaults to false (privacy-first: delete after transcribe)', () async {
    final s = FakeTomiSettingsStore();
    expect(await s.readKeepAudio(), isFalse);
  });
  test('keep-audio round-trips', () async {
    final s = FakeTomiSettingsStore();
    await s.writeKeepAudio(true);
    expect(await s.readKeepAudio(), isTrue);
  });
}
