import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/audio_service.dart';

/// A mic toggle button wired to [AudioService].
///
/// Tap to start recording (icon turns to stop, background turns red, elapsed
/// timer ticks). Tap again to stop and fire [onAudioReady] with the captured
/// WAV bytes. The caller is responsible for triggering inference.
///
/// [disabled] is true while inference is running to prevent concurrent use.
class RecordButton extends StatefulWidget {
  final AudioService audioService;
  final void Function(Uint8List bytes, Duration duration) onAudioReady;
  final bool disabled;

  const RecordButton({
    super.key,
    required this.audioService,
    required this.onAudioReady,
    this.disabled = false,
  });

  @override
  State<RecordButton> createState() => _RecordButtonState();
}

class _RecordButtonState extends State<RecordButton> {
  // Local timer ticks for the elapsed display — the stopwatch lives in
  // AudioService so the parent can also read it when building SourcePanel.
  Timer? _ticker;
  Duration _elapsed = Duration.zero;
  bool _recording = false;

  // Non-reentrant guard: prevents a second tap from entering _toggle() while
  // the first async call is still awaiting startRecording() / stopAndReadBytes().
  // Without this, two rapid taps both pass the !_recording check (which is only
  // updated inside setState after the await) and can start two Timer.periodic
  // instances, leaking the first ticker until widget disposal.
  bool _toggling = false;

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (widget.disabled) return;
    if (_toggling) return;
    _toggling = true;
    try {
      if (!_recording) {
        // --- Start recording ---
        final granted = await widget.audioService.requestPermission();
        if (!granted) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Microphone permission denied.')),
          );
          return;
        }

        final started = await widget.audioService.startRecording();
        if (!started) return;

        setState(() {
          _recording = true;
          _elapsed = Duration.zero;
        });

        // Tick every second to refresh the elapsed display.
        _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
          if (!mounted) return;
          setState(() => _elapsed = widget.audioService.elapsed);
        });
      } else {
        // --- Stop recording ---
        _ticker?.cancel();
        _ticker = null;

        final duration = widget.audioService.elapsed;
        final bytes = await widget.audioService.stopAndReadBytes();

        if (!mounted) return;
        setState(() {
          _recording = false;
          _elapsed = Duration.zero;
        });

        if (bytes != null && bytes.isNotEmpty) {
          widget.onAudioReady(bytes, duration);
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Recording was empty — try again.')),
          );
        }
      }
    } finally {
      _toggling = false;
    }
  }

  String get _elapsedLabel {
    final s = _elapsed.inSeconds;
    return '${s}s';
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_recording) ...[
          Text(
            _elapsedLabel,
            style: const TextStyle(
              color: Colors.red,
              fontWeight: FontWeight.w600,
              fontSize: 13,
            ),
          ),
          const SizedBox(width: 6),
        ],
        Material(
          color: _recording ? Colors.red : Colors.transparent,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: IconButton(
            onPressed: widget.disabled ? null : _toggle,
            icon: Icon(
              _recording ? Icons.stop : Icons.mic,
              color: _recording
                  ? Colors.white
                  : widget.disabled
                      ? Colors.grey
                      : Theme.of(context).colorScheme.primary,
            ),
            tooltip: _recording ? 'Stop recording' : 'Record audio',
          ),
        ),
      ],
    );
  }
}
