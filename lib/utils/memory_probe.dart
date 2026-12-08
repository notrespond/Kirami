import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:canvas_danmaku/models/danmaku_item.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:webview_windows/webview_windows.dart';

import '../core/player/player_engine.dart';
import '../features/anime/danmaku/anime_danmaku_service.dart';
import '../features/anime/engine/webview_sniff_resolver.dart';
import '../providers/preview_playback_provider.dart';

/// Profile/probe-only memory diagnostics registry.
///
/// Stores only [WeakReference] handles to tracked controllers/sessions so it
/// never keeps disposed objects alive. In standard Release builds (without
/// `--dart-define=MEMORY_PROBE=true`), [enabled] compiles to `false`.
abstract final class MemoryProbe {
  static const bool enabled =
      kProfileMode ||
      bool.fromEnvironment('MEMORY_PROBE', defaultValue: false);

  static const String _logPath = String.fromEnvironment('MEMORY_PROBE_LOG');

  static bool _registered = false;

  static final List<WeakReference<AnimeDanmakuService>> _danmakuServices = [];
  static final List<WeakReference<Object>> _playerSessions = [];
  static final List<WeakReference<Object>> _animeSessions = [];
  static final List<WeakReference<Object>> _liveSessions = [];
  static final Map<String, WeakReference<Object>> _homeFeeds = {};
  static final Map<int, WeakReference<Object>> _commentFeeds = {};
  static final Map<String, WeakReference<Object>> _relatedVideos = {};
  static int Function(Object)? _homeFeedItemCount;
  static int Function(Object)? _commentFeedItemCount;
  static int Function(Object)? _relatedVideoItemCount;

  static void ensureRegistered() {
    if (!enabled || _registered) return;
    _registered = true;
    try {
      developer.registerExtension('ext.kirami.memoryStats', (
        method,
        parameters,
      ) async {
        final data = snapshot();
        return developer.ServiceExtensionResponse.result(jsonEncode(data));
      });
    } catch (_) {
      // Extensions are unavailable in Release/headless test environments.
    }
  }

  static void trackAnimeDanmakuService(AnimeDanmakuService service) {
    if (!enabled) return;
    _pruneList(_danmakuServices);
    _danmakuServices.add(WeakReference(service));
  }

  static void trackPlayerSession(Object session) {
    if (!enabled) return;
    _pruneList(_playerSessions);
    _playerSessions.add(WeakReference(session));
  }

  static void trackAnimeSession(Object session) {
    if (!enabled) return;
    _pruneList(_animeSessions);
    _animeSessions.add(WeakReference(session));
  }

  static void trackLiveSession(Object session) {
    if (!enabled) return;
    _pruneList(_liveSessions);
    _liveSessions.add(WeakReference(session));
  }

  static void trackHomeFeed(
    String channelName,
    Object controller,
    int Function(Object) itemCount,
  ) {
    if (!enabled) return;
    _homeFeedItemCount = itemCount;
    _homeFeeds[channelName] = WeakReference(controller);
  }

  static void trackCommentFeed(
    int aid,
    Object controller,
    int Function(Object) itemCount,
  ) {
    if (!enabled) return;
    _commentFeedItemCount = itemCount;
    _commentFeeds[aid] = WeakReference(controller);
  }

  static void untrackCommentFeed(int aid, Object controller) {
    if (!enabled) return;
    final current = _commentFeeds[aid]?.target;
    if (current == null || identical(current, controller)) {
      _commentFeeds.remove(aid);
    }
  }

  static void trackRelatedVideos(
    String bvid,
    Object list,
    int Function(Object) itemCount,
  ) {
    if (!enabled) return;
    _relatedVideoItemCount = itemCount;
    _relatedVideos[bvid] = WeakReference(list);
  }

  static Map<String, Object?> snapshot({String? tag}) {
    final imgCache = PaintingBinding.instance.imageCache;
    _pruneList(_danmakuServices);
    _pruneList(_playerSessions);
    _pruneList(_animeSessions);
    _pruneList(_liveSessions);
    _pruneMap(_homeFeeds);
    _pruneMap(_commentFeeds);
    _pruneMap(_relatedVideos);

    var danmakuEpisodes = 0;
    var danmakuComments = 0;
    for (final ref in _danmakuServices) {
      final target = ref.target;
      if (target == null) continue;
      danmakuEpisodes += target.cachedEpisodeCount;
      danmakuComments += target.cachedCommentCount;
    }

    var homeFeedItems = 0;
    final homeChannels = <String, int>{};
    final homeCounter = _homeFeedItemCount;
    if (homeCounter != null) {
      for (final entry in _homeFeeds.entries) {
        final target = entry.value.target;
        if (target == null) continue;
        final count = homeCounter(target);
        homeChannels[entry.key] = count;
        homeFeedItems += count;
      }
    }

    var commentItems = 0;
    final commentCounter = _commentFeedItemCount;
    if (commentCounter != null) {
      for (final ref in _commentFeeds.values) {
        final target = ref.target;
        if (target != null) commentItems += commentCounter(target);
      }
    }

    var relatedItems = 0;
    final relatedCounter = _relatedVideoItemCount;
    if (relatedCounter != null) {
      for (final ref in _relatedVideos.values) {
        final target = ref.target;
        if (target != null) relatedItems += relatedCounter(target);
      }
    }

    final preview = PreviewPlaybackController.debugLatest;
    final sniff = WebViewSniffResolver.debugStats;
    final rssBytes = ProcessInfo.currentRss;
    final maxRssBytes = ProcessInfo.maxRss;

    return <String, Object?>{
      'ts': DateTime.now().toIso8601String(),
      'tag': ?tag,
      'process': {
        'pid': pid,
        'rssBytes': rssBytes,
        'maxRssBytes': maxRssBytes,
      },
      'imageCache': {
        'currentSize': imgCache.currentSize,
        'maximumSize': imgCache.maximumSize,
        'currentSizeBytes': imgCache.currentSizeBytes,
        'maximumSizeBytes': imgCache.maximumSizeBytes,
        'liveImageCount': imgCache.liveImageCount,
        'pendingImageCount': imgCache.pendingImageCount,
      },
      'danmakuDisposer': {
        'pendingCount': DanmakuImageDisposer.pendingCount,
        'inFlightCount': DanmakuImageDisposer.inFlightCount,
        'totalEnqueued': DanmakuImageDisposer.totalEnqueued,
        'totalDisposed': DanmakuImageDisposer.totalDisposed,
      },
      'playerEngine': {
        'hasPlayer': PlayerEngine.hasPlayer,
        'hasVideoController': PlayerEngine.hasVideoController,
        'hasOwner': PlayerEngine.hasOwner,
        'ownerType': PlayerEngine.ownerRuntimeType,
        'hasExternalMedia': PlayerEngine.hasExternalMedia,
        'shaderChainActive': PlayerEngine.shaderChainActive,
      },
      'sessionsAlive': {
        'playerSession': _playerSessions.length,
        'animePlaybackSession': _animeSessions.length,
        'liveSession': _liveSessions.length,
      },
      'preview': {
        'activePlayerCount': PreviewPlaybackController.activePlayerCount,
        'bvid': preview?.bvid,
        'pinned': preview?.pinned ?? false,
        'loading': preview?.loading ?? false,
        'ready': preview?.ready ?? false,
        'hasController': preview?.videoController != null,
      },
      'webview': {
        'activeControllerCount': WebviewController.activeControllerCount,
        'sniffHasController': sniff.hasController,
        'sniffInitializing': sniff.initializing,
        'sniffHasActiveTask': sniff.hasActiveTask,
      },
      'animeDanmakuCache': {
        'serviceCount': _danmakuServices.length,
        'cachedEpisodes': danmakuEpisodes,
        'cachedComments': danmakuComments,
      },
      'providers': {
        'homeChannelFeeds': _homeFeeds.length,
        'homeFeedItems': homeFeedItems,
        'homeChannels': homeChannels,
        'commentFeeds': _commentFeeds.length,
        'commentFeedItems': commentItems,
        'relatedVideoEntries': _relatedVideos.length,
        'relatedVideoItems': relatedItems,
      },
    };
  }

  static void logEvent(String event, {Map<String, Object?>? extra}) {
    if (!enabled) return;
    final payload = <String, Object?>{
      'ts': DateTime.now().toIso8601String(),
      'event': event,
      ...?extra,
    };
    final line = '[mem-probe] ${jsonEncode(payload)}';
    debugPrint(line);
    _appendLogLine(line);
  }

  static void logSnapshot(String tag) {
    if (!enabled) return;
    final line = '[mem-probe] ${jsonEncode(snapshot(tag: tag))}';
    debugPrint(line);
    _appendLogLine(line);
  }

  static void _appendLogLine(String line) {
    if (_logPath.isEmpty) return;
    try {
      File(_logPath).writeAsStringSync('$line\n', mode: FileMode.append);
    } catch (_) {}
  }

  static void _pruneList<T extends Object>(List<WeakReference<T>> list) {
    list.removeWhere((ref) => ref.target == null);
  }

  static void _pruneMap<K, V extends Object>(Map<K, WeakReference<V>> map) {
    map.removeWhere((_, ref) => ref.target == null);
  }
}
