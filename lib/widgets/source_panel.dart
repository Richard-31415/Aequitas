import 'package:flutter/material.dart';

/// Displays what the user submitted for inference.
///
/// In text mode: shows the typed [text] string.
/// In audio mode: shows a status placeholder like
/// `[Audio recorded: 5.3s, 84 KB]`.
///
/// The panel is purely display — the TextField and RecordButton live in
/// HomeScreen's input row above this widget.
class SourcePanel extends StatelessWidget {
  /// Non-null for text input mode.
  final String? text;

  /// Non-null for audio input mode.
  final AudioInputSummary? audioSummary;

  const SourcePanel({super.key, this.text, this.audioSummary})
      : assert(
          text != null || audioSummary != null || true,
          'Provide text or audioSummary (both null shows idle placeholder)',
        );

  @override
  Widget build(BuildContext context) {
    final String displayText;
    final Color textColor;
    final IconData icon;

    if (text != null && text!.isNotEmpty) {
      displayText = text!;
      textColor = Theme.of(context).colorScheme.onSurface;
      icon = Icons.text_fields;
    } else if (audioSummary != null) {
      final s = audioSummary!;
      final secs = s.durationSeconds.toStringAsFixed(1);
      final kb = (s.bytes / 1024).toStringAsFixed(0);
      displayText = '[Audio recorded: ${secs}s, $kb KB]';
      textColor = Colors.teal.shade700;
      icon = Icons.graphic_eq;
    } else {
      displayText = '(type text or tap the mic to begin…)';
      textColor = Colors.grey;
      icon = Icons.input;
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, size: 16, color: Colors.blueGrey),
                const SizedBox(width: 6),
                const Text(
                  'Source input',
                  style: TextStyle(
                      fontWeight: FontWeight.bold, color: Colors.blueGrey),
                ),
              ],
            ),
            const SizedBox(height: 6),
            SelectableText(
              displayText,
              style: TextStyle(
                fontSize: 14,
                fontStyle: text != null && text!.isNotEmpty
                    ? FontStyle.italic
                    : FontStyle.normal,
                color: textColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Summary data for a recorded audio clip shown in [SourcePanel].
class AudioInputSummary {
  final double durationSeconds;
  final int bytes;

  const AudioInputSummary({
    required this.durationSeconds,
    required this.bytes,
  });
}
