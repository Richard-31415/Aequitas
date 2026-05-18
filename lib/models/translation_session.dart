/// Persisted record of one completed translation session.
///
/// Sessions are written by [SessionStore] (one JSON object per line in
/// `sessions.jsonl` in the app's documents directory) so they can be
/// reviewed later from the History screen — and so a lawyer or advocate
/// can audit exactly what the model saw, reasoned about, and produced.
///
/// Raw audio bytes are **not** persisted in v1 — only the metadata
/// (duration, byte count) is kept. Storing the audio blob on every
/// inference would balloon disk usage and isn't needed for the legal-
/// review use case (the transcription + reasoning trace is the
/// auditable artifact). If a future version needs the raw audio, add
/// an opt-in flag that writes it to a sibling `audio/<id>.wav` file.
class TranslationSession {
  /// Stable identifier — ISO-8601 millisecond timestamp. Doubles as the
  /// chronological sort key.
  final String id;

  /// When the inference completed (UTC).
  final DateTime timestamp;

  /// `'text'` or `'audio'` — which input mode the user used.
  final String sourceMode;

  /// The text the user typed. Null when [sourceMode] is `'audio'`.
  final String? sourceText;

  /// Duration of the audio clip in seconds. Null when [sourceMode] is `'text'`.
  final double? audioDurationSec;

  /// Raw audio byte count (informational). Null when [sourceMode] is `'text'`.
  final int? audioBytesLength;

  /// Accumulated `<|think|>` content streamed during inference.
  final String thinking;

  /// Final translation body with the `[Reasoning summary: ...]` trailer
  /// stripped (parsed via [parseTranslationOutput]).
  final String translationBody;

  /// Optional one-line summary parsed from the reasoning trailer.
  final String? reasoningSummary;

  // Run statistics — useful for the legal record (proves the inference
  // actually executed on-device with measurable cost) and for spot-checking
  // the model's latency/footprint across sessions.

  final int? ttftMs;
  final int? totalMs;
  final double? decodeTokPerSec;
  final int? totalTokens;
  final int? thinkingTokens;
  final int? translationTokens;

  const TranslationSession({
    required this.id,
    required this.timestamp,
    required this.sourceMode,
    this.sourceText,
    this.audioDurationSec,
    this.audioBytesLength,
    required this.thinking,
    required this.translationBody,
    this.reasoningSummary,
    this.ttftMs,
    this.totalMs,
    this.decodeTokPerSec,
    this.totalTokens,
    this.thinkingTokens,
    this.translationTokens,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'timestamp': timestamp.toUtc().toIso8601String(),
        'source_mode': sourceMode,
        if (sourceText != null) 'source_text': sourceText,
        if (audioDurationSec != null) 'audio_duration_sec': audioDurationSec,
        if (audioBytesLength != null) 'audio_bytes_length': audioBytesLength,
        'thinking': thinking,
        'translation_body': translationBody,
        if (reasoningSummary != null) 'reasoning_summary': reasoningSummary,
        if (ttftMs != null) 'ttft_ms': ttftMs,
        if (totalMs != null) 'total_ms': totalMs,
        if (decodeTokPerSec != null) 'decode_tok_per_sec': decodeTokPerSec,
        if (totalTokens != null) 'total_tokens': totalTokens,
        if (thinkingTokens != null) 'thinking_tokens': thinkingTokens,
        if (translationTokens != null) 'translation_tokens': translationTokens,
      };

  factory TranslationSession.fromJson(Map<String, dynamic> json) {
    return TranslationSession(
      id: json['id'] as String,
      timestamp: DateTime.parse(json['timestamp'] as String),
      sourceMode: json['source_mode'] as String,
      sourceText: json['source_text'] as String?,
      audioDurationSec: (json['audio_duration_sec'] as num?)?.toDouble(),
      audioBytesLength: json['audio_bytes_length'] as int?,
      thinking: (json['thinking'] as String?) ?? '',
      translationBody: (json['translation_body'] as String?) ?? '',
      reasoningSummary: json['reasoning_summary'] as String?,
      ttftMs: json['ttft_ms'] as int?,
      totalMs: json['total_ms'] as int?,
      decodeTokPerSec: (json['decode_tok_per_sec'] as num?)?.toDouble(),
      totalTokens: json['total_tokens'] as int?,
      thinkingTokens: json['thinking_tokens'] as int?,
      translationTokens: json['translation_tokens'] as int?,
    );
  }
}
