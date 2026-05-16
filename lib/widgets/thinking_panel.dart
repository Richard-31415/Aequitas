import 'package:flutter/material.dart';

/// Displays the model's live chain-of-thought monologue in purple monospace.
///
/// Content streams in via [ThinkingEvent]s; the parent accumulates and passes
/// the full accumulated string here. Panel is capped at 220 px and scrollable.
class ThinkingPanel extends StatelessWidget {
  final String content;

  const ThinkingPanel({super.key, required this.content});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.psychology_outlined,
                    size: 16, color: Colors.deepPurple),
                const SizedBox(width: 6),
                const Text(
                  'Thinking',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Colors.deepPurple,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220),
              child: SingleChildScrollView(
                child: SelectableText(
                  content.isEmpty ? '(thinking not yet started…)' : content,
                  style: TextStyle(
                    fontFamily: 'Menlo',
                    fontSize: 12,
                    color: content.isEmpty
                        ? Colors.grey
                        : Colors.deepPurple.shade700,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
