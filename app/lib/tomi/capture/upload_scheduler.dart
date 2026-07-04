import 'package:flutter/foundation.dart';

import 'package:omi/tomi/capture/transcript.dart';
import 'package:omi/tomi/capture/transcript_store.dart';
import 'package:omi/tomi/capture/upload_decider.dart';
import 'package:omi/utils/spike/drive_uploader.dart' show DriveAuthException;
import 'package:omi/utils/spike/transcript_artifact.dart';

/// Uploads (filename, content) to Drive. Real impl wraps drive_uploader.
abstract class TranscriptUploader {
  Future<bool> upload(String filename, String content);
}

class UploadScheduler {
  UploadScheduler({
    required this.store,
    required this.uploader,
    this.decider = const UploadDecider(),
    DateTime Function() now = DateTime.now,
  }) : _now = now;

  final TranscriptStore store;
  final TranscriptUploader uploader;
  final UploadDecider decider;
  final DateTime Function() _now;

  /// Auto-upload pass: upload every transcript the decider says is due.
  Future<void> sweepOnce() async {
    final all = await store.loadAll();
    for (final t in all) {
      if (decider.isDue(t, _now())) {
        await _attempt(t);
      }
    }
  }

  /// Force-upload one transcript now, ignoring grace + current status.
  Future<void> uploadNow(Transcript t) => _attempt(t);

  Future<void> _attempt(Transcript t) async {
    try {
      final art = buildTranscriptArtifact(
        id: t.id,
        deviceId: t.deviceId,
        startedAt: t.startedAt,
        finishedAt: t.finishedAt,
        transcript: t.text,
        language: t.language,
        tags: t.tags,
        note: t.note,
      );
      final ok = await uploader.upload(art.filename, art.content);
      if (ok) {
        await store.save(t.copyWith(
          status: UploadStatus.uploaded,
          uploadedAt: _now(),
          attempts: 0,
        ));
      } else {
        await _fail(t);
      }
    } on DriveAuthException catch (e) {
      // T-5: the refresh token is dead — every retry fails identically, so
      // mark errored NOW instead of grinding through the attempt ladder.
      debugPrint('UploadScheduler: auth-dead, marking ${t.id} errored immediately: $e');
      await store.save(t.copyWith(
        attempts: t.attempts + 1,
        status: UploadStatus.errored,
      ));
    } catch (_) {
      await _fail(t);
    }
  }

  Future<void> _fail(Transcript t) async {
    final n = t.attempts + 1;
    final status = n >= decider.config.maxAttempts ? UploadStatus.errored : UploadStatus.pending;
    await store.save(t.copyWith(attempts: n, status: status));
  }
}
