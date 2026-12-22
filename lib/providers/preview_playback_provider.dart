import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../core/network/api_exception.dart';
import '../core/player/bili_playback_service.dart';
import '../core/player/player_engine.dart';
import '../models/playback_stream.dart';
import '../models/video_detail.dart';
import '../utils/first_frame_profiler.dart';

final previewPlaybackProvider =
    ChangeNotifierProvider<PreviewPlaybackController>(
      (ref) => PreviewPlaybackController(),
    );

class PreviewPlaybackController extends ChangeNotifier {
  static int _activePlayerCount = 0;
  static int get activePlayerCount => _activePlayerCount;
  static WeakReference<PreviewPlaybackController>? _debugLatest;
  static PreviewPlaybackController? get debugLatest => _debugLatest?.target;

  static const int bufferSizeBytes = 16 * 1024 * 1024;
  static const Map<String, String> networkOptions = {
    'cache': 'yes',
    'demuxer-max-bytes': '16777216',
    'demuxer-max-back-bytes': '8388608',
    'demuxer-readahead-secs': '8',
  };

  PreviewPlaybackController({
    Future<void> Function()? ensureMediaKitReady,
    Player Function()? createPlayer,
    VideoController Function(Player player)? createVideoController,
  }) : _ensureMediaKitReady =
           ensureMediaKitReady ?? PlayerEngine.ensureMediaKitReady,
       _createPlayer =
           createPlayer ??
           (() => Player(
             configuration: const PlayerConfiguration(
               bufferSize: bufferSizeBytes,
               logLevel: MPVLogLevel.error,
             ),
           )),
       _createVideoController =
           createVideoController ?? ((player) => VideoController(player)) {
    _debugLatest = WeakReference(this);
  }

  final Future<void> Function() _ensureMediaKitReady;
  final Player Function() _createPlayer;
  final VideoController Function(Player player) _createVideoController;

  Player? _player;
  VideoController? _videoController;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  CancelToken? _cancel;
  int _generation = 0;
  bool _disposed = false;
  Future<void> _disposeQueue = Future<void>.value();

  String? bvid;
  VideoDetail? detail;
  PlaybackStreamInfo? stream;
  bool loading = false;
  bool ready = false;
  bool pinned = false;
  String? error;

  VideoController? get videoController => _videoController;

  Future<void> open(
    BiliPlaybackService service,
    String value, {
    bool pin = false,
  }) async {
    if (_disposed) return;
    if (bvid == value && ready) {
      pinned = pin;
      notifyListeners();
      return;
    }
    if (bvid == value && loading) {
      pinned = pin;
      return;
    }
    final generation = ++_generation;
    _cancel?.cancel();
    final cancel = CancelToken();
    _cancel = cancel;
    _detachAndEnqueueDispose();
    bvid = value;
    detail = null;
    stream = null;
    loading = true;
    ready = false;
    pinned = pin;
    error = null;
    notifyListeners();

    bool stale() => _disposed || generation != _generation || cancel.isCancelled;

    try {
      final video = await service.fetchVideo(value, cancelToken: cancel);
      if (stale()) return;
      final info = await service.fetchPlayback(
        video,
        qn: 80,
        cancelToken: cancel,
      );
      if (stale()) return;
      final videoStream = info.bestVideo;
      final headers = await service.streamHeaders(
        Uri.parse(videoStream.baseUrl),
      );
      if (stale()) return;
      await _disposeQueue;
      if (stale()) return;
      await _ensureMediaKitReady();
      if (stale()) return;

      final player = _createPlayer();
      _activePlayerCount++;
      final controller = _createVideoController(player);
      final errorSub = player.stream.error.listen((_) {
        if (stale()) return;
        error = '静音预览加载失败';
        loading = false;
        ready = false;
        notifyListeners();
      });
      _player = player;
      _videoController = controller;
      _subscriptions.add(errorSub);

      final native = player.platform;
      if (native is NativePlayer) {
        for (final entry in networkOptions.entries) {
          try {
            await native.command(['set', entry.key, entry.value]);
          } catch (error) {
            debugPrint('[preview] mpv option ${entry.key} failed: $error');
          }
          if (stale()) return;
        }
      }

      await player.setVolume(0);
      if (stale()) return;
      try {
        await player.open(Media(videoStream.baseUrl, httpHeaders: headers));
      } on PathAccessException {
        if (stale()) return;
        final native = player.platform;
        if (native is! NativePlayer) rethrow;
        await native.command(['change-list', 'http-header-fields', 'clr', '']);
        for (final entry in headers.entries) {
          await native.command([
            'change-list',
            'http-header-fields',
            'append',
            '${entry.key}: ${entry.value}',
          ]);
        }
        if (stale()) return;
        await native.command(['loadfile', videoStream.baseUrl]);
      }
      if (stale()) return;
      await player.setPlaylistMode(PlaylistMode.loop);
      if (stale()) return;
      await player.play();
      if (stale()) return;
      detail = video;
      stream = info;
      loading = false;
      ready = true;
      notifyListeners();
    } catch (reason) {
      if (stale()) return;
      // Release any libmpv player created before the failure so failed hover
      // previews never keep decoders or GPU textures alive until pointer exit.
      unawaited(_detachAndEnqueueDispose());
      loading = false;
      ready = false;
      error = reason is BiliApiException ? reason.message : '静音预览加载失败';
      notifyListeners();
    }
  }

  /// Stops whichever hover preview is currently active or pending.
  ///
  /// Called when leaving the home route so an `Offstage` card never keeps a
  /// live libmpv preview player or `VideoState` observer resident.
  void stopAll({bool force = true}) {
    if (_disposed) return;
    final current = bvid;
    if (current != null) {
      stop(current, force: force);
      return;
    }
    if (_player == null && _cancel == null && !loading && !ready) return;
    _generation++;
    _cancel?.cancel();
    _cancel = null;
    unawaited(_detachAndEnqueueDispose());
    loading = false;
    ready = false;
    pinned = false;
    error = null;
    notifyListeners();
  }

  void stop(String value, {bool force = false}) {
    if (_disposed) return;
    if (bvid != value) return;
    if (pinned && !force) return;
    final hadPlayer = _player != null;
    FirstFrameProfiler.instance.mark(
      'preview_stop',
      detail:
          'hadPlayer=$hadPlayer ready=$ready loading=$loading '
          'pinned=$pinned',
    );
    _generation++;
    _cancel?.cancel();
    _cancel = null;
    final disposeWatch = Stopwatch()..start();
    final pendingDispose = _detachAndEnqueueDispose();
    unawaited(
      pendingDispose.whenComplete(() {
        FirstFrameProfiler.instance.mark(
          'preview_dispose',
          milliseconds: disposeWatch.elapsedMilliseconds,
          detail: 'hadPlayer=$hadPlayer',
        );
      }),
    );
    bvid = null;
    detail = null;
    stream = null;
    loading = false;
    ready = false;
    pinned = false;
    error = null;
    notifyListeners();
  }

  Future<void> _detachAndEnqueueDispose() {
    final player = _player;
    final subs = List<StreamSubscription<dynamic>>.of(_subscriptions);
    _player = null;
    _videoController = null;
    _subscriptions.clear();
    if (player == null && subs.isEmpty) {
      return _disposeQueue;
    }
    _disposeQueue = _disposeQueue.then((_) async {
      for (final subscription in subs) {
        try {
          await subscription.cancel();
        } catch (_) {}
      }
      if (player != null) {
        try {
          await player.dispose();
        } catch (_) {}
        _activePlayerCount = (_activePlayerCount - 1).clamp(0, 1 << 30);
      }
    });
    return _disposeQueue;
  }

  @visibleForTesting
  Future<void> waitForPendingDisposals() => _disposeQueue;

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _cancel?.cancel();
    _cancel = null;
    unawaited(_detachAndEnqueueDispose());
    super.dispose();
  }
}
