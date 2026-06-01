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
  final List<Uint8List> _frames = [];
  IOSink? _binSink;

  String _status = 'Idle';
  int _frameCount = 0;
  int _byteCount = 0;
  bool _recording = false;
  String? _lastWavPath;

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
      setState(() => _codec = codec);
      _log('Connected. Codec: ${codec.name}');
    } catch (e) {
      _log('Connection failed: $e');
    }
  }

  Future<void> _startRecording() async {
    if (_connection == null) return;
    await _audioSub?.cancel();
    await _binSink?.close();
    _audioSub = null;
    _binSink = null;
    _frames.clear();
    _frameCount = 0;
    _byteCount = 0;

    final dir = await getExternalStorageDirectory() ?? await getApplicationDocumentsDirectory();
    final ts = DateTime.now().millisecondsSinceEpoch;
    final binPath = '${dir.path}/capture_$ts.bin';
    _binSink = File(binPath).openWrite();

    _audioSub = await _connection!.getBleAudioBytesListener(
      onAudioBytesReceived: (bytes) {
        final frame = Uint8List.fromList(bytes);
        _frames.add(frame);
        _binSink!.add(frame);
        _frameCount += 1;
        _byteCount += frame.length;
        if (_frameCount % 20 == 0) setState(() {});
      },
    );

    if (!mounted) return;
    setState(() {
      _recording = true;
      _lastWavPath = null;
    });
    _log('Recording... (bin: capture_$ts.bin)');
  }

  Future<void> _stopRecording() async {
    await _audioSub?.cancel();
    _audioSub = null;
    await _binSink?.flush();
    await _binSink?.close();
    _binSink = null;
    if (!mounted) return;
    setState(() => _recording = false);

    _log('Decoding ${_frames.length} frames to WAV...');
    try {
      final transcoder = AudioTranscoderFactory.createToWav(
        sourceCodec: _codec ?? BleAudioCodec.opus,
        sampleRate: 16000,
      );
      final wavBytes = transcoder.transcodeFrames(_frames);
      final dir = await getExternalStorageDirectory() ?? await getApplicationDocumentsDirectory();
      final ts = DateTime.now().millisecondsSinceEpoch;
      final wavPath = '${dir.path}/capture_$ts.wav';
      await File(wavPath).writeAsBytes(wavBytes);
      if (!mounted) return;
      setState(() => _lastWavPath = wavPath);
      _log('WAV written (${wavBytes.length} bytes)');
    } catch (e) {
      _log('Decode/write failed: $e  (raw .bin is still saved)');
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
            Text('Frames: $_frameCount   Bytes: $_byteCount'),
            if (_lastWavPath != null) ...[
              const SizedBox(height: 8),
              SelectableText('WAV: $_lastWavPath'),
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
