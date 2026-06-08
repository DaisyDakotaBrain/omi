import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:omi/tomi/capture/sdcard_import.dart';

class _FakeStorage implements PendantStorage {
  _FakeStorage(this.files, this.bytes);
  final List<StoredFile> files;
  final Map<int, List<int>> bytes;
  final List<int> deleted = [];
  @override
  Future<List<StoredFile>> listFiles() async => files;
  @override
  Future<List<int>> readFileBytes(int index) async => bytes[index] ?? const [];
  @override
  Future<bool> deleteFile(int index) async {
    deleted.add(index);
    return true;
  }
}

void main() {
  group('parseStorageFrames', () {
    test('splits packed [size][frame] records', () {
      expect(parseStorageFrames([3, 10, 11, 12, 2, 20, 21]),
          [Uint8List.fromList([10, 11, 12]), Uint8List.fromList([20, 21])]);
    });
    test('empty input -> no frames', () {
      expect(parseStorageFrames([]), isEmpty);
    });
    test('drops a truncated trailing frame', () {
      expect(parseStorageFrames([2, 1, 2, 4, 9, 9]), [Uint8List.fromList([1, 2])]);
    });
    test('skips zero-size markers', () {
      expect(parseStorageFrames([0, 2, 5, 6]), [Uint8List.fromList([5, 6])]);
    });
  });

  group('SdCardImporter.importAll', () {
    test('imports each stored file as a job, stamped by recorded time', () async {
      final t0 = DateTime(2026, 6, 7, 9, 0);
      final t1 = DateTime(2026, 6, 7, 10, 0);
      final storage = _FakeStorage(
        [
          StoredFile(index: 0, recordedAt: t0, sizeBytes: 4),
          StoredFile(index: 1, recordedAt: t1, sizeBytes: 3),
        ],
        {
          0: [3, 1, 2, 3],
          1: [2, 7, 8],
        },
      );
      final jobs = <Map<String, dynamic>>[];
      final importer = SdCardImporter(
        storage: storage,
        deviceId: 'dev',
        enqueue: (frames, {required id, required deviceId, required startedAt, required finishedAt}) =>
            jobs.add({'id': id, 'frames': frames, 'startedAt': startedAt, 'deviceId': deviceId}),
      );
      final n = await importer.importAll();
      expect(n, 2);
      expect(jobs.length, 2);
      expect(jobs[0]['startedAt'], t0);
      expect(jobs[0]['deviceId'], 'dev');
      expect((jobs[0]['frames'] as List).length, 1); // one frame [1,2,3]
    });

    test('deletes files after import only when deleteAfterImport=true', () async {
      final storage = _FakeStorage(
        [StoredFile(index: 5, recordedAt: DateTime(2026), sizeBytes: 2)],
        {
          5: [1, 9],
        },
      );
      final imp = SdCardImporter(
        storage: storage,
        deviceId: 'd',
        deleteAfterImport: true,
        enqueue: (frames, {required id, required deviceId, required startedAt, required finishedAt}) {},
      );
      await imp.importAll();
      expect(storage.deleted, [5]);
    });

    test('skips empty/garbage files (no frames -> no job, no delete)', () async {
      final storage = _FakeStorage(
        [StoredFile(index: 0, recordedAt: DateTime(2026), sizeBytes: 0)],
        {0: const []},
      );
      final jobs = <String>[];
      final imp = SdCardImporter(
        storage: storage,
        deviceId: 'd',
        deleteAfterImport: true,
        enqueue: (frames, {required id, required deviceId, required startedAt, required finishedAt}) =>
            jobs.add(id),
      );
      await imp.importAll();
      expect(jobs, isEmpty);
      expect(storage.deleted, isEmpty); // never delete what we couldn't import
    });
  });
}
