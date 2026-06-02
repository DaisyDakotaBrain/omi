import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import 'package:omi/backend/schema/bt_device/bt_device.dart';
import 'package:omi/services/devices/device_connection.dart';
import 'package:omi/services/devices/discovery/bluetooth_discoverer.dart';
import 'package:omi/services/devices/omi_connection.dart';
import 'package:omi/services/devices/transports/ble_transport.dart';
import 'package:omi/utils/audio/audio_transcoder.dart';
import 'package:omi/utils/audio/wav_bytes.dart';
import 'package:omi/utils/spike/silence_guard.dart';
import 'package:omi/utils/spike/transcript_artifact.dart';
import 'package:omi/utils/spike/drive_uploader.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:whisper_flutter_new/whisper_flutter_new.dart';

class SpikeCaptureScreen extends StatefulWidget {
  const SpikeCaptureScreen({super.key});

  @override
  State<SpikeCaptureScreen> createState() => _SpikeCaptureScreenState();
}

class _SpikeCaptureScreenState extends State<SpikeCaptureScreen> {
  List<BtDevice> _devices = [];
  DeviceConnection? _connection;
  BleAudioCodec? _codec;
  StreamSubscription? _audioSub;
  WavBytesUtil? _wav;
  IOSink? _binSink;

  String _status = 'Idle';
  int _frameCount = 0;
  int _byteCount = 0;
  bool _recording = false;
  String? _lastWavPath;
  bool _transcribing = false;
  String? _transcript;
  String? _deviceId;
  DateTime? _recStart;
  DateTime? _recStop;
  int? _lastTs;
  bool _uploading = false;
  String? _uploadStatus;

  void _log(String s) => setState(() => _status = s);

  @override
  void dispose() {
    _audioSub?.cancel();
    _binSink?.close();
    super.dispose();
  }

  Future<void> _scan() async {
    await [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.locationWhenInUse,
    ].request();
    _log('Scanning...');
    final result = await BluetoothDeviceDiscoverer().discover(timeout: 5);
    if (!mounted) return;
    setState(() => _devices = result.devices);
    _log('Found ${_devices.length} device(s)');
  }

  Future<void> _connect(BtDevice device) async {
    _log('Connecting to ${device.name}...');
    try {
      final bt = BluetoothDevice.fromId(device.id);
      final transport = BleTransport(bt);
      final conn = OmiDeviceConnection(device, transport);
      await conn.connect();
      _connection = conn;
      final codec = await conn.getAudioCodec();
      if (!mounted) return;
      setState(() {
        _codec = codec;
        _deviceId = device.id;
      });
      _log('Connected. Codec: ${codec.name}');
    } catch (e) {
      _log('Connection failed: $e');
    }
  }

  Future<void> _startRecording() async {
    final codec = _codec;
    if (_connection == null || codec == null) return;
    await _audioSub?.cancel();
    await _binSink?.close();
    _audioSub = null;
    _binSink = null;
    _frameCount = 0;
    _byteCount = 0;

    // Omi's canonical reassembler: strips the 3-byte BLE header and joins
    // multi-packet Opus frames into clean frames in _wav.frames.
    _wav = WavBytesUtil(codec: codec, framesPerSecond: codec.getFramesPerSecond());

    final dir = await getExternalStorageDirectory() ?? await getApplicationDocumentsDirectory();
    final ts = DateTime.now().millisecondsSinceEpoch;
    final binPath = '${dir.path}/capture_$ts.bin';
    _binSink = File(binPath).openWrite();

    _audioSub = await _connection!.getBleAudioBytesListener(
      onAudioBytesReceived: (bytes) {
        _wav!.storeFramePacket(bytes); // reassemble + header-strip
        _binSink!.add(bytes); // raw packets for offline fallback
        _frameCount += 1;
        _byteCount += bytes.length;
        if (_frameCount % 20 == 0) setState(() {});
      },
    );

    if (!mounted) return;
    _recStart = DateTime.now();
    setState(() {
      _recording = true;
      _lastWavPath = null;
      _transcript = null;
      _uploadStatus = null;
    });
    _log('Recording... (bin: capture_$ts.bin)');
  }

  Future<void> _stopRecording() async {
    _recStop = DateTime.now();
    await _audioSub?.cancel();
    _audioSub = null;
    await _binSink?.flush();
    await _binSink?.close();
    _binSink = null;
    if (!mounted) return;
    setState(() => _recording = false);

    final wav = _wav;
    if (wav == null) {
      _log('No recording data');
      return;
    }

    _log('Decoding ${wav.frames.length} reassembled frames to WAV...');
    try {
      final transcoder = AudioTranscoderFactory.createToWav(
        sourceCodec: _codec ?? BleAudioCodec.opus,
        sampleRate: 16000,
      );
      final cleanFrames = wav.frames.map((f) => Uint8List.fromList(f)).toList();
      final wavBytes = transcoder.transcodeFrames(cleanFrames);
      final dir = await getExternalStorageDirectory() ?? await getApplicationDocumentsDirectory();
      final ts = DateTime.now().millisecondsSinceEpoch;
      _lastTs = ts;
      final wavPath = '${dir.path}/capture_$ts.wav';
      await File(wavPath).writeAsBytes(wavBytes);
      if (!mounted) return;
      setState(() => _lastWavPath = wavPath);
      _log('WAV written (${wavBytes.length} bytes, ${wav.frames.length} frames)');
      await _transcribe(wavBytes, dir, ts);
    } catch (e) {
      _log('Decode/write failed: $e  (raw .bin is still saved)');
    }
  }

  /// Leg 3a: trailing-silence trim (mirrors transcribe.py) + on-device
  /// whisper-small. The model (ggml-small.bin) is adb-pushed into [dir] — the
  /// app-support default isn't adb-push-able on a non-rooted phone, so we point
  /// Whisper's modelDir at the external dir we already write WAVs to.
  Future<void> _transcribe(Uint8List wavBytes, Directory dir, int ts) async {
    setState(() {
      _transcribing = true;
      _transcript = null;
    });
    try {
      final samples = wavPcm16Samples(wavBytes);
      final trimmed = trimTrailingSilence(samples);
      final trimmedWav = WavBytesUtil.getUInt8ListBytes(trimmed, 16000);
      final trimmedPath = '${dir.path}/capture_${ts}_trimmed.wav';
      await File(trimmedPath).writeAsBytes(trimmedWav);
      _log('Transcribing ${trimmed.length ~/ 16000}s on-device (whisper-small)...');

      final whisper = Whisper(model: WhisperModel.small, modelDir: dir.path);
      final res = await whisper.transcribe(
        transcribeRequest: TranscribeRequest(
          audio: trimmedPath,
          language: 'en',
          threads: 4,
        ),
      );
      final text = stripHallucinations(res.text);
      if (!mounted) return;
      setState(() {
        _transcript = text;
        _transcribing = false;
      });
      _log('Transcribed (${text.length} chars)');
    } catch (e) {
      if (!mounted) return;
      setState(() => _transcribing = false);
      _log('Transcription failed: $e  (WAV still saved)');
    }
  }

  /// Leg 3b: upload the transcript to daisy's Drive (web-OAuth, drive.file).
  Future<void> _upload() async {
    final t = _transcript;
    if (t == null || t.isEmpty) return;
    setState(() {
      _uploading = true;
      _uploadStatus = null;
    });
    try {
      final art = buildTranscriptArtifact(
        id: 'cap-${_lastTs ?? DateTime.now().millisecondsSinceEpoch}',
        deviceId: _deviceId ?? 'unknown',
        startedAt: _recStart ?? DateTime.now(),
        finishedAt: _recStop ?? DateTime.now(),
        transcript: t,
      );
      _log('Authorizing Drive in browser (sign in as daisy)...');
      final res = await uploadTranscriptToDrive(
        art,
        onPrompt: (url) {
          launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
        },
      );
      if (!mounted) return;
      setState(() {
        _uploadStatus = 'Uploaded ${res.name}  (id ${res.id})';
        _uploading = false;
      });
      _log('Drive upload OK');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _uploadStatus = 'Upload failed: $e';
        _uploading = false;
      });
      _log('Drive upload failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Pendant Capture Spike')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ElevatedButton.icon(
              onPressed: _recording ? null : _scan,
              icon: const Icon(Icons.search),
              label: const Text('Scan'),
            ),
            const SizedBox(height: 8),
            ElevatedButton.icon(
              onPressed: _connection == null
                  ? null
                  : (_recording ? _stopRecording : _startRecording),
              icon: Icon(_recording ? Icons.stop : Icons.fiber_manual_record),
              label: Text(_recording ? 'Stop' : 'Record'),
            ),
            const SizedBox(height: 8),
            Text('Status: $_status'),
            const SizedBox(height: 8),
            Text('Codec: ${_codec?.name ?? "-"}'),
            Text('Packets: $_frameCount   Bytes: $_byteCount'),
            if (_lastWavPath != null) ...[
              const SizedBox(height: 8),
              SelectableText('WAV: $_lastWavPath'),
            ],
            if (_transcribing) ...[
              const SizedBox(height: 8),
              const Row(children: [
                SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                SizedBox(width: 8),
                Text('Transcribing on-device...'),
              ]),
            ],
            if (_transcript != null) ...[
              const SizedBox(height: 8),
              const Text('Transcript:', style: TextStyle(fontWeight: FontWeight.bold)),
              SelectableText(_transcript!.isEmpty ? '(empty — no speech detected)' : _transcript!),
            ],
            if (_transcript != null && _transcript!.isNotEmpty) ...[
              const SizedBox(height: 8),
              ElevatedButton.icon(
                onPressed: _uploading ? null : _upload,
                icon: const Icon(Icons.cloud_upload),
                label: Text(_uploading ? 'Uploading…' : 'Upload to Drive'),
              ),
            ],
            if (_uploadStatus != null) ...[
              const SizedBox(height: 8),
              SelectableText(_uploadStatus!),
            ],
            const Divider(),
            const Text('Devices:'),
            Expanded(
              child: ListView.builder(
                itemCount: _devices.length,
                itemBuilder: (context, i) {
                  final d = _devices[i];
                  return ListTile(
                    title: Text(d.name.isEmpty ? '(unnamed)' : d.name),
                    subtitle: Text('${d.id}  ·  ${d.type.name}'),
                    trailing: const Icon(Icons.bluetooth),
                    onTap: _recording ? null : () => _connect(d),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
