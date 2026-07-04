/// T-Omi Capture Core — the always-on capture engine (runs in the main isolate).
///
/// Wires the device-free Part A logic (`MuteController`, `SegmenterCore`,
/// `TranscriptStore`) to the device pieces (`SileroVadDetector`,
/// `TranscriptionQueue`) and the BLE pendant:
///
///   BLE packet → (if not muted) reassemble Opus frame → { feed whisper-chunk,
///   decode→PCM→VAD } ; VAD verdict → SegmenterCore → on finalize, hand the
///   chunk (cut at the maxCap split, carry the remainder) to TranscriptionQueue.
///
/// Mute drops audio at ingest (private + instant) and finalizes the open chunk.
/// A persistent green/red foreground notification reflects state and carries a
/// Mute/Unmute button. An open-chunk WAL gives crash recovery.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import 'package:omi/backend/schema/bt_device/bt_device.dart';
import 'package:omi/services/devices.dart';
import 'package:omi/services/devices/device_connection.dart';
import 'package:omi/services/devices/discovery/bluetooth_discoverer.dart';
import 'package:omi/services/devices/omi_connection.dart';
import 'package:omi/services/devices/transports/ble_transport.dart';
import 'package:omi/utils/audio/audio_transcoder.dart';
import 'package:omi/utils/audio/wav_bytes.dart';

import 'package:omi/tomi/capture/button_actions.dart';
import 'package:omi/tomi/capture/chunk_wal.dart';
import 'package:omi/tomi/capture/open_chunk_cap.dart';
import 'package:omi/tomi/capture/mute_controller.dart';
import 'package:omi/tomi/capture/prefs_mute_store.dart';
import 'package:omi/tomi/capture/segmenter_core.dart';
import 'package:omi/tomi/capture/silero_vad_detector.dart';
import 'package:omi/tomi/capture/tomi_foreground_task.dart';
import 'package:omi/tomi/capture/tomi_settings_store.dart';
import 'package:omi/tomi/capture/transcript.dart';
import 'package:omi/tomi/capture/transcript_store.dart';
import 'package:omi/tomi/capture/transcription_queue.dart';
import 'package:omi/tomi/capture/upload_decider.dart';
import 'package:omi/tomi/capture/upload_scheduler.dart';
import 'package:omi/tomi/capture/vad_boundary.dart';
import 'package:omi/utils/spike/drive_uploader.dart';
import 'package:omi/utils/spike/transcript_artifact.dart';

class CaptureService extends ChangeNotifier {
  CaptureService({MuteStore? muteStore, TomiSettingsStore? settingsStore})
      : mute = MuteController(muteStore ?? PrefsMuteStore()),
        _settings = settingsStore ?? PrefsTomiSettingsStore();

  final MuteController mute;
  final TomiSettingsStore _settings;

  // --- Wired on init/connect ---
  final SegmenterCore _segmenter = SegmenterCore(const SegmenterConfig(conversationGapMs: 90000));
  SileroVadDetector? _vad;
  TranscriptStore? _store;
  TranscriptionQueue? _queue;
  ChunkWal? _wal;
  IAudioTranscoder? _pcmDecoder; // persistent (stateful Opus decoder) for VAD
  WavBytesUtil? _reassembler;
  int _framesPerSecond = 100;
  String _modelDir = '';

  DeviceConnection? _conn;
  BtDevice? _device;
  StreamSubscription? _audioSub;
  StreamSubscription? _buttonSub;
  StreamSubscription? _batterySub;
  StreamSubscription<VadFrame>? _vadSub;
  StreamSubscription<Transcript>? _completedSub;
  bool _pendingMarkMoment = false;
  bool _recovered = false;
  bool _reconnecting = false;

  // --- Open chunk state ---
  final List<Uint8List> _chunkFrames = [];
  DateTime? _chunkStartedAt;

  // Wall-clock silence gap: the pendant suppresses frames during silence (Opus
  // DTX), so the segmenter's frame-counted gap never trips on real quiet. A
  // watchdog finalizes a speech-bearing chunk after this much real time with no
  // speech, regardless of whether frames keep arriving.
  static const int _silenceGapMs = 90000; // finalize a conversation after 90s quiet
  // Decode-independent wall-clock hard cap on the open chunk. The segmenter
  // splits speech via VAD frames, but if the decode/VAD path stalls the segmenter
  // freezes while raw frames keep appending to the WAL → unbounded growth (a 228MB
  // WAL caused a startup-recovery ANR, bug-049). Set above the segmenter's 10-min
  // maxCap so it only fires when the normal split path didn't.
  static const int _maxOpenChunkMs = 660000; // 11 min
  bool _chunkHasSpeech = false;
  DateTime? _lastSpeechAt;
  Timer? _silenceWatchdog;

  UploadScheduler? _uploadScheduler;
  Timer? _uploadTimer;
  bool _sweeping = false;

  // Decode/VAD is deferred off the BLE callback (it must return fast or Android
  // drops GATT notifications → reassembly "Lost frame" → no audio). The callback
  // only reassembles + stashes; this pump decodes → VAD, yielding between
  // batches so BLE events keep getting serviced on the shared isolate.
  final List<Uint8List> _pendingDecode = [];
  bool _draining = false;

  // Guards against stacking multiple BLE audio subscriptions (each stacked
  // subscription delivers every packet again → reassembler sees duplicate
  // sequence numbers → "Lost frame" → zero completed frames).
  bool _connecting = false;
  int _lastPktIdx = -1;
  int _lastPktInt = -1;

  // --- Public UI state ---
  String status = 'Idle';
  List<BtDevice> devices = [];
  String? deviceName;
  bool connected = false;
  List<Transcript> recent = [];
  int? batteryPercent; // pendant battery %, null when unknown/disconnected

  bool get isMuted => mute.isMuted;

  /// Load mute state, start the VAD model, register the notification-button
  /// relay, and pre-load recent transcripts. Call once at startup.
  Future<void> init() async {
    await mute.load();
    final dir = await getExternalStorageDirectory() ?? await getApplicationDocumentsDirectory();
    _modelDir = dir.path;
    _store = TranscriptStore(dir);
    _buildUploadScheduler(Duration(minutes: await _settings.readSyncTimeMinutes()));
    _uploadTimer ??= Timer.periodic(const Duration(minutes: 1), (_) => _runUploadSweep());
    _wal = ChunkWal('${dir.path}/tomi_open_chunk.wal');

    _vad = SileroVadDetector();
    _vadSub = _vad!.frames.listen(_onVadFrame);
    await _vad!.start();

    // Notification button (Mute/Unmute) → main isolate.
    FlutterForegroundTask.addTaskDataCallback(_onTaskData);

    // Wall-clock silence-gap watchdog (handles DTX-suppressed silence).
    _silenceWatchdog ??=
        Timer.periodic(const Duration(seconds: 5), (_) => _checkSilenceGap());

    recent = await _store!.loadAll();
    _setStatus('Idle — scan for your pendant');
    unawaited(_runUploadSweep()); // catch up anything already past its sync time
  }

  void _onTaskData(Object data) {
    if (data == kTomiMuteToggleId) toggleMute();
  }

  // ------------------------------------------------------------------ scanning

  Future<void> scan() async {
    await [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.locationWhenInUse,
    ].request();
    _setStatus('Scanning…');
    final result = await BluetoothDeviceDiscoverer().discover(timeout: 5);
    devices = result.devices;
    _setStatus('Found ${devices.length} device(s)');
  }

  // ---------------------------------------------------------------- connecting

  Future<void> connect(BtDevice device) async {
    if (_connecting) return;
    _connecting = true;
    try {
      _device = device;
      await _teardownConnection(); // never stack subscriptions
      await _connectInternal(device);
    } finally {
      _connecting = false;
    }
  }

  Future<void> _teardownConnection() async {
    await _audioSub?.cancel();
    _audioSub = null;
    await _buttonSub?.cancel();
    _buttonSub = null;
    await _batterySub?.cancel();
    _batterySub = null;
    batteryPercent = null;
    try {
      await _conn?.disconnect();
    } catch (_) {/* best-effort */}
    _conn = null;
  }

  Future<void> _connectInternal(BtDevice device) async {
    _setStatus('Connecting to ${device.name}…');
    // BLE first-connect on Android often throws GATT-133; just retry.
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final bt = BluetoothDevice.fromId(device.id);
        final conn = OmiDeviceConnection(device, BleTransport(bt));
        await conn.connect(onConnectionStateChanged: _onConnState);
        _conn = conn;
        final codec = await conn.getAudioCodec();
        _framesPerSecond = codec.getFramesPerSecond();
        _reassembler = WavBytesUtil(codec: codec, framesPerSecond: _framesPerSecond);
        _pcmDecoder = AudioTranscoderFactory.createToRawPcm(sourceCodec: codec, sampleRate: 16000);
        _queue = TranscriptionQueue(
          store: _store!,
          modelDir: _modelDir,
          codec: codec,
          shouldKeepAudio: () => _settings.readKeepAudio(),
        );
        _completedSub ??= _queue!.completed.listen(_onTranscriptCompleted);

        _audioSub = await conn.getBleAudioBytesListener(onAudioBytesReceived: _onAudio);
        _buttonSub = await conn.getBleButtonListener(onButtonReceived: _onButton);

        // Battery: an immediate reading + live updates (drives the low-battery
        // warning in the status header — the software heads-up for a dying pendant).
        try {
          batteryPercent = await conn.retrieveBatteryLevel();
        } catch (_) {/* best-effort */}
        _batterySub = await conn.getBleBatteryLevelListener(onBatteryLevelChange: (p) {
          batteryPercent = p;
          notifyListeners();
        });

        connected = true;
        deviceName = device.name;
        _reconnecting = false;
        // Start the foreground service now that capture is active (keeps the
        // process alive while backgrounded). It's NOT started at launch — only
        // while actually connected — so it doesn't hold the CPU awake when idle.
        await startTomiForegroundService(muted: mute.isMuted);
        _setStatus(mute.isMuted ? 'Connected · muted' : 'Connected · recording');
        await _updateNotification();

        // Recover an open chunk left by a crash (needs the codec → do it now).
        if (!_recovered) {
          _recovered = true;
          await _recoverOpenChunk();
        }
        return;
      } catch (e) {
        debugPrint('CaptureService: connect attempt ${attempt + 1} failed: $e');
        await Future<void>.delayed(const Duration(milliseconds: 600));
      }
    }
    connected = false;
    _reconnecting = false;
    // Reconnect exhausted → idle. Stop the foreground service so it doesn't hold
    // the CPU awake forever waiting for a pendant that isn't coming back.
    await stopTomiForegroundService();
    _setStatus('Connect failed — tap to retry');
  }

  void _onConnState(String deviceId, DeviceConnectionState state) {
    if (state == DeviceConnectionState.disconnected && !_reconnecting && !_connecting) {
      connected = false;
      _reconnecting = true;
      _setStatus('Reconnecting…');
      _updateNotification();
      final d = _device;
      if (d != null) {
        // Tear down the old subscription before re-subscribing, else the new
        // connection's notifications stack on the old → duplicate packets.
        () async {
          await _teardownConnection();
          await _connectInternal(d);
        }();
      }
    }
  }

  // -------------------------------------------------------------- capture loop

  void _onAudio(List<int> bytes) {
    if (!mute.shouldIngest()) return; // muted: drop at ingest (private)
    if (bytes.length < 3) return;
    final idx = bytes[0] | (bytes[1] << 8);
    final intl = bytes[2];
    // Drop exact consecutive duplicates from any stacked subscription.
    if (idx == _lastPktIdx && intl == _lastPktInt) return;
    _lastPktIdx = idx;
    _lastPktInt = intl;
    final r = _reassembler;
    if (r == null) return;
    r.storeFramePacket(bytes); // fast: reassemble only
    if (r.frames.isEmpty) return;
    // Stash completed Opus frames; persist to WAL; defer decode+VAD to the pump.
    for (final f in r.frames) {
      final frame = Uint8List.fromList(f);
      _chunkFrames.add(frame);
      _chunkStartedAt ??= DateTime.now();
      _wal?.append(frame);
      _pendingDecode.add(frame);
    }
    r.frames.clear();
    r.rawPackets.clear();
    _scheduleDrain();
  }

  void _scheduleDrain() {
    if (_draining) return;
    _draining = true;
    scheduleMicrotask(_drainDecode);
  }

  Future<void> _drainDecode() async {
    final dec = _pcmDecoder;
    final vad = _vad;
    while (_pendingDecode.isNotEmpty) {
      // Small batch, then yield so BLE notification events keep getting
      // serviced on the shared main isolate (prevents GATT drops).
      var n = 0;
      while (_pendingDecode.isNotEmpty && n < 4) {
        final f = _pendingDecode.removeAt(0);
        n++;
        try {
          if (dec != null && vad != null) vad.addPcm(dec.transcode(f));
        } catch (e) {
          debugPrint('TOMI: VAD decode failed: $e');
        }
      }
      await Future<void>.delayed(Duration.zero);
    }
    _draining = false;
  }

  void _checkSilenceGap() {
    // Decode-independent open-chunk hard cap (bug-049): bound WAL + memory growth
    // even when the VAD/segmenter is starved (e.g. per-frame Opus decode errors)
    // and never finalizes. Runs off wall-clock, not VAD frames.
    switch (openChunkCapDecision(
      hasFrames: _chunkFrames.isNotEmpty,
      startedAt: _chunkStartedAt,
      now: DateTime.now(),
      hadSpeech: _chunkHasSpeech,
      maxOpenMs: _maxOpenChunkMs,
    )) {
      case OpenChunkCapAction.finalize:
        debugPrint('TOMI: open-chunk hard-cap finalize (wall-clock, had speech)');
        _segmenter.reset();
        _finalize(const SegmentDecision(true, reason: FinalizeReason.maxCap, hadSpeech: true));
        return;
      case OpenChunkCapAction.drop:
        _dropOpenChunk();
        return;
      case OpenChunkCapAction.none:
        break;
    }

    if (!_chunkHasSpeech || _chunkFrames.isEmpty) return;
    final last = _lastSpeechAt;
    if (last == null) return;
    if (DateTime.now().difference(last).inMilliseconds >= _silenceGapMs) {
      debugPrint('TOMI: silence-gap watchdog finalize (wall-clock)');
      _segmenter.reset();
      _finalize(const SegmentDecision(true, reason: FinalizeReason.silenceGap, hadSpeech: true));
    }
  }

  /// Hard-cap drop: discard a no-speech open chunk that overran the cap (don't
  /// transcribe hours of ambient noise) and reset the buffer + WAL. See bug-049.
  void _dropOpenChunk() {
    debugPrint('TOMI: open-chunk hard-cap DROP of ${_chunkFrames.length} no-speech frames (bug-049)');
    _segmenter.reset();
    _chunkFrames.clear();
    _chunkStartedAt = null;
    _chunkHasSpeech = false;
    _lastSpeechAt = null;
    _rewriteWal(const []);
  }

  void _onVadFrame(VadFrame f) {
    if (f.isSpeech) {
      _chunkHasSpeech = true;
      _lastSpeechAt = DateTime.now();
    }
    final d = _segmenter.onFrame(f);
    if (d.finalize) _finalize(d);
  }

  void _finalize(SegmentDecision d) {
    debugPrint('TOMI: finalize reason=${d.reason} hadSpeech=${d.hadSpeech} '
        'chunkFrames=${_chunkFrames.length}');
    if (_chunkFrames.isEmpty) {
      _chunkStartedAt = null;
      return;
    }
    List<Uint8List> toTranscribe;
    List<Uint8List> carry = const [];
    if (d.reason == FinalizeReason.maxCap && d.splitAtMs != null) {
      final cut = (d.splitAtMs! * _framesPerSecond / 1000).round().clamp(0, _chunkFrames.length);
      toTranscribe = _chunkFrames.sublist(0, cut);
      carry = _chunkFrames.sublist(cut);
    } else {
      toTranscribe = List<Uint8List>.of(_chunkFrames);
    }

    final startedAt = _chunkStartedAt ?? DateTime.now();
    final finishedAt = DateTime.now();
    if (d.hadSpeech && toTranscribe.isNotEmpty) {
      _queue?.enqueue(
        toTranscribe,
        id: 'cap-${startedAt.millisecondsSinceEpoch}',
        deviceId: _device?.id ?? 'unknown',
        startedAt: startedAt,
        finishedAt: finishedAt,
      );
    }

    _chunkFrames
      ..clear()
      ..addAll(carry);
    _chunkStartedAt = carry.isEmpty ? null : DateTime.now();
    _chunkHasSpeech = false;
    _lastSpeechAt = null;
    _rewriteWal(carry);
  }

  Future<void> _rewriteWal(List<Uint8List> carry) async {
    await _wal?.reset();
    for (final f in carry) {
      _wal?.append(f);
    }
  }

  Future<void> _recoverOpenChunk() async {
    final frames = await _wal?.readFrames() ?? const [];
    if (frames.isEmpty) return;
    final now = DateTime.now();
    debugPrint('CaptureService: recovering ${frames.length}-frame open chunk from WAL');
    _queue?.enqueue(
      frames,
      id: 'cap-recovered-${now.millisecondsSinceEpoch}',
      deviceId: _device?.id ?? 'unknown',
      startedAt: now,
      finishedAt: now,
    );
    await _wal?.reset();
  }

  // -------------------------------------------------------------- button events

  Future<void> _onButton(List<int> bytes) async {
    final g = buttonGestureFromBytes(bytes);
    if (g == null) return; // not a bound gesture (long-press/power, or noise)
    final cfg = ButtonConfig(
      onSingle: actionFromIndex(await _settings.readSingleTapAction()),
      onDouble: actionFromIndex(await _settings.readDoubleTapAction()),
    );
    switch (resolveButtonAction(g, cfg)) {
      case ButtonAction.muteToggle:
        await toggleMute();
        break;
      case ButtonAction.markMoment:
        await _markMoment();
        break;
      case ButtonAction.quickTag:
        await _applyTagToLatest('todo');
        break;
      case ButtonAction.none:
        break;
    }
  }

  /// Mark "this moment": if a chunk is recording, tag the transcript it produces;
  /// otherwise tag the most recent transcript.
  Future<void> _markMoment() async {
    if (_chunkFrames.isNotEmpty) {
      _pendingMarkMoment = true;
    } else {
      await _applyTagToLatest('marked');
    }
  }

  /// Add [tag] to the most recent transcript (no-op if none or already tagged).
  Future<void> _applyTagToLatest(String tag) async {
    if (recent.isEmpty) return;
    final t = recent.first;
    if (t.tags.contains(tag)) return;
    await updateTranscript(t.copyWith(tags: [...t.tags, tag]));
  }

  // ---------------------------------------------------------------------- mute

  Future<void> toggleMute() => setMuted(!mute.isMuted);

  Future<void> setMuted(bool v) async {
    if (v == mute.isMuted) return;
    await mute.setMuted(v);
    if (v) {
      // Finalize the open chunk the moment we mute.
      final d = _segmenter.onMute();
      if (d.finalize) _finalize(d);
    }
    _setStatus(connected ? (v ? 'Connected · muted' : 'Connected · recording') : status);
    await _updateNotification();
  }

  Future<void> _updateNotification() async {
    if (!await FlutterForegroundTask.isRunningService) return;
    await FlutterForegroundTask.updateService(
      notificationTitle: mute.isMuted ? '🔴 T-Omi muted' : '🟢 T-Omi recording',
      notificationText: connected ? (deviceName ?? 'Pendant connected') : 'Disconnected',
      notificationButtons: [
        NotificationButton(id: kTomiMuteToggleId, text: mute.isMuted ? 'Unmute' : 'Mute'),
      ],
    );
  }

  void _onTranscriptCompleted(Transcript t) {
    var done = t;
    if (_pendingMarkMoment) {
      _pendingMarkMoment = false;
      done = t.copyWith(tags: [...t.tags, 'marked']);
      unawaited(_store?.save(done) ?? Future<void>.value());
    }
    recent = [done, ...recent.where((e) => e.id != done.id)];
    notifyListeners();
  }

  void _buildUploadScheduler(Duration syncTimeOfDay) {
    _uploadScheduler = UploadScheduler(
      store: _store!,
      uploader: _DriveTranscriptUploader(),
      decider: UploadDecider(UploadConfig(syncTimeOfDay: syncTimeOfDay, maxAttempts: 5)),
    );
  }

  /// Persist + apply a new daily sync time (called by the settings screen).
  Future<void> setSyncTime(Duration syncTimeOfDay) async {
    await _settings.writeSyncTimeMinutes(syncTimeOfDay.inMinutes);
    _buildUploadScheduler(syncTimeOfDay);
  }

  /// Periodic auto-upload pass: upload any transcript past its grace delay,
  /// then refresh the home list so status badges update. Guarded against overlap.
  Future<void> _runUploadSweep() async {
    if (_sweeping || _store == null) return;
    _sweeping = true;
    try {
      await _uploadScheduler?.sweepOnce();
      recent = await _store!.loadAll();
      notifyListeners();
    } catch (e) {
      debugPrint('TOMI: upload sweep failed: $e');
    } finally {
      _sweeping = false;
    }
  }

  /// Force-upload one transcript now (bypasses the grace delay), then refresh.
  Future<void> uploadNow(Transcript t) async {
    await _uploadScheduler?.uploadNow(t);
    if (_store != null) {
      recent = await _store!.loadAll();
      notifyListeners();
    }
  }

  /// Persist an edited/annotated transcript and refresh the home list.
  Future<void> updateTranscript(Transcript t) async {
    if (_store == null) return;
    await _store!.save(t);
    recent = await _store!.loadAll();
    notifyListeners();
  }

  /// Delete a transcript locally and refresh the home list.
  Future<void> deleteTranscript(String id) async {
    if (_store == null) return;
    await _store!.delete(id);
    recent = await _store!.loadAll();
    notifyListeners();
  }

  void _setStatus(String s) {
    status = s;
    notifyListeners();
  }

  @override
  void dispose() {
    _silenceWatchdog?.cancel();
    _uploadTimer?.cancel();
    _audioSub?.cancel();
    _vadSub?.cancel();
    _completedSub?.cancel();
    FlutterForegroundTask.removeTaskDataCallback(_onTaskData);
    _vad?.dispose();
    _queue?.dispose();
    _conn?.disconnect();
    super.dispose();
  }
}

/// Adapts the proven silent Drive uploader to the scheduler's interface.
class _DriveTranscriptUploader implements TranscriptUploader {
  @override
  Future<bool> upload(String filename, String content) async {
    try {
      await uploadTranscriptToDrive(TranscriptArtifact(filename, content));
      return true;
    } on DriveAuthException catch (e) {
      // T-5: auth death is terminal until the token is re-minted — let the
      // scheduler see the type so it stops burning the retry ladder.
      debugPrint('TOMI: DRIVE AUTH DEAD — uploads halted until re-mint: $e');
      rethrow;
    } catch (e) {
      debugPrint('TOMI: drive upload failed for $filename: $e');
      return false;
    }
  }
}
