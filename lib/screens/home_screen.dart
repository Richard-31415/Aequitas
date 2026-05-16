// THROWAWAY UI — Block 1.3 will replace this with the full 3-panel layout
// (SourcePanel, ThinkingPanel, TranslationPanel, StatsCard, AirplaneBadge,
// RecordButton). Keep this file short and unstylized.
//
// Smoke-test checklist:
//   1. Pick a model (E2B is faster for iteration; E4B for real demos).
//   2. Tap "Download + load" — watch progress bar; wait for "Model ready."
//   3. Tap "Run text inference" — watch thinking panel fill, then translation.
//   4. Confirm TTFT and tok/s appear in the status line.

import 'dart:async';

import 'package:flutter/material.dart';

import '../models/inference_result.dart';
import '../prompts/system_prompt.dart';
import '../services/inference_service.dart';
import '../services/model_service.dart';

// Canonical smoke-test input from the system prompt's Example 1.
const _kSmokeTestInput =
    'mi jefe me golpeaba todos los días cuando era niño';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _modelService = ModelService();
  late final InferenceService _inferenceService;

  ModelChoice _choice = kModelE4B;
  int _maxTokens = ModelService.kDefaultMaxTokens;
  int _downloadProgress = 0;
  bool _downloading = false;
  String _status = 'Idle.';

  String _thinking = '';
  String _translation = '';
  bool _generating = false;
  StreamSubscription<InferenceEvent>? _sub;

  @override
  void initState() {
    super.initState();
    _inferenceService = InferenceService(_modelService);
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _downloadAndLoad() async {
    setState(() {
      _downloading = true;
      _downloadProgress = 0;
      _status = 'Starting download…';
    });

    // Apply the picked maxTokens BEFORE download — baked in at engine load time.
    _modelService.maxTokens = _maxTokens;

    try {
      await for (final progress in _modelService.download(_choice)) {
        if (!mounted) return;
        setState(() {
          _downloadProgress = progress;
          _status = _modelService.statusText;
        });
      }

      if (!mounted) return;
      final memMb = await _modelService.currentPhysFootprintMb();
      setState(() {
        _status = 'Model ready. phys_footprint: $memMb MB';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = 'Download/load error: $e');
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  Future<void> _runTextInference() async {
    if (!_modelService.isReady || _generating) return;

    setState(() {
      _generating = true;
      _thinking = '';
      _translation = '';
      _status = 'Running inference…';
    });

    _sub?.cancel();
    _sub = _inferenceService
        .run(
          text: _kSmokeTestInput,
          systemPrompt: aequitasSystemPrompt,
          modelType: _choice.modelType,
        )
        .listen(
          (event) {
            if (!mounted) return;
            switch (event) {
              case ThinkingEvent(:final content):
                setState(() => _thinking += content);
              case TranslationEvent(:final token):
                setState(() => _translation += token);
              case DoneEvent(
                  :final totalMs,
                  :final ttftMs,
                  :final decodeTokPerSec,
                  :final totalTokens,
                ):
                setState(() {
                  _generating = false;
                  _status = 'Done. '
                      'TTFT: ${ttftMs ?? "—"} ms  '
                      '${decodeTokPerSec?.toStringAsFixed(1) ?? "—"} tok/s  '
                      '$totalTokens tokens  '
                      '${(totalMs / 1000).toStringAsFixed(2)} s total';
                });
              case ErrorEvent(:final error):
                setState(() {
                  _generating = false;
                  _status = 'Inference error: $error';
                });
            }
          },
          cancelOnError: false,
        );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Aequitas — Smoke Test'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        toolbarHeight: 44,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Model selector + download
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Model',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 6),
                    DropdownButton<ModelChoice>(
                      isExpanded: true,
                      value: _choice,
                      onChanged:
                          _downloading || _modelService.isReady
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
                    const SizedBox(height: 6),
                    const Text(
                      'maxTokens (total context budget, locked after load)',
                      style: TextStyle(fontSize: 11, color: Colors.grey),
                    ),
                    DropdownButton<int>(
                      isExpanded: true,
                      value: _maxTokens,
                      onChanged:
                          _downloading || _modelService.isReady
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
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        FilledButton.icon(
                          onPressed:
                              _downloading || _modelService.isReady
                                  ? null
                                  : _downloadAndLoad,
                          icon: const Icon(Icons.download),
                          label: const Text('Download + load'),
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
                      _status,
                      style: const TextStyle(color: Colors.grey, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 8),

            // Inference controls
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Smoke-test input',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    SelectableText(
                      _kSmokeTestInput,
                      style: const TextStyle(
                        fontStyle: FontStyle.italic,
                        color: Colors.blueGrey,
                      ),
                    ),
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      onPressed:
                          _modelService.isReady && !_generating
                              ? _runTextInference
                              : null,
                      icon: const Icon(Icons.play_arrow),
                      label: Text(
                        _generating ? 'Generating…' : 'Run text inference',
                      ),
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 8),

            // Thinking output
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Thinking',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 220),
                      child: SingleChildScrollView(
                        child: SelectableText(
                          _thinking.isEmpty
                              ? '(no thinking emitted yet)'
                              : _thinking,
                          style: const TextStyle(
                            fontFamily: 'Menlo',
                            fontSize: 12,
                            color: Colors.deepPurple,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 8),

            // Translation output
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Translation',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 160),
                      child: SingleChildScrollView(
                        child: SelectableText(
                          _translation.isEmpty
                              ? '(awaiting response)'
                              : _translation,
                          style: const TextStyle(fontSize: 14),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
