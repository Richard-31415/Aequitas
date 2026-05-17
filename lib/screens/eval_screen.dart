// Aequitas — Eval screen (Block 2.2)
//
// Wires EvalRunner to a debug UI so the 50-case eval set can be run on device.
// Receives the already-loaded ModelService and InferenceService from HomeScreen
// so the same model instance is reused — no double-load.
//
// Layout:
//   AppBar (title + copy button)
//   → Config row (model label + maxTokens)
//   → Warning banner (keep screen on)
//   → Run / Cancel buttons + status text + progress bar
//   → Per-case result list (scrollable)
//   → Aggregate summary card (shown when EvalDone)

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'package:aequitas/eval/eval_case.dart';
import 'package:aequitas/eval/metrics.dart';
import 'package:aequitas/eval/run_eval.dart';
import 'package:aequitas/services/inference_service.dart';
import 'package:aequitas/services/model_service.dart';

// ---------------------------------------------------------------------------
// Per-case display data (assembled from CaseCompleted events)
// ---------------------------------------------------------------------------

class _CaseRow {
  final String id;
  final bool aequitasPass;
  final bool vanillaPass;
  final CaseMetrics aequitasMetrics;
  final CaseMetrics vanillaMetrics;

  _CaseRow({
    required this.id,
    required this.aequitasPass,
    required this.vanillaPass,
    required this.aequitasMetrics,
    required this.vanillaMetrics,
  });
}

// ---------------------------------------------------------------------------
// EvalScreen
// ---------------------------------------------------------------------------

class EvalScreen extends StatefulWidget {
  final ModelService modelService;
  final InferenceService inferenceService;

  const EvalScreen({
    super.key,
    required this.modelService,
    required this.inferenceService,
  });

  @override
  State<EvalScreen> createState() => _EvalScreenState();
}

class _EvalScreenState extends State<EvalScreen> {
  // Cases loaded from asset.
  List<EvalCase> _cases = [];
  bool _casesLoaded = false;
  String _loadError = '';

  // Run state.
  bool _running = false;
  bool _done = false;
  bool _cancelled = false;
  int _currentIndex = 0; // 1-based display index of case in progress
  int _totalCases = 0;
  String _statusText = '';
  String _currentPassLabel = ''; // e.g. "aequitas pass…"

  // Results.
  final List<_CaseRow> _rows = [];
  AggregateReport? _vanillaReport;
  AggregateReport? _aequitasReport;
  String _resultPath = '';

  // Start index for partial / resumed runs. 1-based in the UI text field
  // (matches the "Case 1/N" display); converted to 0-based when handed to
  // EvalRunner.
  final TextEditingController _startIndexCtrl = TextEditingController(text: '1');

  // For copy-to-clipboard of full results JSON.
  Map<String, Object?>? _resultsPayload;

  StreamSubscription<EvalProgress>? _evalSubscription;

  final ScrollController _listScroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _loadCases();
  }

  @override
  void dispose() {
    _evalSubscription?.cancel();
    _listScroll.dispose();
    _startIndexCtrl.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Asset loading
  // ---------------------------------------------------------------------------

  Future<void> _loadCases() async {
    try {
      final raw = await rootBundle.loadString('eval/cases.json');
      final list = jsonDecode(raw) as List<dynamic>;
      final cases = list
          .map((e) => EvalCase.fromJson(e as Map<String, Object?>))
          .toList();
      if (mounted) {
        setState(() {
          _cases = cases;
          _casesLoaded = true;
          _totalCases = cases.length;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _casesLoaded = true;
          _loadError = 'Failed to load cases.json: $e';
        });
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Run / Cancel
  // ---------------------------------------------------------------------------

  void _startEval() {
    if (!widget.modelService.isReady || _running || _cases.isEmpty) return;

    // Parse the start-index field. UI is 1-based; runner takes 0-based.
    // Empty or invalid → start at the beginning (index 0).
    final parsed = int.tryParse(_startIndexCtrl.text.trim()) ?? 1;
    final startIndex = (parsed - 1).clamp(0, _cases.length - 1);

    setState(() {
      _running = true;
      _done = false;
      _cancelled = false;
      _currentIndex = startIndex;
      _statusText = startIndex == 0
          ? 'Starting…'
          : 'Starting at case ${startIndex + 1}/${_cases.length}…';
      _currentPassLabel = '';
      _rows.clear();
      _vanillaReport = null;
      _aequitasReport = null;
      _resultPath = '';
      _resultsPayload = null;
    });

    final runner = EvalRunner(widget.inferenceService, widget.modelService);

    _evalSubscription =
        runner.runAll(_cases, startIndex: startIndex).listen(
      (event) {
        if (!mounted) return;
        switch (event) {
          case CaseStarted(:final index, :final total, :final case_):
            setState(() {
              _currentIndex = index + 1;
              _totalCases = total;
              _statusText = 'Case ${index + 1}/$total — ${case_.id}';
              _currentPassLabel = 'running…';
            });

          case CaseCompleted(
              :final case_,
              :final vanillaMetrics,
              :final aequitasMetrics,
            ):
            final aPass = aequitasMetrics.expectedPhrasesPresent &&
                aequitasMetrics.mustNotContainSatisfied &&
                aequitasMetrics.thinkingHasSubstance &&
                aequitasMetrics.outputFormatCompliant;
            final vPass = vanillaMetrics.expectedPhrasesPresent &&
                vanillaMetrics.mustNotContainSatisfied &&
                vanillaMetrics.thinkingHasSubstance &&
                vanillaMetrics.outputFormatCompliant;
            setState(() {
              _rows.add(_CaseRow(
                id: case_.id,
                aequitasPass: aPass,
                vanillaPass: vPass,
                aequitasMetrics: aequitasMetrics,
                vanillaMetrics: vanillaMetrics,
              ));
              _currentPassLabel = '';
            });
            // Auto-scroll list to bottom.
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (_listScroll.hasClients) {
                _listScroll.animateTo(
                  _listScroll.position.maxScrollExtent,
                  duration: const Duration(milliseconds: 120),
                  curve: Curves.linear,
                );
              }
            });

          case EvalDone(:final vanilla, :final aequitas, :final jsonResultPath):
            setState(() {
              _running = false;
              _done = true;
              _vanillaReport = vanilla;
              _aequitasReport = aequitas;
              _resultPath = jsonResultPath;
              _statusText = 'Done — ${_rows.length}/${_cases.length} cases';
            });
            _buildResultsPayload(vanilla, aequitas);

          case EvalError(:final case_, :final error):
            setState(() {
              _statusText =
                  'Error${case_ != null ? " on ${case_.id}" : ""}: $error';
            });
        }
      },
      onError: (Object e) {
        if (!mounted) return;
        setState(() {
          _running = false;
          _statusText = 'Stream error: $e';
        });
      },
      onDone: () {
        if (!mounted) return;
        // EvalDone sets _running = false; this handles unexpected early close.
        if (mounted && _running) {
          setState(() {
            _running = false;
          });
        }
      },
      cancelOnError: false,
    );
  }

  void _cancelEval() {
    _evalSubscription?.cancel();
    _evalSubscription = null;
    setState(() {
      _running = false;
      _cancelled = true;
      _statusText = 'Cancelled at case $_currentIndex/$_totalCases';
    });
  }

  /// Scans eval/results/*.jsonl, finds the most recent file by name (ISO
  /// timestamps sort lexicographically), and returns the highest
  /// `case_completed` index inside it. Returns null when there's no prior run.
  Future<int?> _findLastCompletedCase() async {
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final dir = Directory('${docsDir.path}/eval/results');
      if (!await dir.exists()) return null;
      final entries = await dir.list().toList();
      final jsonlFiles = entries
          .whereType<File>()
          .where((f) => f.path.endsWith('.jsonl'))
          .toList();
      if (jsonlFiles.isEmpty) return null;
      jsonlFiles.sort((a, b) => b.path.compareTo(a.path));
      final latest = jsonlFiles.first;

      final lines = await latest.readAsLines();
      int? maxIdx;
      for (final line in lines) {
        if (line.isEmpty) continue;
        try {
          final obj = jsonDecode(line) as Map<String, Object?>;
          if (obj['kind'] == 'case_completed') {
            final idx = obj['index'];
            if (idx is int && (maxIdx == null || idx > maxIdx)) {
              maxIdx = idx;
            }
          }
        } catch (_) {
          // skip malformed lines
        }
      }
      return maxIdx;
    } catch (_) {
      return null;
    }
  }

  Future<void> _resumeFromLast() async {
    final last = await _findLastCompletedCase();
    if (!mounted) return;
    if (last == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No prior eval runs found on device')),
      );
      return;
    }
    final resumeAt0 = last + 1;
    if (resumeAt0 >= _cases.length) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Last run already completed all cases'),
        ),
      );
      return;
    }
    setState(() {
      _startIndexCtrl.text = '${resumeAt0 + 1}'; // 1-based in the field
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Resuming at case ${resumeAt0 + 1}/${_cases.length} '
          '(last completed: ${last + 1})',
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Results JSON (for clipboard copy)
  // EvalRunner already writes the file; we reconstruct a clipboard payload
  // from the same data so the user can also paste it elsewhere.
  // ---------------------------------------------------------------------------

  Future<void> _buildResultsPayload(
    AggregateReport vanilla,
    AggregateReport aequitas,
  ) async {
    // Try reading the file EvalRunner already wrote.
    if (_resultPath.isNotEmpty) {
      try {
        final content = await File(_resultPath).readAsString();
        final decoded = jsonDecode(content) as Map<String, Object?>;
        if (mounted) setState(() => _resultsPayload = decoded);
        return;
      } catch (_) {
        // fall through to reconstructed payload
      }
    }

    // Fallback: reconstruct from in-memory data.
    final now = DateTime.now().toIso8601String();
    final payload = <String, Object?>{
      'timestamp': now,
      'config': {
        'model': widget.modelService.currentChoice?.label ?? 'Gemma 4 E4B',
        'maxTokens': widget.modelService.maxTokens,
      },
      'vanilla': vanilla.toJson(),
      'aequitas': aequitas.toJson(),
      'cases': _rows
          .map((r) => {
                'id': r.id,
                'vanilla': r.vanillaMetrics.toJson(),
                'aequitas': r.aequitasMetrics.toJson(),
              })
          .toList(),
    };

    // Persist fallback payload.
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final resultsDir = Directory('${docsDir.path}/eval/results');
      await resultsDir.create(recursive: true);
      final timestamp = now.replaceAll(':', '-');
      final file = File('${resultsDir.path}/$timestamp.json');
      const encoder = JsonEncoder.withIndent('  ');
      await file.writeAsString(encoder.convert(payload));
    } catch (_) {}

    if (mounted) setState(() => _resultsPayload = payload);
  }

  void _copyResults() {
    final payload = _resultsPayload;
    if (payload == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No results to copy yet')),
      );
      return;
    }
    const encoder = JsonEncoder.withIndent('  ');
    Clipboard.setData(ClipboardData(text: encoder.convert(payload)));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Results JSON copied to clipboard'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final modelReady = widget.modelService.isReady;
    final canRun = modelReady && _casesLoaded && !_running && _cases.isNotEmpty;
    final progress =
        _totalCases > 0 ? _currentIndex / _totalCases : 0.0;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _casesLoaded && _cases.isNotEmpty
              ? 'Aequitas Eval (${_cases.length} cases)'
              : 'Aequitas Eval',
        ),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        toolbarHeight: 44,
        actions: [
          IconButton(
            tooltip: 'Copy results JSON to clipboard',
            icon: const Icon(Icons.content_copy_outlined),
            onPressed: _resultsPayload != null ? _copyResults : null,
          ),
        ],
      ),
      body: _casesLoaded
          ? _loadError.isNotEmpty
              ? _buildError()
              : _buildBody(canRun, modelReady, progress)
          : const Center(child: CircularProgressIndicator()),
    );
  }

  Widget _buildError() {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Text(
        _loadError,
        style: const TextStyle(color: Colors.red),
      ),
    );
  }

  Widget _buildBody(bool canRun, bool modelReady, double progress) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Keep-screen-on banner (shown when running).
        if (_running)
          Container(
            color: Colors.amber.shade100,
            padding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: const Row(
              children: [
                Icon(Icons.warning_amber_rounded,
                    size: 16, color: Colors.orange),
                SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Keep screen on — backgrounding will suspend the run. '
                    '~8 min for full 50-case eval.',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ),
          ),

        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Config row.
              Row(
                children: [
                  const Icon(Icons.memory_outlined, size: 14,
                      color: Colors.grey),
                  const SizedBox(width: 4),
                  Text(
                    widget.modelService.currentChoice?.label ??
                        'Gemma 4 E4B',
                    style: const TextStyle(
                        fontSize: 12, color: Colors.grey),
                  ),
                  const SizedBox(width: 12),
                  const Icon(Icons.tune, size: 14, color: Colors.grey),
                  const SizedBox(width: 4),
                  Text(
                    'maxTokens: ${widget.modelService.maxTokens}',
                    style: const TextStyle(
                        fontSize: 12, color: Colors.grey),
                  ),
                  if (!modelReady) ...[
                    const SizedBox(width: 12),
                    const Text(
                      'Model not loaded',
                      style: TextStyle(
                          fontSize: 12, color: Colors.orange),
                    ),
                  ],
                ],
              ),

              const SizedBox(height: 8),

              // Action row.
              Row(
                children: [
                  FilledButton.icon(
                    onPressed: canRun ? _startEval : null,
                    icon: const Icon(Icons.play_arrow, size: 18),
                    label: const Text('Run'),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: _running ? _cancelEval : null,
                    icon: const Icon(Icons.stop, size: 18),
                    label: const Text('Cancel'),
                  ),
                ],
              ),

              const SizedBox(height: 8),

              // Start-index + Resume controls. Lets the user kick off a partial
              // run from a specific case (1-based, matches the case counter
              // display), or auto-fill that field from the latest JSONL.
              Row(
                children: [
                  const Text('Start at #',
                      style: TextStyle(fontSize: 12, color: Colors.grey)),
                  const SizedBox(width: 6),
                  SizedBox(
                    width: 64,
                    height: 32,
                    child: TextField(
                      controller: _startIndexCtrl,
                      enabled: !_running,
                      keyboardType: TextInputType.number,
                      style: const TextStyle(fontSize: 13),
                      decoration: const InputDecoration(
                        isDense: true,
                        contentPadding:
                            EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '/ ${_cases.length}',
                    style:
                        const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                  const SizedBox(width: 12),
                  TextButton.icon(
                    onPressed: (_casesLoaded && !_running)
                        ? _resumeFromLast
                        : null,
                    icon: const Icon(Icons.replay, size: 16),
                    label: const Text('Resume from last',
                        style: TextStyle(fontSize: 12)),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 8),

              // Status text.
              Text(
                _statusText.isNotEmpty
                    ? _statusText +
                        (_currentPassLabel.isNotEmpty
                            ? ' — $_currentPassLabel'
                            : '')
                    : (_casesLoaded
                        ? 'Ready — ${_cases.length} cases loaded'
                        : 'Loading cases…'),
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),

              const SizedBox(height: 4),

              // Progress bar (hidden when not running and not done).
              if (_running || _done || _cancelled)
                LinearProgressIndicator(
                  value: _running ? progress : (_done ? 1.0 : progress),
                ),
            ],
          ),
        ),

        const SizedBox(height: 8),

        // Per-case results list.
        if (_rows.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(
              'Per-case results',
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ),

        Expanded(
          child: _rows.isEmpty
              ? const SizedBox.shrink()
              : ListView.builder(
                  controller: _listScroll,
                  padding:
                      const EdgeInsets.fromLTRB(8, 4, 8, 8),
                  itemCount: _rows.length,
                  itemBuilder: (ctx, i) => _CaseRowTile(row: _rows[i]),
                ),
        ),

        // Aggregate summary card.
        if (_done &&
            _vanillaReport != null &&
            _aequitasReport != null)
          _AggregateCard(
            vanilla: _vanillaReport!,
            aequitas: _aequitasReport!,
            resultPath: _resultPath,
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Per-case row tile
// ---------------------------------------------------------------------------

class _CaseRowTile extends StatefulWidget {
  final _CaseRow row;
  const _CaseRowTile({required this.row});

  @override
  State<_CaseRowTile> createState() => _CaseRowTileState();
}

class _CaseRowTileState extends State<_CaseRowTile> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final r = widget.row;
    return InkWell(
      onTap: () => setState(() => _expanded = !_expanded),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    r.id,
                    style: const TextStyle(fontSize: 12,
                        fontFamily: 'monospace'),
                  ),
                ),
                const SizedBox(width: 8),
                const Text('aeq ', style: TextStyle(fontSize: 11,
                    color: Colors.grey)),
                Text(r.aequitasPass ? '✅' : '❌',
                    style: const TextStyle(fontSize: 13)),
                const SizedBox(width: 8),
                const Text('van ', style: TextStyle(fontSize: 11,
                    color: Colors.grey)),
                Text(r.vanillaPass ? '✅' : '❌',
                    style: const TextStyle(fontSize: 13)),
                const SizedBox(width: 4),
                Icon(
                  _expanded
                      ? Icons.expand_less
                      : Icons.expand_more,
                  size: 14,
                  color: Colors.grey,
                ),
              ],
            ),
            if (_expanded)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
                child: _MetricDetail(
                  aequitas: r.aequitasMetrics,
                  vanilla: r.vanillaMetrics,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _MetricDetail extends StatelessWidget {
  final CaseMetrics aequitas;
  final CaseMetrics vanilla;
  const _MetricDetail({required this.aequitas, required this.vanilla});

  @override
  Widget build(BuildContext context) {
    return Table(
      columnWidths: const {
        0: FlexColumnWidth(2.5),
        1: FixedColumnWidth(56),
        2: FixedColumnWidth(56),
      },
      children: [
        _headerRow(),
        _metricRow(
          'Expected phrases',
          aequitas.expectedPhrasesPresent,
          vanilla.expectedPhrasesPresent,
        ),
        _metricRow(
          'Must-not-contain',
          aequitas.mustNotContainSatisfied,
          vanilla.mustNotContainSatisfied,
        ),
        _metricRow(
          'Thinking substance',
          aequitas.thinkingHasSubstance,
          vanilla.thinkingHasSubstance,
        ),
        _metricRow(
          'Format compliant',
          aequitas.outputFormatCompliant,
          vanilla.outputFormatCompliant,
        ),
      ],
    );
  }

  TableRow _headerRow() {
    return TableRow(
      decoration: BoxDecoration(color: Colors.grey.shade100),
      children: const [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Text('Metric',
              style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold)),
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Text('Aeq',
              style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold)),
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Text('Van',
              style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }

  TableRow _metricRow(String label, bool aeq, bool van) {
    return TableRow(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
          child: Text(label, style: const TextStyle(fontSize: 10)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
          child: Text(aeq ? '✅' : '❌', style: const TextStyle(fontSize: 11)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
          child: Text(van ? '✅' : '❌', style: const TextStyle(fontSize: 11)),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Aggregate summary card
// ---------------------------------------------------------------------------

class _AggregateCard extends StatelessWidget {
  final AggregateReport vanilla;
  final AggregateReport aequitas;
  final String resultPath;

  const _AggregateCard({
    required this.vanilla,
    required this.aequitas,
    required this.resultPath,
  });

  String _pct(double rate) => '${(rate * 100).toStringAsFixed(1)}%';

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.bar_chart, size: 16, color: Colors.indigo),
                const SizedBox(width: 6),
                Text(
                  'Aggregate (${aequitas.caseCount} cases)',
                  style: const TextStyle(
                      fontWeight: FontWeight.bold, color: Colors.indigo),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Table(
              columnWidths: const {
                0: FlexColumnWidth(3),
                1: FixedColumnWidth(72),
                2: FixedColumnWidth(72),
              },
              children: [
                _headerRow(),
                _aggRow(
                  'Expected phrases',
                  _pct(aequitas.expectedPhrasePresentRate),
                  _pct(vanilla.expectedPhrasePresentRate),
                ),
                _aggRow(
                  'MNC violations',
                  _pct(aequitas.mustNotContainViolationRate),
                  _pct(vanilla.mustNotContainViolationRate),
                ),
                _aggRow(
                  'Thinking subst.',
                  _pct(aequitas.thinkingSubstanceRate),
                  _pct(vanilla.thinkingSubstanceRate),
                ),
                _aggRow(
                  'Format compliant',
                  _pct(aequitas.outputFormatComplianceRate),
                  _pct(vanilla.outputFormatComplianceRate),
                ),
              ],
            ),
            if (resultPath.isNotEmpty &&
                !resultPath.startsWith('(write failed')) ...[
              const SizedBox(height: 8),
              Text(
                'Saved: ${resultPath.split('/').last}',
                style: const TextStyle(fontSize: 10, color: Colors.grey),
              ),
              const Text(
                'Retrieve via Files app → On My iPhone → Aequitas → eval/results/',
                style: TextStyle(fontSize: 10, color: Colors.grey),
              ),
            ],
          ],
        ),
      ),
    );
  }

  TableRow _headerRow() {
    return TableRow(
      decoration: BoxDecoration(color: Colors.grey.shade100),
      children: const [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 4, vertical: 3),
          child: Text('Metric',
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 4, vertical: 3),
          child: Text('Aequitas',
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: Colors.indigo)),
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 4, vertical: 3),
          child: Text('Vanilla',
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: Colors.deepOrange)),
        ),
      ],
    );
  }

  TableRow _aggRow(String label, String aeqVal, String vanVal) {
    return TableRow(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Text(label, style: const TextStyle(fontSize: 11)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Text(aeqVal,
              style: const TextStyle(
                  fontSize: 11, color: Colors.indigo)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Text(vanVal,
              style: const TextStyle(
                  fontSize: 11, color: Colors.deepOrange)),
        ),
      ],
    );
  }
}
