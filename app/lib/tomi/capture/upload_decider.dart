import 'package:omi/tomi/capture/transcript.dart';

class UploadConfig {
  final Duration graceDelay;
  final int maxAttempts;
  const UploadConfig({this.graceDelay = const Duration(minutes: 10), this.maxAttempts = 5});
}

class UploadDecider {
  const UploadDecider([this.config = const UploadConfig()]);
  final UploadConfig config;

  /// True iff this transcript should be auto-uploaded on this sweep.
  bool isDue(Transcript t, DateTime now) =>
      t.status == UploadStatus.pending &&
      !t.isEmpty &&
      now.difference(t.finishedAt) >= config.graceDelay;
}
