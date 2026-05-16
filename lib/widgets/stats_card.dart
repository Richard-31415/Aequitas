import 'package:flutter/material.dart';

/// Typed model for [StatsCard] data.
class StatsCardData {
  final int? ttftMs;
  final int? totalMs;
  final double? decodeTokPerSec;
  final int thinkingTokens;
  final int translationTokens;
  final int? rssIdleMb;
  final int? rssPeakMb;

  const StatsCardData({
    this.ttftMs,
    this.totalMs,
    this.decodeTokPerSec,
    this.thinkingTokens = 0,
    this.translationTokens = 0,
    this.rssIdleMb,
    this.rssPeakMb,
  });

  int get totalTokens => thinkingTokens + translationTokens;
}

/// Stats card ported verbatim from the reference impl's `_stat` / Wrap pattern.
///
/// Shows TTFT, Total, Speed (tok/s), Tokens (thinking/answer breakdown),
/// RSS idle, and RSS peak. All values default to "—" when null.
class StatsCard extends StatelessWidget {
  final StatsCardData data;

  const StatsCard({super.key, required this.data});

  @override
  Widget build(BuildContext context) {
    final rssIdleMb = data.rssIdleMb;
    final rssPeakMb = data.rssPeakMb;

    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.speed, size: 16, color: Colors.grey),
                const SizedBox(width: 6),
                const Text(
                  'Stats',
                  style: TextStyle(
                      fontWeight: FontWeight.bold, color: Colors.grey),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                _stat(
                  'TTFT',
                  data.ttftMs == null ? '—' : '${data.ttftMs} ms',
                ),
                _stat(
                  'Total',
                  data.totalMs == null
                      ? '—'
                      : '${(data.totalMs! / 1000).toStringAsFixed(2)} s',
                ),
                _stat(
                  'Speed',
                  data.decodeTokPerSec == null
                      ? '—'
                      : '${data.decodeTokPerSec!.toStringAsFixed(1)} tok/s',
                ),
                _stat(
                  'Tokens',
                  data.totalTokens == 0
                      ? '—'
                      : '${data.totalTokens}  '
                          '(${data.thinkingTokens} t · ${data.translationTokens} a)',
                ),
                _stat(
                  'RSS idle',
                  rssIdleMb == null ? '—' : '$rssIdleMb MB',
                ),
                _stat(
                  'RSS peak',
                  rssPeakMb == null
                      ? '—'
                      : '$rssPeakMb MB '
                          '(+${rssPeakMb - (rssIdleMb ?? 0)})',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _stat(String label, String value) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: const TextStyle(fontSize: 10, color: Colors.grey)),
        Text(
          value,
          style: const TextStyle(
            fontFamily: 'Menlo',
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}
