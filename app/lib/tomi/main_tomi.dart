/// T-Omi entrypoint — a no-Firebase shell that boots straight into the capture
/// home. No Omi cloud, no account, no onboarding: just pendant → on-device
/// capture. (The Omi-look reskin is sub-project 3; this is the functional core.)
library;

import 'package:flutter/material.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:opus_dart/opus_dart.dart';
import 'package:opus_flutter/opus_flutter.dart' as opus_flutter;

import 'package:omi/tomi/capture/capture_home.dart';
import 'package:omi/tomi/capture/capture_service.dart';
import 'package:omi/tomi/theme/tomi_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Native Opus, so we can decode pendant frames to PCM (VAD + whisper).
  initOpus(await opus_flutter.load());
  // Required before main↔service data callbacks (notification button relay).
  FlutterForegroundTask.initCommunicationPort();
  await FlutterForegroundTask.requestNotificationPermission();

  final service = CaptureService();
  await service.init();
  // The foreground service is started on connect (see CaptureService), not at
  // launch — so an idle, never-connected app doesn't hold the CPU awake.

  runApp(TomiApp(service: service));
}

class TomiApp extends StatelessWidget {
  const TomiApp({super.key, required this.service});

  final CaptureService service;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'T-Omi',
      debugShowCheckedModeBanner: false,
      theme: tomiTheme(),
      home: CaptureHome(service: service),
    );
  }
}
