/// Dart representation of a single eval case from [eval/cases.json].
///
/// The schema is documented in [eval/cases_schema.md]. Block 2.1 case authors
/// add entries to cases.json; this class loads and type-checks them at runtime.
///
/// Field semantics are intentionally minimal — the metric functions in
/// [eval/metrics.dart] define how each field is evaluated against model output.
class EvalCase {
  /// Unique slug identifying the case. Format: `<lang>_<category>_<NNN>`.
  /// e.g. `es_kinship_001`.
  final String id;

  /// ISO 639-1 source language code. One of: `es`, `ht`, `zh`, `ar`.
  final String sourceLang;

  /// Input utterance in the source language, passed verbatim to inference.
  final String sourceText;

  /// Substrings (checked case-insensitively) that SHOULD appear in the final
  /// translation body. Metric uses AND semantics — all must be present to pass.
  final List<String> expectedPhrasesInTranslation;

  /// Substrings (checked case-insensitively) that MUST NOT appear in the final
  /// translation body. These are literal-mistranslation traps.
  final List<String> mustNotContainPhrases;

  /// Substrings (checked case-insensitively) that should appear in the thinking
  /// content. Metric uses OR semantics — at least one must be present to pass.
  /// An empty list requires only that thinking content is non-empty.
  final List<String> expectedReasoningKeywords;

  /// Primary disambiguation category for this case. One of the values
  /// enumerated in [EvalCategory].
  final EvalCategory category;

  /// Optional free-form authorial notes documenting the case rationale.
  final String? notes;

  const EvalCase({
    required this.id,
    required this.sourceLang,
    required this.sourceText,
    required this.expectedPhrasesInTranslation,
    required this.mustNotContainPhrases,
    required this.expectedReasoningKeywords,
    required this.category,
    this.notes,
  });

  /// Deserialises a case from the JSON object shape defined in cases_schema.md.
  ///
  /// Throws [FormatException] if any required field is missing or has the
  /// wrong type. Unknown fields are silently ignored.
  factory EvalCase.fromJson(Map<String, Object?> json) {
    String req(String key) {
      final v = json[key];
      if (v == null) throw FormatException('EvalCase: missing required field "$key"');
      if (v is! String) throw FormatException('EvalCase: field "$key" must be a string, got ${v.runtimeType}');
      if (v.isEmpty) throw FormatException('EvalCase: field "$key" must not be empty');
      return v;
    }

    List<String> strList(String key) {
      final v = json[key];
      if (v == null) throw FormatException('EvalCase: missing required field "$key"');
      if (v is! List) throw FormatException('EvalCase: field "$key" must be an array, got ${v.runtimeType}');
      return v.map((e) {
        if (e is! String) throw FormatException('EvalCase: items in "$key" must be strings');
        return e;
      }).toList();
    }

    return EvalCase(
      id: req('id'),
      sourceLang: req('source_lang'),
      sourceText: req('source_text'),
      expectedPhrasesInTranslation: strList('expected_phrases_in_translation'),
      mustNotContainPhrases: strList('must_not_contain_phrases'),
      expectedReasoningKeywords: strList('expected_reasoning_keywords'),
      category: EvalCategory.fromJson(req('category')),
      notes: json['notes'] as String?,
    );
  }

  /// Serialises the case back to a JSON-compatible map.
  Map<String, Object?> toJson() => {
        'id': id,
        'source_lang': sourceLang,
        'source_text': sourceText,
        'expected_phrases_in_translation': expectedPhrasesInTranslation,
        'must_not_contain_phrases': mustNotContainPhrases,
        'expected_reasoning_keywords': expectedReasoningKeywords,
        'category': category.value,
        if (notes != null) 'notes': notes,
      };

  @override
  String toString() => 'EvalCase(id: $id, lang: $sourceLang, category: ${category.value})';
}

/// Allowed category values for [EvalCase.category].
///
/// Each value maps to the snake_case string stored in cases.json.
enum EvalCategory {
  kinshipColloquialism('kinship_colloquialism'),
  placeNamePreservation('place_name_preservation'),
  pronounAmbiguity('pronoun_ambiguity'),
  persecutorIdentity('persecutor_identity'),
  persecutionPatternSogi('persecution_pattern_sogi'),
  persecutionPatternReligious('persecution_pattern_religious'),
  persecutionPatternEthnic('persecution_pattern_ethnic'),
  persecutionPatternPolitical('persecution_pattern_political'),
  genderBasedViolence('gender_based_violence'),
  stateActorTorture('state_actor_torture'),
  multiAxis('multi_axis'),
  other('other');

  const EvalCategory(this.value);

  /// The snake_case string stored in cases.json.
  final String value;

  /// Deserialises from the JSON string value.
  ///
  /// Throws [FormatException] for unrecognised values to catch typos early.
  static EvalCategory fromJson(String raw) {
    for (final c in values) {
      if (c.value == raw) return c;
    }
    final valid = values.map((c) => '"${c.value}"').join(', ');
    throw FormatException('EvalCase: unknown category "$raw". Valid values: $valid');
  }
}
