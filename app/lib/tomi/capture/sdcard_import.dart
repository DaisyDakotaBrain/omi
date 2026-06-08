/// SD-card / on-pendant storage import (device-free orchestration + framing).
///
/// The Omi pendant can record to onboard storage (LittleFS multi-file, or the
/// 3.0.20+ ring buffer) while the phone is away — the fix for "missed recordings
/// when Bluetooth drops". This pulls those stored recordings off the device and
/// feeds them into the SAME capture pipeline (transcribe → store → outbox) as
/// live audio, so an offline stretch shows up in T-Omi after the next sync.
///
/// Audio payload framing is the device's packed `[size:1][frame:size]…` (the
/// same parser the live path uses; see `device_connection.dart` storage docs).
/// This file is **device-free + unit-tested**: it depends on the abstract
/// [PendantStorage], not on BLE. The concrete BLE-backed implementation
/// (`BlePendantStorage`, wrapping `DeviceConnection.listStorageFiles` /
/// `getBleStorageBytesListener` / `deleteStorageFile`) is the device integration
/// point — see `Design-SDCard-Sync.md`.
library;

import 'dart:typed_data';

/// Split the device's packed `[size:1][frame:size]…` byte stream into discrete
/// audio frames. A truncated trailing frame is dropped; zero-size markers are
/// skipped. Pure.
List<Uint8List> parseStorageFrames(List<int> bytes) {
  final frames = <Uint8List>[];
  var i = 0;
  while (i < bytes.length) {
    final size = bytes[i];
    i += 1;
    if (size == 0) continue; // padding / marker
    if (i + size > bytes.length) break; // truncated trailing frame — drop it
    frames.add(Uint8List.fromList(bytes.sublist(i, i + size)));
    i += size;
  }
  return frames;
}

/// Metadata for one recording stored on the pendant (device-free mirror of
/// `StorageFileInfo`, so this layer stays free of BLE imports).
class StoredFile {
  const StoredFile({required this.index, required this.recordedAt, required this.sizeBytes});
  final int index;
  final DateTime recordedAt;
  final int sizeBytes;
}

/// Source of pendant-stored recordings. Implemented for real by a BLE-backed
/// class; faked in tests.
abstract class PendantStorage {
  Future<List<StoredFile>> listFiles();

  /// All bytes of the file at [index] (the device's packed `[size][frame]…`).
  Future<List<int>> readFileBytes(int index);

  /// Delete the file at [index] from the pendant (frees its storage).
  Future<bool> deleteFile(int index);
}

/// The capture pipeline's intake — same shape as `TranscriptionQueue.enqueue`,
/// so the importer feeds the existing on-device transcribe path.
typedef FrameSink = void Function(
  List<Uint8List> frames, {
  required String id,
  required String deviceId,
  required DateTime startedAt,
  required DateTime finishedAt,
});

/// Pulls every stored recording off the pendant and enqueues it for transcription.
class SdCardImporter {
  SdCardImporter({
    required this.storage,
    required this.enqueue,
    required this.deviceId,
    this.deleteAfterImport = false,
  });

  final PendantStorage storage;
  final FrameSink enqueue;
  final String deviceId;

  /// When true, a file is deleted from the pendant after it has been successfully
  /// parsed + enqueued (frees device storage). Off by default — safe to re-sync.
  final bool deleteAfterImport;

  /// Import all stored files. Returns the number of files enqueued. A file that
  /// parses to zero frames (empty/garbage) is skipped and never deleted.
  Future<int> importAll() async {
    final files = await storage.listFiles();
    var imported = 0;
    for (final f in files) {
      final frames = parseStorageFrames(await storage.readFileBytes(f.index));
      if (frames.isEmpty) continue;
      enqueue(
        frames,
        id: 'sdcard-${f.index}-${f.recordedAt.millisecondsSinceEpoch}',
        deviceId: deviceId,
        startedAt: f.recordedAt,
        finishedAt: f.recordedAt,
      );
      imported += 1;
      if (deleteAfterImport) await storage.deleteFile(f.index);
    }
    return imported;
  }
}
