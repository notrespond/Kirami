import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../storage/app_storage.dart';

/// Persistent memory for the local AI comment filter:
/// - [whitelistMids]: users manually cleared by the user ("误判放行")
/// - [offenderMids]: LRU-bounded set (max 500) of high-confidence bot mids
class AiCommentMemoryState {
  AiCommentMemoryState({
    Set<int>? whitelistMids,
    Set<int>? offenderMids,
  }) : whitelistMids = UnmodifiableSetView(Set<int>.from(whitelistMids ?? const {})),
       offenderMids = LinkedHashSet<int>.from(offenderMids ?? const <int>{});

  static const int maxOffenders = 500;

  final Set<int> whitelistMids;
  final LinkedHashSet<int> offenderMids;

  AiCommentMemoryState allowMid(int mid) {
    if (mid <= 0) return this;
    final nextWhitelist = Set<int>.from(whitelistMids)..add(mid);
    final nextOffenders = LinkedHashSet<int>.from(offenderMids)..remove(mid);
    return AiCommentMemoryState(
      whitelistMids: nextWhitelist,
      offenderMids: nextOffenders,
    );
  }

  AiCommentMemoryState recordOffenders(Iterable<int> mids) {
    final candidates = [
      for (final mid in mids)
        if (mid > 0 && !whitelistMids.contains(mid)) mid,
    ];
    if (candidates.isEmpty) return this;
    final next = LinkedHashSet<int>.from(offenderMids);
    var changed = false;
    for (final mid in candidates) {
      if (next.contains(mid)) {
        // Refresh recency at tail if not already last.
        if (next.last != mid) {
          next.remove(mid);
          next.add(mid);
          changed = true;
        }
        continue;
      }
      next.add(mid);
      changed = true;
      while (next.length > maxOffenders) {
        next.remove(next.first);
      }
    }
    if (!changed) return this;
    return AiCommentMemoryState(
      whitelistMids: whitelistMids,
      offenderMids: next,
    );
  }

  AiCommentMemoryState clearOffenders() {
    if (offenderMids.isEmpty) return this;
    return AiCommentMemoryState(whitelistMids: whitelistMids);
  }

  Map<String, Object?> toJson() => {
    'version': 1,
    'whitelistMids': whitelistMids.toList(),
    'offenderMids': offenderMids.toList(),
  };

  factory AiCommentMemoryState.fromJson(Map<String, dynamic> json) {
    final whitelist = <int>{};
    final rawWhitelist = json['whitelistMids'];
    if (rawWhitelist is List) {
      for (final value in rawWhitelist) {
        final mid = _parsePositiveInt(value);
        if (mid != null) whitelist.add(mid);
      }
    }
    final offenders = <int>{};
    final rawOffenders = json['offenderMids'];
    if (rawOffenders is List) {
      for (final value in rawOffenders) {
        final mid = _parsePositiveInt(value);
        if (mid != null && !whitelist.contains(mid)) {
          offenders.remove(mid);
          offenders.add(mid);
          while (offenders.length > maxOffenders) {
            offenders.remove(offenders.first);
          }
        }
      }
    }
    return AiCommentMemoryState(
      whitelistMids: whitelist,
      offenderMids: offenders,
    );
  }
}

/// Atomic file store for [AiCommentMemoryState].
class AiCommentMemoryStore {
  AiCommentMemoryStore({this.directory});

  final Directory? directory;
  Future<void> _saveChain = Future.value();

  Future<File> _file() async {
    final root = directory ?? await AppStorage.ensurePiliPalaDataDir();
    if (!await root.exists()) {
      await AppStorage.retryFileSystem(() => root.create(recursive: true));
    }
    return File(p.join(root.path, 'ai_comment_memory.json'));
  }

  Future<AiCommentMemoryState> load() async {
    final file = await _file();
    if (!await file.exists()) return AiCommentMemoryState();
    final raw = await file.readAsString();
    if (raw.trim().isEmpty) return AiCommentMemoryState();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return AiCommentMemoryState();
      return AiCommentMemoryState.fromJson(decoded);
    } on FormatException {
      return AiCommentMemoryState();
    }
  }

  Future<void> save(AiCommentMemoryState state) {
    final next = _saveChain
        .catchError((Object _) {})
        .then((_) => _write(state));
    _saveChain = next;
    return next;
  }

  Future<void> flush() => _saveChain;

  Future<void> _write(AiCommentMemoryState state) async {
    final file = await _file();
    await AppStorage.writeFileAtomically(file, jsonEncode(state.toJson()));
  }
}

int? _parsePositiveInt(Object? value) {
  final parsed = switch (value) {
    int v => v,
    num v => v.toInt(),
    String v => int.tryParse(v),
    _ => null,
  };
  return parsed != null && parsed > 0 ? parsed : null;
}
