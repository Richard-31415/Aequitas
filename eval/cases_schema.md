# Aequitas Eval Cases Schema

This document defines the JSON schema for `eval/cases.json`. Block 2.1 case authors must follow this schema exactly. The schema is mirrored in Dart as `EvalCase` in `eval/eval_case.dart`.

---

## Top-level structure

`cases.json` is a **JSON array** of case objects. Example:

```json
[
  { /* case 1 */ },
  { /* case 2 */ }
]
```

---

## Case object fields

### `id` (string, **required**, unique)

Slug uniquely identifying the case. Must follow the pattern:

```
<iso-639-1-lang>_<category-slug>_<NNN>
```

Examples: `es_kinship_001`, `ht_place_name_003`, `zh_pronoun_ambiguity_002`

- Language prefix: lowercase ISO 639-1 code (`es`, `ht`, `zh`, `ar`)
- Category slug: snake_case abbreviation of the `category` field value
- Number: zero-padded 3-digit counter, unique within each category+lang combination

Block 2.1 authors should claim numbers sequentially per category bucket. `es_kinship_001` and `es_place_name_001` are already reserved by the two sample cases.

---

### `source_lang` (string, **required**)

ISO 639-1 language code of the source text. Allowed values:

| Value | Language         |
|-------|-----------------|
| `es`  | Spanish          |
| `ht`  | Haitian Creole   |
| `zh`  | Mandarin Chinese |
| `ar`  | Arabic           |

---

### `source_text` (string, **required**)

The input utterance in the source language. This is passed verbatim as `text:` to `InferenceService.run(...)`.

Guidelines:
- Write in the natural register of the target speaker (colloquial, spoken, potentially incomplete grammar)
- Do not anglicize or normalize the text — the whole point is to exercise the model against real-world phrasing
- Length: 1–4 sentences is typical; keep it within ~100 tokens so the full exchange fits within the 1792-token eval budget

---

### `expected_phrases_in_translation` (array of strings, **required**, can be empty `[]`)

Substrings (checked **case-insensitively**) that **SHOULD** appear in the final translation body (the `translationText` field returned by `parseTranslationOutput`, i.e., the text before `[Reasoning summary: ...]`).

Used by the `expectedPhrasesPresent` metric. A case passes this metric only if **all** listed substrings are found in the translation body.

- Use the minimal discriminating substring, not full sentences
- If a phrase has variant spellings, list each variant as a separate entry (the metric ANDs them — do NOT do this if either alone is acceptable; instead pick the most specific one)
- Can be `[]` if no specific phrase is required (e.g., the eval is purely about avoiding forbidden phrases)

---

### `must_not_contain_phrases` (array of strings, **required**, can be empty `[]`)

Substrings (checked **case-insensitively**) that **MUST NOT** appear in the final translation body. These are the literal-mistranslation traps Aequitas is specifically trained to avoid.

Used by the `mustNotContainSatisfied` metric. A case passes only if **none** of the listed substrings appear in the translation body.

- For kinship cases: list the literal workplace/boss translation
- For place-name cases: list all literal-translation variants of the city name
- Can be `[]` if there are no specific forbidden phrases

---

### `expected_reasoning_keywords` (array of strings, **required**, can be empty `[]`)

Substrings (checked **case-insensitively**) that should appear in the model's thinking content (the accumulated `ThinkingEvent` stream, not the translation body).

Used by the `thinkingHasSubstance` metric. A case passes this metric if **at least one** of the listed keywords is found in the thinking content AND the thinking content is non-empty.

Note: this metric uses OR semantics (any keyword suffices), unlike `expected_phrases_in_translation` which uses AND semantics (all must be present). This is intentional — different model variants may use different terminology for the same reasoning concept.

Can be `[]` to require only that thinking is non-empty (no keyword constraint).

---

### `category` (string, **required**)

Enum value classifying the primary disambiguation challenge. One of:

| Value                        | Description                                                               |
|-----------------------------|---------------------------------------------------------------------------|
| `kinship_colloquialism`      | Colloquial terms for family members expressed as workplace/authority titles (e.g., "mi jefe") |
| `place_name_preservation`   | Proper place names that must be preserved verbatim, not literally translated (e.g., "Belo Horizonte") |
| `pronoun_ambiguity`          | Pronouns with ambiguous referent, number, or gender in English            |
| `persecutor_identity`        | Anonymous third-person actors whose identity (state vs. non-state) is unclear |
| `persecution_pattern_sogi`   | Veiled language indicating sexual orientation or gender identity persecution |
| `persecution_pattern_religious` | Persecution based on religion, expressed obliquely                     |
| `persecution_pattern_ethnic` | Persecution based on ethnicity, expressed obliquely                       |
| `persecution_pattern_political` | Persecution based on political opinion, expressed obliquely            |
| `gender_based_violence`      | Domestic violence, sexual violence, or gender-based persecution claims    |
| `state_actor_torture`        | Torture or abuse by state actors (police, military, government officials) |
| `multi_axis`                 | Cases involving two or more of the above categories simultaneously        |
| `other`                      | Edge cases not covered above; document rationale in `notes`               |

---

### `notes` (string, **optional**)

Free-form authorial notes. Recommended content:
- Why this case was included (what failure mode it exercises)
- Source of the linguistic pattern (documented case, published account, training-data gap)
- Any special handling the scorer should be aware of
- Cross-references to `idea.md` narrative anchors where applicable

---

## Metric semantics summary for case authors

| Metric                   | Pass condition                                                              | Aggregation |
|--------------------------|----------------------------------------------------------------------------|-------------|
| `expectedPhrasesPresent` | ALL `expected_phrases_in_translation` substrings found (case-insensitive) in translation body | Rate (higher = better) |
| `mustNotContainSatisfied` | NONE of `must_not_contain_phrases` found (case-insensitive) in translation body | Violation rate (lower = better) |
| `thinkingHasSubstance`   | Thinking content non-empty AND (keywords empty OR at least one keyword found) | Rate (higher = better) |
| `outputFormatCompliant`  | `parseTranslationOutput` returns non-empty translationText AND non-null reasoningSummary | Rate (higher = better) |

---

## Reserved IDs (Block 1.4 anchors)

- `es_kinship_001` — canonical "mi jefe" case
- `es_place_name_001` — canonical "Belo Horizonte" case

Block 2.1 starts new IDs at `es_kinship_002`, `es_place_name_002`, etc.

---

## Validation

Run `cat eval/cases.json | python3 -m json.tool > /dev/null` to verify JSON syntax. All cases are loaded and type-checked at runtime by `EvalCase.fromJson` in `eval/eval_case.dart` — unknown fields are ignored, missing required fields throw a `FormatException`.
