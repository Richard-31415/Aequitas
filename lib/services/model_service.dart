import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_gemma/flutter_gemma.dart';

/// Describes a downloadable Gemma 4 model variant.
class ModelChoice {
  final String label;
  final String url;
  final ModelType modelType;

  /// Approximate download size in megabytes (informational only).
  final int approxSizeMb;

  const ModelChoice({
    required this.label,
    required this.url,
    required this.modelType,
    required this.approxSizeMb,
  });
}

/// The two supported Gemma 4 model variants.
///
/// E2B is faster/smaller (~2.4 GB); use for smoke tests.
/// E4B is the production model (~4.3 GB); default for real builds.
const kModelE2B = ModelChoice(
  label: 'Gemma 4 E2B (~2.4 GB)',
  url:
      'https://huggingface.co/litert-community/gemma-4-E2B-it-litert-lm/resolve/main/gemma-4-E2B-it.litertlm',
  modelType: ModelType.gemma4,
  approxSizeMb: 2400,
);

const kModelE4B = ModelChoice(
  label: 'Gemma 4 E4B (~4.3 GB)',
  url:
      'https://huggingface.co/litert-community/gemma-4-E4B-it-litert-lm/resolve/main/gemma-4-E4B-it.litertlm',
  modelType: ModelType.gemma4,
  approxSizeMb: 4300,
);

const kAvailableModels = <ModelChoice>[kModelE2B, kModelE4B];

/// Wraps the flutter_gemma model download + load lifecycle.
///
/// iOS gotchas baked in (do not change without re-testing on device):
///
/// (1) [maxTokens] defaults to **1536** ([kDefaultMaxTokens]). 2048 sometimes
///     crashes E4B at runtime regardless of entitlements. Field is mutable
///     so callers can test other values via UI; set BEFORE [download].
///
/// (2) [ModelFileType.litertlm] is required in [download]. Without it,
///     iOS routes through the wrong chat template and prefill crashes.
///
/// (3) [PreferredBackend.gpu] is always used — CPU fallback is not tested.
///
/// (4) `supportAudio: true` at engine level in [_loadModel] and [getActiveModel].
///     Without this, the audio encoder weights are not loaded and a later
///     [Message.withAudio] call NULL-derefs in ProcessAndCombineContents.
class ModelService {
  /// Empirically-confirmed stable ceiling. 2048 sometimes crashes E4B at
  /// runtime regardless of entitlement; 1536 runs consistently with audio.
  /// Exposed so callers can reference the default rather than guessing.
  static const int kDefaultMaxTokens = 1536;

  /// Standard token-budget options.
  ///
  /// Empirical iPhone 16 footprint (phys_footprint):
  /// - E2B @ 2048: ~1.6 GB total. 3072 / 4096 / 8192 confirmed safe headroom
  ///   under the 8 GB iPhone RAM budget without the increased-memory entitlement.
  /// - E4B @ 1536: stable. 1792 / 2048 risk runtime `std::bad_alloc` in
  ///   `LlmLiteRTMetalExecutor::Create`; >2048 is not recommended on E4B.
  ///
  /// The dropdown exposes the union so power users can experiment per model;
  /// pick a value at or below the model-specific ceiling for production runs.
  static const List<int> kMaxTokensOptions = [
    512,
    1024,
    1536,
    1792,
    2048,
    3072,
    4096,
    8192,
  ];

  // MethodChannel mirroring ios/Runner/AppDelegate.swift.
  static const _memChannel = MethodChannel('aequitas/memory_stats');

  bool _ready = false;
  ModelChoice? _currentChoice;
  String _statusText = 'Idle.';

  /// Total context budget (input + output). Set BEFORE calling [download];
  /// baked in at engine load time. Defaults to [kDefaultMaxTokens]. Once
  /// [isReady] is true the value is frozen — to change, callers must kill
  /// and relaunch the app (the native model cannot be unloaded in-process).
  int maxTokens = kDefaultMaxTokens;

  /// When non-null, passes [enableSpeculativeDecoding] through to
  /// [FlutterGemma.getActiveModel]. Null means use the library default.
  /// Exposed for Block 1.3 to wire a UI toggle; until then, callers may set
  /// this before calling [download].
  bool? speculativeDecoding;

  bool get isReady => _ready;
  ModelChoice? get currentChoice => _currentChoice;
  String get statusText => _statusText;

  /// Downloads and loads [choice] into memory.
  ///
  /// Returns a stream of progress percentages (0–100). The caller should
  /// listen to stream events for UI updates. The stream completes (onDone)
  /// after the model is loaded; check [isReady] and [statusText] then.
  ///
  /// Progress is reported via the [withProgress] callback which fires on
  /// a background isolate — the stream adapter queues values to the UI isolate.
  Stream<int> download(ModelChoice choice) {
    _ready = false;
    _currentChoice = choice;
    _statusText = 'Downloading ${choice.label}…';

    // Use a StreamController so the withProgress callback (which fires on the
    // download isolate) can enqueue into the stream consumed by the UI.
    // The `cancelled` flag is set by onCancel so that if the listener
    // unsubscribes mid-download we do not mutate state on an abandoned instance.
    late final StreamController<int> controller;
    bool cancelled = false;
    controller = StreamController<int>(
      onListen: () async {
        try {
          // iOS gotcha 2: ModelFileType.litertlm is required for Gemma 4 on iOS.
          await FlutterGemma.installModel(
            modelType: choice.modelType,
            fileType: ModelFileType.litertlm,
          )
              .fromNetwork(
                choice.url,
                token: const String.fromEnvironment('HUGGINGFACE_TOKEN'),
              )
              .withProgress((p) {
                if (!cancelled && !controller.isClosed) controller.add(p);
              })
              .install();

          if (cancelled) {
            if (!controller.isClosed) await controller.close();
            return;
          }

          _statusText = 'Loading model into memory…';
          if (!controller.isClosed) controller.add(100);

          await _loadModel(choice);

          if (cancelled) return;

          _ready = true;
          _statusText = 'Model ready.';
        } catch (e, st) {
          _ready = false;
          _statusText = 'Error: $e';
          if (!controller.isClosed) controller.addError(e, st);
        } finally {
          if (!controller.isClosed) await controller.close();
        }
      },
      onCancel: () {
        cancelled = true;
      },
    );

    return controller.stream;
  }

  /// Loads (or pre-warms) the model engine after the file is installed.
  Future<void> _loadModel(ModelChoice choice) async {
    // iOS gotcha 1: maxTokens — caller-configurable; defaults to kDefaultMaxTokens.
    // iOS gotcha 3: PreferredBackend.gpu.
    // iOS gotcha 4: supportAudio: true loads audio encoder weights now.
    await FlutterGemma.getActiveModel(
      maxTokens: maxTokens,
      preferredBackend: PreferredBackend.gpu,
      supportAudio: true,
      enableSpeculativeDecoding: speculativeDecoding,
    );
  }

  /// Returns [FlutterGemma.getActiveModel] for use by [InferenceService].
  ///
  /// Callers must ensure [isReady] is true before calling.
  Future<InferenceModel> getActiveModel() {
    return FlutterGemma.getActiveModel(
      maxTokens: maxTokens,
      preferredBackend: PreferredBackend.gpu,
      supportAudio: true,
      enableSpeculativeDecoding: speculativeDecoding,
    );
  }

  /// Reads the process's physical memory footprint in megabytes.
  ///
  /// On iOS, this queries the native [MethodChannel] that reads
  /// `task_vm_info.phys_footprint`, which includes Metal/IOKit GPU allocations
  /// not visible to [ProcessInfo.currentRss]. Falls back to currentRss on
  /// error or on non-iOS platforms.
  Future<int> currentPhysFootprintMb() async {
    try {
      final n = await _memChannel.invokeMethod<num>('physFootprint');
      if (n != null && n > 0) return (n / 1024 / 1024).round();
    } catch (_) {}
    return (ProcessInfo.currentRss / 1024 / 1024).round();
  }
}
