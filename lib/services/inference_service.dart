import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_gemma/flutter_gemma.dart';
// ModelThinkingFilter is not in the top-level flutter_gemma export.
// Must import from core/extensions.dart directly — iOS gotcha 3.
import 'package:flutter_gemma/core/extensions.dart' show ModelThinkingFilter;

import '../models/inference_result.dart';
import 'model_service.dart';

/// Runs streaming inference via flutter_gemma and emits typed [InferenceEvent]s.
///
/// Usage:
/// ```dart
/// final service = InferenceService(modelService);
/// service.run(text: 'mi jefe me golpeaba', systemPrompt: aequitasSystemPrompt,
///             modelType: ModelType.gemma4)
///   .listen((event) {
///     switch (event) {
///       case ThinkingEvent(:final content): ...
///       case TranslationEvent(:final token): ...
///       case DoneEvent(:final totalMs): ...
///       case ErrorEvent(:final error): ...
///     }
///   });
/// ```
class InferenceService {
  final ModelService _modelService;

  /// Guards against concurrent [run] invocations. A second call while one is
  /// already in-flight yields an [ErrorEvent] immediately and returns.
  bool _running = false;

  InferenceService(this._modelService);

  /// Runs one inference turn and returns a typed event stream.
  ///
  /// Provide [text] for text-only input or [audioBytes] (16 kHz mono WAV) for
  /// audio input. Providing both is an error; providing neither is an error.
  ///
  /// [systemPrompt] should be [aequitasSystemPrompt] from
  /// `lib/prompts/system_prompt.dart` for production use. The smoke-test
  /// screen may pass it directly.
  ///
  /// Errors are surfaced as [ErrorEvent]s rather than thrown, so the caller
  /// can always listen to a single stream.
  Stream<InferenceEvent> run({
    String? text,
    Uint8List? audioBytes,
    required String systemPrompt,
    required ModelType modelType,
  }) {
    assert(
      (text == null) != (audioBytes == null),
      'Provide exactly one of text or audioBytes.',
    );

    if (_running) {
      // Surface the concurrency violation as a typed event rather than throwing,
      // consistent with how other errors are delivered on this stream.
      return Stream.value(
        ErrorEvent(
          StateError('InferenceService.run() called while already running.'),
          StackTrace.current,
        ),
      );
    }

    // Return a single-subscription stream backed by an async generator so that
    // errors mid-stream are delivered as ErrorEvents rather than propagated as
    // stream errors (which close the stream and make the onDone timing metrics
    // unavailable to the caller).
    return _runStream(
      text: text,
      audioBytes: audioBytes,
      systemPrompt: systemPrompt,
      modelType: modelType,
    );
  }

  Stream<InferenceEvent> _runStream({
    String? text,
    Uint8List? audioBytes,
    required String systemPrompt,
    required ModelType modelType,
  }) async* {
    _running = true;
    final runStart = DateTime.now();
    int? ttftMs;
    int thinkingTokens = 0;
    int translationTokens = 0;

    // Declared outside the try block so the `finally` can close it. Critical
    // for batch usage (eval): without `chat.close()`, the underlying native
    // litert_lm session is reused across every createChat() call, accumulating
    // KV cache and engine state. After ~14 inferences the engine starts
    // producing one token then immediately stopping; by ~30 inferences the
    // process near-OOMs and HarfBuzz allocations crash. Closing the chat in
    // `finally` releases the native session so the next call starts clean.
    InferenceChat? chat;

    try {
      final model = await _modelService.getActiveModel();

      // supportAudio at the chat level governs whether the attention mask
      // includes the audio-encoder prefix. Must be true when sending
      // Message.withAudio; should be false for text-only to avoid unnecessary
      // memory overhead.
      final hasAudio = audioBytes != null;

      // isThinking: true makes flutter_gemma's internal pipeline (chat.dart
      // ~L249-261) treat this chat as thinking-aware. Without it, ModelType.gemma4
      // is NOT in chat.dart's modelCanThink set (only deepSeek/qwen/qwen3/gemmaIt
      // are), so the internal ModelThinkingFilter is bypassed and raw
      // `<|channel>thought\n...<channel|>` markers leak into TextResponse tokens.
      // Our external ModelThinkingFilter wrap below would then have to strip them,
      // which works in most cases but produces noisy debugPrint logs and risks
      // edge cases with unusual token batching. Passing isThinking: true makes
      // the internal filter authoritative and our external wrap a safety net.
      chat = await model.createChat(
        systemInstruction: systemPrompt.trim().isNotEmpty ? systemPrompt : null,
        supportAudio: hasAudio,
        isThinking: true,
      );

      if (hasAudio) {
        await chat.addQueryChunk(
          Message.withAudio(
            text:
                'Listen to the audio and translate it following the system instruction.',
            audioBytes: audioBytes,
            isUser: true,
          ),
        );
      } else {
        await chat.addQueryChunk(
          Message.text(text: text ?? '', isUser: true),
        );
      }

      final rawStream = chat.generateChatResponseAsync();

      // iOS gotcha 3: ModelThinkingFilter.filterThinkingStream splits the
      // raw stream into ThinkingResponse and TextResponse events. Import from
      // core/extensions.dart, not from the top-level flutter_gemma export.
      final filteredStream = ModelThinkingFilter.filterThinkingStream(
        rawStream,
        modelType: modelType,
      );

      await for (final response in filteredStream) {
        final elapsed = DateTime.now().difference(runStart).inMilliseconds;
        ttftMs ??= elapsed;

        if (response is ThinkingResponse) {
          thinkingTokens++;
          yield ThinkingEvent(response.content);
        } else if (response is TextResponse) {
          translationTokens++;
          yield TranslationEvent(response.token);
        }
      }

      // Stream completed successfully — emit timing summary.
      final totalMs = DateTime.now().difference(runStart).inMilliseconds;
      final totalTokens = thinkingTokens + translationTokens;
      final ttft = ttftMs;
      final decodeMs = (ttft == null) ? totalMs : (totalMs - ttft);
      final decodeTokPerSec = (decodeMs > 0 && totalTokens > 1)
          ? ((totalTokens - 1) / (decodeMs / 1000.0))
          : null;

      yield DoneEvent(
        totalMs: totalMs,
        ttftMs: ttftMs,
        decodeTokPerSec: decodeTokPerSec,
        totalTokens: totalTokens,
        thinkingTokens: thinkingTokens,
        translationTokens: translationTokens,
      );
    } catch (e, st) {
      yield ErrorEvent(e, st);
    } finally {
      // Release the underlying native session. See the comment on `chat`
      // declaration above for why this is non-optional in batch usage.
      // Swallow close errors so they can't mask whatever error (if any)
      // was already yielded as an ErrorEvent.
      if (chat != null) {
        try {
          await chat.close();
        } catch (_) {
          // intentionally swallowed
        }
      }
      _running = false;
    }
  }
}
