import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../models/translation_session.dart';

/// On-device persistence for completed translation sessions.
///
/// Stores sessions as JSONL (one JSON object per line) in
/// `<app_documents>/sessions.jsonl`. Append-only — never edits past
/// entries — so the file doubles as an audit log.
///
/// Storage is intentionally local-only and unencrypted in v1. The CLAUDE.md
/// privacy stance is "the asylum narrative never leaves the device"; we
/// satisfy that with file-system isolation (the iOS app sandbox), not with
/// encryption-at-rest. v1.1 should add an opt-in passphrase-encrypted store
/// for clinic deployments where shared devices are common.
///
/// Concurrency: a [_writeLock] serializes appends so two near-simultaneous
/// inferences (e.g., the user hammering the Translate button before the
/// previous run finishes UI cleanup) can't interleave half-written JSON
/// lines. Reads are not locked — they tolerate seeing the most recently
/// appended line even mid-write because each line is self-contained.
class SessionStore {
  static const _filename = 'sessions.jsonl';

  Future<File>? _cachedFile;
  Future<void> _writeLock = Future.value();

  /// Returns the underlying sessions file, creating it (and its parent
  /// directory) on first call. Cached for the lifetime of this store.
  Future<File> _file() {
    return _cachedFile ??= () async {
      final dir = await getApplicationDocumentsDirectory();
      final f = File('${dir.path}/$_filename');
      if (!await f.exists()) {
        await f.create(recursive: true);
      }
      return f;
    }();
  }

  /// Appends [session] as a single JSON line. Awaits any in-flight append
  /// first so concurrent calls don't interleave bytes.
  Future<void> append(TranslationSession session) async {
    final completer = Completer<void>();
    final prev = _writeLock;
    _writeLock = completer.future;
    try {
      await prev;
      final file = await _file();
      final line = '${jsonEncode(session.toJson())}\n';
      await file.writeAsString(line, mode: FileMode.append, flush: true);
    } finally {
      completer.complete();
    }
  }

  /// Reads all sessions in chronological order (oldest first).
  ///
  /// Tolerates malformed lines (skips them with a debug log rather than
  /// throwing) so a single corrupt entry can't render the whole history
  /// unreadable. Returns an empty list if the file does not exist yet.
  Future<List<TranslationSession>> readAll() async {
    final file = await _file();
    if (!await file.exists()) return const [];

    final raw = await file.readAsString();
    if (raw.isEmpty) return const [];

    final sessions = <TranslationSession>[];
    for (final line in raw.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      try {
        final json = jsonDecode(trimmed) as Map<String, dynamic>;
        sessions.add(TranslationSession.fromJson(json));
      } catch (_) {
        // Skip malformed lines silently rather than failing the whole read.
        continue;
      }
    }
    return sessions;
  }

  /// Returns the most recent [limit] sessions, newest first.
  /// Useful for the History screen which shows a reverse-chronological list.
  Future<List<TranslationSession>> readRecent({int limit = 100}) async {
    final all = await readAll();
    final reversed = all.reversed.toList();
    return reversed.length > limit ? reversed.sublist(0, limit) : reversed;
  }

  /// Erases all stored sessions. Surfaced from the History screen as a
  /// destructive action behind a confirm dialog so a user can clear the
  /// record before handing the device to someone else.
  Future<void> clearAll() async {
    final completer = Completer<void>();
    final prev = _writeLock;
    _writeLock = completer.future;
    try {
      await prev;
      final file = await _file();
      if (await file.exists()) {
        await file.writeAsString('', flush: true);
      }
    } finally {
      completer.complete();
    }
  }

  /// Path to the on-disk sessions file, for use in diagnostics or
  /// the "where's my data" footer on the History screen.
  Future<String> filePath() async => (await _file()).path;
}
