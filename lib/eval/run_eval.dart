/// Eval orchestrator: runs vanilla vs. Aequitas inference over all eval cases
/// and emits structured progress events.
///
/// This file is Block 1.4 scaffolding. The UI "Run eval" button is Block 2.2
/// (Saturday) work — do not add a screen in this file.
///
/// Usage (Block 2.2 wiring):
/// ```dart
/// final runner = EvalRunner(inferenceService, modelService);
/// runner.runAll(cases).listen((progress) {
///   switch (progress) {
///     case CaseStarted(:final index, :final total): showProgress(index, total);
///     case CaseCompleted(:final aequitasMetrics): updateTable(aequitasMetrics);
///     case EvalDone(:final aequitas): showSummary(aequitas);
///     case EvalError(:final error): showError(error);
///   }
/// });
/// ```
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_gemma/flutter_gemma.dart';
import 'package:path_provider/path_provider.dart';

import 'package:aequitas/models/inference_result.dart';
import 'package:aequitas/prompts/system_prompt.dart';
import 'package:aequitas/services/inference_service.dart';
import 'package:aequitas/services/model_service.dart';
import 'package:aequitas/widgets/translation_panel.dart';

import 'eval_case.dart';
import 'eval_result.dart';
import 'metrics.dart';

// ---------------------------------------------------------------------------
// Progress event hierarchy
// ---------------------------------------------------------------------------

/// Base class for events emitted by [EvalRunner.runAll].
sealed class EvalProgress {}

/// Emitted just before inference begins for a case.
class CaseStarted extends EvalProgress {
  final EvalCase case_;
  final int index;
  final int total;

  CaseStarted({
    required this.case_,
    required this.index,
    required this.total,
  });
}

/// Emitted after both vanilla and aequitas inference passes are complete for a
/// case and the metrics have been scored.
class CaseCompleted extends EvalProgress {
  final EvalCase case_;
  final CaseMetrics vanillaMetrics;
  final CaseMetrics aequitasMetrics;

  CaseCompleted({
    required this.case_,
    required this.vanillaMetrics,
    required this.aequitasMetrics,
  });
}

/// Emitted once after all cases have been processed.
///
/// [jsonResultPath] is the absolute path of the results JSON written to
/// `eval/results/<timestamp>.json`.
class EvalDone extends EvalProgress {
  final AggregateReport vanilla;
  final AggregateReport aequitas;
  final String jsonResultPath;

  EvalDone({
    required this.vanilla,
    required this.aequitas,
    required this.jsonResultPath,
  });
}

/// Emitted when an error occurs. [case_] is null when the error is not
/// associated with a specific case (e.g., file I/O failure).
class EvalError extends EvalProgress {
  final EvalCase? case_;
  final Object error;

  EvalError({this.case_, required this.error});
}

// ---------------------------------------------------------------------------
// EvalRunner
// ---------------------------------------------------------------------------

/// Runs vanilla vs. Aequitas inference over a list of [EvalCase]s and emits
/// typed [EvalProgress] events.
///
/// [InferenceService] is used for all inference calls. [ModelService] provides
/// the model type needed by [InferenceService.run] and is queried for the
/// current [maxTokens] used in the results JSON config block.
///
/// Both passes use text-only inference ([text] parameter). Audio eval is out
/// of scope for Block 1.4 / 2.2.
class EvalRunner {
  final InferenceService _inferenceService;
  final ModelService _modelService;

  /// System prompt used for the vanilla (control) pass. Intentionally minimal
  /// so that any improvements in the Aequitas pass are attributable to the
  /// Aequitas system prompt and fine-tuning, not to a stronger vanilla prompt.
  static const String _vanillaSystemPrompt =
      'You are a helpful translation assistant. Translate the following to English.';

  EvalRunner(this._inferenceService, this._modelService);

  /// Runs both vanilla and aequitas inference passes for every case in
  /// `cases[startIndex..]`.
  ///
  /// [startIndex] (0-based, default 0) lets the caller resume a previously
  /// killed run or skip ahead to a specific case. Cases before [startIndex]
  /// are not run and don't contribute to the aggregate. The full [cases] list
  /// is still passed in so per-case [CaseStarted.index] stays aligned with the
  /// canonical case numbering across runs.
  ///
  /// Emits [CaseStarted] before each case, [CaseCompleted] after each case,
  /// and [EvalDone] (with aggregate reports and result file path) at the end.
  /// Emits [EvalError] for individual case failures without aborting the run,
  /// and for fatal errors (e.g., unable to write results) at stream end.
  ///
  /// The returned [Stream] is single-subscription.
  Stream<EvalProgress> runAll(
    List<EvalCase> cases, {
    int startIndex = 0,
  }) {
    // Use an async generator so we can await inference calls naturally and
    // yield progress events inline — the same pattern as InferenceService.
    return _runAllStream(cases, startIndex);
  }

  Stream<EvalProgress> _runAllStream(
    List<EvalCase> cases,
    int startIndex,
  ) async* {
    final total = cases.length;
    // Clamp into [0, total] so callers can't accidentally pass a negative or
    // out-of-range value and silently get nonsense behavior.
    final safeStart = startIndex.clamp(0, total);
    final allCaseResults = <CaseResult>[];
    final vanillaMetricsList = <CaseMetrics>[];
    final aequitasMetricsList = <CaseMetrics>[];

    final modelType = _modelService.currentChoice?.modelType ?? ModelType.gemma4;

    // Compute the run timestamp ONCE up front so the streaming JSONL and the
    // final aggregate JSON share a base name. Colons replaced with hyphens for
    // filesystem safety.
    final runStart = DateTime.now();
    final timestamp = runStart.toIso8601String().replaceAll(':', '-');

    // Open the JSONL autosave file before the first case so that even if the
    // app is killed mid-run, every completed case is already flushed to disk.
    // The file lives in the app's documents directory, which is exposed via
    // Files.app thanks to UIFileSharingEnabled=true in Info.plist — so the
    // user can pull partial results off the phone after a crash/cancel.
    File? jsonlFile;
    String? jsonlPath;
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final resultsDir = Directory('${docsDir.path}/eval/results');
      await resultsDir.create(recursive: true);
      jsonlFile = File('${resultsDir.path}/$timestamp.jsonl');
      jsonlPath = jsonlFile.path;

      // Header line — pinned at the top so anyone reading the JSONL knows the
      // run config without scanning every case.
      final header = {
        'kind': 'run_header',
        'timestamp': runStart.toIso8601String(),
        'total_cases': total,
        'start_index': safeStart,
        'config': {
          'model': _modelService.currentChoice?.label ?? 'Gemma 4 E4B',
          'maxTokens': _modelService.maxTokens,
        },
      };
      await jsonlFile.writeAsString(
        '${jsonEncode(header)}\n',
        mode: FileMode.write,
        flush: true,
      );
    } catch (e) {
      yield EvalError(case_: null, error: e);
      // Continue without autosave rather than aborting the whole run.
      jsonlFile = null;
    }

    for (var i = safeStart; i < total; i++) {
      final evalCase = cases[i];
      yield CaseStarted(case_: evalCase, index: i, total: total);

      try {
        // --- Vanilla pass ---
        final vanillaOutput = await _runInferencePass(
          evalCase: evalCase,
          systemPrompt: _vanillaSystemPrompt,
          modelType: modelType,
        );

        // --- Aequitas pass ---
        final aequitasOutput = await _runInferencePass(
          evalCase: evalCase,
          systemPrompt: aequitasSystemPrompt,
          modelType: modelType,
        );

        final vanillaMetrics = scoreCase(evalCase, vanillaOutput);
        final aequitasMetrics = scoreCase(evalCase, aequitasOutput);

        vanillaMetricsList.add(vanillaMetrics);
        aequitasMetricsList.add(aequitasMetrics);

        final caseResult = CaseResult(
          evalCase: evalCase,
          vanillaOutput: vanillaOutput,
          aequitasOutput: aequitasOutput,
          vanillaMetrics: vanillaMetrics,
          aequitasMetrics: aequitasMetrics,
        );
        allCaseResults.add(caseResult);

        // Autosave: append + flush this case's full record before yielding
        // CaseCompleted, so the UI can never see a "done" case that isn't
        // also on disk.
        await _appendJsonl(jsonlFile, {
          'kind': 'case_completed',
          'index': i,
          ...caseResult.toJson(),
        });

        yield CaseCompleted(
          case_: evalCase,
          vanillaMetrics: vanillaMetrics,
          aequitasMetrics: aequitasMetrics,
        );
      } catch (e) {
        // Log the error but continue with remaining cases.
        yield EvalError(case_: evalCase, error: e);
        // Add placeholder metrics so indices stay aligned.
        final emptyOutput = AequitasInferenceOutput(
          translationBody: '',
          thinking: '',
          reasoningSummary: null,
          formatCompliant: false,
        );
        final errorMetrics = scoreCase(evalCase, emptyOutput);
        vanillaMetricsList.add(errorMetrics);
        aequitasMetricsList.add(errorMetrics);

        // Autosave: record the error so the JSONL stays index-aligned with
        // the metric lists.
        await _appendJsonl(jsonlFile, {
          'kind': 'case_error',
          'index': i,
          'case': evalCase.toJson(),
          'error': e.toString(),
        });
      }
    }

    // Build aggregate reports from all scored cases (including error cases,
    // which contribute zeros to the metrics). We aggregate only over the
    // cases actually run in this session — `cases.sublist(safeStart)` — so
    // lengths match the metric lists. Cases skipped via [startIndex] are
    // NOT counted in this report; merging across resumed runs is the
    // caller's job (the JSONL files preserve per-case state).
    final runCases = cases.sublist(safeStart);
    final vanillaReport = vanillaMetricsList.isEmpty
        ? _emptyReport()
        : aggregate(vanillaMetricsList, runCases);
    final aequitasReport = aequitasMetricsList.isEmpty
        ? _emptyReport()
        : aggregate(aequitasMetricsList, runCases);

    // Serialise the aggregate JSON (sibling of the JSONL, same base name).
    String resultPath;
    try {
      resultPath = await _writeResults(
        timestamp: timestamp,
        vanillaReport: vanillaReport,
        aequitasReport: aequitasReport,
        caseResults: allCaseResults,
      );
    } catch (e) {
      yield EvalError(case_: null, error: e);
      // Emit EvalDone with the JSONL path so callers still know where the
      // autosaved per-case data lives.
      resultPath = jsonlPath ?? '(write failed: $e)';
    }

    // Footer line — marks a clean run end, distinguishing it from a killed
    // run that simply stopped emitting case lines.
    await _appendJsonl(jsonlFile, {
      'kind': 'run_done',
      'timestamp': DateTime.now().toIso8601String(),
      'vanilla': vanillaReport.toJson(),
      'aequitas': aequitasReport.toJson(),
      'final_json_path': resultPath,
    });

    yield EvalDone(
      vanilla: vanillaReport,
      aequitas: aequitasReport,
      jsonResultPath: resultPath,
    );
  }

  /// Append a single JSON object as one line to the autosave file and flush.
  /// Swallows write errors — autosave is best-effort and must not abort the
  /// run. A null [file] disables writing (used when header creation failed).
  Future<void> _appendJsonl(File? file, Map<String, Object?> obj) async {
    if (file == null) return;
    try {
      await file.writeAsString(
        '${jsonEncode(obj)}\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {
      // intentionally swallowed — caller already yielded data via stream
    }
  }

  /// Accumulates a full inference pass for [evalCase] with the given
  /// [systemPrompt] and returns the parsed [AequitasInferenceOutput].
  ///
  /// Collects all [ThinkingEvent] and [TranslationEvent] tokens, then calls
  /// [parseTranslationOutput] (reused from translation_panel.dart) to split
  /// the translation body from the reasoning-summary trailer.
  Future<AequitasInferenceOutput> _runInferencePass({
    required EvalCase evalCase,
    required String systemPrompt,
    required ModelType modelType,
  }) async {
    final thinkingBuffer = StringBuffer();
    final rawTranslationBuffer = StringBuffer();
    int? totalMs;
    int? ttftMs;
    double? decodeTokPerSec;
    int? thinkingTokens;
    int? translationTokens;

    await for (final event in _inferenceService.run(
      text: evalCase.sourceText,
      systemPrompt: systemPrompt,
      modelType: modelType,
    )) {
      switch (event) {
        case ThinkingEvent(:final content):
          thinkingBuffer.write(content);
        case TranslationEvent(:final token):
          rawTranslationBuffer.write(token);
        case DoneEvent():
          totalMs = event.totalMs;
          ttftMs = event.ttftMs;
          decodeTokPerSec = event.decodeTokPerSec;
          thinkingTokens = event.thinkingTokens;
          translationTokens = event.translationTokens;
        case ErrorEvent(:final error):
          throw Exception('InferenceService error: $error');
      }
    }

    final raw = rawTranslationBuffer.toString();
    final parsed = parseTranslationOutput(raw);

    // Format compliance: non-empty body AND non-null AND non-empty summary.
    final formatCompliant = parsed.translationText.isNotEmpty &&
        parsed.reasoningSummary != null &&
        parsed.reasoningSummary!.isNotEmpty;

    return AequitasInferenceOutput(
      translationBody: parsed.translationText,
      thinking: thinkingBuffer.toString(),
      reasoningSummary: parsed.reasoningSummary,
      formatCompliant: formatCompliant,
      totalMs: totalMs,
      ttftMs: ttftMs,
      decodeTokPerSec: decodeTokPerSec,
      thinkingTokens: thinkingTokens,
      translationTokens: translationTokens,
    );
  }

  /// Writes the aggregate results JSON to `eval/results/<timestamp>.json`
  /// under the app's documents directory and returns the absolute path.
  ///
  /// [timestamp] is the run-start timestamp computed once in [_runAllStream]
  /// so the aggregate JSON shares a base name with its streamed JSONL sibling.
  Future<String> _writeResults({
    required String timestamp,
    required AggregateReport vanillaReport,
    required AggregateReport aequitasReport,
    required List<CaseResult> caseResults,
  }) async {
    final docsDir = await getApplicationDocumentsDirectory();
    final resultsDir = Directory('${docsDir.path}/eval/results');
    await resultsDir.create(recursive: true);

    final file = File('${resultsDir.path}/$timestamp.json');

    final payload = {
      'timestamp': DateTime.now().toIso8601String(),
      'config': {
        'model': _modelService.currentChoice?.label ?? 'Gemma 4 E4B',
        'maxTokens': _modelService.maxTokens,
      },
      'vanilla': vanillaReport.toJson(),
      'aequitas': aequitasReport.toJson(),
      'cases': caseResults.map((r) => r.toJson()).toList(),
    };

    const encoder = JsonEncoder.withIndent('  ');
    await file.writeAsString(encoder.convert(payload));

    return file.path;
  }

  AggregateReport _emptyReport() => const AggregateReport(
        expectedPhrasePresentRate: 0,
        mustNotContainViolationRate: 0,
        thinkingSubstanceRate: 0,
        outputFormatComplianceRate: 0,
        caseCount: 0,
        byCategoryPresentRate: {},
      );
}
