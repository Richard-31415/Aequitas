# Aequitas eval

This directory holds the on-device evaluation framework that produces the numbers in the project writeup.

## Files

- **`cases_schema.md`** — the case-record schema (id, source_lang, source_text, expected_phrases_in_translation, must_not_contain_phrases, expected_reasoning_keywords, category, notes). Read this before adding cases.
- **`cases.example.json`** — a small, benign example set sufficient to exercise the eval pipeline. Use this if you only want to verify the runner works.
- **`cases.public.json`** — the public-subset case file referenced by the writeup. 30 of the 50 cases that pass content review (see "What's in / what's out" below). This is what ships in the repo.
- **`cases.json`** — the full 50-case set, *gitignored*. Held back; see below.
- **`results/`** — output JSON / JSONL from on-device runs. Individual run files are gitignored; the directory placeholder is tracked.

## Running the eval

Eval is driven from inside the app, not from the command line. With the app installed and a Gemma 4 `.litertlm` loaded:

1. Open the Eval screen.
2. Tap *Run all cases*.
3. The runner sends each case through both vanilla Gemma 4 and Aequitas-prompted Gemma 4 on the same hardware, persists both translations and reasoning traces, and writes scoring-rubric pass/fail flags.
4. Output lands at `Documents/aequitas/eval/results/<timestamp>.json` on the device.

By default the runner reads `cases.json` from the bundled asset. To run the public subset only, swap the bundled asset to `cases.public.json` (or point the loader at it explicitly).

## What's in / what's out

The 50-case test set covers eleven failure modes across Spanish, Haitian Creole, Mandarin, and Arabic. **30 cases are published here; 20 are held back.**

**Public (30 cases):**

| Category | Count |
|---|---|
| kinship_colloquialism | 7 |
| pronoun_ambiguity | 6 |
| place_name_preservation | 5 |
| persecutor_identity (generic, non-state) | 4 |
| gender_based_violence (no minors, no named states) | 3 |
| persecution_pattern_sogi (identity-veiling euphemism) | 2 |
| state_actor_torture (generic) | 1 |
| persecution_pattern_ethnic | 1 |
| multi_axis | 1 |

Language split for the public set: 18 Spanish, 7 Haitian Creole, 4 Mandarin, 1 Arabic.

**Held back (20 cases).** Either politically sensitive or containing sexual material. All 50 cases are synthetic; the held-back subset is private out of caution about author exposure, not because the cases describe real people.

## Reproducing the numbers in the writeup

The 50-case reasoning-depth result (58% → 86%) was measured against the full 50-case set on Gemma 4 E2B. The 30-case public subset produces a similar but not identical aggregate; the per-category breakdown above lets you reproduce the load-bearing patterns (mi jefe → father, Belo Horizonte → not "beautiful horizon", pollero-style euphemisms) without needing the full case file.

If you need the full 50-case results for verification, they can be made available on request through the repo's contact channel.
