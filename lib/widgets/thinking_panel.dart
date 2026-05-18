import 'package:flutter/material.dart';

/// Displays the model's live chain-of-thought monologue in purple monospace.
///
/// Content streams in via [ThinkingEvent]s; the parent accumulates and passes
/// the full accumulated string here. Panel is capped at 240 px and scrollable.
/// Auto-scrolls to the bottom as new tokens arrive.
class ThinkingPanel extends StatefulWidget {
  final String content;

  const ThinkingPanel({super.key, required this.content});

  @override
  State<ThinkingPanel> createState() => _ThinkingPanelState();
}

class _ThinkingPanelState extends State<ThinkingPanel> {
  final ScrollController _scroll = ScrollController();

  @override
  void didUpdateWidget(covariant ThinkingPanel old) {
    super.didUpdateWidget(old);
    if (widget.content != old.content && _scroll.hasClients) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.animateTo(
            _scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 80),
            curve: Curves.linear,
          );
        }
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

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
                  'Reasoning',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Colors.deepPurple,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: SingleChildScrollView(
                controller: _scroll,
                child: SelectableText(
                  widget.content.isEmpty
                      ? '(the model will show its reasoning here as it translates)'
                      : widget.content,
                  style: TextStyle(
                    fontFamily: 'Menlo',
                    fontSize: 13,
                    height: 1.4,
                    color: widget.content.isEmpty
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
