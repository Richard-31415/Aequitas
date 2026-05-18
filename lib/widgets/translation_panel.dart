import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Displays the accumulated translation output with an optional reasoning-summary
/// chip parsed from the `[Reasoning summary: ...]` trailer.
///
/// [translationText] is the body of the translation (trailer stripped).
/// [reasoningSummary] is the parsed trailer content, shown as a chip ONLY after
/// the stream completes (i.e., when the parent passes a non-null value on
/// [DoneEvent]).
/// [isStreaming] drives a subtle loading indicator while the model is generating.
/// Auto-scrolls to the bottom as new translation tokens arrive.
class TranslationPanel extends StatefulWidget {
  final String translationText;
  final String? reasoningSummary;
  final bool isStreaming;

  const TranslationPanel({
    super.key,
    required this.translationText,
    this.reasoningSummary,
    this.isStreaming = false,
  });

  @override
  State<TranslationPanel> createState() => _TranslationPanelState();
}

class _TranslationPanelState extends State<TranslationPanel> {
  final ScrollController _scroll = ScrollController();

  @override
  void didUpdateWidget(covariant TranslationPanel old) {
    super.didUpdateWidget(old);
    if (widget.translationText != old.translationText && _scroll.hasClients) {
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

  /// Copies the translation body (and the reasoning summary, if present) to
  /// the system clipboard. Reasoning is appended as a "Translator's note" so
  /// downstream paste contexts (case notes, legal record) see both together.
  void _copyTranslation(BuildContext context) {
    final hasSummary = widget.reasoningSummary != null &&
        widget.reasoningSummary!.isNotEmpty;
    final text = hasSummary
        ? '${widget.translationText}\n\nTranslator\'s note: ${widget.reasoningSummary}'
        : widget.translationText;
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Translation copied'),
        duration: Duration(seconds: 1),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasTranslation = widget.translationText.isNotEmpty;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.translate, size: 16, color: Colors.indigo),
                const SizedBox(width: 6),
                const Text(
                  'Translation',
                  style: TextStyle(
                      fontWeight: FontWeight.bold, color: Colors.indigo),
                ),
                const Spacer(),
                if (widget.isStreaming)
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else if (hasTranslation)
                  IconButton(
                    icon: const Icon(Icons.copy_outlined, size: 18),
                    tooltip: 'Copy translation',
                    onPressed: () => _copyTranslation(context),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                        minWidth: 28, minHeight: 28),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: SingleChildScrollView(
                controller: _scroll,
                child: SelectableText(
                  widget.translationText.isEmpty
                      ? '(awaiting response…)'
                      : widget.translationText,
                  style: TextStyle(
                    fontSize: 17,
                    height: 1.35,
                    color: widget.translationText.isEmpty ? Colors.grey : null,
                  ),
                ),
              ),
            ),
            if (widget.reasoningSummary != null &&
                widget.reasoningSummary!.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                    horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.amber.withAlpha((0.12 * 255).round()),
                  border: Border.all(
                      color: Colors.amber.withAlpha((0.4 * 255).round())),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 2, right: 8),
                      child: Icon(Icons.lightbulb_outline,
                          size: 16, color: Colors.amber),
                    ),
                    Expanded(
                      child: SelectableText(
                        widget.reasoningSummary!,
                        style: const TextStyle(fontSize: 13, height: 1.35),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Parses the accumulated [TranslationEvent] token stream, splitting
/// `[Reasoning summary: ...]` from the body text.
///
/// Returns a record `(translationText, reasoningSummary)`.
/// [reasoningSummary] is null if the trailer is not present or parsing fails.
({String translationText, String? reasoningSummary}) parseTranslationOutput(
    String raw) {
  final match = RegExp(
    r'\[Reasoning summary:\s*(.+?)\]\s*$',
    dotAll: true,
  ).firstMatch(raw);

  if (match == null) return (translationText: raw.trim(), reasoningSummary: null);

  final body = raw.substring(0, match.start).trim();
  final summary = match.group(1)?.trim();
  return (translationText: body, reasoningSummary: summary);
}
