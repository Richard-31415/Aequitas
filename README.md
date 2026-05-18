# Aequitas — Justice in Translation

> Offline Gemma 4, reasoning explicitly before every translation — for asylum interviews where mistranslation costs people protection.

Aequitas is an offline, audio-multimodal translation app built for unrepresented asylum seekers and the legal aid clinics that serve them. It runs Gemma 4 entirely on the user's iPhone, deliberates explicitly through a thinking-mode reasoning chain before committing to any English translation, and persists every session as a local JSONL audit trail. The deliberation is the product: when a vanilla translator commits *mi jefe* to "my boss" and turns a family-violence claim into a workplace complaint, Aequitas pauses on the colloquialism, recognizes the kinship register, and writes "my father (described as 'mi jefe')" — preserving the original word in parentheses for the legal record.

This repo is the Flutter iOS proof-of-concept submitted to the Gemma 4 Good hackathon (Digital Equity & Inclusivity + LiteRT tracks).

## Quick start

```bash
git clone https://github.com/Richard-31415/aequitas.git
cd aequitas
flutter pub get
```

1. Download a Gemma 4 E2B `.litertlm` from HuggingFace.
2. Open `ios/Runner.xcworkspace` in Xcode, set your signing team, and deploy to a recent iPhone.
3. In the app, open the Settings dialog (gear icon in the AppBar) and point Model Path at the downloaded `.litertlm`.
4. Turn on Airplane Mode on the device. The in-app airplane-mode badge will turn green.
5. Hit Record and speak.

The submission video walks through the canonical *mi jefe* failure mode and the multi-language eval results: **[YouTube link TBD]**.

## What's inside

| Path | What |
|---|---|
| `lib/main.dart` | App entry point. Reads `HUGGINGFACE_TOKEN` from `--dart-define`. |
| `lib/prompts/system_prompt.dart` | The five-rule Aequitas system prompt + few-shot examples. The single most load-bearing file in the project. |
| `lib/services/inference_service.dart` | LiteRT-LM integration via `flutter_gemma` (which wraps the C API via `dart:ffi`), thinking-channel filter, streaming token plumbing. |
| `lib/services/session_store.dart` | On-device JSONL session persistence (audit log). |
| `lib/services/model_service.dart` | Model loading, HuggingFace download. |
| `lib/services/audio_service.dart` | Microphone capture and Gemma 4 audio-encoder feed. |
| `lib/screens/home_screen.dart` | Main translation UI: source / Transparency Panel / translation / reasoning summary chip. Settings dialog lives here. |
| `lib/screens/history_screen.dart` | Past sessions, replayable. |

## Eval framework

The on-device evaluation runner — which produces the reasoning-depth numbers in the writeup (58% → 86% across 50 cases in Spanish, Haitian Creole, Mandarin, and Arabic) — lives on the **`eval`** branch, not `main`. Production builds don't need to run eval; if you want to reproduce the numbers, check out `eval`:

```bash
git checkout eval
```

The eval branch adds `lib/eval/`, `lib/screens/eval_screen.dart`, and the public case subset at `eval/cases.public.json`. See [`eval/README.md`](https://github.com/Richard-31415/aequitas/tree/eval/eval/README.md) on the eval branch for the case schema, what's in the public 30-case subset, and which 20 cases are held back from the public repo (and why).

## Technical stack

- **Flutter** for the cross-platform UI
- **Google AI Edge LiteRT-LM 0.11+** for on-device inference
- **Gemma 4 E2B** (4-bit quantized `.litertlm`, ~1.78 GB peak RSS on iPhone)
- **Metal GPU** with **MTP-accelerated decoding**
- **Native multimodal audio encoder** (single model handles speech and translation, no separate ASR pipeline)

Measured end-to-end on the canonical *mi jefe* case (6.13 s of audio): TTFT 2.29 s, decode 33.5 tok/s, total inference 18.08 s, 530 output tokens (452 thinking, 78 answer).

## Privacy & offline-first

Aequitas enforces airplane mode for the entire inference window. The HuggingFace token (used to pull the model file on first install) lives in a gitignored `config.json` and is read via `--dart-define=HUGGINGFACE_TOKEN=...` at build time — never committed. Session audit logs are stored in the app's iOS sandbox (`Documents/sessions.jsonl`), local-only, and never transmitted.

## License

[MIT](LICENSE).

## Acknowledgements

Carlos's case, the *mi jefe* example, and the *Belo Horizonte* mistranslation are documented in *The Guardian*'s September 2023 reporting on AI translation in U.S. immigration detention. The five-rule prompt design draws on the UNHCR Handbook on Refugee Determination and Guidelines on International Protection 1–13.
