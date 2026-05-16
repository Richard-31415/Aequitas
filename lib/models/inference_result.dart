/// Typed events emitted by [InferenceService.run].
///
/// Callers switch on the concrete subtype to route events to the correct
/// UI panel:
///
/// ```dart
/// stream.listen((event) {
///   switch (event) {
///     case ThinkingEvent(:final content): updateThinkingPanel(content);
///     case TranslationEvent(:final token): appendToTranslation(token);
///     case DoneEvent(:final totalMs): showStats(totalMs);
///     case ErrorEvent(:final error): showError(error);
///   }
/// });
/// ```
sealed class InferenceEvent {}

/// A chunk of the model's chain-of-thought monologue, routed from the
/// `<|channel>thought\n...<channel|>` blocks by [ModelThinkingFilter].
class ThinkingEvent extends InferenceEvent {
  /// Partial content from the thinking stream. Accumulate across events for
  /// the full monologue.
  final String content;

  ThinkingEvent(this.content);

  @override
  String toString() => 'ThinkingEvent(${content.length} chars)';
}

/// A decoded token from the final translation output (everything outside
/// the thinking blocks).
class TranslationEvent extends InferenceEvent {
  /// A single decoded token. Accumulate across events for the full translation.
  final String token;

  TranslationEvent(this.token);

  @override
  String toString() => 'TranslationEvent("$token")';
}

/// Emitted once when the stream completes successfully.
class DoneEvent extends InferenceEvent {
  /// Wall-clock ms from the first call to [InferenceService.run] until the
  /// stream's [onDone] fired.
  final int totalMs;

  /// Ms from stream subscription to the first event (thinking or translation).
  /// Null if no events were emitted.
  final int? ttftMs;

  /// Decode throughput in tokens per second, computed over all non-first
  /// tokens. Null if fewer than 2 total tokens.
  final double? decodeTokPerSec;

  /// Total token events (thinking + translation) emitted during the run.
  final int totalTokens;

  /// Number of [ThinkingEvent] tokens emitted during the run.
  final int thinkingTokens;

  /// Number of [TranslationEvent] tokens emitted during the run.
  final int translationTokens;

  DoneEvent({
    required this.totalMs,
    this.ttftMs,
    this.decodeTokPerSec,
    required this.totalTokens,
    required this.thinkingTokens,
    required this.translationTokens,
  });

  @override
  String toString() =>
      'DoneEvent(totalMs=$totalMs, ttft=$ttftMs, '
      '${decodeTokPerSec?.toStringAsFixed(1)} tok/s, tokens=$totalTokens, '
      'thinking=$thinkingTokens, translation=$translationTokens)';
}

/// Emitted instead of throwing when the inference pipeline encounters an error.
/// Block 1.3 screens should display this to the user rather than crashing.
class ErrorEvent extends InferenceEvent {
  final Object error;
  final StackTrace? stackTrace;

  ErrorEvent(this.error, [this.stackTrace]);

  @override
  String toString() => 'ErrorEvent($error)';
}
