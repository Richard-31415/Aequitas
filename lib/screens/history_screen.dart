import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/translation_session.dart';
import '../services/session_store.dart';
import '../widgets/airplane_badge.dart';

/// Lists every translation session ever run on this device, newest first.
///
/// Tap a row to expand into the full session view (source, thinking,
/// translation, reasoning summary, stats). The legal-review use case lives
/// here — a lawyer or advocate can review exactly what the model saw,
/// reasoned about, and produced for any past session.
///
/// "Clear all" is exposed in the overflow menu for handing the device to
/// someone else; it gates behind a confirm dialog.
class HistoryScreen extends StatefulWidget {
  final SessionStore store;
  const HistoryScreen({super.key, required this.store});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  late Future<List<TranslationSession>> _future;
  String? _filePath;

  @override
  void initState() {
    super.initState();
    _refresh();
    widget.store.filePath().then((p) {
      if (mounted) setState(() => _filePath = p);
    });
  }

  void _refresh() {
    setState(() {
      _future = widget.store.readRecent(limit: 500);
    });
  }

  Future<void> _confirmClearAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Clear all sessions?'),
        content: const Text(
          'Deletes every translation session stored on this device. '
          'This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete all'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await widget.store.clearAll();
      if (!mounted) return;
      _refresh();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('All sessions cleared.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('History'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        toolbarHeight: 44,
        actions: [
          PopupMenuButton<String>(
            tooltip: 'More',
            onSelected: (v) {
              if (v == 'clear') _confirmClearAll();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'clear', child: Text('Clear all sessions')),
            ],
          ),
          const AirplaneBadge(),
        ],
      ),
      body: FutureBuilder<List<TranslationSession>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text('Failed to read history: ${snap.error}'),
              ),
            );
          }
          final sessions = snap.data ?? const [];
          return Column(
            children: [
              if (sessions.isEmpty)
                Expanded(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.history,
                            size: 48,
                            color: Theme.of(context).colorScheme.outline,
                          ),
                          const SizedBox(height: 16),
                          const Text(
                            'No sessions yet.',
                            style: TextStyle(fontSize: 16),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Completed translations will appear here for review.',
                            style: TextStyle(
                              fontSize: 13,
                              color: Theme.of(context).colorScheme.outline,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else
                Expanded(
                  child: ListView.separated(
                    itemCount: sessions.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) => _SessionTile(session: sessions[i]),
                  ),
                ),
              if (_filePath != null)
                Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  child: Text(
                    'Stored locally · $_filePath',
                    style: TextStyle(
                      fontSize: 10,
                      fontFamily: 'monospace',
                      color: Theme.of(context).colorScheme.outline,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _SessionTile extends StatelessWidget {
  final TranslationSession session;
  const _SessionTile({required this.session});

  @override
  Widget build(BuildContext context) {
    final preview = session.translationBody.isNotEmpty
        ? session.translationBody
        : '(empty translation)';
    return ListTile(
      leading: Icon(
        session.sourceMode == 'audio' ? Icons.mic : Icons.text_fields,
        color: Theme.of(context).colorScheme.primary,
      ),
      title: Text(
        preview,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        _formatTimestamp(session.timestamp),
        style: const TextStyle(fontSize: 12),
      ),
      onTap: () {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => _SessionDetailScreen(session: session),
          ),
        );
      },
    );
  }
}

class _SessionDetailScreen extends StatelessWidget {
  final TranslationSession session;
  const _SessionDetailScreen({required this.session});

  Future<void> _copyAll(BuildContext context) async {
    final buf = StringBuffer()
      ..writeln('Aequitas session · ${session.timestamp.toIso8601String()}')
      ..writeln('Source mode: ${session.sourceMode}')
      ..writeln();
    if (session.sourceText != null) {
      buf
        ..writeln('Source text:')
        ..writeln(session.sourceText)
        ..writeln();
    }
    if (session.audioDurationSec != null) {
      buf
        ..writeln('Source audio: '
            '${session.audioDurationSec!.toStringAsFixed(2)} s, '
            '${session.audioBytesLength ?? "?"} bytes')
        ..writeln();
    }
    if (session.thinking.isNotEmpty) {
      buf
        ..writeln('Reasoning chain:')
        ..writeln(session.thinking)
        ..writeln();
    }
    buf
      ..writeln('Translation:')
      ..writeln(session.translationBody);
    if (session.reasoningSummary != null) {
      buf
        ..writeln()
        ..writeln("Translator's note: ${session.reasoningSummary}");
    }
    await Clipboard.setData(ClipboardData(text: buf.toString()));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Session copied to clipboard')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Session'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        toolbarHeight: 44,
        actions: [
          IconButton(
            tooltip: 'Copy session',
            icon: const Icon(Icons.copy_outlined),
            onPressed: () => _copyAll(context),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _SectionCard(
              icon: Icons.access_time,
              title: 'Recorded',
              body: SelectableText(_formatTimestamp(session.timestamp)),
            ),
            const SizedBox(height: 8),
            if (session.sourceText != null)
              _SectionCard(
                icon: Icons.text_fields,
                title: 'Source · text',
                body: SelectableText(
                  session.sourceText!,
                  style: const TextStyle(fontSize: 17, height: 1.35),
                ),
              )
            else
              _SectionCard(
                icon: Icons.mic,
                title: 'Source · audio',
                body: SelectableText(
                  '${session.audioDurationSec?.toStringAsFixed(2) ?? "?"} s · '
                  '${session.audioBytesLength ?? "?"} bytes\n'
                  '(raw audio is not persisted in v1 — only metadata)',
                  style: const TextStyle(fontSize: 14, height: 1.35),
                ),
              ),
            const SizedBox(height: 8),
            if (session.thinking.isNotEmpty)
              _SectionCard(
                icon: Icons.psychology_outlined,
                iconColor: Colors.amber,
                title: 'Reasoning chain',
                body: SelectableText(
                  session.thinking,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 13,
                    height: 1.4,
                  ),
                ),
              ),
            const SizedBox(height: 8),
            _SectionCard(
              icon: Icons.translate,
              iconColor: Colors.indigo,
              title: 'Translation',
              body: SelectableText(
                session.translationBody.isNotEmpty
                    ? session.translationBody
                    : '(empty)',
                style: const TextStyle(fontSize: 17, height: 1.35),
              ),
            ),
            if (session.reasoningSummary != null) ...[
              const SizedBox(height: 8),
              _SectionCard(
                icon: Icons.lightbulb_outline,
                iconColor: Colors.amber,
                title: "Translator's note",
                body: SelectableText(
                  session.reasoningSummary!,
                  style: const TextStyle(fontSize: 14, height: 1.4),
                ),
              ),
            ],
            if (session.ttftMs != null || session.totalMs != null) ...[
              const SizedBox(height: 8),
              _SectionCard(
                icon: Icons.bar_chart,
                title: 'Run statistics',
                body: SelectableText(
                  [
                    if (session.ttftMs != null) 'TTFT: ${session.ttftMs} ms',
                    if (session.totalMs != null)
                      'Total: ${(session.totalMs! / 1000).toStringAsFixed(2)} s',
                    if (session.decodeTokPerSec != null)
                      'Decode: ${session.decodeTokPerSec!.toStringAsFixed(1)} tok/s',
                    if (session.totalTokens != null)
                      'Tokens: ${session.totalTokens} '
                          '(thinking ${session.thinkingTokens ?? "?"}, '
                          'translation ${session.translationTokens ?? "?"})',
                  ].join('\n'),
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12,
                    height: 1.5,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  final IconData icon;
  final Color? iconColor;
  final String title;
  final Widget body;

  const _SectionCard({
    required this.icon,
    this.iconColor,
    required this.title,
    required this.body,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon,
                    size: 16,
                    color: iconColor ?? Theme.of(context).colorScheme.primary),
                const SizedBox(width: 6),
                Text(
                  title,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: iconColor ?? Theme.of(context).colorScheme.primary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            body,
          ],
        ),
      ),
    );
  }
}

String _formatTimestamp(DateTime dt) {
  final local = dt.toLocal();
  final y = local.year.toString().padLeft(4, '0');
  final mo = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  final h = local.hour.toString().padLeft(2, '0');
  final mi = local.minute.toString().padLeft(2, '0');
  final s = local.second.toString().padLeft(2, '0');
  return '$y-$mo-$d  $h:$mi:$s';
}
