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
/// (1) [maxTokens] is hardcoded to **1536**. 2048 crashes E4B at runtime
///     regardless of entitlements. 1536 runs consistently.
///
/// (2) [ModelFileType.litertlm] is required in [installModel]. Without it,
///     iOS routes through the wrong chat template and prefill crashes.
///
/// (3) [PreferredBackend.gpu] is always used — CPU fallback is not tested.
///
/// (4) [supportAudio] is set to **true** at engine level in [_loadModel].
///     Without this, the audio encoder weights are not loaded and a later
///     [Message.withAudio] call NULL-derefs in ProcessAndCombineContents.
class ModelService {
  // iOS-baked constraint: 1536, not 2048. See class doc.
  static const int _kMaxTokens = 1536;

  // MethodChannel mirroring ios/Runner/AppDelegate.swift.
  static const _memChannel = MethodChannel('gemma4_demo/memory_stats');

  bool _ready = false;
  ModelChoice? _currentChoice;
  String _statusText = 'Idle.';

  bool get isReady => _ready;
  ModelChoice? get currentChoice => _currentChoice;
  String get statusText => _statusText;

  /// Downloads and loads [choice] into memory.
  ///
  /// Returns a stream of progress percentages (0–100). The caller should
  /// await stream completion (onDone) before using [isReady].
  Stream<int> download(ModelChoice choice) async* {
    _ready = false;
    _currentChoice = choice;
    _statusText = 'Downloading ${choice.label}…';

    try {
      // iOS gotcha 2: ModelFileType.litertlm is required for Gemma 4 on iOS.
      final installer = FlutterGemma.installModel(
        modelType: choice.modelType,
        fileType: ModelFileType.litertlm,
      )
          .fromNetwork(
            choice.url,
            token: const String.fromEnvironment('HUGGINGFACE_TOKEN'),
          );

      int lastProgress = 0;
      await installer.withProgress((p) {
        lastProgress = p;
      }).install();

      // Yield 100 to signal completion.
      yield 100;
      _ = lastProgress; // suppress unused-variable warning

      _statusText = 'Loading model into memory…';

      await _loadModel(choice);

      _ready = true;
      _statusText = 'Model ready.';
    } catch (e) {
      _ready = false;
      _statusText = 'Error: $e';
      rethrow;
    }
  }

  /// Loads (or pre-warms) the model engine.
  ///
  /// Called automatically by [download]; may also be called directly if the
  /// model file is already installed (e.g., resuming after app restart).
  Future<void> _loadModel(ModelChoice choice) async {
    // iOS gotcha 1: maxTokens 1536, not 2048.
    // iOS gotcha 3: PreferredBackend.gpu.
    // iOS gotcha 4: supportAudio: true loads audio encoder weights now.
    await FlutterGemma.getActiveModel(
      maxTokens: _kMaxTokens,
      preferredBackend: PreferredBackend.gpu,
      supportAudio: true,
    );
  }

  /// Returns [FlutterGemma.getActiveModel] for use by [InferenceService].
  ///
  /// Callers must ensure [isReady] is true before calling.
  Future<GemmaLocalModel> getActiveModel() {
    return FlutterGemma.getActiveModel(
      maxTokens: _kMaxTokens,
      preferredBackend: PreferredBackend.gpu,
      supportAudio: true,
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
