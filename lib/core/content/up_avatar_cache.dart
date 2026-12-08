import 'dart:async';

import 'bili_search_service.dart';

/// Small LRU-ish avatar resolver with a strict three-request concurrency cap.
/// Search cards can ask for a UP avatar without turning a page into a burst of
/// `/card` requests.
class UpAvatarCache {
  UpAvatarCache(this.service, {this.concurrency = 3});

  final BiliSearchService service;
  final int concurrency;
  final Map<int, String?> _cache = {};
  final Map<int, Future<String?>> _inflight = {};
  final List<_AvatarJob> _queue = [];
  int _active = 0;

  Future<String?> get(int mid) {
    if (_cache.containsKey(mid)) return Future.value(_cache[mid]);
    final pending = _inflight[mid];
    if (pending != null) return pending;
    final completer = Completer<String?>();
    final future = completer.future;
    _inflight[mid] = future;
    _queue.add(_AvatarJob(mid, completer));
    _pump();
    return future;
  }

  void _pump() {
    while (_active < concurrency && _queue.isNotEmpty) {
      final job = _queue.removeAt(0);
      _active++;
      unawaited(_load(job));
    }
  }

  Future<void> _load(_AvatarJob job) async {
    String? face;
    try {
      face = await service.userAvatar(job.mid);
    } catch (_) {
      face = null;
    }
    _cache[job.mid] = face;
    _inflight.remove(job.mid);
    if (!job.completer.isCompleted) job.completer.complete(face);
    _active--;
    _pump();
  }
}

class _AvatarJob {
  const _AvatarJob(this.mid, this.completer);

  final int mid;
  final Completer<String?> completer;
}
