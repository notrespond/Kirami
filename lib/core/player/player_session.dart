import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' show Color, Offset, Size, StrokeCap, StrokeJoin;

import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../models/app_settings.dart';
import '../../models/danmaku_comment.dart';
import '../../models/danmaku_filter.dart';
import '../../models/danmaku_shot.dart';
import '../../models/interactive_video.dart';
import '../../models/playback_stream.dart';
import '../../models/video_detail.dart';
import '../../utils/first_frame_profiler.dart';
import '../../utils/memory_probe.dart';
import '../network/api_exception.dart';
import 'bili_playback_service.dart';
import 'danmaku_merger.dart';
import 'interactive_session_controller.dart';
import 'player_engine.dart';
import 'quality_policy.dart';
import 'shader_service.dart';
import 'super_resolution_renderer.dart';

class PlayerSession extends ChangeNotifier {
  PlayerSession({required this.service, ShaderService? shaders})
    : shaders = shaders ?? ShaderService.shared {
    _interactive = InteractiveSessionController(
      service: service,
      onNotify: () => _notify('interactive'),
      onPauseVideo: () async {
        final player = _player;
        if (player != null && !_inactive) await player.pause();
      },
    );
    MemoryProbe.trackPlayerSession(this);
  }

  final BiliPlaybackService service;
  final ShaderService shaders;
  late final InteractiveSessionController _interactive;

  Player? _player;
  VideoController? _videoController;
  SuperResolutionRenderer? _renderer;
  Size? _renderViewport;
  Size? _displayPhysicalSize;
  double _renderDevicePixelRatio = 1;
  int _sourceWidth = 0;
  int _sourceHeight = 0;
  int _streamEpoch = 0;
  int _renderReappliedEpoch = 0;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  CancelToken? _loadCancel;
  CancelToken? _danmakuCancel;
  DanmakuController<DanmakuComment>? _danmakuController;
  List<DanmakuComment> _comments = const [];
  List<MergedDanmakuEntry> _playbackEntries = const [];
  List<DanmakuComment>? _cachedVisibleComments;
  List<DanmakuComment>? _visibleTimesSource;
  List<Duration> _cachedVisibleDanmakuTimes = const [];
  int _commentIndex = 0;
  Duration _lastPosition = Duration.zero;
  int _generation = 0;
  bool _disposed = false;
  bool _exiting = false;
  bool _shaderFramePending = false;
  bool _readAheadExpanded = false;
  String? _openedVideoUri;
  Stopwatch? _startupWatch;
  Stopwatch? _probeOpenWatch;
  int _startupGeneration = 0;
  bool _startupParamsLogged = false;
  bool _startupPositionLogged = false;
  Timer? _firstFrameTimeout;
  Timer? _hwdecProbeTimer;
  Timer? _shaderReplanTimer;
  Timer? _dropTimer;
  int? _dropBaseline;
  int _badDropSamples = 0;
  DateTime _lastDropHint = DateTime.fromMillisecondsSinceEpoch(0);
  bool _hwdecFallbackTried = false;
  bool? _appliedUpscaleSkipped;
  String? _appliedShaderSignature;
  bool _heavyShaderActive = false;
  double _containerFps = 0;
  bool _volumeRamping = false;
  bool _volumeFadingOut = false;
  int _volumeRamp = 0;

  VideoDetail? video;
  PlaybackStreamInfo? stream;
  int? selectedQuality;
  int? currentCid;
  VideoPageEntry? currentPage;
  String? _bvid;
  int? _bvidCid;

  bool loading = false;
  bool ready = false;
  bool firstFrameReady = false;
  bool switchingQuality = false;
  String? switchLabel;
  String? error;
  String? playbackError;
  String? danmakuError;

  Duration position = Duration.zero;
  final ValueNotifier<Duration> positionNotifier = ValueNotifier(Duration.zero);
  Duration duration = Duration.zero;
  Duration initialPosition = Duration.zero;
  Duration? resumedFromPosition;
  Future<({Duration position, int? cid})?> Function(
    VideoDetail detail,
    int cid,
  )?
  onResolveResumePosition;
  Duration? _pendingRestorePosition;
  DateTime? _pendingRestoreDeadline;
  bool playing = false;
  bool buffering = false;
  bool completed = false;
  double volume = 80;
  double lastNonZeroVolume = 80;
  bool muted = false;
  double rate = 1;
  bool danmakuVisible = true;
  DanmakuFilter filter = DanmakuFilter();
  DanmakuCommentMode sendMode = DanmakuCommentMode.scroll;
  Color sendColor = const Color(0xFFFFFFFF);
  ValueChanged<DanmakuFilter>? onFilterChanged;
  DanmakuVideoShot? videoShot;
  bool videoShotLoading = false;
  final Map<String, DanmakuLikeInfo> _likeStats = {};
  final Map<String, String> _cloudRuleIds = {};
  final Set<String> _likeStatsLoading = {};
  DateTime _lastLikePrefetch = DateTime.fromMillisecondsSinceEpoch(0);
  static const double defaultDanmakuShadowBlurRadius = 2.2;
  static const int _asyncMergeThreshold = 4000;

  DanmakuOption danmakuOption = const DanmakuOption(
    fontSize: 18,
    area: 1.0,
    strokeWidth: 1.8,
    fontWeight: 5,
    fontFamily: 'HarmonyOSSansSC',
    fontFamilyFallback: [
      'Yu Gothic UI',
      'Microsoft YaHei UI',
      'Segoe UI Emoji',
    ],
    strokeColor: Color(0xBF000000),
    strokeJoin: StrokeJoin.round,
    strokeCap: StrokeCap.round,
    shadowColor: Color(0x8C000000),
    shadowOffset: Offset(0, 1),
    shadowBlurRadius: defaultDanmakuShadowBlurRadius,
  );
  UpscaleProfile shaderProfile = UpscaleProfile.auto;

  /// The persisted "manual enable" default. The session itself always starts
  /// at [UpscaleProfile.off]; this value is only shown in the shader menu.
  UpscaleProfile preferredShaderProfile = UpscaleProfile.auto;
  ShaderTier shaderTier = ShaderTier.balanced;

  /// Session sub-option: ignore viewport/fps guards and mount the complete
  /// upscale chain on a supersampled output texture. Effective only while
  /// [shaderProfile] is not off.
  bool forceUpscale = false;
  bool rtxVsr = false;
  VideoOutputDriver outputDriver = VideoOutputDriver.gpuNext;
  bool hardwareDecoding = true;
  int preferredQn = 120;

  /// Account tier used for a single retry when the remembered quality is not
  /// honored by the API. Set by [PlayerPage] from [PlayerQualityPolicy].
  int fallbackQn = 80;

  /// Last quality the user picked manually, or null when none has been picked.
  int? rememberedQualityQn;

  ValueChanged<int>? onQualityChanged;
  ValueChanged<UpscaleProfile>? onShaderProfileChanged;
  ValueChanged<ShaderTier>? onShaderTierChanged;
  ValueChanged<bool>? onForceUpscaleChanged;

  /// Reports user-initiated volume changes for persistence.
  /// [immediate] is true for mute toggles and keyboard steps; slider/wheel
  /// changes are debounced by the page.
  void Function(double volume, bool muted, bool immediate)? onVolumeUserChanged;
  ValueChanged<DanmakuOption>? onDanmakuOptionChanged;
  void Function(DanmakuCommentMode mode, Color color)? onDanmakuSendChanged;
  ValueChanged<bool>? onDanmakuMergeDuplicatesChanged;
  ValueChanged<bool>? onDanmakuPerformanceModeChanged;
  bool mergeDuplicateDanmaku = true;
  bool shaderBusy = false;
  String? shaderError;
  String? pipelineError;

  /// One-line explanation shown in the shader menu when the effective chain
  /// differs from the selected profile (60fps auto-light, skipped upscale,
  /// RTX VSR taking over).
  String? shaderNotice;

  /// Set when the frame-drop monitor sees a sustained drop on a heavy chain.
  /// The page shows it once per [performanceHintSerial] via PiliToast.
  String? performanceHint;
  int performanceHintSerial = 0;

  /// Last state change that triggered [notifyListeners]. Diagnostic only.
  String lastNotifySource = 'init';

  /// Sidebar UI state lives on the session so fullscreen/wide-layout moves do
  /// not reset the active tab or comment ordering.
  int sidebarTab = 0;
  int commentMode = 3;

  VideoController? get videoController => _videoController;
  bool get hasVideo => _player != null;
  int get danmakuCount => _comments.length;
  List<DanmakuComment> get comments => _comments;
  bool get danmakuPerformanceMode => danmakuOption.shadowBlurRadius <= 0;

  List<DanmakuComment> get visibleComments {
    final cached = _cachedVisibleComments;
    if (cached != null) return cached;
    if (_comments.isEmpty) {
      return _cachedVisibleComments = const [];
    }
    if (filter.isEmpty) {
      return _cachedVisibleComments = List<DanmakuComment>.unmodifiable(
        _comments,
      );
    }
    return _cachedVisibleComments = List<DanmakuComment>.unmodifiable([
      for (final comment in _comments)
        if (!filter.blocks(comment)) comment,
    ]);
  }

  List<Duration> get visibleDanmakuTimes {
    final visible = visibleComments;
    if (identical(_visibleTimesSource, visible)) {
      return _cachedVisibleDanmakuTimes;
    }
    _visibleTimesSource = visible;
    if (visible.isEmpty) {
      return _cachedVisibleDanmakuTimes = const [];
    }
    return _cachedVisibleDanmakuTimes = List<Duration>.unmodifiable([
      for (final comment in visible) comment.time,
    ]);
  }

  void _invalidateVisibleCommentsCache() {
    _cachedVisibleComments = null;
    _visibleTimesSource = null;
    _cachedVisibleDanmakuTimes = const [];
  }
  DanmakuLikeInfo? likeInfoFor(String dmid) => _likeStats[dmid];

  Iterable<DanmakuItem<DanmakuComment>> get highLikeDanmaku {
    final controller = _danmakuController;
    if (controller == null) return const [];
    return [...controller.scrollDanmaku, ...controller.staticDanmaku]
        .where((item) {
          if (item.expired) return false;
          final comment = item.content.extra;
          if (comment == null) return false;
          return (_likeStats[comment.dmid]?.likes ?? 0) >= 100;
        })
        .take(30);
  }

  String get qualityLabel {
    final qn = selectedQuality;
    if (qn == null) return '清晰度';
    return qualityDisplayLabel(qn);
  }

  bool get qualityRequiresVip {
    final qn = selectedQuality;
    return qn != null && _vipQuality(qn);
  }

  bool get qualityIsDolby => selectedQuality == 126;

  /// Menu label with frame rate / bitrate hints, e.g. `1080P (60帧)`.
  String qualityDisplayLabel(int qn) {
    final stream = this.stream;
    final fps = stream?.frameRateFor(qn) ?? 0;
    final bandwidth = stream?.bandwidthFor(qn) ?? 0;
    return switch (qn) {
      127 => '8K',
      126 => '杜比视界',
      125 => 'HDR 真彩',
      120 =>
        fps >= 60
            ? '4K (${fps.round()}帧)'
            : bandwidth >= 12000000
            ? '4K (高码率)'
            : '4K',
      116 => '1080P (60帧)',
      112 => '1080P (高码率)',
      80 => '1080P',
      74 => '720P (60帧)',
      64 => '720P',
      32 => '480P',
      16 => '360P',
      _ =>
        qualityOptions
                .where((option) => option.qn == qn)
                .map((option) => option.label)
                .firstOrNull ??
            '清晰度 $qn',
    };
  }

  static bool _vipQuality(int qn) =>
      qn >= 112 || const {125, 126, 127}.contains(qn);

  List<QualityOption> get qualityOptions =>
      stream?.qualities ?? const <QualityOption>[];

  DashVideoStream? get activeVideoStream {
    final info = stream;
    if (info == null) return null;
    final qn = selectedQuality;
    return (qn == null ? null : info.videoFor(qn)) ?? info.bestVideo;
  }

  double get frameRate {
    final parsed = double.tryParse(activeVideoStream?.frameRate ?? '');
    return parsed != null && parsed > 0 ? parsed : 30.0;
  }

  /// Source frame rate used by the auto shader-tier rule. The playurl value
  /// is authoritative when present; mpv's `container-fps` is only a fallback
  /// because it can be bogus for modern containers.
  double get sourceFps {
    final parsed = double.tryParse(activeVideoStream?.frameRate ?? '');
    if (parsed != null && parsed > 0) return parsed;
    if (_containerFps > 0) return _containerFps;
    return 30.0;
  }

  int get _physicalViewportWidth =>
      ((_renderViewport?.width ?? 0) * _renderDevicePixelRatio).round();

  int get _physicalViewportHeight =>
      ((_renderViewport?.height ?? 0) * _renderDevicePixelRatio).round();

  Size get viewportPhysicalSize => Size(
    _physicalViewportWidth.toDouble(),
    _physicalViewportHeight.toDouble(),
  );

  String get currentStreamUrl => _openedVideoUri ?? '';

  Player? get mpvPlayer => _player;

  bool get isExiting => _exiting;

  bool get isInteractive => _interactive.isInteractive;
  bool get isInteractiveEnded => _interactive.hasEnded;
  bool get isInteractiveAtDecision => _interactive.isAtDecision;
  InteractiveEdgeInfo? get interactiveEdge => _interactive.currentEdge;
  InteractiveQuestion? get activeInteractiveQuestion =>
      _interactive.activeQuestion;
  List<InteractiveChoice> get activeInteractiveChoices =>
      _interactive.activeChoices;
  List<InteractiveHiddenVar> get visibleInteractiveVars =>
      _interactive.visibleVariables;
  List<InteractiveStoryNode> get interactiveStoryList => _interactive.storyList;
  bool get canBacktrackInteractive => _interactive.canBacktrack;
  Duration get interactiveCountdownRemaining =>
      _interactive.countdownRemaining;
  Duration get interactiveCountdownTotal => _interactive.countdownTotal;
  bool get switchingInteractiveBranch => _interactive.switchingBranch;
  String? get interactiveError => _interactive.interactiveError;

  Future<void> selectInteractiveChoice(InteractiveChoice choice) =>
      _interactive.selectChoice(choice);

  Future<void> jumpToInteractiveNode(InteractiveStoryNode node) =>
      _interactive.jumpToStoryNode(node);

  Future<void> restartInteractiveStory() => _interactive.restartStory();

  bool get _inactive => _disposed || _exiting;

  Duration get frameDuration =>
      Duration(microseconds: (1000000 / frameRate).round());

  double get progress {
    final total = duration.inMilliseconds;
    if (total <= 0) return 0;
    return (position.inMilliseconds / total).clamp(0.0, 1.0);
  }

  Future<void> load(String bvid, {int? cid}) async {
    _bvid = bvid;
    _bvidCid = cid;
    final generation = ++_generation;
    final startupWatch = Stopwatch()..start();
    _startupWatch = startupWatch;
    _startupGeneration = generation;
    _startupParamsLogged = false;
    _startupPositionLogged = false;
    debugPrint('[startup] T0 load bvid=$bvid');
    _loadCancel?.cancel();
    _danmakuCancel?.cancel();
    final loadCancel = _loadCancel = CancelToken();
    final danmakuCancel = _danmakuCancel = CancelToken();
    loading = true;
    ready = false;
    firstFrameReady = false;
    _firstFrameTimeout?.cancel();
    switchingQuality = false;
    switchLabel = null;
    error = null;
    playbackError = null;
    danmakuError = null;
    videoShot = null;
    videoShotLoading = false;
    _likeStats.clear();
    _clearComments();
    _lastPosition = Duration.zero;
    _pendingRestorePosition = null;
    _pendingRestoreDeadline = null;
    resumedFromPosition = null;
    position = Duration.zero;
    positionNotifier.value = Duration.zero;
    _notify();
    try {
      await _disposePlayback();
      // Warm the shared texture while the network requests are in flight.
      final playerReady = _ensurePlayer();
      playerReady.ignore();
      final detailFuture = service.fetchVideo(bvid, cancelToken: loadCancel);
      final playFuture = cid != null && cid > 0
          ? _fetchStreamByCid(bvid, cid, loadCancel)
          : null;
      final detail = await detailFuture;
      debugPrint(
        '[startup] view ${startupWatch.elapsedMilliseconds}ms '
        'cid=${detail.cid} aid=${detail.aid} '
        'interactive=${detail.isInteractive}',
      );
      var effectiveCid = cid != null && cid > 0 ? cid : detail.cid;
      final autoResumeFuture =
          initialPosition == Duration.zero &&
              !detail.isInteractive &&
              onResolveResumePosition != null
          ? onResolveResumePosition!(detail, effectiveCid).then(
              (value) => value,
              onError: (_) => null,
            )
          : null;
      if (detail.isInteractive) {
        final interactiveInit = await _interactive.initialize(
          detail: detail,
          seedCid: effectiveCid,
          streamFetcher: (targetCid, cancelToken) =>
              _fetchStreamByCid(detail.bvid, targetCid, cancelToken),
          nodeOpener: _openInteractiveNode,
          cancelToken: loadCancel,
        );
        if (_stale(generation)) return;
        if (interactiveInit != null) {
          effectiveCid = interactiveInit.cid;
          if (initialPosition == Duration.zero &&
              interactiveInit.startPosition > Duration.zero) {
            initialPosition = interactiveInit.startPosition;
          }
        }
      }
      if (autoResumeFuture != null &&
          (cid == null || cid <= 0) &&
          detail.pages.length > 1) {
        final resolved = await autoResumeFuture;
        if (_stale(generation)) return;
        final resolvedCid = resolved?.cid;
        if (resolvedCid != null &&
            resolvedCid > 0 &&
            resolvedCid != effectiveCid &&
            detail.pages.any((page) => page.cid == resolvedCid)) {
          effectiveCid = resolvedCid;
        }
      }
      PlaybackStreamInfo info;
      if (playFuture != null && effectiveCid == cid) {
        try {
          info = await playFuture;
        } on BiliApiException {
          // A stale/mismatched feed cid must not break playback; fall back to
          // the cid from the authoritative /view response.
          info = await _fetchStreamByCid(detail.bvid, effectiveCid, loadCancel);
        }
      } else {
        playFuture?.ignore();
        info = await _fetchStreamByCid(detail.bvid, effectiveCid, loadCancel);
      }
      if (autoResumeFuture != null && initialPosition == Duration.zero) {
        final resolved = await autoResumeFuture;
        if (_stale(generation)) return;
        final pos = resolved?.position ?? Duration.zero;
        final pageDuration = _pageFor(detail, effectiveCid)?.duration ?? detail.duration;
        if (pos >= const Duration(seconds: 3) &&
            (pageDuration <= Duration.zero ||
                pos < pageDuration - const Duration(seconds: 2))) {
          initialPosition = pos;
          resumedFromPosition = pos;
        }
      }
      debugPrint(
        '[startup] T1 playurl ${startupWatch.elapsedMilliseconds}ms '
        '(view+playurl)',
      );
      if (_stale(generation)) return;
      video = detail;
      stream = info;
      selectedQuality = info.quality;
      currentCid = effectiveCid;
      currentPage = _pageFor(detail, effectiveCid);
      duration = detail.duration;
      _firstFrameTimeout = Timer(const Duration(seconds: 25), () {
        if (_stale(generation) || firstFrameReady) return;
        error = '等待视频首帧超时，请重试';
        loading = false;
        ready = false;
        unawaited(PlayerEngine.pause(this));
        _notify();
      });
      // Danmaku only needs cid/aid; fetch them alongside the mpv open instead
      // of after the first frame, so the overlay is populated when it mounts.
      unawaited(
        _fetchDanmaku(
          effectiveCid,
          danmakuCancel,
          generation,
          aid: detail.aid,
          bvid: detail.bvid,
          duration: currentPage?.duration ?? detail.duration,
        ),
      );
      await playerReady;
      if (_stale(generation) || error != null) return;
      // Mount the shared texture as soon as the controller exists, before the
      // stream itself is opened, so attaching it never competes with the first
      // decoded frame.
      _notify();
      await _openStream(info);
      if (_stale(generation)) return;
      if (error != null) {
        await PlayerEngine.pause(this);
        return;
      }
      if (initialPosition > Duration.zero &&
          (duration <= Duration.zero || initialPosition < duration)) {
        final target = initialPosition > duration ? duration : initialPosition;
        initialPosition = Duration.zero;
        await seek(target);
      } else {
        initialPosition = Duration.zero;
      }
      if (_stale(generation) || error != null) return;
      ready = true;
      loading = false;
      _notify();
      unawaited(_fetchVideoShot(detail, generation));
      unawaited(_applyShader());
    } catch (reason) {
      if (_stale(generation)) return;
      _firstFrameTimeout?.cancel();
      error = _friendlyError(reason);
      loading = false;
      ready = false;
      _notify();
    }
  }

  Future<PlaybackStreamInfo> _fetchStreamByCid(
    String bvid,
    int cid,
    CancelToken token,
  ) => _fetchStreamWithPolicy(
    (qn) => service.fetchPlaybackByCid(bvid, cid, qn: qn, cancelToken: token),
  );

  Future<PlaybackStreamInfo> _fetchStreamWithPolicy(
    Future<PlaybackStreamInfo> Function(int qn) fetch,
  ) async {
    final requested = preferredQn;
    PlaybackStreamInfo info;
    try {
      info = await fetch(requested);
    } on BiliApiException {
      info = await fetch(80);
    }
    final remembered = rememberedQualityQn;
    if (PlayerQualityPolicy.needsTierFallback(
      rememberedQn: remembered,
      requestedQn: requested,
      actualQn: info.quality,
      tierQn: fallbackQn,
    )) {
      try {
        info = await fetch(fallbackQn);
      } on BiliApiException {
        // Keep the first response; the remembered quality is simply not
        // available for this video.
      }
    }
    debugPrint(
      '[quality] requested=$requested actual=${info.quality} '
      'remembered=$remembered tier=$fallbackQn',
    );
    return info;
  }

  Future<void> retry() async {
    final bvid = _bvid;
    if (bvid != null) await load(bvid, cid: _bvidCid);
  }

  @visibleForTesting
  void armPositionRestoreGuardForTest(
    Duration target, {
    Duration ttl = const Duration(seconds: 4),
  }) {
    _pendingRestorePosition = target;
    _pendingRestoreDeadline = DateTime.now().add(ttl);
  }

  @visibleForTesting
  bool acceptPositionSample(Duration value) {
    final restoreTarget = _pendingRestorePosition;
    if (restoreTarget != null) {
      final deadline = _pendingRestoreDeadline;
      final expired = deadline != null && DateTime.now().isAfter(deadline);
      if (expired ||
          (value - restoreTarget).abs() <= const Duration(seconds: 2)) {
        _pendingRestorePosition = null;
        _pendingRestoreDeadline = null;
      } else if (value < const Duration(milliseconds: 800) &&
          restoreTarget >= const Duration(seconds: 1)) {
        return false;
      }
    }
    position = value;
    positionNotifier.value = value;
    return true;
  }

  @visibleForTesting
  void advanceDanmakuForTest(Duration target) {
    position = target;
    positionNotifier.value = target;
    _advanceDanmaku(target);
  }

  Future<void> _ensurePlayer() async {
    if (_player != null) return;
    final createWatch = Stopwatch()..start();
    final player = await PlayerEngine.acquire(this, stopPrevious: true);
    _player = player;
    if (_inactive) return;
    _videoController = PlayerEngine.videoController;
    final controller = _videoController;
    if (controller != null) {
      _renderer = SuperResolutionRenderer(videoController: controller);
      final viewport = _renderViewport;
      if (viewport != null) {
        _renderer!.setViewport(viewport, _renderDevicePixelRatio);
      }
      _renderer!.setDisplayPhysicalSize(_displayPhysicalSize);
    }
    FirstFrameProfiler.instance.mark(
      'player_create',
      milliseconds: createWatch.elapsedMilliseconds,
    );
    volume = muted ? 0 : volume.clamp(0, 100).toDouble();
    lastNonZeroVolume = lastNonZeroVolume.clamp(0, 100).toDouble();
    if (lastNonZeroVolume <= 0) {
      lastNonZeroVolume = volume > 0 ? volume : 80;
    }
    try {
      await player.setVolume(volume);
    } catch (error) {
      debugPrint('[player] initial volume failed: $error');
    }
    rate = player.state.rate;
    await _applyDecoding();
    _subscriptions.add(
      player.stream.playing.listen((value) {
        playing = value;
        if (value) {
          completed = false;
          _danmakuController?.resume();
        } else {
          _danmakuController?.pause();
        }
        _notify('playing');
      }),
    );
    _subscriptions.add(
      player.stream.completed.listen((value) {
        completed = value;
        if (value) {
          _interactive.onPlaybackCompleted(duration);
        }
        _notify('completed');
      }),
    );
    _subscriptions.add(
      player.stream.position.listen((value) {
        if (!acceptPositionSample(value)) return;
        _checkFirstFrame(player);
        if (value > Duration.zero) {
          final medias = player.state.playlist.medias;
          final currentUri = medias.isEmpty ? null : medias.first.uri;
          if (currentUri == _openedVideoUri) {
            if (!_readAheadExpanded) {
              _readAheadExpanded = true;
              unawaited(_restoreReadAhead());
            }
            if (!_startupPositionLogged && _startupWatch != null) {
              _startupPositionLogged = true;
              debugPrint(
                '[startup] T4 position '
                '${_startupWatch!.elapsedMilliseconds}ms',
              );
            }
          }
        }
        _advanceDanmaku(value);
        _interactive.onPositionUpdate(value, duration);
      }),
    );
    _subscriptions.add(
      player.stream.playlist.listen((_) => _checkFirstFrame(player)),
    );
    _subscriptions.add(
      player.stream.duration.listen((value) {
        if (value > Duration.zero) duration = value;
        _notify('duration');
      }),
    );
    _subscriptions.add(
      player.stream.buffering.listen((value) {
        buffering = value;
        _notify('buffering');
      }),
    );
    _subscriptions.add(
      player.stream.volume.listen((value) {
        if (_volumeRamping || _volumeFadingOut) return;
        volume = value;
        if (value > 0) lastNonZeroVolume = value;
        _notify('volume');
      }),
    );
    _subscriptions.add(
      player.stream.rate.listen((value) {
        rate = value;
        _notify();
      }),
    );
    _subscriptions.add(
      player.stream.error.listen((message) {
        debugPrint('mpv playback error: $message');
        playbackError = '播放出错，请重试';
        _notify();
      }),
    );
    _subscriptions.add(
      player.stream.videoParams.listen((params) {
        final width = params.w ?? 0;
        final height = params.h ?? 0;
        if (width <= 0 || height <= 0) return;
        _sourceWidth = width;
        _sourceHeight = height;
        _renderer?.update(
          enabled:
              video == null ||
              ShaderService.resolveProfile(shaderProfile, video!.tid) !=
                  UpscaleProfile.off,
          sourceWidth: width,
          sourceHeight: height,
          forceUpscale: forceUpscale,
        );
        final medias = player.state.playlist.medias;
        final currentUri = medias.isEmpty ? null : medias.first.uri;
        if (currentUri == _openedVideoUri) {
          unawaited(_reapplySuperResolution(_streamEpoch));
        }
        if (currentUri == _openedVideoUri &&
            !_startupParamsLogged &&
            _startupWatch != null) {
          _startupParamsLogged = true;
          debugPrint(
            '[startup] T3 videoParams '
            '${_startupWatch!.elapsedMilliseconds}ms ${width}x$height',
          );
        }
        _checkFirstFrame(player);
        // Start with a shallow demuxer readahead so the first frame is not
        // delayed by pre-filling tens of seconds of cache. Restore the deep
        // buffer right after mpv reports a frame.
        if (!_shaderFramePending) return;
        _shaderFramePending = false;
        debugPrint('[shader] first frame ${width}x$height, re-applying chain');
        unawaited(_applyShader());
      }),
    );
  }

  void _checkFirstFrame(Player player) {
    if (_disposed ||
        firstFrameReady ||
        error != null ||
        _openedVideoUri == null ||
        !PlayerEngine.isOwnedBy(this)) {
      return;
    }
    // media_kit publishes playlist, decoder parameters and position
    // independently. Reconcile their current values when any of them changes.
    final state = player.state;
    final media = state.playlist.medias.firstOrNull;
    if (media?.uri != _openedVideoUri ||
        state.position <= Duration.zero ||
        (state.videoParams.w ?? 0) <= 0 ||
        (state.videoParams.h ?? 0) <= 0) {
      return;
    }
    firstFrameReady = true;
    _firstFrameTimeout?.cancel();
    FirstFrameProfiler.instance.mark(
      'open_to_first_frame',
      milliseconds: _probeOpenWatch?.elapsedMilliseconds ?? -1,
      detail: '${state.videoParams.w}x${state.videoParams.h}',
    );
    if (FirstFrameProfiler.instance.enabled) {
      unawaited(_captureCodecSnapshot(player));
    }
    _notify('first-frame');
  }

  Future<void> _captureCodecSnapshot(Player player) async {
    final native = player.platform;
    if (native is! NativePlayer) return;
    try {
      final codec = (await native.getProperty('video-codec')).trim();
      final hwdec = (await native.getProperty('hwdec-current')).trim();
      final width = (await native.getProperty('video-params/w')).trim();
      final height = (await native.getProperty('video-params/h')).trim();
      final fps = (await native.getProperty('container-fps')).trim();
      FirstFrameProfiler.instance.recordCodec(
        codec: codec,
        hwdec: hwdec,
        videoSize: '${width}x$height',
        fps: fps,
        dash: (stream?.audios.isNotEmpty ?? false),
      );
    } catch (error) {
      debugPrint('[ffp] codec snapshot failed: $error');
    }
  }

  Future<void> _openStream(
    PlaybackStreamInfo info, {
    Duration? startAt,
  }) async {
    final player = _player;
    if (player == null) throw StateError('播放器尚未初始化');
    if (player.platform is! NativePlayer) {
      throw UnsupportedError('当前平台不支持内嵌播放');
    }
    final videoStream = info.videoFor(info.quality) ?? info.bestVideo;
    final audio = info.bestAudio;
    final videoUrl = videoStream.preferredUrl;
    final audioUrl = audio.preferredUrl;
    final headers = await service.streamHeaders(Uri.parse(videoUrl));
    if (_inactive) return;
    _shaderFramePending = true;
    _readAheadExpanded = false;
    _openedVideoUri = videoUrl;
    _streamEpoch++;
    final probeOpenWatch = _probeOpenWatch = Stopwatch()..start();
    FirstFrameProfiler.instance.mark('open_start');
    final result = await PlayerEngine.openBiliDash(
      player: player,
      videoUrl: videoUrl,
      audioUrl: audioUrl,
      headers: headers,
      startAt: startAt,
      isActive: () => !_inactive,
    );
    FirstFrameProfiler.instance.mark(
      'open_returned',
      milliseconds: probeOpenWatch.elapsedMilliseconds,
      detail: 'inline=${result.inline}',
    );
    debugPrint(
      '[startup] T2 open ${_startupWatch?.elapsedMilliseconds ?? -1}ms '
      'video=${Uri.tryParse(videoUrl)?.host} '
      'audio=${Uri.tryParse(audioUrl)?.host} '
      'gen=$_startupGeneration inline=${result.inline}',
    );
    if (!result.audioMounted) {
      playbackError = '音频轨道加载失败';
      _notify();
    }
  }

  Future<void> _restoreReadAhead() async {
    final native = _player?.platform;
    if (native is! NativePlayer) return;
    try {
      await native.command(['set', 'demuxer-readahead-secs', '15']);
      debugPrint('[player] readahead=15s (playback)');
    } catch (error) {
      debugPrint('[player] restore readahead failed: $error');
    }
  }

  Future<void> _fetchDanmaku(
    int cid,
    CancelToken cancelToken,
    int generation, {
    required int aid,
    required String bvid,
    required Duration duration,
  }) async {
    try {
      final fetchWatch = Stopwatch()..start();
      final comments = await service.fetchDanmaku(
        cid,
        aid: aid,
        bvid: bvid,
        duration: duration,
        cancelToken: cancelToken,
      );
      if (_stale(generation)) return;
      FirstFrameProfiler.instance.mark(
        'danmaku_fetch_total',
        milliseconds: fetchWatch.elapsedMilliseconds,
        detail: 'count=${comments.length}',
      );
      final filterSnapshot = filter;
      final mergeSnapshot = mergeDuplicateDanmaku;
      List<MergedDanmakuEntry>? asyncMerged;
      if (comments.length >= _asyncMergeThreshold) {
        final textRules = List<String>.of(filterSnapshot.textRules);
        final regexRules = List<String>.of(filterSnapshot.regexRules);
        final userRules = List<String>.of(filterSnapshot.userRules);
        asyncMerged = await Isolate.run(
          () => _mergeDanmakuInIsolate(
            comments,
            textRules,
            regexRules,
            userRules,
            mergeSnapshot,
          ),
        );
        if (_stale(generation)) return;
      }
      final syncWatch = Stopwatch()..start();
      _comments = comments;
      _invalidateVisibleCommentsCache();
      if (asyncMerged != null &&
          identical(filter, filterSnapshot) &&
          mergeDuplicateDanmaku == mergeSnapshot) {
        _playbackEntries = asyncMerged;
      } else {
        _rebuildPlaybackEntries();
      }
      _commentIndex = _lowerBound(position);
      _lastPosition = position;
      danmakuError = null;
      FirstFrameProfiler.instance.mark(
        'danmaku_parse_sync',
        milliseconds: syncWatch.elapsedMilliseconds,
        detail: 'count=${comments.length}',
      );
      _notify('danmaku');
    } catch (error, stack) {
      debugPrint('[danmaku] load failed cid=$cid: $error');
      debugPrintStack(label: '[danmaku] load failure stack', stackTrace: stack);
      if (_stale(generation)) return;
      danmakuError = error is FormatException ? error.message : '弹幕加载失败：$error';
      _clearComments();
      _notify();
    }
  }

  Future<void> retryDanmaku() async {
    final detail = video;
    final cid = currentCid;
    if (detail == null || cid == null || _disposed) return;
    _danmakuCancel?.cancel();
    final cancel = _danmakuCancel = CancelToken();
    danmakuError = null;
    _clearComments();
    _lastPosition = position;
    _danmakuController?.clear();
    _notify();
    await _fetchDanmaku(
      cid,
      cancel,
      _generation,
      aid: detail.aid,
      bvid: detail.bvid,
      duration: currentPage?.duration ?? detail.duration,
    );
  }

  Future<void> _fetchVideoShot(
    VideoDetail detail,
    int generation, {
    int? cid,
  }) async {
    videoShotLoading = true;
    _notify();
    try {
      DanmakuVideoShot? shot;
      try {
        shot = await service.fetchVideoShot(
          bvid: detail.bvid,
          cid: cid ?? detail.cid,
        );
      } catch (_) {
        if (_stale(generation)) return;
        // The shot endpoint is advisory; a single transient CDN/API failure
        // should not permanently disable the filmstrip for this video.
        await Future.delayed(const Duration(milliseconds: 400));
        if (_stale(generation)) return;
        shot = await service.fetchVideoShot(
          bvid: detail.bvid,
          cid: cid ?? detail.cid,
        );
      }
      if (_stale(generation)) return;
      videoShot = shot;
    } catch (error) {
      debugPrint('[videoshot] load failed cid=${cid ?? detail.cid}: $error');
      if (_stale(generation)) return;
    } finally {
      if (!_stale(generation)) {
        videoShotLoading = false;
        _notify();
      }
    }
  }

  Future<void> ensureLikeStats(Iterable<DanmakuComment> comments) async {
    final cid = currentCid;
    if (cid == null) return;
    final ids = <String>{
      for (final comment in comments)
        if (comment.dmid.isNotEmpty &&
            !_likeStats.containsKey(comment.dmid) &&
            !_likeStatsLoading.contains(comment.dmid))
          comment.dmid,
    }.toList();
    for (var start = 0; start < ids.length; start += 80) {
      final chunk = ids.skip(start).take(80).toList();
      _likeStatsLoading.addAll(chunk);
      try {
        final result = await service.fetchLikeStats(cid: cid, dmids: chunk);
        if (currentCid != cid) return;
        var changed = false;
        for (final entry in result.entries) {
          final previous = _likeStats[entry.key];
          if (previous == null ||
              previous.likes != entry.value.likes ||
              previous.liked != entry.value.liked) {
            _likeStats[entry.key] = entry.value;
            changed = true;
          }
        }
        if (changed) _notify();
      } catch (_) {
        if (currentCid != cid) return;
      } finally {
        _likeStatsLoading.removeAll(chunk);
      }
    }
  }

  Future<void> toggleDanmakuLike(DanmakuComment comment) async {
    final cid = currentCid;
    if (cid == null ||
        comment.dmid.isEmpty ||
        comment.dmid.startsWith('local-')) {
      return;
    }
    final current = _likeStats[comment.dmid];
    final nextLiked = !(current?.liked ?? comment.liked);
    await service.likeDanmaku(cid: cid, dmid: comment.dmid, like: nextLiked);
    _likeStats[comment.dmid] = DanmakuLikeInfo(
      likes: ((current?.likes ?? comment.likes ?? 0) + (nextLiked ? 1 : -1))
          .clamp(0, 1 << 31)
          .toInt(),
      liked: nextLiked,
    );
    _notify();
  }

  Future<void> sendDanmaku(String text) async {
    final detail = video;
    final cid = currentCid;
    final value = text.trim();
    if (detail == null || cid == null) throw StateError('播放器尚未就绪');
    if (value.isEmpty) throw StateError('弹幕内容不能为空');
    await service.sendDanmaku(
      video: detail,
      cid: cid,
      text: value,
      progress: position,
      mode: sendMode,
      color: sendColor,
    );
    final comment = DanmakuComment(
      time: position,
      mode: sendMode,
      fontSize: 25,
      color: sendColor,
      text: value,
      sentAt: DateTime.now(),
      dmid: 'local-${DateTime.now().microsecondsSinceEpoch}',
    );
    _comments = [..._comments, comment]
      ..sort((a, b) => a.time.compareTo(b.time));
    _invalidateVisibleCommentsCache();
    _rebuildPlaybackEntries();
    _commentIndex = _lowerBound(position + const Duration(milliseconds: 1));
    _lastPosition = position;
    _danmakuController?.addDanmaku(
      _content(MergedDanmakuEntry(comment: comment)),
    );
    _notify();
  }

  void attachDanmakuController(DanmakuController<DanmakuComment> controller) {
    _danmakuController = controller;
    controller.updateOption(danmakuOption);
    _commentIndex = _lowerBound(position);
    _lastPosition = position;
    if (!danmakuVisible) controller.clear();
    if (playing) {
      controller.resume();
    } else {
      controller.pause();
    }
  }

  void detachDanmakuController(DanmakuController<DanmakuComment> controller) {
    if (identical(_danmakuController, controller)) _danmakuController = null;
  }

  DanmakuItem<DanmakuComment>? findDanmakuAt(Offset position) =>
      _danmakuController?.findSingleDanmaku(position);

  Iterable<DanmakuItem<DanmakuComment>> get activeDanmaku {
    final controller = _danmakuController;
    if (controller == null) return const [];
    return [
      ...controller.scrollDanmaku,
      ...controller.staticDanmaku,
    ].where((item) => !item.expired && !item.suspend);
  }

  void suspendDanmaku(DanmakuItem<DanmakuComment> item) {
    item.suspend = true;
  }

  void resumeDanmaku(DanmakuItem<DanmakuComment> item) {
    item.suspend = false;
  }

  void updateFilter(DanmakuFilter value) {
    filter = value;
    _invalidateVisibleCommentsCache();
    onFilterChanged?.call(value);
    _rebuildPlaybackEntries();
    _commentIndex = _lowerBound(position + const Duration(milliseconds: 1));
    // Remove already-flying hits immediately; do not replay prior comments
    // already on screen while keeping upcoming merged queues aligned.
    _danmakuController?.removeWhere((content) {
      final comment = content.extra;
      return comment != null && filter.blocks(comment);
    });
    _notify();
  }

  /// Toggles sliding-window duplicate danmaku merging and realigns playback.
  void setMergeDuplicateDanmaku(bool value) {
    if (mergeDuplicateDanmaku == value) return;
    mergeDuplicateDanmaku = value;
    onDanmakuMergeDuplicatesChanged?.call(value);
    _rebuildPlaybackEntries();
    _danmakuController?.clear();
    _commentIndex = _lowerBound(position);
    _lastPosition = position;
    _notify();
  }

  /// Toggles danmaku shadow blur so high-density sessions avoid Gaussian blurs.
  void setDanmakuPerformanceMode(bool value) {
    if (danmakuPerformanceMode == value) return;
    onDanmakuPerformanceModeChanged?.call(value);
    updateDanmakuOption(
      danmakuOption.copyWith(
        shadowBlurRadius: value ? 0 : defaultDanmakuShadowBlurRadius,
      ),
    );
  }

  void blockUser(String uidHash) {
    if (uidHash.isEmpty) return;
    updateFilter(filter.addRule(DanmakuFilterRuleType.user, uidHash));
  }

  Future<int> syncCloudFilters() async {
    final rules = await service.fetchCloudFilterRules();
    final ids = <String, String>{};
    var next = filter;
    for (final rule in rules) {
      final type = switch (rule.type) {
        1 => DanmakuFilterRuleType.regex,
        2 => DanmakuFilterRuleType.user,
        _ => DanmakuFilterRuleType.text,
      };
      next = next.addRule(type, rule.value);
      if (rule.id.isNotEmpty) ids['${rule.type}:${rule.value}'] = rule.id;
    }
    if (rules.isNotEmpty) updateFilter(next);
    _cloudRuleIds
      ..clear()
      ..addAll(ids);
    return rules.length;
  }

  /// Mirrors a locally added rule to the signed-in account; failures are
  /// swallowed because the local filter must keep working offline.
  Future<void> pushCloudFilterRule(
    DanmakuFilterRuleType type,
    String value,
  ) async {
    final cloudType = _cloudType(type);
    try {
      final id = await service.addCloudFilterRule(
        type: cloudType,
        value: value,
      );
      if (id.isNotEmpty) _cloudRuleIds['$cloudType:$value'] = id;
    } catch (error) {
      debugPrint('[danmaku] cloud rule add failed: $error');
    }
  }

  Future<void> removeCloudFilterRule(
    DanmakuFilterRuleType type,
    String value,
  ) async {
    final cloudType = _cloudType(type);
    var id = _cloudRuleIds.remove('$cloudType:$value');
    if (id == null || id.isEmpty) {
      // Rules restored from settings have no cloud id until a sync. Look the
      // id up so removing one does not only unblock locally. Skip the request
      // entirely for anonymous sessions.
      final session = await service.client.cookies.read('bili_jct');
      if (session == null || session.isEmpty) return;
      try {
        final rules = await service.fetchCloudFilterRules();
        final normalized = value.toLowerCase();
        for (final rule in rules) {
          if (rule.type != cloudType) continue;
          final match = type == DanmakuFilterRuleType.regex
              ? rule.value == value
              : rule.value.toLowerCase() == normalized;
          if (match) {
            id = rule.id;
            break;
          }
        }
      } catch (error) {
        debugPrint('[danmaku] cloud rule lookup failed: $error');
      }
    }
    if (id == null || id.isEmpty) return;
    try {
      await service.deleteCloudFilterRule(id);
    } catch (error) {
      _cloudRuleIds['$cloudType:$value'] = id;
      debugPrint('[danmaku] cloud rule delete failed: $error');
    }
  }

  static int _cloudType(DanmakuFilterRuleType type) => switch (type) {
    DanmakuFilterRuleType.text => 0,
    DanmakuFilterRuleType.regex => 1,
    DanmakuFilterRuleType.user => 2,
  };

  void setSendMode(DanmakuCommentMode value) {
    sendMode = value;
    onDanmakuSendChanged?.call(sendMode, sendColor);
    _notify();
  }

  void setSendColor(Color value) {
    sendColor = value;
    onDanmakuSendChanged?.call(sendMode, sendColor);
    _notify();
  }

  void _rebuildPlaybackEntries() {
    _playbackEntries = DanmakuMerger.merge(
      _comments,
      filter: filter,
      enabled: mergeDuplicateDanmaku,
    );
  }

  void _clearComments() {
    _comments = const [];
    _playbackEntries = const [];
    _invalidateVisibleCommentsCache();
    _commentIndex = 0;
  }

  void _advanceDanmaku(Duration value) {
    final controller = _danmakuController;
    if (controller == null || !danmakuVisible || _playbackEntries.isEmpty) {
      _lastPosition = value;
      return;
    }
    final now = DateTime.now();
    if (now.difference(_lastLikePrefetch) >= const Duration(seconds: 8)) {
      _lastLikePrefetch = now;
      final start = _lowerBound(value - const Duration(seconds: 3));
      final end = math.min(
        _playbackEntries.length,
        _lowerBound(value + const Duration(seconds: 14)),
      );
      final nearby = _playbackEntries
          .sublist(start, math.min(end, start + 80))
          .map((entry) => entry.comment)
          .where(
            (comment) => !filter.blocks(comment) && comment.dmid.isNotEmpty,
          );
      if (nearby.isNotEmpty) unawaited(ensureLikeStats(nearby));
    }
    if (value < _lastPosition - const Duration(milliseconds: 800) ||
        value > _lastPosition + const Duration(seconds: 3)) {
      controller.clear();
      _commentIndex = _lowerBound(value);
    }
    _lastPosition = value;
    var added = 0;
    while (_commentIndex < _playbackEntries.length &&
        _playbackEntries[_commentIndex].comment.time <= value &&
        added < 80) {
      final entry = _playbackEntries[_commentIndex];
      if (!filter.blocks(entry.comment)) {
        controller.addDanmaku(_content(entry));
        added++;
      }
      _commentIndex++;
    }
  }

  DanmakuContentItem<DanmakuComment> _content(MergedDanmakuEntry entry) {
    final comment = entry.comment;
    return DanmakuContentItem<DanmakuComment>(
      comment.text,
      color: comment.color,
      count: entry.repeatCount > 1 ? entry.repeatCount : null,
      selfSend: comment.dmid.startsWith('local-'),
      type: switch (comment.mode) {
        DanmakuCommentMode.top => DanmakuItemType.top,
        DanmakuCommentMode.bottom => DanmakuItemType.bottom,
        DanmakuCommentMode.scroll => DanmakuItemType.scroll,
      },
      extra: comment,
    );
  }

  int _lowerBound(Duration time) {
    var low = 0;
    var high = _playbackEntries.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (_playbackEntries[middle].comment.time < time) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }

  Future<void> togglePlay() async {
    final player = _player;
    if (player == null || _inactive) return;
    if (playing) {
      await player.pause();
    } else {
      await player.play();
    }
  }

  Future<void> seek(Duration target) async {
    final player = _player;
    if (player == null || _inactive) return;
    _pendingRestorePosition = null;
    _pendingRestoreDeadline = null;
    final total = duration;
    var clamped = target;
    if (clamped < Duration.zero) clamped = Duration.zero;
    if (total > Duration.zero && clamped > total) clamped = total;
    position = clamped;
    positionNotifier.value = clamped;
    _commentIndex = _lowerBound(clamped);
    _lastPosition = clamped;
    _danmakuController?.clear();
    await player.seek(clamped);
    _notify();
  }

  Future<void> stepFrame(int direction) async {
    if (direction == 0 || _player == null || _inactive) return;
    if (playing) await _player?.pause();
    await seek(position + frameDuration * direction);
  }

  Future<void> setRate(double value) async {
    final next = value.clamp(0.5, 3.0).toDouble();
    await _player?.setRate(next);
    rate = next;
    danmakuOption = danmakuOption.copyWith(
      duration: 10 / next,
      staticDuration: 5 / next,
    );
    _danmakuController?.updateOption(danmakuOption);
    _notify();
  }

  /// Locks the session synchronously and silences the shared mpv instance.
  ///
  /// Only the underlying player is touched. [volume], [muted],
  /// [lastNonZeroVolume] and the persistence callback keep the user's saved
  /// state, so an exit can never store volume 0. `stop()` stays in [dispose]
  /// so the route transition still shows the frozen last frame.
  void requestExit() {
    if (_exiting) return;
    _exiting = true;
    _generation++;
    _loadCancel?.cancel('player_exit');
    _loadCancel = null;
    _danmakuCancel?.cancel('player_exit');
    _danmakuCancel = null;
    _firstFrameTimeout?.cancel();
    _firstFrameTimeout = null;
    _hwdecProbeTimer?.cancel();
    _hwdecProbeTimer = null;
    _shaderReplanTimer?.cancel();
    _shaderReplanTimer = null;
    _stopDropMonitor();
    _volumeRamp++;
    _volumeRamping = false;
    _volumeFadingOut = true;
    final player = _player;
    if (player != null) {
      unawaited(
        player.setVolume(0).catchError((Object error) {
          debugPrint('[player] exit mute failed: $error');
        }),
      );
      unawaited(
        player.pause().catchError((Object error) {
          debugPrint('[player] exit pause failed: $error');
        }),
      );
    }
    // A late `completed` event must not start the Watch Later autoplay while
    // the player route is leaving.
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
  }

  void _applyUserVolume(double next) {
    volume = next;
    if (next > 0) {
      muted = false;
      lastNonZeroVolume = next;
    } else {
      muted = true;
    }
  }

  Future<void> setVolume(double value, {bool immediate = false}) async {
    if (_volumeFadingOut) return;
    final next = value.clamp(0, 100).toDouble();
    _volumeRamp++;
    _volumeRamping = false;
    _applyUserVolume(next);
    await _player?.setVolume(next);
    _notify();
    onVolumeUserChanged?.call(lastNonZeroVolume, muted, immediate);
  }

  /// Updates the logical volume immediately (the UI animates) while the
  /// underlying audio volume ramps over [duration] to avoid mute pops.
  Future<void> setVolumeSmooth(
    double value, {
    Duration duration = const Duration(milliseconds: 60),
  }) async {
    if (_volumeFadingOut) return;
    final target = value.clamp(0, 100).toDouble();
    final player = _player;
    final start = volume;
    final ramp = ++_volumeRamp;
    _applyUserVolume(target);
    _notify();
    onVolumeUserChanged?.call(lastNonZeroVolume, muted, true);
    if (player == null || (start - target).abs() < 0.01) {
      if (ramp == _volumeRamp) _volumeRamping = false;
      return;
    }
    _volumeRamping = true;
    const steps = 4;
    try {
      for (var step = 1; step <= steps; step++) {
        if (ramp != _volumeRamp) return;
        await player.setVolume(start + (target - start) * step / steps);
        if (step < steps) {
          await Future<void>.delayed(
            Duration(microseconds: duration.inMicroseconds ~/ steps),
          );
        }
      }
      if (ramp == _volumeRamp) await player.setVolume(target);
    } catch (error) {
      debugPrint('[player] volume ramp failed: $error');
    } finally {
      if (ramp == _volumeRamp) _volumeRamping = false;
    }
  }

  Future<void> adjustVolume(double delta) =>
      setVolumeSmooth((volume + delta).clamp(0, 100).toDouble());

  /// Returns true when the player is now muted.
  Future<bool> toggleMute() async {
    if (!muted && volume > 0) {
      lastNonZeroVolume = volume;
      await setVolumeSmooth(0);
      return true;
    }
    final target = lastNonZeroVolume > 0 ? lastNonZeroVolume : 80.0;
    await setVolumeSmooth(target);
    return false;
  }

  Future<void> setQuality(int qn) async {
    final detail = video;
    final player = _player;
    if (detail == null || player == null || switchingQuality) return;
    if (qn == selectedQuality) return;
    switchingQuality = true;
    switchLabel = '正在切换至 ${qualityDisplayLabel(qn)}...';
    playbackError = null;
    _notify();
    final previous = position;
    final wasPlaying = playing;
    if (previous > Duration.zero) {
      _pendingRestorePosition = previous;
      _pendingRestoreDeadline = DateTime.now().add(const Duration(seconds: 4));
    }
    try {
      final info = await service.fetchPlayback(detail, cid: currentCid, qn: qn);
      stream = info;
      selectedQuality = info.quality;
      onQualityChanged?.call(info.quality);
      await _openStream(
        info,
        startAt: previous > Duration.zero ? previous : null,
      );
      if (previous > Duration.zero &&
          (player.state.position - previous).abs() >
              const Duration(seconds: 2)) {
        await player.seek(previous);
      }
      if (wasPlaying) {
        await player.play();
      } else {
        await player.pause();
      }
      _commentIndex = _lowerBound(position);
      _danmakuController?.clear();
      await _applyShader();
    } catch (reason) {
      _pendingRestorePosition = null;
      _pendingRestoreDeadline = null;
      playbackError = _friendlyError(reason);
    } finally {
      if (previous > Duration.zero &&
          (player.state.position - previous).abs() <=
              const Duration(seconds: 2)) {
        _pendingRestorePosition = null;
        _pendingRestoreDeadline = null;
      }
      switchingQuality = false;
      switchLabel = null;
      _notify();
    }
  }

  Future<void> setShaderProfile(UpscaleProfile value) async {
    if (value == shaderProfile) return;
    shaderProfile = value;
    if (value != UpscaleProfile.off) preferredShaderProfile = value;
    onShaderProfileChanged?.call(value);
    _notify();
    await _applyShader();
  }

  Future<void> setShaderTier(ShaderTier value) async {
    if (value == shaderTier) return;
    shaderTier = value;
    onShaderTierChanged?.call(value);
    _notify();
    await _applyShader();
  }

  Future<void> setForceUpscale(bool value) async {
    if (value == forceUpscale) return;
    forceUpscale = value;
    onForceUpscaleChanged?.call(value);
    _notify();
    await _applyShader();
    await _renderer?.reapply();
  }

  Future<void> applyPipeline({
    required UpscaleProfile profile,
    required ShaderTier tier,
    required bool vsr,
    required VideoOutputDriver driver,
    required bool hardwareDecode,
    bool? forceUpscale,
  }) async {
    final nextForce = forceUpscale ?? this.forceUpscale;
    if (profile == shaderProfile &&
        tier == shaderTier &&
        vsr == rtxVsr &&
        driver == outputDriver &&
        hardwareDecode == hardwareDecoding &&
        nextForce == this.forceUpscale) {
      return;
    }
    shaderProfile = profile;
    if (profile != UpscaleProfile.off) preferredShaderProfile = profile;
    shaderTier = tier;
    this.forceUpscale = nextForce;
    rtxVsr = vsr;
    outputDriver = driver;
    hardwareDecoding = hardwareDecode;
    _notify();
    await _applyDecoding();
    await _applyShader();
    if (this.forceUpscale) await _renderer?.reapply();
  }

  Future<void> selectPage(VideoPageEntry page) async {
    final detail = video;
    final player = _player;
    if (detail == null ||
        player == null ||
        switchingQuality ||
        page.cid == currentCid) {
      return;
    }
    final previousCid = currentCid;
    final previousPage = currentPage;
    final generation = ++_generation;
    _danmakuCancel?.cancel();
    final danmakuCancel = _danmakuCancel = CancelToken();
    switchingQuality = true;
    switchLabel = '正在切换至 P${page.page}...';
    playbackError = null;
    danmakuError = null;
    currentCid = page.cid;
    currentPage = page;
    position = Duration.zero;
    positionNotifier.value = Duration.zero;
    videoShot = null;
    videoShotLoading = false;
    _likeStats.clear();
    _clearComments();
    _lastPosition = Duration.zero;
    _pendingRestorePosition = null;
    _pendingRestoreDeadline = null;
    _danmakuController?.clear();
    _notify();
    try {
      final info = await service.fetchPlayback(
        detail,
        cid: page.cid,
        qn: selectedQuality ?? preferredQn,
      );
      if (_stale(generation)) return;
      stream = info;
      selectedQuality = info.quality;
      if (page.duration > Duration.zero) duration = page.duration;
      await _openStream(info);
      if (_stale(generation)) return;
      await _fetchDanmaku(
        page.cid,
        danmakuCancel,
        generation,
        aid: detail.aid,
        bvid: detail.bvid,
        duration: page.duration,
      );
      unawaited(_fetchVideoShot(detail, generation, cid: page.cid));
      await _applyShader();
    } catch (reason) {
      if (!_stale(generation)) {
        currentCid = previousCid;
        currentPage = previousPage;
        playbackError = _friendlyError(reason);
      }
    } finally {
      switchingQuality = false;
      switchLabel = null;
      _notify();
    }
  }

  Future<void> _openInteractiveNode({
    required int cid,
    required PlaybackStreamInfo stream,
    required Duration startPosition,
    required String edgeTitle,
    required bool isBranchSwitch,
  }) async {
    final detail = video;
    final player = _player;
    if (detail == null || player == null || _inactive) return;
    final generation = ++_generation;
    _danmakuCancel?.cancel();
    final danmakuCancel = _danmakuCancel = CancelToken();
    switchingQuality = true;
    switchLabel = edgeTitle.isNotEmpty ? '正在切换：$edgeTitle' : '正在切换分支...';
    playbackError = null;
    danmakuError = null;
    completed = false;
    currentCid = cid;
    currentPage = _pageFor(detail, cid);
    position = Duration.zero;
    positionNotifier.value = Duration.zero;
    videoShot = null;
    videoShotLoading = false;
    _likeStats.clear();
    _clearComments();
    _lastPosition = Duration.zero;
    _pendingRestorePosition = null;
    _pendingRestoreDeadline = null;
    _danmakuController?.clear();
    _notify();
    try {
      this.stream = stream;
      selectedQuality = stream.quality;
      await _openStream(stream);
      if (_stale(generation)) return;
      if (startPosition > Duration.zero) {
        await seek(startPosition);
        if (_stale(generation)) return;
      }
      unawaited(
        _fetchDanmaku(
          cid,
          danmakuCancel,
          generation,
          aid: detail.aid,
          bvid: detail.bvid,
          duration: duration,
        ),
      );
      unawaited(_fetchVideoShot(detail, generation, cid: cid));
      await _applyShader();
    } catch (reason) {
      if (!_stale(generation)) {
        playbackError = _friendlyError(reason);
      }
    } finally {
      switchingQuality = false;
      switchLabel = null;
      _notify();
    }
  }

  Future<void> _applyShader() async {
    final player = _player;
    final detail = video;
    if (player == null || detail == null || _disposed) return;
    final needsFps = shaderProfile != UpscaleProfile.off || rtxVsr;
    final apiFps = double.tryParse(activeVideoStream?.frameRate ?? '');
    if (needsFps && (apiFps == null || apiFps <= 0) && _containerFps <= 0) {
      final native = player.platform;
      if (native is NativePlayer) {
        try {
          final raw = await native.getProperty('container-fps');
          final fps = double.tryParse(raw.trim());
          if (fps != null && fps > 1 && fps < 240) _containerFps = fps;
        } catch (error) {
          debugPrint('[shader] read container-fps failed: $error');
        }
      }
    }
    if (_disposed || !identical(_player, player)) return;
    final plan = ShaderService.plan(
      profile: shaderProfile,
      tier: shaderTier,
      tid: detail.tid,
      sourceWidth: _sourceWidth,
      sourceHeight: _sourceHeight,
      viewportWidth: _physicalViewportWidth,
      viewportHeight: _physicalViewportHeight,
      sourceFps: sourceFps,
      rtxVsr: rtxVsr,
      forceUpscale: forceUpscale,
    );
    _appliedUpscaleSkipped = plan.upscaleSkipped;
    shaderNotice = plan.notice;
    final signature =
        '${plan.profile.name}|${plan.tier.name}|${plan.chain.join(",")}|'
        '${plan.casStrength.toStringAsFixed(2)}|$rtxVsr|$hardwareDecoding|'
        '${outputDriver.name}';
    // RTX VSR also needs an output texture at the viewport size, even when
    // the user's GLSL profile is off.
    _renderer?.update(
      enabled: plan.glslEnabled || rtxVsr,
      sourceWidth: _sourceWidth,
      sourceHeight: _sourceHeight,
      forceUpscale: forceUpscale,
    );
    if (_appliedShaderSignature == signature &&
        PlayerEngine.shaderChainActive == plan.glslEnabled) {
      shaderBusy = false;
      shaderError = null;
      _notify();
      return;
    }
    // Without enhancement, only clear any leftover RTX VSR filter.
    if (!plan.glslEnabled && !rtxVsr && !PlayerEngine.shaderChainActive) {
      final native = player.platform;
      if (native is NativePlayer) {
        try {
          // setProperty calls libmpv synchronously, so it can freeze the
          // window while the playback core is busy preparing the first frame.
          await native.command(['set', 'vf', '']);
        } catch (error) {
          debugPrint('[shader] clear vf failed: $error');
        }
      }
      _appliedShaderSignature = signature;
      shaderBusy = false;
      shaderError = null;
      shaderNotice = null;
      _heavyShaderActive = false;
      _stopDropMonitor();
      _notify();
      return;
    }
    shaderBusy = true;
    _notify();
    try {
      final application = await shaders.apply(
        player,
        profile: shaderProfile,
        tid: detail.tid,
        tier: shaderTier,
        rtxVsr: rtxVsr,
        hardwareDecoding: hardwareDecoding,
        sourceWidth: _sourceWidth,
        sourceHeight: _sourceHeight,
        viewportWidth: _physicalViewportWidth,
        viewportHeight: _physicalViewportHeight,
        sourceFps: sourceFps,
        preferZeroCopy: true,
        forceUpscale: forceUpscale,
      );
      if (_disposed || !identical(_player, player)) return;
      _appliedShaderSignature = signature;
      PlayerEngine.shaderChainActive = application.files.isNotEmpty;
      _appliedUpscaleSkipped = application.plan.upscaleSkipped;
      _heavyShaderActive = application.plan.heavy;
      shaderNotice = application.plan.notice;
      debugPrint(
        '[shader] applied ${application.files.length} file(s) '
        'notice=${application.plan.notice ?? '-'}',
      );
      shaderError = null;
      _scheduleHwdecProbe(glslEnabled: application.plan.glslEnabled);
      _updateDropMonitor();
    } catch (error, stack) {
      debugPrint('[shader] apply failed: $error');
      debugPrintStack(label: '[shader] apply failure stack', stackTrace: stack);
      shaderError = '着色器应用失败：$error';
      _heavyShaderActive = false;
      _stopDropMonitor();
    } finally {
      shaderBusy = false;
      _notify();
    }
  }

  /// Probes the actual hardware-decoding mode once per opened stream.
  ///
  /// `auto-safe` may silently end up on software decoding when the ANGLE
  /// renderer cannot create a zero-copy interop for the bundled libmpv. In
  /// that case the chain is re-applied with `auto-copy`, which is compatible
  /// with every GLSL pass at the cost of a per-frame copy.
  void _scheduleHwdecProbe({required bool glslEnabled}) {
    _hwdecProbeTimer?.cancel();
    if (!glslEnabled ||
        !hardwareDecoding ||
        _hwdecFallbackTried ||
        shaders.forceCopyHwdec) {
      return;
    }
    final epoch = _streamEpoch;
    _hwdecProbeTimer = Timer(const Duration(milliseconds: 1500), () async {
      if (_disposed || epoch != _streamEpoch) return;
      final player = _player;
      if (player == null) return;
      final native = player.platform;
      if (native is! NativePlayer) return;
      try {
        final current = (await native.getProperty('hwdec-current')).trim();
        var interop = '';
        var dumb = '';
        try {
          interop = (await native.getProperty('hwdec-interop')).trim();
        } catch (_) {}
        try {
          dumb = (await native.getProperty('gpu-dumb-mode')).trim();
        } catch (_) {}
        debugPrint(
          '[shader] hwdec probe current=$current interop=$interop dumb=$dumb',
        );
        if (current == 'no' || dumb == 'yes') {
          _hwdecFallbackTried = true;
          shaders.markCopyFallback('current=$current dumb=$dumb');
          await _applyDecoding();
          if (_disposed || epoch != _streamEpoch) return;
          await _applyShader();
        }
      } catch (error) {
        debugPrint('[shader] hwdec probe failed: $error');
      }
    });
  }

  void _updateDropMonitor() {
    if (!_heavyShaderActive || _player == null || _disposed) {
      _stopDropMonitor();
      return;
    }
    _dropBaseline = null;
    _badDropSamples = 0;
    _dropTimer ??= Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(_sampleFrameDrops()),
    );
  }

  void _stopDropMonitor() {
    _dropTimer?.cancel();
    _dropTimer = null;
    _dropBaseline = null;
    _badDropSamples = 0;
  }

  Future<void> _sampleFrameDrops() async {
    final player = _player;
    if (_disposed ||
        player == null ||
        !playing ||
        buffering ||
        !_heavyShaderActive) {
      _dropBaseline = null;
      return;
    }
    final native = player.platform;
    if (native is! NativePlayer) return;
    try {
      final rawDrops = await native.getProperty('frame-drop-count');
      final drops = int.tryParse(rawDrops.trim());
      if (drops == null) return;
      final baseline = _dropBaseline;
      if (baseline == null) {
        _dropBaseline = drops;
        return;
      }
      _dropBaseline = drops;
      final delta = drops - baseline;
      final rawFps = await native.getProperty('estimated-vf-fps');
      final fps = double.tryParse(rawFps.trim()) ?? 0;
      final target = sourceFps;
      final bad = delta >= 6 || (fps > 0 && target > 0 && fps < target * 0.9);
      _badDropSamples = bad ? _badDropSamples + 1 : 0;
      if (_badDropSamples < 2 ||
          DateTime.now().difference(_lastDropHint) <
              const Duration(seconds: 30)) {
        return;
      }
      _lastDropHint = DateTime.now();
      _badDropSamples = 0;
      performanceHint = '检测到持续丢帧，建议切换为「效率」或 FSR + CAS';
      performanceHintSerial++;
      _notify();
    } catch (error) {
      debugPrint('[shader] frame drop sample failed: $error');
    }
  }

  /// Re-applies the output texture size once per opened stream and confirms
  /// that mpv still has the GLSL chain mounted after the `loadfile` swap.
  Future<void> _reapplySuperResolution(int epoch) async {
    if (_disposed || epoch != _streamEpoch) return;
    if (_renderReappliedEpoch == epoch) return;
    _renderReappliedEpoch = epoch;
    await _renderer?.reapply();
    if (_disposed || epoch != _streamEpoch) return;
    final detail = video;
    final player = _player;
    if (detail == null || player == null) return;
    final effective = ShaderService.resolveProfile(shaderProfile, detail.tid);
    if (effective == UpscaleProfile.off) return;
    final mounted = await shaders.currentChain(player);
    if (mounted == null || mounted.trim().isEmpty) {
      _appliedShaderSignature = null;
      await _applyShader();
    }
  }

  Future<void> _applyDecoding() async {
    final player = _player;
    if (player == null || _disposed) return;
    try {
      final detail = video;
      final effective = detail == null
          ? UpscaleProfile.off
          : ShaderService.resolveProfile(shaderProfile, detail.tid);
      await shaders.applyDecoding(
        player,
        outputDriver: outputDriver,
        hardwareDecoding: hardwareDecoding,
        upscaling: effective != UpscaleProfile.off,
        preferZeroCopy: true,
      );
      pipelineError = null;
    } catch (error, stack) {
      debugPrint('[shader] decoding apply failed: $error');
      debugPrintStack(
        label: '[shader] decoding failure stack',
        stackTrace: stack,
      );
      pipelineError = '解码/渲染设置应用失败：$error';
    }
    _notify();
  }

  void setRenderViewport(Size logicalSize, double devicePixelRatio) {
    _renderViewport = logicalSize;
    _renderDevicePixelRatio = devicePixelRatio;
    _renderer?.setViewport(logicalSize, devicePixelRatio);
    _scheduleShaderReplan();
  }

  void setDisplayPhysicalSize(Size? size) {
    _displayPhysicalSize = size;
    _renderer?.setDisplayPhysicalSize(size);
  }

  /// Re-evaluates the chain after a window/fullscreen resize settles. A
  /// 400ms debounce plus the applied-state check keeps dragging from
  /// remounting shaders on every frame.
  void _scheduleShaderReplan() {
    if (_disposed || !ready || _player == null) return;
    // RTX VSR has no GLSL chain to re-plan; off has nothing to mount.
    if (rtxVsr || shaderProfile == UpscaleProfile.off) return;
    final applied = _appliedUpscaleSkipped;
    if (applied == null) return;
    final nextSkipped = !shouldUseUpscaleShaders(
      sourceWidth: _sourceWidth,
      sourceHeight: _sourceHeight,
      viewportWidth: _physicalViewportWidth,
      viewportHeight: _physicalViewportHeight,
    );
    if (nextSkipped == applied) return;
    _shaderReplanTimer?.cancel();
    _shaderReplanTimer = Timer(const Duration(milliseconds: 400), () {
      if (_disposed || !ready) return;
      unawaited(_applyShader());
    });
  }

  void toggleDanmaku() {
    danmakuVisible = !danmakuVisible;
    final controller = _danmakuController;
    if (!danmakuVisible) {
      controller?.clear();
    } else {
      _commentIndex = _lowerBound(position);
      _lastPosition = position;
    }
    _notify();
  }

  void updateDanmakuOption(DanmakuOption option) {
    danmakuOption = option;
    _danmakuController?.updateOption(option);
    onDanmakuOptionChanged?.call(option);
    _notify();
  }

  void clearPlaybackError() {
    playbackError = null;
    _notify();
  }

  Future<void> _disposePlayback() async {
    _interactive.reset();
    _hwdecProbeTimer?.cancel();
    _hwdecProbeTimer = null;
    _shaderReplanTimer?.cancel();
    _shaderReplanTimer = null;
    _stopDropMonitor();
    _hwdecFallbackTried = false;
    _appliedUpscaleSkipped = null;
    _appliedShaderSignature = null;
    _heavyShaderActive = false;
    _containerFps = 0;
    shaderNotice = null;
    performanceHint = null;
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    _subscriptions.clear();
    final player = _player;
    _player = null;
    _videoController = null;
    _renderer?.dispose();
    _renderer = null;
    if (player != null && identical(PlayerEngine.player, player)) {
      await PlayerEngine.suspend(this);
    }
    _shaderFramePending = false;
    _readAheadExpanded = false;
    _openedVideoUri = null;
    _sourceWidth = 0;
    _sourceHeight = 0;
    position = Duration.zero;
    positionNotifier.value = Duration.zero;
    duration = Duration.zero;
    playing = false;
    buffering = false;
    completed = false;
    _clearComments();
    _lastPosition = Duration.zero;
  }

  bool _stale(int generation) => _inactive || generation != _generation;

  VideoPageEntry? _pageFor(VideoDetail detail, int cid) {
    for (final page in detail.pages) {
      if (page.cid == cid) return page;
    }
    return detail.pages.isEmpty ? null : detail.pages.first;
  }

  void _notify([String source = 'state']) {
    lastNotifySource = source;
    if (!_disposed) notifyListeners();
  }

  static String _friendlyError(Object reason) {
    if (reason is BiliApiException) return reason.message;
    if (reason is FormatException) return reason.message;
    if (reason is DioException) return '网络请求失败，请重试';
    if (reason is PathAccessException) return '本地临时目录不可写';
    return '视频加载失败，请重试';
  }

  @override
  void dispose() {
    _disposed = true;
    _exiting = true;
    _interactive.dispose();
    _firstFrameTimeout?.cancel();
    _hwdecProbeTimer?.cancel();
    _shaderReplanTimer?.cancel();
    _stopDropMonitor();
    _generation++;
    _loadCancel?.cancel();
    _danmakuCancel?.cancel();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    final player = _player;
    _player = null;
    _videoController = null;
    _danmakuController = null;
    _clearComments();
    videoShot = null;
    _likeStats.clear();
    _likeStatsLoading.clear();
    _cloudRuleIds.clear();
    video = null;
    stream = null;
    currentPage = null;
    onQualityChanged = null;
    onShaderProfileChanged = null;
    onShaderTierChanged = null;
    onForceUpscaleChanged = null;
    onVolumeUserChanged = null;
    onDanmakuOptionChanged = null;
    onDanmakuSendChanged = null;
    onFilterChanged = null;
    onDanmakuMergeDuplicatesChanged = null;
    onDanmakuPerformanceModeChanged = null;
    _renderer?.dispose();
    _renderer = null;
    if (player != null && identical(PlayerEngine.player, player)) {
      unawaited(PlayerEngine.suspend(this));
    }
    positionNotifier.dispose();
    super.dispose();
  }
}

List<MergedDanmakuEntry> _mergeDanmakuInIsolate(
  List<DanmakuComment> comments,
  List<String> textRules,
  List<String> regexRules,
  List<String> userRules,
  bool mergeDuplicates,
) {
  final filter =
      textRules.isEmpty && regexRules.isEmpty && userRules.isEmpty
      ? null
      : DanmakuFilter(
          textRules: textRules,
          regexRules: regexRules,
          userRules: userRules,
        );
  return DanmakuMerger.merge(
    comments,
    filter: filter,
    enabled: mergeDuplicates,
  );
}
