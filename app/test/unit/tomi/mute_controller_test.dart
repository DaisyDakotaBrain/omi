import 'package:flutter_test/flutter_test.dart';
import 'package:omi/tomi/capture/mute_controller.dart';

class FakeMuteStore implements MuteStore {
  bool value;
  FakeMuteStore([this.value = false]);
  @override
  Future<bool> readMuted() async => value;
  @override
  Future<void> writeMuted(bool m) async => value = m;
}

void main() {
  group('MuteController', () {
    test('defaults to recording (green) when store has no mute', () async {
      final c = MuteController(FakeMuteStore(false));
      await c.load();
      expect(c.isRecording, isTrue);
      expect(c.isMuted, isFalse);
      expect(c.shouldIngest(), isTrue);
    });

    test('red drops ingest', () async {
      final c = MuteController(FakeMuteStore());
      await c.setMuted(true);
      expect(c.isMuted, isTrue);
      expect(c.shouldIngest(), isFalse);
    });

    test('toggle flips and persists', () async {
      final store = FakeMuteStore(false);
      final c = MuteController(store);
      await c.load();
      await c.toggle();
      expect(c.isMuted, isTrue);
      expect(store.value, isTrue); // persisted to the store
    });

    test('state survives reload (authoritative + persisted)', () async {
      final store = FakeMuteStore(false);
      await MuteController(store).setMuted(true);
      final c2 = MuteController(store);
      await c2.load();
      expect(c2.isMuted, isTrue);
    });
  });
}
