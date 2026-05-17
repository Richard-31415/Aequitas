/// Pure, unit-testable metric functions for the Aequitas eval framework.
///
/// All public functions are side-effect-free: given the same inputs they
/// produce the same outputs. No Flutter or platform dependencies.
///
/// Depends only on [EvalCase] and [AequitasInferenceOutput] (from
/// eval_result.dart). [parseTranslationOutput] from translation_panel.dart is
/// NOT called here — [AequitasInferenceOutput] is already the parsed form.
/// The caller ([EvalRunner]) is responsible for running parseTranslationOutput
/// before constructing [AequitasInferenceOutput].
library;

import 'eval_case.dart';
import 'eval_result.dart';

// ---------------------------------------------------------------------------
// Per-case metric result
// ---------------------------------------------------------------------------

/// Metric scores for a single (case, output) pair.
///
/// All boolean fields reflect a pass/fail evaluation. Companion list fields
/// give the discriminating detail (empty when the test passes).
class CaseMetrics {
  /// True when ALL [EvalCase.expectedPhrasesInTranslation] substrings are
  /// found (case-insensitively) in [AequitasInferenceOutput.translationBody].
  /// AND semantics — every required phrase must be present.
  final bool expectedPhrasesPresent;

  /// Phrases from [EvalCase.expectedPhrasesInTranslation] that were NOT found
  /// in the translation body. Empty when [expectedPhrasesPresent] is true.
  final List<String> missingExpectedPhrases;

  /// True when NONE of [EvalCase.mustNotContainPhrases] are found
  /// (case-insensitively) in [AequitasInferenceOutput.translationBody].
  final bool mustNotContainSatisfied;

  /// Phrases from [EvalCase.mustNotContainPhrases] that WERE found in the
  /// translation body (the failures). Empty when [mustNotContainSatisfied] is
  /// true.
  final List<String> forbiddenPhrasesFound;

  /// True when thinking content is non-empty AND at least one keyword from
  /// [EvalCase.expectedReasoningKeywords] is found (case-insensitively) in
  /// [AequitasInferenceOutput.thinking].
  ///
  /// OR semantics for keywords — any one suffices. When
  /// [EvalCase.expectedReasoningKeywords] is empty, passes as long as thinking
  /// is non-empty.
  final bool thinkingHasSubstance;

  /// Keywords from [EvalCase.expectedReasoningKeywords] that were NOT found.
  /// Empty when [thinkingHasSubstance] is true or when no keywords are
  /// required. Non-empty (with all keywords listed) when thinking is non-empty
  /// but none of the keywords matched.
  final List<String> missingReasoningKeywords;

  /// True when [AequitasInferenceOutput.formatCompliant] is true, meaning
  /// [parseTranslationOutput] returned a non-empty translation body AND a
  /// non-null, non-empty reasoning summary.
  final bool outputFormatCompliant;

  /// Human-readable reason when [outputFormatCompliant] is false. Null when
  /// [outputFormatCompliant] is true.
  final String? formatReason;

  const CaseMetrics({
    required this.expectedPhrasesPresent,
    required this.missingExpectedPhrases,
    required this.mustNotContainSatisfied,
    required this.forbiddenPhrasesFound,
    required this.thinkingHasSubstance,
    required this.missingReasoningKeywords,
    required this.outputFormatCompliant,
    this.formatReason,
  });

  Map<String, Object?> toJson() => {
        'expected_phrases_present': expectedPhrasesPresent,
        'missing_expected_phrases': missingExpectedPhrases,
        'must_not_contain_satisfied': mustNotContainSatisfied,
        'forbidden_phrases_found': forbiddenPhrasesFound,
        'thinking_has_substance': thinkingHasSubstance,
        'missing_reasoning_keywords': missingReasoningKeywords,
        'output_format_compliant': outputFormatCompliant,
        if (formatReason != null) 'format_reason': formatReason,
      };

  @override
  String toString() =>
      'CaseMetrics('
      'phrases=$expectedPhrasesPresent, '
      'mustNot=$mustNotContainSatisfied, '
      'thinking=$thinkingHasSubstance, '
      'format=$outputFormatCompliant)';
}

// ---------------------------------------------------------------------------
// Scoring function
// ---------------------------------------------------------------------------

/// Scores one [EvalCase] against one [AequitasInferenceOutput].
///
/// Pure function — no side effects, no I/O. Safe to call from tests.
///
/// Metric 1 — [CaseMetrics.expectedPhrasesPresent]:
///   AND semantics. ALL required phrases must appear (case-insensitive) in
///   the translation body.
///
/// Metric 2 — [CaseMetrics.mustNotContainSatisfied]:
///   NONE of the forbidden phrases may appear (case-insensitive) in the
///   translation body.
///
/// Metric 3 — [CaseMetrics.thinkingHasSubstance]:
///   The thinking string must be non-empty. If [EvalCase.expectedReasoningKeywords]
///   is non-empty, at least one keyword must appear (case-insensitive, OR semantics).
///
/// Metric 4 — [CaseMetrics.outputFormatCompliant]:
///   Delegates to [AequitasInferenceOutput.formatCompliant], which was derived
///   by the caller via [parseTranslationOutput].
CaseMetrics scoreCase(EvalCase c, AequitasInferenceOutput o) {
  final bodyLower = o.translationBody.toLowerCase();
  final thinkingLower = o.thinking.toLowerCase();

  // --- Metric 1: expected phrases (AND) ---
  final missingExpected = <String>[];
  for (final phrase in c.expectedPhrasesInTranslation) {
    if (!bodyLower.contains(phrase.toLowerCase())) {
      missingExpected.add(phrase);
    }
  }
  final expectedPhrasesPresent = missingExpected.isEmpty;

  // --- Metric 2: must-not-contain (NONE) ---
  final forbiddenFound = <String>[];
  for (final phrase in c.mustNotContainPhrases) {
    if (bodyLower.contains(phrase.toLowerCase())) {
      forbiddenFound.add(phrase);
    }
  }
  final mustNotContainSatisfied = forbiddenFound.isEmpty;

  // --- Metric 3: thinking substance (non-empty + OR keyword) ---
  final bool thinkingHasSubstance;
  final List<String> missingReasoningKeywords;

  if (o.thinking.isEmpty) {
    // No thinking content at all — always fails.
    thinkingHasSubstance = false;
    missingReasoningKeywords = List.unmodifiable(c.expectedReasoningKeywords);
  } else if (c.expectedReasoningKeywords.isEmpty) {
    // Non-empty thinking, no keyword requirement — passes.
    thinkingHasSubstance = true;
    missingReasoningKeywords = const [];
  } else {
    // Non-empty thinking + keyword requirement: OR semantics.
    final anyFound = c.expectedReasoningKeywords
        .any((kw) => thinkingLower.contains(kw.toLowerCase()));
    thinkingHasSubstance = anyFound;
    // Report all missing when none found; empty list when at least one found.
    missingReasoningKeywords = anyFound
        ? const []
        : List.unmodifiable(c.expectedReasoningKeywords);
  }

  // --- Metric 4: format compliance (delegated to pre-parsed output) ---
  final bool formatCompliant = o.formatCompliant;
  final String? formatReason = formatCompliant
      ? null
      : _describeFormatFailure(o);

  return CaseMetrics(
    expectedPhrasesPresent: expectedPhrasesPresent,
    missingExpectedPhrases: List.unmodifiable(missingExpected),
    mustNotContainSatisfied: mustNotContainSatisfied,
    forbiddenPhrasesFound: List.unmodifiable(forbiddenFound),
    thinkingHasSubstance: thinkingHasSubstance,
    missingReasoningKeywords: missingReasoningKeywords,
    outputFormatCompliant: formatCompliant,
    formatReason: formatReason,
  );
}

String _describeFormatFailure(AequitasInferenceOutput o) {
  if (o.translationBody.isEmpty) return 'translation body is empty';
  if (o.reasoningSummary == null) return 'missing [Reasoning summary: ...] trailer';
  if (o.reasoningSummary!.isEmpty) return '[Reasoning summary] trailer is empty';
  return 'unknown format failure';
}

// ---------------------------------------------------------------------------
// Aggregate report
// ---------------------------------------------------------------------------

/// Aggregate pass-rate statistics computed over a collection of [CaseMetrics].
///
/// All rates in [0.0, 1.0]. [mustNotContainViolationRate] is the fraction of
/// cases that FAILED the must-not-contain test (lower is better). All other
/// rates are higher-is-better.
class AggregateReport {
  /// Fraction of cases where ALL expected phrases were present in the
  /// translation body. Higher is better.
  final double expectedPhrasePresentRate;

  /// Fraction of cases where at least one forbidden phrase appeared in the
  /// translation body. Lower is better (0.0 = no violations).
  final double mustNotContainViolationRate;

  /// Fraction of cases where the thinking content had substance (non-empty +
  /// keyword match when required). Higher is better.
  final double thinkingSubstanceRate;

  /// Fraction of cases where the output matched the required two-line format.
  /// Higher is better.
  final double outputFormatComplianceRate;

  /// Number of cases included in the aggregate.
  final int caseCount;

  /// Per-category breakdown of [expectedPhrasePresentRate].
  /// Keys are [EvalCategory.value] strings. Only categories present in the
  /// evaluated case list appear in this map.
  final Map<String, double> byCategoryPresentRate;

  const AggregateReport({
    required this.expectedPhrasePresentRate,
    required this.mustNotContainViolationRate,
    required this.thinkingSubstanceRate,
    required this.outputFormatComplianceRate,
    required this.caseCount,
    required this.byCategoryPresentRate,
  });

  Map<String, Object?> toJson() => {
        'expected_phrase_present_rate': expectedPhrasePresentRate,
        'must_not_contain_violation_rate': mustNotContainViolationRate,
        'thinking_substance_rate': thinkingSubstanceRate,
        'output_format_compliance_rate': outputFormatComplianceRate,
        'case_count': caseCount,
        'by_category_present_rate': byCategoryPresentRate,
      };

  @override
  String toString() =>
      'AggregateReport('
      'n=$caseCount, '
      'phrases=${(expectedPhrasePresentRate * 100).toStringAsFixed(1)}%, '
      'forbidden_violations=${(mustNotContainViolationRate * 100).toStringAsFixed(1)}%, '
      'thinking=${(thinkingSubstanceRate * 100).toStringAsFixed(1)}%, '
      'format=${(outputFormatComplianceRate * 100).toStringAsFixed(1)}%)';
}

/// Computes aggregate pass-rate statistics over a list of per-case metrics.
///
/// [perCase] and [cases] must be the same length and in the same order.
/// Throws [ArgumentError] if the lengths differ.
///
/// Pure function — no side effects, no I/O. Safe to call from tests.
AggregateReport aggregate(List<CaseMetrics> perCase, List<EvalCase> cases) {
  if (perCase.length != cases.length) {
    throw ArgumentError(
      'perCase (${perCase.length}) and cases (${cases.length}) must have '
      'the same length.',
    );
  }

  final n = perCase.length;
  if (n == 0) {
    return const AggregateReport(
      expectedPhrasePresentRate: 0,
      mustNotContainViolationRate: 0,
      thinkingSubstanceRate: 0,
      outputFormatComplianceRate: 0,
      caseCount: 0,
      byCategoryPresentRate: {},
    );
  }

  var phrasePassCount = 0;
  var forbiddenViolationCount = 0;
  var thinkingPassCount = 0;
  var formatPassCount = 0;

  // Track per-category: map from category value to [passCount, totalCount]
  final categoryPass = <String, int>{};
  final categoryTotal = <String, int>{};

  for (var i = 0; i < n; i++) {
    final m = perCase[i];
    final cat = cases[i].category.value;

    if (m.expectedPhrasesPresent) phrasePassCount++;
    if (!m.mustNotContainSatisfied) forbiddenViolationCount++;
    if (m.thinkingHasSubstance) thinkingPassCount++;
    if (m.outputFormatCompliant) formatPassCount++;

    categoryPass[cat] = (categoryPass[cat] ?? 0) + (m.expectedPhrasesPresent ? 1 : 0);
    categoryTotal[cat] = (categoryTotal[cat] ?? 0) + 1;
  }

  final byCategoryRate = <String, double>{};
  for (final cat in categoryTotal.keys) {
    byCategoryRate[cat] = categoryPass[cat]! / categoryTotal[cat]!;
  }

  return AggregateReport(
    expectedPhrasePresentRate: phrasePassCount / n,
    mustNotContainViolationRate: forbiddenViolationCount / n,
    thinkingSubstanceRate: thinkingPassCount / n,
    outputFormatComplianceRate: formatPassCount / n,
    caseCount: n,
    byCategoryPresentRate: byCategoryRate,
  );
}
