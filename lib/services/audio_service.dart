import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

/// Wraps the [record] package for 16 kHz mono WAV capture.
///
/// Block 1.1 status: **shell implementation only**. The smoke-test UI in
/// [HomeScreen] is text-only for Block 1.1. This class exists so Block 1.3
/// can wire audio recording to the UI without reworking the service layer.
///
/// Do NOT expose [AudioRecorder] or [RecordConfig] types to callers — the
/// record package is an implementation detail.
class AudioService {
  static const _kFileName = 'aequitas_audio.wav';

  // 16 kHz mono WAV — the format MediaPipe / LiteRT-LM expects for Gemma 4's
  // audio encoder. Copied from the reference POC.
  static const _kRecordConfig = RecordConfig(
    encoder: AudioEncoder.wav,
    sampleRate: 16000,
    numChannels: 1,
  );

  final AudioRecorder _recorder = AudioRecorder();
  bool _recording = false;
  final Stopwatch _stopwatch = Stopwatch();

  bool get isRecording => _recording;

  /// Elapsed wall-clock duration since [startRecording] was last called.
  /// Returns [Duration.zero] when not recording.
  Duration get elapsed => _recording ? _stopwatch.elapsed : Duration.zero;

  /// Requests microphone permission. Returns true if granted.
  Future<bool> requestPermission() => _recorder.hasPermission();

  /// Starts recording to a temporary file.
  ///
  /// No-op if already recording. Calls [requestPermission] first; returns
  /// false without recording if permission is denied.
  Future<bool> startRecording() async {
    if (_recording) return true;
    if (!await _recorder.hasPermission()) return false;

    // Reserve the flag before any further awaits so that a concurrent call
    // that passes the first guard above cannot also reach recorder.start().
    _recording = true;
    _stopwatch
      ..reset()
      ..start();
    try {
      final dir = await getTemporaryDirectory();
      final path = '${dir.path}/$_kFileName';
      await _recorder.start(_kRecordConfig, path: path);
      return true;
    } catch (e) {
      _recording = false;
      rethrow;
    }
  }

  /// Stops recording and returns the captured WAV bytes, or null if nothing
  /// was recorded.
  Future<Uint8List?> stopAndReadBytes() async {
    if (!_recording) return null;
    final path = await _recorder.stop();
    _recording = false;
    _stopwatch.stop();
    if (path == null) return null;
    final file = File(path);
    if (!await file.exists()) return null;
    return file.readAsBytes();
  }

  /// Releases native recorder resources. Call from [State.dispose].
  Future<void> dispose() => _recorder.dispose();
}
