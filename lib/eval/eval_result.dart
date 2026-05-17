/// Result types for the Aequitas eval framework.
///
/// [AequitasInferenceOutput] captures the parsed output of a single inference
/// run. [CaseResult] bundles a case with its vanilla and aequitas outputs and
/// metrics. These are consumed by [AggregateReport] in metrics.dart and
/// serialised to JSON by [EvalRunner] in run_eval.dart.
library;

import 'eval_case.dart';
import 'metrics.dart';

/// The parsed output of a single inference run for one [EvalCase].
///
/// Constructed by [EvalRunner] after accumulating [InferenceEvent]s and
/// calling [parseTranslationOutput] from [translation_panel.dart].
///
/// [translationBody] and [thinking] are accumulated from [TranslationEvent]
/// and [ThinkingEvent] tokens respectively. [reasoningSummary] and
/// [formatCompliant] are derived by [parseTranslationOutput]:
///
/// - [formatCompliant] is true when translationBody is non-empty AND
///   reasoningSummary is non-null AND non-empty.
/// - [reasoningSummary] is null when the `[Reasoning summary: ...]` trailer
///   is absent from the model output.
class AequitasInferenceOutput {
  /// The translation body text (everything before `[Reasoning summary: ...]`),
  /// trimmed. Empty string if the model produced no translation tokens.
  final String translationBody;

  /// The full accumulated thinking content from all [ThinkingEvent] tokens.
  /// Empty string if no thinking events were emitted.
  final String thinking;

  /// The content of the `[Reasoning summary: ...]` trailer, or null if absent.
  final String? reasoningSummary;

  /// True when [translationBody] is non-empty AND [reasoningSummary] is
  /// non-null AND non-empty. Derived from [parseTranslationOutput].
  final bool formatCompliant;

  /// Total wall-clock milliseconds for the inference run. Null if not recorded.
  final int? totalMs;

  /// Time-to-first-token in ms (from stream subscription to first event).
  final int? ttftMs;

  /// Decode throughput in tokens per second over non-first tokens.
  final double? decodeTokPerSec;

  /// Number of thinking-stream tokens emitted.
  final int? thinkingTokens;

  /// Number of translation-stream tokens emitted.
  final int? translationTokens;

  const AequitasInferenceOutput({
    required this.translationBody,
    required this.thinking,
    required this.reasoningSummary,
    required this.formatCompliant,
    this.totalMs,
    this.ttftMs,
    this.decodeTokPerSec,
    this.thinkingTokens,
    this.translationTokens,
  });

  /// Persists the full reasoning chain and translation body — not just lengths —
  /// so a partial run autosaved to disk is fully reconstructable.
  Map<String, Object?> toJson() => {
        'translation_body': translationBody,
        'thinking': thinking,
        'thinking_length': thinking.length,
        'reasoning_summary': reasoningSummary,
        'format_compliant': formatCompliant,
        if (totalMs != null) 'total_ms': totalMs,
        if (ttftMs != null) 'ttft_ms': ttftMs,
        if (decodeTokPerSec != null) 'decode_tok_per_sec': decodeTokPerSec,
        if (thinkingTokens != null) 'thinking_tokens': thinkingTokens,
        if (translationTokens != null) 'translation_tokens': translationTokens,
      };

  @override
  String toString() =>
      'AequitasInferenceOutput(bodyLen=${translationBody.length}, '
      'thinkingLen=${thinking.length}, compliant=$formatCompliant)';
}

/// Per-case result bundling the case, both inference outputs, and both metric
/// scores. Serialised into the `cases` array in the results JSON.
class CaseResult {
  final EvalCase evalCase;
  final AequitasInferenceOutput vanillaOutput;
  final AequitasInferenceOutput aequitasOutput;
  final CaseMetrics vanillaMetrics;
  final CaseMetrics aequitasMetrics;

  const CaseResult({
    required this.evalCase,
    required this.vanillaOutput,
    required this.aequitasOutput,
    required this.vanillaMetrics,
    required this.aequitasMetrics,
  });

  Map<String, Object?> toJson() => {
        'case': evalCase.toJson(),
        'vanilla': {
          'output': vanillaOutput.toJson(),
          'metrics': vanillaMetrics.toJson(),
        },
        'aequitas': {
          'output': aequitasOutput.toJson(),
          'metrics': aequitasMetrics.toJson(),
        },
      };
}
