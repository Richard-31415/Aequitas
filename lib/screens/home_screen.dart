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
import '../prompts/system_prompt.dart';
import '../services/audio_service.dart';
import '../services/inference_service.dart';
import '../services/model_service.dart';
import '../widgets/airplane_badge.dart';
import '../widgets/record_button.dart';
import '../widgets/source_panel.dart';
import '../widgets/stats_card.dart';
import '../widgets/thinking_panel.dart';
import '../widgets/translation_panel.dart';
import 'eval_screen.dart';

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

  // --- Stats ---
  StatsCardData _statsData = const StatsCardData();
  int? _rssIdleMb; // captured before inference starts

  // Controller so we can programmatically collapse the settings tile once
  // the model loads (initiallyExpanded only fires at widget creation).
  final _settingsController = ExpansibleController();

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
        _modelStatus = 'Model ready. phys_footprint: $memMb MB';
        _rssIdleMb = memMb; // update idle baseline post-load
      });
      // Collapse the settings tile now that the model is locked.
      _settingsController.collapse();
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
    final modelLocked = _downloading || _modelService.isReady;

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
            tooltip: 'Copy run results to clipboard',
            icon: const Icon(Icons.copy_all_outlined),
            onPressed: _hasOutput ? _copyAll : null,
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
              // ---- Settings card (ExpansionTile keeps it tidy) ----
              Card(
                child: ExpansionTile(
                  controller: _settingsController,
                  initiallyExpanded: !_modelService.isReady,
                  title: Row(
                    children: [
                      const Icon(Icons.settings_outlined, size: 16),
                      const SizedBox(width: 8),
                      Text(
                        _modelService.isReady
                            ? 'Model: ${_choice.label}'
                            : 'Model settings',
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 14),
                      ),
                    ],
                  ),
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          DropdownButton<ModelChoice>(
                            isExpanded: true,
                            value: _choice,
                            onChanged: modelLocked
                                ? null
                                : (c) => setState(() => _choice = c!),
                            items: kAvailableModels
                                .map(
                                  (m) => DropdownMenuItem(
                                    value: m,
                                    child: Text(m.label),
                                  ),
                                )
                                .toList(),
                          ),
                          const Text(
                            'maxTokens (total context budget, locked after load)',
                            style: TextStyle(fontSize: 11, color: Colors.grey),
                          ),
                          DropdownButton<int>(
                            isExpanded: true,
                            value: _maxTokens,
                            onChanged: modelLocked
                                ? null
                                : (v) => setState(() => _maxTokens = v!),
                            items: ModelService.kMaxTokensOptions
                                .map(
                                  (v) => DropdownMenuItem(
                                    value: v,
                                    child: Text('$v'),
                                  ),
                                )
                                .toList(),
                          ),
                          if (_modelService.isReady)
                            const Padding(
                              padding: EdgeInsets.only(top: 2, bottom: 4),
                              child: Text(
                                'Settings locked — kill and relaunch to change.',
                                style:
                                    TextStyle(fontSize: 11, color: Colors.grey),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 8),

              // ---- Download + load row ----
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          FilledButton.icon(
                            onPressed: modelLocked ? null : _downloadAndLoad,
                            icon: const Icon(Icons.download),
                            label: Text(
                              _downloading ? 'Downloading…' : 'Download + load',
                            ),
                          ),
                          const SizedBox(width: 12),
                          if (_downloading) ...[
                            Expanded(
                              child: LinearProgressIndicator(
                                value: _downloadProgress / 100.0,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text('$_downloadProgress%'),
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _modelStatus,
                        style:
                            const TextStyle(color: Colors.grey, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 8),

              // ---- Input row (TextField + RecordButton) ----
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _textController,
                          enabled: _modelService.isReady && !_generating,
                          maxLines: 3,
                          minLines: 1,
                          decoration: const InputDecoration(
                            hintText: 'Type or tap mic to speak…',
                            border: OutlineInputBorder(),
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            isDense: true,
                          ),
                          onSubmitted: (_) => _onSubmitText(),
                          textInputAction: TextInputAction.done,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FilledButton(
                            onPressed: _modelService.isReady && !_generating
                                ? _onSubmitText
                                : null,
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(56, 40),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 12),
                            ),
                            child: const Icon(Icons.send, size: 18),
                          ),
                          const SizedBox(height: 4),
                          RecordButton(
                            audioService: _audioService,
                            onAudioReady: _onAudioReady,
                            disabled: !_modelService.isReady || _generating,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 8),

              // ---- Source panel ----
              SourcePanel(
                text: _lastSubmittedText.isNotEmpty ? _lastSubmittedText : null,
                audioSummary: _lastAudioSummary,
              ),

              const SizedBox(height: 8),

              // ---- Thinking panel ----
              ThinkingPanel(content: _thinking),

              const SizedBox(height: 8),

              // ---- Translation panel ----
              TranslationPanel(
                translationText: _translationBody,
                reasoningSummary: _generating ? null : _reasoningSummary,
                isStreaming: _generating,
              ),

              const SizedBox(height: 8),

              // ---- Stats card ----
              StatsCard(data: _statsData),

              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }
}
