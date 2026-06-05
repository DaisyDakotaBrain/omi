/// Foreground-service plumbing for T-Omi capture.
///
/// The capture loop (BLE + VAD + whisper) runs in the MAIN isolate; this
/// foreground service exists only to keep the process alive while backgrounded
/// and to render the persistent green/red notification with a Mute/Unmute
/// button. The button tap arrives in this handler's isolate and is relayed to
/// the main isolate via [FlutterForegroundTask.sendDataToMain]; `CaptureService`
/// receives it through a registered task-data callback.
library;

import 'package:flutter_foreground_task/flutter_foreground_task.dart';

/// Notification-button id shared between the handler and `CaptureService`.
const String kTomiMuteToggleId = 'tomi_mute_toggle';

@pragma('vm:entry-point')
void tomiTaskCallback() {
  FlutterForegroundTask.setTaskHandler(_TomiTaskHandler());
}

class _TomiTaskHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}

  @override
  void onNotificationButtonPressed(String id) {
    FlutterForegroundTask.sendDataToMain(id);
  }

  @override
  void onNotificationPressed() {
    FlutterForegroundTask.launchApp();
  }
}

/// Initialize + start the foreground service. `allowWakeLock` keeps the CPU on
/// so the BLE audio callback keeps firing while the screen is off.
Future<void> startTomiForegroundService({required bool muted}) async {
  FlutterForegroundTask.init(
    androidNotificationOptions: AndroidNotificationOptions(
      channelId: 'tomi_capture',
      channelName: 'T-Omi Capture',
      channelDescription: 'Pendant capture is running.',
      channelImportance: NotificationChannelImportance.LOW,
      priority: NotificationPriority.LOW,
    ),
    iosNotificationOptions: const IOSNotificationOptions(showNotification: true, playSound: false),
    foregroundTaskOptions: ForegroundTaskOptions(
      eventAction: ForegroundTaskEventAction.nothing(),
      autoRunOnBoot: false,
      allowWakeLock: true,
      allowWifiLock: false,
    ),
  );

  if (await FlutterForegroundTask.isRunningService) {
    await FlutterForegroundTask.restartService();
  } else {
    await FlutterForegroundTask.startService(
      notificationTitle: muted ? '🔴 T-Omi muted' : '🟢 T-Omi recording',
      notificationText: muted ? 'Capture paused.' : 'Pendant capture is running.',
      notificationButtons: [
        NotificationButton(id: kTomiMuteToggleId, text: muted ? 'Unmute' : 'Mute'),
      ],
      callback: tomiTaskCallback,
    );
  }
}

/// Stop the foreground service (drops the wakelock + persistent notification).
/// Call when capture is idle — not connected and not reconnecting — so the
/// service doesn't run (and hold the CPU awake) forever. Safe to call when it
/// isn't running.
Future<void> stopTomiForegroundService() async {
  if (await FlutterForegroundTask.isRunningService) {
    await FlutterForegroundTask.stopService();
  }
}
