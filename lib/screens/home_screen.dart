// Aequitas — real 3-panel UI (Block 1.3)
//
// Layout (top → bottom):
//   AppBar (AirplaneBadge action)
//   → Settings card (model picker + maxTokens, collapsible)
//   → Download + load row
//   → Input row (TextField + RecordButton)
//   → SourcePanel
//   → ThinkingPanel
//   → TranslationPanel
//   → StatsCard

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/inference_result.dart';
import '../models/translation_session.dart';
import '../prompts/system_prompt.dart';
import '../services/audio_service.dart';
import '../services/inference_service.dart';
import '../services/model_service.dart';
import '../services/session_store.dart';
import '../widgets/airplane_badge.dart';
import '../widgets/record_button.dart';
import '../widgets/source_panel.dart';
import '../widgets/stats_card.dart';
import '../widgets/thinking_panel.dart';
import '../widgets/translation_panel.dart';
import 'eval_screen.dart';
import 'history_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  // Services — single instances, owned by this state.
  final _modelService = ModelService();
  late final InferenceService _inferenceService;
  final _audioService = AudioService();
  final _sessionStore = SessionStore();

  // --- Model settings ---
  ModelChoice _choice = kModelE4B;
  int _maxTokens = ModelService.kDefaultMaxTokens;
  bool _downloading = false;
  int _downloadProgress = 0;
  String _modelStatus = 'Idle.';

  // --- Input state ---
  final _textController = TextEditingController();
  // Tracks what was submitted for the current / last inference.
  String _lastSubmittedText = '';
  AudioInputSummary? _lastAudioSummary;

  // --- Inference output ---
  bool _generating = false;
  String _thinking = '';
  String _translationRaw = ''; // accumulated tokens including trailer
  String? _reasoningSummary; // parsed out on DoneEvent
  String _translationBody = ''; // body with trailer stripped (shown while streaming)
  StreamSubscription<InferenceEvent>? _sub;

  // --- Stats (hidden by default; toggle in Settings for demo/dev use) ---
  StatsCardData _statsData = const StatsCardData();
  int? _rssIdleMb; // captured before inference starts
  bool _showStats = false;

  @override
  void initState() {
    super.initState();
    _inferenceService = InferenceService(_modelService);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _textController.dispose();
    _audioService.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Download + load
  // ---------------------------------------------------------------------------

  Future<void> _downloadAndLoad() async {
    setState(() {
      _downloading = true;
      _downloadProgress = 0;
      _modelStatus = 'Starting download…';
    });

    _modelService.maxTokens = _maxTokens;

    // Capture idle RSS before loading the model.
    _rssIdleMb = await _modelService.currentPhysFootprintMb();

    try {
      await for (final progress in _modelService.download(_choice)) {
        if (!mounted) return;
        setState(() {
          _downloadProgress = progress;
          _modelStatus = _modelService.statusText;
        });
      }

      if (!mounted) return;
      final memMb = await _modelService.currentPhysFootprintMb();
      setState(() {
        _modelStatus = 'Ready';
        _rssIdleMb = memMb; // update idle baseline post-load
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _modelStatus = 'Download/load error: $e');
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  // ---------------------------------------------------------------------------
  // Inference
  // ---------------------------------------------------------------------------

  Future<void> _runInference({String? text, Uint8List? audioBytes}) async {
    if (!_modelService.isReady || _generating) return;

    // Capture idle RSS now if we don't have a baseline yet.
    _rssIdleMb ??= await _modelService.currentPhysFootprintMb();

    setState(() {
      _generating = true;
      _thinking = '';
      _translationRaw = '';
      _translationBody = '';
      _reasoningSummary = null;
      _statsData = const StatsCardData();
    });

    _sub?.cancel();
    _sub = _inferenceService
        .run(
          text: text,
          audioBytes: audioBytes,
          systemPrompt: aequitasSystemPrompt,
          modelType: _choice.modelType,
        )
        .listen(
          (event) async {
            if (!mounted) return;
            switch (event) {
              case ThinkingEvent(:final content):
                setState(() => _thinking += content);

              case TranslationEvent(:final token):
                setState(() {
                  _translationRaw += token;
                  // While streaming, strip any partial trailer and show body.
                  final parsed = parseTranslationOutput(_translationRaw);
                  _translationBody = parsed.translationText;
                });

              case DoneEvent(
                  :final totalMs,
                  :final ttftMs,
                  :final decodeTokPerSec,
                  :final totalTokens,
                  :final thinkingTokens,
                  :final translationTokens,
                ):
                // Parse final output now that stream is complete.
                final parsed = parseTranslationOutput(_translationRaw);
                final rssPeak = await _modelService.currentPhysFootprintMb();
                if (!mounted) return;

                setState(() {
                  _generating = false;
                  _translationBody = parsed.translationText;
                  _reasoningSummary = parsed.reasoningSummary;
                  _statsData = StatsCardData(
                    ttftMs: ttftMs,
                    totalMs: totalMs,
                    decodeTokPerSec: decodeTokPerSec,
                    thinkingTokens: thinkingTokens,
                    translationTokens: translationTokens,
                    rssIdleMb: _rssIdleMb,
                    rssPeakMb: rssPeak,
                  );
                });

                // Persist this session to the on-device JSONL log so it
                // appears in History. Fire-and-forget — a failed write
                // must not crash the inference completion path; the user
                // already has the translation on screen.
                final audioSummary = _lastAudioSummary;
                final now = DateTime.now();
                final session = TranslationSession(
                  id: now.toUtc().millisecondsSinceEpoch.toString(),
                  timestamp: now,
                  sourceMode: audioSummary != null ? 'audio' : 'text',
                  sourceText: audioSummary == null
                      ? (_lastSubmittedText.isEmpty ? null : _lastSubmittedText)
                      : null,
                  audioDurationSec: audioSummary?.durationSeconds,
                  audioBytesLength: audioSummary?.bytes,
                  thinking: _thinking,
                  translationBody: parsed.translationText,
                  reasoningSummary: parsed.reasoningSummary,
                  ttftMs: ttftMs,
                  totalMs: totalMs,
                  decodeTokPerSec: decodeTokPerSec,
                  totalTokens: totalTokens,
                  thinkingTokens: thinkingTokens,
                  translationTokens: translationTokens,
                );
                unawaited(_sessionStore.append(session));

              case ErrorEvent(:final error):
                if (!mounted) return;
                setState(() {
                  _generating = false;
                  _modelStatus = 'Inference error: $error';
                  _translationBody = '[Inference failed: $error]';
                });
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('Inference error: $error'),
                    backgroundColor: Theme.of(context).colorScheme.error,
                  ),
                );
            }
          },
          cancelOnError: false,
        );
  }

  void _onSubmitText() {
    final text = _textController.text.trim();
    if (text.isEmpty || !_modelService.isReady || _generating) return;
    setState(() {
      _lastSubmittedText = text;
      _lastAudioSummary = null;
    });
    _runInference(text: text);
  }

  void _onAudioReady(Uint8List bytes, Duration duration) {
    setState(() {
      _lastSubmittedText = '';
      _lastAudioSummary = AudioInputSummary(
        durationSeconds: duration.inMilliseconds / 1000.0,
        bytes: bytes.length,
      );
    });
    _runInference(audioBytes: bytes);
  }

  /// Cancels an in-flight inference run. The async generator in
  /// [InferenceService] runs `chat.close()` in `finally`, so cancelling the
  /// stream subscription is enough to release the native session.
  void _cancelInference() {
    if (!_generating) return;
    _sub?.cancel();
    _sub = null;
    setState(() {
      _generating = false;
      _modelStatus = 'Cancelled.';
    });
  }

  // ---------------------------------------------------------------------------
  // Settings dialog
  // ---------------------------------------------------------------------------

  Future<void> _openSettings() async {
    final modelLocked = _downloading || _modelService.isReady;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  20,
                  16,
                  20,
                  MediaQuery.of(ctx).viewInsets.bottom + 16,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.settings_outlined),
                        const SizedBox(width: 8),
                        const Text('Settings',
                            style: TextStyle(
                                fontSize: 18, fontWeight: FontWeight.bold)),
                        const Spacer(),
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.of(ctx).pop(),
                        ),
                      ],
                    ),
                    const Divider(),
                    const SizedBox(height: 8),
                    const Text('Model',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 4),
                    DropdownButton<ModelChoice>(
                      isExpanded: true,
                      value: _choice,
                      onChanged: modelLocked
                          ? null
                          : (c) {
                              setState(() => _choice = c!);
                              setSheetState(() {});
                            },
                      items: kAvailableModels
                          .map((m) => DropdownMenuItem(
                                value: m,
                                child: Text(m.label),
                              ))
                          .toList(),
                    ),
                    const SizedBox(height: 12),
                    const Text('Context window (maxTokens)',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 4),
                    DropdownButton<int>(
                      isExpanded: true,
                      value: _maxTokens,
                      onChanged: modelLocked
                          ? null
                          : (v) {
                              setState(() => _maxTokens = v!);
                              setSheetState(() {});
                            },
                      items: ModelService.kMaxTokensOptions
                          .map((v) => DropdownMenuItem(
                                value: v,
                                child: Text('$v'),
                              ))
                          .toList(),
                    ),
                    // Per-model safe ranges (from on-device phys_footprint
                    // testing). E2B headroom is generous; E4B is tight.
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        _choice == kModelE2B
                            ? 'Safe up to 8192 on E2B (≈1.6 GB at 2048).'
                            : 'Recommended ≤1536 on E4B. Higher values risk a runtime crash.',
                        style: const TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                    ),
                    if (modelLocked)
                      const Padding(
                        padding: EdgeInsets.only(top: 4),
                        child: Text(
                          'Locked after the model loads — restart the app to change.',
                          style: TextStyle(fontSize: 12, color: Colors.grey),
                        ),
                      ),
                    const SizedBox(height: 16),
                    const Divider(),
                    SwitchListTile(
                      title: const Text('Show technical info'),
                      subtitle: const Text(
                        'Latency, throughput, and memory — useful for demos and benchmarking',
                        style: TextStyle(fontSize: 12),
                      ),
                      value: _showStats,
                      contentPadding: EdgeInsets.zero,
                      onChanged: (v) {
                        setState(() => _showStats = v);
                        setSheetState(() {});
                      },
                    ),
                    const SizedBox(height: 8),
                    // Dev/demo utility: copies the full run bundle (input,
                    // translation, full reasoning, stats). Distinct from the
                    // translation-only copy button on the Translation panel.
                    OutlinedButton.icon(
                      onPressed: _hasOutput
                          ? () {
                              _copyAll();
                              Navigator.of(ctx).pop();
                            }
                          : null,
                      icon: const Icon(Icons.bug_report_outlined, size: 18),
                      label: const Text('Copy last run (debug bundle)'),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // Copy run results
  // ---------------------------------------------------------------------------

  void _copyAll() {
    final inputDesc = _lastAudioSummary != null
        ? '[Audio recorded: ${_lastAudioSummary!.durationSeconds.toStringAsFixed(1)}s, ${_lastAudioSummary!.bytes} bytes]'
        : _lastSubmittedText.isNotEmpty
            ? _lastSubmittedText
            : '(none yet)';

    final s = _statsData;
    final stats = StringBuffer()
      ..writeln('TTFT: ${s.ttftMs ?? "—"} ms')
      ..writeln(
          'Total: ${s.totalMs == null ? "—" : "${(s.totalMs! / 1000).toStringAsFixed(2)} s"}')
      ..writeln(
          'Speed: ${s.decodeTokPerSec == null ? "—" : "${s.decodeTokPerSec!.toStringAsFixed(1)} tok/s"}')
      ..writeln(
          'Tokens: ${s.thinkingTokens + s.translationTokens} (${s.thinkingTokens} thinking · ${s.translationTokens} translation)')
      ..writeln('RSS idle: ${s.rssIdleMb ?? "—"} MB')
      ..writeln('RSS peak: ${s.rssPeakMb ?? "—"} MB');

    final bundle = StringBuffer()
      ..writeln('=== AEQUITAS RUN ===')
      ..writeln('Model: ${_choice.label}')
      ..writeln('maxTokens: $_maxTokens')
      ..writeln('')
      ..writeln('--- INPUT ---')
      ..writeln(inputDesc)
      ..writeln('')
      ..writeln('--- STATS ---')
      ..write(stats)
      ..writeln('')
      ..writeln('--- THINKING ---')
      ..writeln(_thinking.isEmpty ? '(no thinking emitted)' : _thinking)
      ..writeln('')
      ..writeln('--- TRANSLATION ---')
      ..writeln(_translationBody.isEmpty ? '(no translation)' : _translationBody)
      ..writeln('')
      ..writeln('--- REASONING SUMMARY ---')
      ..writeln(_reasoningSummary ?? '(none)');

    Clipboard.setData(ClipboardData(text: bundle.toString()));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Run copied to clipboard'),
        duration: Duration(seconds: 1),
      ),
    );
  }

  bool get _hasOutput =>
      _thinking.isNotEmpty || _translationBody.isNotEmpty || _statsData.totalMs != null;

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Aequitas'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        toolbarHeight: 44,
        actions: [
          IconButton(
            tooltip: 'Open eval screen',
            icon: const Icon(Icons.fact_check_outlined),
            onPressed: _modelService.isReady
                ? () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => EvalScreen(
                          modelService: _modelService,
                          inferenceService: _inferenceService,
                        ),
                      ),
                    )
                : null,
          ),
          IconButton(
            tooltip: 'History',
            icon: const Icon(Icons.history),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => HistoryScreen(store: _sessionStore),
                ),
              );
            },
          ),
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: _openSettings,
          ),
          const AirplaneBadge(),
        ],
      ),
      // Tap outside TextField to dismiss keyboard.
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => FocusScope.of(context).unfocus(),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ---- Load card (only until model is ready; settings live in
              //      the gear-icon bottom sheet) ----
              if (!_modelService.isReady) ...[
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        FilledButton.icon(
                          onPressed: _downloading ? null : _downloadAndLoad,
                          icon: const Icon(Icons.download),
                          label: Text(
                            _downloading
                                ? 'Loading translation model…'
                                : 'Load translation model',
                          ),
                        ),
                        if (_downloading) ...[
                          const SizedBox(height: 10),
                          LinearProgressIndicator(
                            value: _downloadProgress / 100.0,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '$_downloadProgress%  ·  $_modelStatus',
                            style: const TextStyle(
                                color: Colors.grey, fontSize: 12),
                          ),
                        ] else if (_modelStatus.isNotEmpty &&
                            _modelStatus != 'Idle.') ...[
                          const SizedBox(height: 6),
                          Text(
                            _modelStatus,
                            style: const TextStyle(
                                color: Colors.grey, fontSize: 12),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],

              // ---- Input area: language-pair indicator + TextField +
              //      action row (mic on left, Translate/Cancel on right) ----
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Source → target language pair. Source is auto-detected
                      // by Gemma 4 (no picker exposed); target is always English
                      // in v1 — see BUILD_PLAN §1.1.
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            'Auto-detect',
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.grey.shade600,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          Padding(
                            padding:
                                const EdgeInsets.symmetric(horizontal: 10),
                            child: Icon(Icons.arrow_forward,
                                size: 14, color: Colors.grey.shade500),
                          ),
                          Text(
                            'English',
                            style: TextStyle(
                              fontSize: 12,
                              color: Theme.of(context).colorScheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),

                      // Full-width multiline text input.
                      TextField(
                        controller: _textController,
                        enabled: _modelService.isReady && !_generating,
                        maxLines: 5,
                        minLines: 2,
                        style: const TextStyle(fontSize: 15),
                        decoration: InputDecoration(
                          hintText: _modelService.isReady
                              ? 'Speak or type in any language…'
                              : 'Load the translation model to begin',
                          border: const OutlineInputBorder(),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          isDense: true,
                        ),
                        onSubmitted: (_) => _onSubmitText(),
                        textInputAction: TextInputAction.done,
                      ),
                      const SizedBox(height: 10),

                      // Action row: mic (record audio) on left,
                      // Translate (or Cancel mid-run) on right.
                      Row(
                        children: [
                          RecordButton(
                            audioService: _audioService,
                            onAudioReady: _onAudioReady,
                            disabled:
                                !_modelService.isReady || _generating,
                          ),
                          const Spacer(),
                          if (_generating)
                            FilledButton.icon(
                              onPressed: _cancelInference,
                              icon: const Icon(Icons.stop, size: 18),
                              label: const Text('Cancel'),
                              style: FilledButton.styleFrom(
                                backgroundColor:
                                    Theme.of(context).colorScheme.error,
                              ),
                            )
                          else
                            FilledButton.icon(
                              onPressed: _modelService.isReady
                                  ? _onSubmitText
                                  : null,
                              icon: const Icon(Icons.translate, size: 18),
                              label: const Text('Translate'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 8),

              // ---- Source panel: only shown after the user has submitted
              //      something (otherwise it's just an empty card cluttering
              //      the first-launch view) ----
              if (_lastSubmittedText.isNotEmpty ||
                  _lastAudioSummary != null) ...[
                SourcePanel(
                  text: _lastSubmittedText.isNotEmpty
                      ? _lastSubmittedText
                      : null,
                  audioSummary: _lastAudioSummary,
                ),
                const SizedBox(height: 8),
              ],

              // ---- Translation panel (the hero output) ----
              TranslationPanel(
                translationText: _translationBody,
                reasoningSummary: _generating ? null : _reasoningSummary,
                isStreaming: _generating,
              ),

              const SizedBox(height: 8),

              // ---- Reasoning (formerly "Thinking") — secondary, after the
              //      translation since it explains how the translation was
              //      decided ----
              ThinkingPanel(content: _thinking),

              // ---- Technical stats (only when toggled on in Settings) ----
              if (_showStats) ...[
                const SizedBox(height: 8),
                StatsCard(data: _statsData),
              ],

              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }
}
