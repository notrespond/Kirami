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
import '../../models/bili_subtitle.dart';
import '../../models/danmaku_comment.dart';
import '../../models/danmaku_filter.dart';
import '../../models/danmaku_style.dart';
import '../../models/danmaku_shot.dart';
import '../../models/interactive_video.dart';
import '../../models/playback_stream.dart';
import '../../models/player_v2_meta.dart' show VideoChapter;
import '../../models/video_detail.dart';
import '../../utils/first_frame_profiler.dart';
import '../../utils/memory_probe.dart';
import '../network/api_exception.dart';
import 'audio_loudness_normalizer.dart';
import 'bili_playback_service.dart';
import 'bili_subtitle_controller.dart';
import 'danmaku_mask_controller.dart';
import 'danmaku_merger.dart';
import 'interactive_session_controller.dart';
import 'player_engine.dart';
import 'quality_policy.dart';
import 'shader_service.dart';
import 'super_resolution_renderer.dart';

class PlayerSession extends ChangeNotifier {
  PlayerSession({required this.service, ShaderService? shaders})
    : shaders = shaders ?? ShaderService.shared {
    subtitles = BiliSubtitleController(service: service);
    danmakuMask = DanmakuMaskController(dio: service.client.dio);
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
  late final BiliSubtitleController subtitles;
  late final DanmakuMaskController danmakuMask;
  CancelToken? _playerV2Cancel;
  BiliDanmakuMaskMeta? dmMaskMeta;
  List<VideoChapter> chapters = const [];
  ValueChanged<BiliDanmakuMaskMeta?>? onDmMaskMetaChanged;

  /// Returns the index of the chapter containing [position], or `-1` when no
  /// chapter covers it (including when fewer than 2 chapters exist).
  int chapterIndexAt(Duration position) {
    if (chapters.length < 2) return -1;
    final ms = position.inMilliseconds;
    for (var i = 0; i < chapters.length; i++) {
      final c = chapters[i];
      if (ms >= c.from.inMilliseconds && ms < c.to.inMilliseconds) {
        return i;
      }
    }
    if (ms >= chapters.last.to.inMilliseconds) return chapters.length - 1;
    return -1;
  }

  VideoChapter? chapterAt(Duration position) {
    final idx = chapterIndexAt(position);
    return idx >= 0 ? chapters[idx] : null;
  }
  ValueChanged<bool>? onDanmakuSmartMaskChanged;
  ValueChanged<bool>? onDanmakuSmartMaskFeatherChanged;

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
  Timer? _mpvErrorTimer;
  Duration? _mpvErrorBaselinePosition;
  int _mpvErrorStreamEpoch = -1;
  bool _playbackErrorFromMpv = false;
  Duration? _mpvErrorShownPosition;
  bool _userPaused = false;
  bool _covered = false;
  Duration _coveredPosition = Duration.zero;
  bool _resumeAfterCover = false;
  bool _pipActive = false;
  bool _pipAudioOnly = false;
  VideoController? _textureReadyController;
  int? _textureReadyControllerId;
  bool _pipSavedMaskEnabled = false;
  UpscaleProfile? _pipSavedShaderProfile;
  bool _pipSavedRtxVsr = false;
  bool _startPausedOnNextLoad = false;
  Future<bool>? _playerCreationGate;
  bool Function()? _playerCreationAllowed;
  bool _pipVideoOutputReady = true;
  Future<void>? _pipVideoRebuildFuture;
  Future<void> _audioOnlyTail = Future<void>.value();
  int _audioOnlyRevision = 0;
  bool _videoTrackDisabled = false;
  int? _lastPipTargetWidth;
  int? _lastPipTargetHeight;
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
  bool get heavyShaderActive => _heavyShaderActive;
  double _containerFps = 0;
  bool _volumeRamping = false;
  bool _volumeFadingOut = false;
  int _volumeRamp = 0;
  double? _lastAppliedMpvVolume;
  bool audioNormalizationEnabled = false;
  AudioNormalizationTarget audioNormalizationTarget =
      AudioNormalizationTarget.standard;
  ValueChanged<bool>? onAudioNormalizationChanged;
  ValueChanged<AudioNormalizationTarget>? onAudioNormalizationTargetChanged;
  ValueChanged<bool>? onHardwareDecodingChanged;

  static const String _mpvPlaybackErrorMessage = '播放出错，请重试';
  static const Duration _mpvErrorConfirmDelay = Duration(milliseconds: 1500);
  static const Duration _mpvErrorRecoveryDelta = Duration(milliseconds: 250);

  VideoDetail? video;
  PlaybackStreamInfo? stream;
  DashAudioStream? _openedAudioStream;
  Map<String, String> _openedStreamHeaders = const {};
  DashAudioStream? get activeAudioStream =>
      _openedAudioStream ?? (stream != null && stream!.audios.isNotEmpty ? stream!.bestAudio : null);
  Map<String, String> get activeStreamHeaders => _openedStreamHeaders;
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

  /// Dedicated playback-rate listenable so speed labels and the hold-boost
  /// capsule can rebuild without notifying the whole player page / `Video`.
  final ValueNotifier<double> rateNotifier = ValueNotifier<double>(1.0);
  ValueListenable<double> get rateListenable => rateNotifier;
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
  final _DanmakuRepaintRelay _highLikeRepaint = _DanmakuRepaintRelay();
  bool _hasHighLikeStats = false;
  DateTime _lastLikePrefetch = DateTime.fromMillisecondsSinceEpoch(0);
  static const double defaultDanmakuShadowBlurRadius = 2.2;
  static const int _asyncMergeThreshold = 4000;

  DanmakuOption danmakuOption = const DanmakuOption(
    fontSize: kDanmakuFontStandard,
    area: 1.0,
    strokeWidth: 2.0,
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

  /// Fired when playback jumps to a new media position/stream so optional
  /// local realtime captions can clear stale text and reset their sidecar.
  void Function(String reason)? onLocalCaptionReset;
  void Function(Duration target)? onLocalSeek;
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

  VideoController? get videoController {
    if (_pipActive && !_pipVideoOutputReady) return null;
    return _videoController;
  }

  /// Whether the currently bound texture ID has rendered at least one real
  /// frame. Unlike [firstFrameReady], this is scoped to the live controller
  /// and texture and is cleared by every output rebuild or texture change.
  bool get currentTextureReady {
    final controller = videoController;
    if (controller == null) return false;
    final id = controller.id.value;
    return id != null && controller.renderedTextureId.value == id;
  }

  /// Presentation readiness used by the PiP surface: requires both the
  /// stream-level readiness and a frame actually rendered into the current
  /// texture.
  bool get pipVideoVisible =>
      ready && currentTextureReady && videoController != null;
  bool get hasVideo => _player != null;
  int get danmakuCount => _comments.length;
  List<DanmakuComment> get comments => _comments;
  int get sourceWidth => _sourceWidth;
  int get sourceHeight => _sourceHeight;
  bool get danmakuSmartMask => danmakuMask.enabled;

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

  int? _resolveLikeCount(DanmakuComment? comment) {
    if (comment == null) return null;
    return _likeStats[comment.dmid]?.likes ?? comment.likes;
  }

  void _syncHighLikeBadges() {
    final controller = _danmakuController;
    if (controller == null) return;
    controller.syncHighLikeCounts(_resolveLikeCount);
  }

  Listenable get highLikeRepaintListenable => _highLikeRepaint;

  void _onDanmakuTick() {
    if (_hasHighLikeStats) _highLikeRepaint.pulse();
  }

  void _clearLikeStats({bool notifyHighLike = true}) {
    _likeStats.clear();
    _likeStatsLoading.clear();
    _hasHighLikeStats = false;
    if (notifyHighLike && !_disposed) _highLikeRepaint.pulse();
  }

  void _refreshHasHighLikeStats() {
    _hasHighLikeStats = _likeStats.values.any((info) => info.likes >= 100);
  }

  Iterable<DanmakuItem<DanmakuComment>> get highLikeDanmaku {
    final controller = _danmakuController;
    if (!_hasHighLikeStats || controller == null) return const [];
    return controller.scrollDanmaku
        .followedBy(controller.staticDanmaku)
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
  bool get isClosed => _disposed;

  /// True while this session is handed off to the global mini-PiP surface.
  bool get pipActive => _pipActive;

  /// True while the video track is disabled for the audio-only capsule.
  bool get audioOnly => _pipAudioOnly;

  /// True while another page is covering the player route; playback is paused
  /// and engine events from any other session are ignored until it returns.
  bool get isCovered => _covered;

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
  Duration get interactiveCountdownRemaining => _interactive.countdownRemaining;
  Duration get interactiveCountdownTotal => _interactive.countdownTotal;
  bool get switchingInteractiveBranch => _interactive.switchingBranch;
  String? get interactiveError => _interactive.interactiveError;

  Future<void> selectInteractiveChoice(InteractiveChoice choice) =>
      _interactive.selectChoice(choice);

  Future<void> jumpToInteractiveNode(InteractiveStoryNode node) =>
      _interactive.jumpToStoryNode(node);

  Future<void> restartInteractiveStory() => _interactive.restartStory();

  bool get _inactive => _disposed || _exiting;

  /// Binds the serialized ownership transition this session must await before
  /// acquiring the shared engine. See [LiveSession.bindPlaybackTransition].
  void bindPlaybackTransition({
    required Future<bool> gate,
    required bool Function() isCurrent,
  }) {
    _playerCreationGate = gate;
    _playerCreationAllowed = isCurrent;
  }

  Duration get frameDuration =>
      Duration(microseconds: (1000000 / frameRate).round());

  double get progress {
    final total = duration.inMilliseconds;
    if (total <= 0) return 0;
    return (position.inMilliseconds / total).clamp(0.0, 1.0);
  }

  Future<void> load(String bvid, {int? cid}) async {
    onLocalCaptionReset?.call('load');
    _bvid = bvid;
    _bvidCid = cid;
    final generation = ++_generation;
    final startupWatch = Stopwatch()..start();
    _startupWatch = startupWatch;
    _startupGeneration = generation;
    _startupParamsLogged = false;
    _startupPositionLogged = false;
    if (!kReleaseMode) {
      debugPrint('[startup] T0 load bvid=$bvid');
    }
    _loadCancel?.cancel();
    _danmakuCancel?.cancel();
    final loadCancel = _loadCancel = CancelToken();
    final danmakuCancel = _danmakuCancel = CancelToken();
    final startPaused = _startPausedOnNextLoad;
    _startPausedOnNextLoad = false;
    _covered = false;
    loading = true;
    ready = false;
    firstFrameReady = false;
    _firstFrameTimeout?.cancel();
    switchingQuality = false;
    switchLabel = null;
    error = null;
    _resetMpvErrorState();
    _userPaused = startPaused;
    playbackError = null;
    danmakuError = null;
    videoShot = null;
    videoShotLoading = false;
    _clearLikeStats();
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
      if (!kReleaseMode) {
        debugPrint(
          '[startup] view ${startupWatch.elapsedMilliseconds}ms '
          'cid=${detail.cid} aid=${detail.aid} '
          'interactive=${detail.isInteractive}',
        );
      }
      var effectiveCid = cid != null && cid > 0 ? cid : detail.cid;
      final autoResumeFuture =
          initialPosition == Duration.zero &&
              !detail.isInteractive &&
              onResolveResumePosition != null
          ? onResolveResumePosition!(
              detail,
              effectiveCid,
            ).then((value) => value, onError: (_) => null)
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
        final pageDuration =
            _pageFor(detail, effectiveCid)?.duration ?? detail.duration;
        if (pos >= const Duration(seconds: 3) &&
            (pageDuration <= Duration.zero ||
                pos < pageDuration - const Duration(seconds: 2))) {
          initialPosition = pos;
          resumedFromPosition = pos;
        }
      }
      if (!kReleaseMode) {
        debugPrint(
          '[startup] T1 playurl ${startupWatch.elapsedMilliseconds}ms '
          '(view+playurl)',
        );
      }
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
      unawaited(
        _fetchPlayerV2Metadata(
          bvid: detail.bvid,
          cid: effectiveCid,
          aid: detail.aid,
          generation: generation,
        ),
      );
      final playerReadyOk = await playerReady;
      if (!playerReadyOk || _stale(generation) || error != null) return;
      // Mount the shared texture as soon as the controller exists, before the
      // stream itself is opened, so attaching it never competes with the first
      // decoded frame.
      _notify();
      await _openStream(info, generation: generation, startPaused: startPaused);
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
    if (!kReleaseMode) {
      debugPrint(
        '[quality] requested=$requested actual=${info.quality} '
        'remembered=$remembered tier=$fallbackQn',
      );
    }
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
    _onPlaybackHealthyProgress(value);
    return true;
  }

  void _cancelPendingMpvError() {
    _mpvErrorTimer?.cancel();
    _mpvErrorTimer = null;
    _mpvErrorBaselinePosition = null;
    _mpvErrorStreamEpoch = -1;
  }

  void _resetMpvErrorState() {
    _cancelPendingMpvError();
    _playbackErrorFromMpv = false;
    _mpvErrorShownPosition = null;
  }

  @visibleForTesting
  void setUserPausedForTest(bool paused) {
    _userPaused = paused;
    if (paused) _cancelPendingMpvError();
  }

  @visibleForTesting
  void applySeekPositionForTest(Duration target) {
    _applyLocalSeekState(_clampSeekTarget(target));
  }

  @visibleForTesting
  void handleMpvError(
    String message, {
    Duration confirmDelay = _mpvErrorConfirmDelay,
  }) {
    final trimmed = message.trim();
    if (trimmed.isEmpty) return;
    debugPrint('mpv playback error: $trimmed');
    if (_disposed || _inactive || switchingQuality || completed) return;
    if (firstFrameReady && _userPaused) return;
    if (playbackError != null) return;
    if (_mpvErrorTimer != null && _mpvErrorStreamEpoch == _streamEpoch) {
      return;
    }
    _cancelPendingMpvError();
    final epoch = _streamEpoch;
    final baseline = position;
    _mpvErrorStreamEpoch = epoch;
    _mpvErrorBaselinePosition = baseline;
    _mpvErrorTimer = Timer(confirmDelay, () {
      _mpvErrorTimer = null;
      if (_disposed ||
          _inactive ||
          switchingQuality ||
          completed ||
          _streamEpoch != epoch ||
          (firstFrameReady && _userPaused) ||
          playbackError != null) {
        return;
      }
      final trackedBaseline = _mpvErrorBaselinePosition ?? Duration.zero;
      if (firstFrameReady &&
          (position - trackedBaseline).abs() >= _mpvErrorRecoveryDelta) {
        return;
      }
      playbackError = _mpvPlaybackErrorMessage;
      _playbackErrorFromMpv = true;
      _mpvErrorShownPosition = position;
      _mpvErrorBaselinePosition = null;
      _mpvErrorStreamEpoch = -1;
      _notify('playback-error');
    });
  }

  void _onPlaybackHealthyProgress(Duration value) {
    if (_mpvErrorTimer != null) {
      final baseline = _mpvErrorBaselinePosition ?? Duration.zero;
      if ((value - baseline).abs() >= _mpvErrorRecoveryDelta) {
        _cancelPendingMpvError();
      }
    }
    if (_playbackErrorFromMpv &&
        playbackError == _mpvPlaybackErrorMessage &&
        playing &&
        !buffering) {
      final shownAt = _mpvErrorShownPosition ?? Duration.zero;
      if ((value - shownAt).abs() >= _mpvErrorRecoveryDelta) {
        playbackError = null;
        _resetMpvErrorState();
        _notify('playback-error-cleared');
      }
    }
  }

  @visibleForTesting
  void advanceDanmakuForTest(Duration target) {
    position = target;
    positionNotifier.value = target;
    _advanceDanmaku(target);
  }

  bool _isCurrentEngine(Player? player) =>
      !_inactive && !_covered && player != null && identical(_player, player);

  Future<bool> _ensurePlayer() async {
    if (_player != null) return true;
    final generation = _generation;
    bool allowed() =>
        !_inactive &&
        generation == _generation &&
        (_playerCreationAllowed?.call() ?? true);
    final gate = _playerCreationGate;
    if (gate != null) {
      final ready = await gate;
      if (!ready || !allowed()) return false;
    }
    if (!allowed()) return false;
    final createWatch = Stopwatch()..start();
    final player = await PlayerEngine.acquire(this, stopPrevious: true);
    if (!allowed()) {
      await PlayerEngine.suspend(this);
      return false;
    }
    _player = player;
    if (PlayerEngine.canManageVideoOutput &&
        PlayerEngine.videoController == null) {
      // The previous session may have been disposed while its output was
      // detached in the audio capsule; reattach a fresh controller.
      await PlayerEngine.replaceVideoOutput();
      if (!allowed()) {
        await PlayerEngine.suspend(this);
        return false;
      }
    }
    _videoController = PlayerEngine.videoController;
    final controller = _videoController;
    if (controller != null) {
      _attachVideoTextureReadyListener(controller);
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
      await _writeMpvVolume(volume);
    } catch (error) {
      debugPrint('[player] initial volume failed: $error');
    }
    rate = player.state.rate;
    _syncDanmakuMaskPlayback();
    await _applyDecoding();
    _subscriptions.add(
      player.stream.playing.listen((value) {
        if (!_isCurrentEngine(player)) return;
        playing = value;
        if (value) {
          _userPaused = false;
          completed = false;
          _danmakuController?.resume();
        } else {
          _danmakuController?.pause();
        }
        _syncDanmakuMaskPlayback();
        _notify('playing');
      }),
    );
    _subscriptions.add(
      player.stream.completed.listen((value) {
        if (!_isCurrentEngine(player)) return;
        completed = value;
        if (value) {
          _interactive.onPlaybackCompleted(duration);
        }
        _notify('completed');
      }),
    );
    _subscriptions.add(
      player.stream.position.listen((value) {
        if (!_isCurrentEngine(player)) return;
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
              if (!kReleaseMode) {
                debugPrint(
                  '[startup] T4 position '
                  '${_startupWatch!.elapsedMilliseconds}ms',
                );
              }
            }
          }
        }
        _advanceDanmaku(value);
        subtitles.updatePosition(value);
        if (!_pipActive) danmakuMask.updatePosition(value);
        _interactive.onPositionUpdate(value, duration);
      }),
    );
    _subscriptions.add(
      player.stream.playlist.listen((_) {
        if (!_isCurrentEngine(player)) return;
        _checkFirstFrame(player);
      }),
    );
    _subscriptions.add(
      player.stream.duration.listen((value) {
        if (!_isCurrentEngine(player)) return;
        if (value > Duration.zero) duration = value;
        _notify('duration');
      }),
    );
    _subscriptions.add(
      player.stream.buffering.listen((value) {
        if (!_isCurrentEngine(player)) return;
        buffering = value;
        _syncDanmakuMaskPlayback();
        _notify('buffering');
      }),
    );
    _subscriptions.add(
      player.stream.volume.listen((value) {
        if (!_isCurrentEngine(player)) return;
        if (_volumeRamping || _volumeFadingOut) return;
        final lastMpv = _lastAppliedMpvVolume;
        if (lastMpv != null && (value - lastMpv).abs() < 0.25) return;
        final logical = AudioLoudnessNormalizer.logicalFromMpvVolume(
          value,
          currentLoudnessGain,
        );
        volume = logical;
        if (logical > 0) lastNonZeroVolume = logical;
        _notify('volume');
      }),
    );
    _subscriptions.add(
      player.stream.rate.listen((value) {
        if (!_isCurrentEngine(player)) return;
        if ((rate - value).abs() < 0.001) return;
        _applyRateState(value);
      }),
    );
    _subscriptions.add(
      player.stream.error.listen((message) {
        if (!_isCurrentEngine(player)) return;
        handleMpvError(message);
      }),
    );
    _subscriptions.add(
      player.stream.log.listen((log) {
        if (!_isCurrentEngine(player)) return;
        if (!PlayerEngine.isMissingAudioFilterLog(log.text)) return;
        if (!PlayerEngine.supportsAudioDynamicsFilter) return;
        PlayerEngine.disableAudioDynamicsFilter(log.text);
        unawaited(_applyAudioFilter());
        unawaited(_applyEffectiveVolume());
        _notify('audio-filter-fallback');
      }),
    );
    _subscriptions.add(
      player.stream.videoParams.listen((params) {
        if (!_isCurrentEngine(player)) return;
        final width = params.w ?? 0;
        final height = params.h ?? 0;
        if (width <= 0 || height <= 0) return;
        final sizeChanged = width != _sourceWidth || height != _sourceHeight;
        _sourceWidth = width;
        _sourceHeight = height;
        if (sizeChanged) _notify('video-size');
        _renderer?.update(
          enabled:
              !_pipActive &&
              (video == null ||
                  ShaderService.resolveProfile(shaderProfile, video!.tid) !=
                      UpscaleProfile.off),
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
          if (!kReleaseMode) {
            debugPrint(
              '[startup] T3 videoParams '
              '${_startupWatch!.elapsedMilliseconds}ms ${width}x$height',
            );
          }
        }
        _checkFirstFrame(player);
        // Start with a shallow demuxer readahead so the first frame is not
        // delayed by pre-filling tens of seconds of cache. Restore the deep
        // buffer right after mpv reports a frame.
        if (!_shaderFramePending) return;
        _shaderFramePending = false;
        if (!kReleaseMode) {
          debugPrint('[shader] first frame ${width}x$height, re-applying chain');
        }
        unawaited(_applyShader());
      }),
    );
    return true;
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
    _cancelPendingMpvError();
    if (_playbackErrorFromMpv && playbackError == _mpvPlaybackErrorMessage) {
      playbackError = null;
      _playbackErrorFromMpv = false;
      _mpvErrorShownPosition = null;
    }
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
    bool startPaused = false,
    int? generation,
  }) async {
    final player = _player;
    if (player == null) throw StateError('播放器尚未初始化');
    if (player.platform is! NativePlayer) {
      throw UnsupportedError('当前平台不支持内嵌播放');
    }
    bool active() =>
        !_inactive &&
        !_covered &&
        identical(_player, player) &&
        (generation == null || generation == _generation);
    if (!active()) return;
    final videoStream = info.videoFor(info.quality) ?? info.bestVideo;
    final audio = info.bestAudio;
    final videoUrl = videoStream.preferredUrl;
    final audioUrl = audio.preferredUrl;
    final headers = await service.streamHeaders(Uri.parse(videoUrl));
    if (!active()) return;
    _shaderFramePending = true;
    _readAheadExpanded = false;
    _openedVideoUri = videoUrl;
    _openedAudioStream = audio;
    _openedStreamHeaders = Map<String, String>.unmodifiable(headers);
    _streamEpoch++;
    unawaited(_applyAudioFilter());
    unawaited(_applyEffectiveVolume());
    final probeOpenWatch = _probeOpenWatch = Stopwatch()..start();
    FirstFrameProfiler.instance.mark('open_start');
    final result = await PlayerEngine.openBiliDash(
      player: player,
      videoUrl: videoUrl,
      audioUrl: audioUrl,
      headers: headers,
      startAt: startAt,
      startPaused: startPaused,
      isActive: active,
    );
    FirstFrameProfiler.instance.mark(
      'open_returned',
      milliseconds: probeOpenWatch.elapsedMilliseconds,
      detail: 'inline=${result.inline}',
    );
    if (!kReleaseMode) {
      debugPrint(
        '[startup] T2 open ${_startupWatch?.elapsedMilliseconds ?? -1}ms '
        'video=${Uri.tryParse(videoUrl)?.host} '
        'audio=${Uri.tryParse(audioUrl)?.host} '
        'gen=$_startupGeneration inline=${result.inline}',
      );
    }
    if (!active()) return;
    if (_pipAudioOnly) await _applyVideoTrack(false);
    if (!result.audioMounted) {
      _resetMpvErrorState();
      playbackError = '音频轨道加载失败';
      _notify();
    }
  }

  Future<void> _restoreReadAhead() async {
    final native = _player?.platform;
    if (native is! NativePlayer) return;
    try {
      await native.command(['set', 'demuxer-readahead-secs', '15']);
      if (!kReleaseMode) {
        debugPrint('[player] readahead=15s (playback)');
      }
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
        if (changed) {
          _refreshHasHighLikeStats();
          _syncHighLikeBadges();
          _highLikeRepaint.pulse();
          _notify();
        }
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
    _refreshHasHighLikeStats();
    _syncHighLikeBadges();
    _highLikeRepaint.pulse();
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
    final previous = _danmakuController;
    if (previous != null && !identical(previous, controller)) {
      previous.tickListenable.removeListener(_onDanmakuTick);
    }
    _danmakuController = controller;
    if (!identical(previous, controller)) {
      controller.tickListenable.addListener(_onDanmakuTick);
    }
    controller.updateOption(danmakuOption);
    _commentIndex = _lowerBound(position);
    _lastPosition = position;
    if (!danmakuVisible) controller.clear();
    if (playing) {
      controller.resume();
    } else {
      controller.pause();
    }
    _highLikeRepaint.pulse();
  }

  void detachDanmakuController(DanmakuController<DanmakuComment> controller) {
    controller.tickListenable.removeListener(_onDanmakuTick);
    if (identical(_danmakuController, controller)) {
      _danmakuController = null;
      _highLikeRepaint.pulse();
    }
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
    _highLikeRepaint.pulse();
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
    _highLikeRepaint.pulse();
    _notify();
  }

  /// Toggles Bilibili `.webmask` smart anti-blocking danmaku clipping.
  void setDanmakuSmartMask(bool value, {bool notifyCallback = true}) {
    if (danmakuMask.enabled == value) return;
    danmakuMask.setEnabled(value);
    _syncDanmakuMaskPlayback();
    if (notifyCallback) onDanmakuSmartMaskChanged?.call(value);
    _notify('danmaku-mask');
  }

  /// Optional soft-edge `.webmask` feathering; defaults off.
  bool danmakuSmartMaskFeather = false;

  void setDanmakuSmartMaskFeather(bool value, {bool notifyCallback = true}) {
    if (danmakuSmartMaskFeather == value) return;
    danmakuSmartMaskFeather = value;
    if (notifyCallback) onDanmakuSmartMaskFeatherChanged?.call(value);
    _notify('danmaku-mask-feather');
  }

  void _syncDanmakuMaskPlayback() {
    danmakuMask.setPlaybackState(
      playing: playing && !_pipActive,
      buffering: buffering && !_pipActive,
      rate: rate,
    );
  }

  void _suspendDanmakuForPip() {
    final controller = _danmakuController;
    if (controller == null) return;
    controller.pause();
    controller.clear();
    controller.tickListenable.removeListener(_onDanmakuTick);
    _danmakuController = null;
    _highLikeRepaint.pulse();
  }

  Future<void> _clearEnhancementsForPip() async {
    _heavyShaderActive = false;
    _appliedShaderSignature = null;
    _appliedUpscaleSkipped = null;
    final player = _player;
    if (player != null) {
      await PlayerEngine.clearShaderChain(player);
    }
    // The native VideoController (and its mpv render context FBO pool) is
    // replaced lazily on the first setPipTextureSize() call, once the PiP
    // widget has laid out and the old detail page has left the tree. Dropping
    // the old renderer here also detaches its rect listener before disposal.
    final oldRenderer = _renderer;
    _renderer = null;
    oldRenderer?.dispose();
    if (identical(_player, player)) {
      PlayerEngine.shaderChainActive = false;
      shaderBusy = false;
      performanceHint = null;
    }
  }

  /// Replaces the shared engine's VideoController with a fresh lightweight one
  /// initialized at the PiP output size. This frees the previous render
  /// context's shader/FBO pool without touching the Player or audio clock.
  Future<void> _rebuildPipVideoOutput(int width, int height) {
    final existing = _pipVideoRebuildFuture;
    if (existing != null) return existing;
    final future = _doRebuildPipVideoOutput(width, height);
    _pipVideoRebuildFuture = future;
    return future.whenComplete(() {
      if (identical(_pipVideoRebuildFuture, future)) {
        _pipVideoRebuildFuture = null;
      }
    });
  }

  Future<void> _doRebuildPipVideoOutput(int width, int height) async {
    if (_disposed || !_pipActive) return;
    if (!PlayerEngine.canManageVideoOutput) {
      // Test/fake engine path: keep the legacy in-place sizing behavior.
      _pipVideoOutputReady = true;
      await _renderer?.applyPipSize(width: width, height: height);
      if (!_disposed && !_pipAudioOnly) await _restoreVideoTrackForOutput();
      return;
    }
    final oldRenderer = _renderer;
    _renderer = null;
    oldRenderer?.dispose();
    final controller = await PlayerEngine.replaceVideoOutput(
      width: width,
      height: height,
    );
    if (_disposed) {
      if (PlayerEngine.canManageVideoOutput) {
        await PlayerEngine.detachVideoOutput();
      }
      return;
    }
    if (controller == null) return;
    _videoController = controller;
    final renderer = SuperResolutionRenderer(videoController: controller);
    _renderer = renderer;
    renderer.update(
      enabled: false,
      sourceWidth: _sourceWidth,
      sourceHeight: _sourceHeight,
    );
    renderer.suspendForPip();
    await renderer.applyPipSize(width: width, height: height);
    if (_disposed) return;
    _attachVideoTextureReadyListener(controller);
    _pipVideoOutputReady = true;
    // mpv force-disables video when the active render context is destroyed
    // (deselecting the video track and resetting `vid` to its default `auto`).
    // Selecting the track must happen after the new native output exists;
    // applyPipSize awaited controller.platform.future above.
    if (!_pipAudioOnly) {
      await _restoreVideoTrackForOutput();
      if (_disposed) return;
    }
    _notify('pip-video-output');
  }

  void _attachVideoTextureReadyListener(VideoController controller) {
    if (identical(_textureReadyController, controller)) return;
    _disposeVideoTextureReadyListener();
    _textureReadyController = controller;
    _textureReadyControllerId = controller.id.value;
    controller.renderedTextureId.addListener(_onVideoTextureRendered);
    controller.id.addListener(_onVideoTextureIdChanged);
  }

  void _disposeVideoTextureReadyListener() {
    final controller = _textureReadyController;
    if (controller == null) return;
    controller.renderedTextureId.removeListener(_onVideoTextureRendered);
    controller.id.removeListener(_onVideoTextureIdChanged);
    _textureReadyController = null;
    _textureReadyControllerId = null;
  }

  void _onVideoTextureIdChanged() {
    final controller = _textureReadyController;
    final id = controller?.id.value;
    if (id != _textureReadyControllerId) {
      _textureReadyControllerId = id;
      if (!_disposed) _notify('texture-id');
    }
  }

  void _onVideoTextureRendered() {
    if (_disposed) return;
    _notify('texture-frame');
  }

  Future<void> _detachPipVideoOutputForCapsule() async {
    final pending = _pipVideoRebuildFuture;
    if (pending != null) {
      try {
        await pending;
      } catch (error) {
        // Keep going; detaching must remain best-effort during teardown.
        debugPrint('[player] pending PiP rebuild before detach failed: $error');
      }
    }
    if (!PlayerEngine.canManageVideoOutput) {
      _pipVideoOutputReady = true;
      _renderer?.suspendForPip();
      return;
    }
    _pipVideoOutputReady = false;
    _disposeVideoTextureReadyListener();
    final oldController = _videoController;
    final oldRenderer = _renderer;
    _renderer = null;
    oldRenderer?.dispose();
    _notify('pip-audio-detach');
    await PlayerEngine.detachVideoOutput();
    if (identical(_videoController, oldController) &&
        !PlayerEngine.hasAttachedVideoOutput) {
      _videoController = null;
    }
  }

  /// Reattaches the shared engine's VideoController when returning to the
  /// normal detail page (especially from the audio capsule where it was fully
  /// detached).
  Future<bool> _restoreVideoOutputForDetail() async {
    final pending = _pipVideoRebuildFuture;
    if (pending != null) {
      try {
        await pending;
      } catch (error) {
        // Continue restoring; fallback path below handles a missing controller.
        debugPrint('[player] pending PiP rebuild before restore failed: $error');
      }
    }
    if (!PlayerEngine.canManageVideoOutput) {
      _pipVideoOutputReady = true;
      return false;
    }
    if (_videoController == null) {
      final controller = await PlayerEngine.replaceVideoOutput();
      if (_disposed || controller == null) return false;
      _videoController = controller;
      _attachVideoTextureReadyListener(controller);
      final renderer = SuperResolutionRenderer(videoController: controller);
      _renderer = renderer;
      renderer.update(
        enabled: false,
        sourceWidth: _sourceWidth,
        sourceHeight: _sourceHeight,
      );
      final viewport = _renderViewport;
      if (viewport != null) {
        renderer.setViewport(viewport, _renderDevicePixelRatio);
      }
      renderer.setDisplayPhysicalSize(_displayPhysicalSize);
      // Wait for the fresh native render context (texture ID) before the
      // caller re-selects the video track on mpv.
      try {
        await controller.setSize(width: null, height: null);
      } catch (error) {
        debugPrint('[player] video output restore failed: $error');
      }
      _pipVideoOutputReady = true;
      return true;
    }
    _pipVideoOutputReady = true;
    return false;
  }

  /// Directly sizes the output texture to the mini-PiP surface, bypassing the
  /// main viewport/shader target while the floating window is active.
  Future<void> setPipTextureSize(
    Size logicalSize,
    double devicePixelRatio,
  ) async {
    if (_disposed || !_pipActive || logicalSize.isEmpty) return;
    final ratio = devicePixelRatio > 0 ? devicePixelRatio : 1.0;
    final width = (logicalSize.width * ratio).round();
    final height = (logicalSize.height * ratio).round();
    if (width <= 0 || height <= 0) return;
    final targetWidth = math.max(2, (width ~/ 2) * 2);
    final targetHeight = math.max(2, (height ~/ 2) * 2);
    _lastPipTargetWidth = targetWidth;
    _lastPipTargetHeight = targetHeight;
    if (_videoController == null || !_pipVideoOutputReady) {
      await _rebuildPipVideoOutput(targetWidth, targetHeight);
      return;
    }
    await _renderer?.applyPipSize(width: width, height: height);
  }

  /// Enters the lightweight mini-PiP mode.
  ///
  /// Temporarily clears GLSL/RTX-VSR shaders (without touching the persisted
  /// preference), suspends the smart-mask controller, detaches the danmaku
  /// controller and stops mask/shader timers. Playback itself is untouched so
  /// the transition never pauses or reloads the decoder.
  Future<void> enterPipMode() async {
    if (_pipActive || _disposed) return;
    _pipActive = true;
    _pipVideoOutputReady = false;
    _lastPipTargetWidth = null;
    _lastPipTargetHeight = null;
    _pipSavedShaderProfile = shaderProfile;
    _pipSavedRtxVsr = rtxVsr;
    _pipSavedMaskEnabled = danmakuMask.enabled;
    _shaderReplanTimer?.cancel();
    _shaderReplanTimer = null;
    _hwdecProbeTimer?.cancel();
    _hwdecProbeTimer = null;
    _stopDropMonitor();
    _syncDanmakuMaskPlayback();
    if (danmakuMask.enabled) danmakuMask.setEnabled(false);
    danmakuMask.reset();
    _suspendDanmakuForPip();
    await _clearEnhancementsForPip();
    _notify('pip-enter');
  }

  /// Restores shaders, smart mask and danmaku rendering after leaving PiP.
  Future<void> exitPipMode() async {
    if (!_pipActive) return;
    _pipActive = false;
    final wasAudioOnly = _pipAudioOnly;
    _pipAudioOnly = false;
    _audioOnlyRevision++;
    await _audioOnlyTail;
    if (_disposed) return;
    final restoredFreshOutput = await _restoreVideoOutputForDetail();
    if (_disposed) return;
    if (wasAudioOnly || _videoTrackDisabled || restoredFreshOutput) {
      await _restoreVideoTrackForOutput();
      if (_disposed) return;
    }
    await _renderer?.exitPipSize();
    final maskMeta = dmMaskMeta;
    if (maskMeta != null) danmakuMask.setMetadata(maskMeta);
    if (_pipSavedMaskEnabled) danmakuMask.setEnabled(true);
    _syncDanmakuMaskPlayback();
    if (_pipSavedMaskEnabled) danmakuMask.updatePosition(position);
    shaderProfile = _pipSavedShaderProfile ?? shaderProfile;
    rtxVsr = _pipSavedRtxVsr;
    _appliedShaderSignature = null;
    _appliedUpscaleSkipped = null;
    _heavyShaderActive = false;
    _notify('pip-exit');
    await _applyShader();
  }

  Future<void> _applyVideoTrack(bool enabled) async {
    final native = _player?.platform;
    if (native is! NativePlayer) return;
    try {
      await native.command(['set', 'vid', enabled ? 'auto' : 'no']);
      _videoTrackDisabled = !enabled;
      if (!kReleaseMode) {
        debugPrint('[player] vid=${enabled ? 'auto' : 'no'}');
      }
    } catch (error) {
      debugPrint('[player] set vid ${enabled ? 'auto' : 'no'} failed: $error');
    }
  }

  /// Re-selects the default video track on the freshly created render context.
  ///
  /// Destroying an active libmpv render context force-disables video and
  /// resets `vid` to its default `auto`, so setting `auto` alone is a no-op;
  /// and selecting a track before the replacement render context exists fails.
  /// Toggling `no` -> `auto` once the new output is ready is a real change
  /// that makes mpv rebuild the video chain (including paused frames).
  Future<void> _restoreVideoTrackForOutput() async {
    final native = _player?.platform;
    if (native is! NativePlayer) return;
    try {
      await native.command(['set', 'vid', 'no']);
      _videoTrackDisabled = true;
      if (_disposed || _pipAudioOnly) return;
      await native.command(['set', 'vid', 'auto']);
      _videoTrackDisabled = false;
      if (!kReleaseMode) {
        debugPrint('[player] vid reselected after video output rebuild');
      }
    } catch (error) {
      debugPrint('[player] vid reselect failed: $error');
    }
  }

  /// Audio-only capsule mode: disable the video track entirely so libmpv stops
  /// decoding and uploading frames while audio playback keeps running.
  Future<void> setAudioOnly(bool value) {
    if (_pipAudioOnly == value) return Future<void>.value();
    _pipAudioOnly = value;
    final revision = ++_audioOnlyRevision;
    final operation = _audioOnlyTail.then((_) async {
      if (_disposed || revision != _audioOnlyRevision) return;
      await _applyAudioOnly(value);
    });
    _audioOnlyTail = operation.catchError((Object _) {});
    return operation;
  }

  Future<void> _applyAudioOnly(bool value) async {
    if (value) {
      await _applyVideoTrack(false);
      if (!_disposed && _pipActive) {
        await _detachPipVideoOutputForCapsule();
      }
    } else {
      if (_disposed) return;
      if (_pipActive &&
          (_videoController == null || !_pipVideoOutputReady)) {
        final width = _lastPipTargetWidth;
        final height = _lastPipTargetHeight;
        if (width != null && height != null) {
          // Rebuild the output first; _doRebuildPipVideoOutput re-selects the
          // video track once the new native render context is ready.
          await _rebuildPipVideoOutput(width, height);
        } else if (_videoTrackDisabled) {
          await _restoreVideoTrackForOutput();
        }
      } else if (_videoTrackDisabled) {
        await _restoreVideoTrackForOutput();
      }
    }
    _notify('audio-only');
  }

  /// Stops playback, clears shader chains, cancels timers and disposes this
  /// session plus the shared engine immediately (used by mini-PiP close).
  Future<void> closeAndRelease() async {
    if (_disposed) return;
    // stopAndRelease() performs the single mute/stop/clearShader pass.
    requestExit(silencePlayer: false);
    _playerV2Cancel?.cancel('player_close');
    _playerV2Cancel = null;
    _hwdecProbeTimer?.cancel();
    _hwdecProbeTimer = null;
    _shaderReplanTimer?.cancel();
    _shaderReplanTimer = null;
    final player = _player;
    if (player != null && identical(PlayerEngine.player, player)) {
      await PlayerEngine.stopAndRelease(this);
    } else if (player != null) {
      try {
        await player.stop();
      } catch (error) {
        debugPrint('[player] close stop failed: $error');
      }
    }
    dispose();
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
      protocolFontSize: comment.fontSize,
      likeCount: _resolveLikeCount(comment),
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
      _userPaused = true;
      _cancelPendingMpvError();
      await player.pause();
    } else {
      _userPaused = false;
      await player.play();
    }
  }

  Duration _clampSeekTarget(Duration target) {
    final total = duration;
    var clamped = target;
    if (clamped < Duration.zero) clamped = Duration.zero;
    if (total > Duration.zero && clamped > total) clamped = total;
    return clamped;
  }

  void _applyLocalSeekState(Duration clamped) {
    position = clamped;
    positionNotifier.value = clamped;
    if (_mpvErrorBaselinePosition != null) {
      _mpvErrorBaselinePosition = clamped;
    }
    if (_mpvErrorShownPosition != null) {
      _mpvErrorShownPosition = clamped;
    }
    _commentIndex = _lowerBound(clamped);
    _lastPosition = clamped;
    danmakuMask.updatePosition(clamped);
  }

  Future<void> seek(Duration target) async {
    final player = _player;
    if (player == null || _inactive) return;
    onLocalCaptionReset?.call('seek');
    _pendingRestorePosition = null;
    _pendingRestoreDeadline = null;
    final clamped = _clampSeekTarget(target);
    onLocalSeek?.call(clamped);
    _applyLocalSeekState(clamped);
    _danmakuController?.clear();
    _highLikeRepaint.pulse();
    await player.seek(clamped);
    _notify();
  }

  Future<void> stepFrame(int direction) async {
    if (direction == 0 || _player == null || _inactive) return;
    if (playing) {
      _userPaused = true;
      _cancelPendingMpvError();
      await _player?.pause();
    }
    await seek(position + frameDuration * direction);
  }

  void _applyRateState(double next) {
    rate = next;
    if ((rateNotifier.value - next).abs() >= 0.0005) {
      rateNotifier.value = next;
    }
    _syncDanmakuMaskPlayback();
    if ((danmakuOption.rate - next).abs() >= 0.0005) {
      danmakuOption = danmakuOption.copyWith(rate: next);
      _danmakuController?.updateOption(danmakuOption);
    }
  }

  Future<void> setRate(double value) async {
    if (_disposed) return;
    final next = value.clamp(0.5, 3.0).toDouble();
    // Idempotent guard: ignore repeated / sub-0.001x targets so rapid clicks
    // and key-repeat never re-send mpv `speed` or re-arm audio work.
    if ((rate - next).abs() < 0.001) return;
    // Optimistic local state first: labels, hold-boost badge and danmaku
    // delta-time advance immediately without waiting for the platform reply or
    // notifying the whole page. mpv has no seek / track / shader work here.
    _applyRateState(next);
    final player = _player;
    if (player == null) return;
    try {
      await player.setRate(next);
    } catch (error) {
      debugPrint('[player] setRate failed: $error');
    }
  }

  /// Locks the session synchronously and silences the shared mpv instance.
  ///
  /// Only the underlying player is touched. [volume], [muted],
  /// [lastNonZeroVolume] and the persistence callback keep the user's saved
  /// state, so an exit can never store volume 0. `stop()` stays in [dispose]
  /// so the route transition still shows the frozen last frame.
  void requestExit({bool silencePlayer = true}) {
    if (_exiting) return;
    _exiting = true;
    _generation++;
    _loadCancel?.cancel('player_exit');
    _loadCancel = null;
    _danmakuCancel?.cancel('player_exit');
    _danmakuCancel = null;
    _firstFrameTimeout?.cancel();
    _firstFrameTimeout = null;
    _resetMpvErrorState();
    _hwdecProbeTimer?.cancel();
    _hwdecProbeTimer = null;
    _shaderReplanTimer?.cancel();
    _shaderReplanTimer = null;
    _stopDropMonitor();
    _volumeRamp++;
    _volumeRamping = false;
    _volumeFadingOut = true;
    danmakuMask.setEnabled(false);
    _syncDanmakuMaskPlayback();
    final player = _player;
    if (player != null && silencePlayer && PlayerEngine.isOwnedBy(this)) {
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

  /// Pauses and detaches the session while another page covers the player.
  ///
  /// The shared [PlayerEngine] is muted/stopped later if another player needs
  /// it; while covered this session ignores engine events so a newly opened
  /// video cannot mutate this page's state.
  void suspendForCover() {
    if (_covered || _disposed || _exiting) return;
    _covered = true;
    _coveredPosition = position;
    _resumeAfterCover = ready && playing && !completed;
    _userPaused = true;
    _generation++;
    _loadCancel?.cancel('player_covered');
    _loadCancel = null;
    _danmakuCancel?.cancel('player_covered');
    _danmakuCancel = null;
    _firstFrameTimeout?.cancel();
    _firstFrameTimeout = null;
    _resetMpvErrorState();
    _shaderReplanTimer?.cancel();
    _shaderReplanTimer = null;
    _hwdecProbeTimer?.cancel();
    _hwdecProbeTimer = null;
    _stopDropMonitor();
    _danmakuController?.pause();
    playing = false;
    buffering = false;
    _syncDanmakuMaskPlayback();
    if (loading || !ready || _player == null) {
      loading = false;
      ready = false;
      switchingQuality = false;
      switchLabel = null;
      _detachPlaybackForCover();
    } else {
      unawaited(PlayerEngine.pause(this));
    }
    _notify('cover-suspend');
  }

  @visibleForTesting
  void seedPlaybackForCoverTest({
    required Player player,
    required VideoDetail detail,
    required PlaybackStreamInfo info,
    required int cid,
    required Duration at,
    required bool isPlaying,
  }) {
    _bvid = detail.bvid;
    _bvidCid = cid;
    _player = player;
    video = detail;
    stream = info;
    currentCid = cid;
    position = at;
    positionNotifier.value = at;
    ready = true;
    playing = isPlaying;
    completed = false;
    _userPaused = !isPlaying;
  }

  /// Detaches stream subscriptions and releases the session's handle on the
  /// shared engine without discarding video metadata, position or comments.
  void _detachPlaybackForCover() {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    final player = _player;
    _player = null;
    _videoController = null;
    _renderer?.dispose();
    _renderer = null;
    _shaderFramePending = false;
    _readAheadExpanded = false;
    _openedVideoUri = null;
    _streamEpoch++;
    playing = false;
    buffering = false;
    _syncDanmakuMaskPlayback();
    if (player != null && identical(PlayerEngine.player, player)) {
      unawaited(PlayerEngine.suspend(this));
    }
  }

  /// Restores playback when the player route becomes visible again.
  ///
  /// If no other page took the shared engine this only resumes the paused
  /// stream. Otherwise (e.g. the user opened another video from search) the
  /// engine is reacquired and the same video is reopened at the saved position,
  /// because the shared mpv instance no longer holds this session's stream.
  Future<void> resumeAfterCover() async {
    if (!_covered) return;
    if (_disposed || _exiting) {
      _covered = false;
      return;
    }
    final bvid = _bvid;
    if (bvid == null) {
      _covered = false;
      return;
    }
    final resumeAt = _coveredPosition;
    final shouldResume = _resumeAfterCover && !completed;
    final player = _player;
    final stillOwner =
        ready &&
        player != null &&
        identical(PlayerEngine.player, player) &&
        PlayerEngine.isOwnedBy(this);
    if (stillOwner) {
      _covered = false;
      _userPaused = !shouldResume;
      if (shouldResume) {
        _danmakuController?.resume();
        await player.play();
      }
      _syncDanmakuMaskPlayback();
      _notify('cover-resumed');
      return;
    }
    final currentStream = stream;
    final cid = currentCid ?? _bvidCid;
    if (!ready || video == null || currentStream == null || cid == null) {
      _covered = false;
      initialPosition = resumeAt;
      _startPausedOnNextLoad = !shouldResume;
      await load(bvid, cid: cid);
      return;
    }
    _covered = false;
    final generation = ++_generation;
    final cancel = _loadCancel = CancelToken();
    _firstFrameTimeout?.cancel();
    _firstFrameTimeout = null;
    _resetMpvErrorState();
    loading = true;
    ready = false;
    firstFrameReady = false;
    switchingQuality = false;
    switchLabel = null;
    error = null;
    playbackError = null;
    completed = false;
    _userPaused = !shouldResume;
    position = resumeAt;
    positionNotifier.value = resumeAt;
    _detachPlaybackForCover();
    _notify('cover-recover-start');
    try {
      final info = await _fetchStreamByCid(bvid, cid, cancel);
      if (_stale(generation) || cancel.isCancelled) return;
      stream = info;
      selectedQuality = info.quality;
      final playerReady = await _ensurePlayer();
      if (!playerReady) return;
      if (_stale(generation)) {
        _detachPlaybackForCover();
        return;
      }
      if (resumeAt > Duration.zero) {
        _pendingRestorePosition = resumeAt;
        _pendingRestoreDeadline = DateTime.now().add(
          const Duration(seconds: 4),
        );
      }
      _notify('cover-recover-player');
      await _openStream(
        info,
        startAt: resumeAt > Duration.zero ? resumeAt : null,
        startPaused: !shouldResume,
        generation: generation,
      );
      if (_stale(generation)) return;
      if (error != null) {
        await PlayerEngine.pause(this);
        return;
      }
      ready = true;
      loading = false;
      _commentIndex = _lowerBound(resumeAt);
      _lastPosition = resumeAt;
      _danmakuController?.clear();
      if (shouldResume) _danmakuController?.resume();
      _syncDanmakuMaskPlayback();
      _notify('cover-resumed');
      unawaited(_applyShader());
    } catch (reason) {
      if (_stale(generation)) return;
      _firstFrameTimeout?.cancel();
      _firstFrameTimeout = null;
      error = _friendlyError(reason);
      loading = false;
      ready = false;
      _notify();
    }
  }

  LoudnessGainResult get currentLoudnessGain {
    final useFilter =
        audioNormalizationEnabled &&
        PlayerEngine.supportsAudioDynamicsFilter &&
        (stream?.volume?.isValid ?? false);
    return AudioLoudnessNormalizer.compute(
      stream?.volume,
      enabled: audioNormalizationEnabled,
      target: audioNormalizationTarget,
      hasLimiter: useFilter,
      gainInFilter: useFilter,
    );
  }

  bool get audioDynamicsFilterActive =>
      audioNormalizationEnabled && PlayerEngine.supportsAudioDynamicsFilter;

  Future<void> _applyAudioFilter() async {
    final player = _player;
    if (player == null || _inactive) return;
    final gain = currentLoudnessGain;
    final filter = AudioLoudnessNormalizer.buildAudioFilterGraph(
      enabled: audioNormalizationEnabled,
      hasMetadata: stream?.volume?.isValid ?? false,
      target: audioNormalizationTarget,
      dynamicsSupported: PlayerEngine.supportsAudioDynamicsFilter,
      gainDb: gain.applied ? gain.gainDb : 0.0,
    );
    await PlayerEngine.applySharedAudioFilter(player, filter);
  }

  Future<void> _writeMpvVolume(double logicalVolume) async {
    final player = _player;
    if (player == null || _volumeFadingOut) return;
    final effective = AudioLoudnessNormalizer.effectiveMpvVolume(
      logicalVolume,
      currentLoudnessGain,
    );
    _lastAppliedMpvVolume = effective;
    await player.setVolume(effective);
  }

  Future<void> _applyEffectiveVolume({
    Duration duration = const Duration(milliseconds: 60),
  }) async {
    final player = _player;
    if (player == null || _volumeFadingOut) return;
    final targetMpv = AudioLoudnessNormalizer.effectiveMpvVolume(
      volume,
      currentLoudnessGain,
    );
    final startMpv = _lastAppliedMpvVolume ?? volume;
    if ((startMpv - targetMpv).abs() < 0.1) {
      await _writeMpvVolume(volume);
      return;
    }
    final ramp = ++_volumeRamp;
    _volumeRamping = true;
    const steps = 4;
    try {
      for (var step = 1; step <= steps; step++) {
        if (ramp != _volumeRamp || _volumeFadingOut) return;
        final sample = startMpv + (targetMpv - startMpv) * step / steps;
        _lastAppliedMpvVolume = sample;
        await player.setVolume(sample);
        if (step < steps) {
          await Future<void>.delayed(
            Duration(microseconds: duration.inMicroseconds ~/ steps),
          );
        }
      }
      if (ramp == _volumeRamp && !_volumeFadingOut) {
        _lastAppliedMpvVolume = targetMpv;
        await player.setVolume(targetMpv);
      }
    } catch (error) {
      debugPrint('[player] loudness volume ramp failed: $error');
    } finally {
      if (ramp == _volumeRamp) _volumeRamping = false;
    }
  }

  Future<void> updateAudioNormalization({
    bool? enabled,
    AudioNormalizationTarget? target,
    bool notifyCallback = false,
  }) async {
    final nextEnabled = enabled ?? audioNormalizationEnabled;
    final nextTarget = target ?? audioNormalizationTarget;
    if (nextEnabled == audioNormalizationEnabled &&
        nextTarget == audioNormalizationTarget) {
      return;
    }
    final enabledChanged = nextEnabled != audioNormalizationEnabled;
    final targetChanged = nextTarget != audioNormalizationTarget;
    audioNormalizationEnabled = nextEnabled;
    audioNormalizationTarget = nextTarget;
    if (notifyCallback) {
      if (enabledChanged) onAudioNormalizationChanged?.call(nextEnabled);
      if (targetChanged) onAudioNormalizationTargetChanged?.call(nextTarget);
    }
    _notify();
    await _applyAudioFilter();
    await _applyEffectiveVolume();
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
    await _writeMpvVolume(next);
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
    final gain = currentLoudnessGain;
    final startMpv =
        _lastAppliedMpvVolume ??
        AudioLoudnessNormalizer.effectiveMpvVolume(volume, gain);
    final targetMpv = AudioLoudnessNormalizer.effectiveMpvVolume(target, gain);
    final ramp = ++_volumeRamp;
    _applyUserVolume(target);
    _notify();
    onVolumeUserChanged?.call(lastNonZeroVolume, muted, true);
    if (player == null || (startMpv - targetMpv).abs() < 0.01) {
      if (ramp == _volumeRamp) _volumeRamping = false;
      return;
    }
    _volumeRamping = true;
    const steps = 4;
    try {
      for (var step = 1; step <= steps; step++) {
        if (ramp != _volumeRamp) return;
        final sample = startMpv + (targetMpv - startMpv) * step / steps;
        _lastAppliedMpvVolume = sample;
        await player.setVolume(sample);
        if (step < steps) {
          await Future<void>.delayed(
            Duration(microseconds: duration.inMicroseconds ~/ steps),
          );
        }
      }
      if (ramp == _volumeRamp) {
        _lastAppliedMpvVolume = targetMpv;
        await player.setVolume(targetMpv);
      }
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
    final opGeneration = _generation;
    onLocalCaptionReset?.call('quality');
    switchingQuality = true;
    switchLabel = '正在切换至 ${qualityDisplayLabel(qn)}...';
    _resetMpvErrorState();
    _userPaused = false;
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
      if (_inactive || _covered || opGeneration != _generation) return;
      stream = info;
      selectedQuality = info.quality;
      onQualityChanged?.call(info.quality);
      await _openStream(
        info,
        startAt: previous > Duration.zero ? previous : null,
        startPaused: !wasPlaying,
        generation: opGeneration,
      );
      if (_inactive || _covered || opGeneration != _generation) return;
      if (previous > Duration.zero &&
          (player.state.position - previous).abs() >
              const Duration(seconds: 2)) {
        await player.seek(previous);
      }
      if (wasPlaying) {
        _userPaused = false;
        await player.play();
      } else {
        _userPaused = true;
        _cancelPendingMpvError();
        await player.pause();
      }
      _commentIndex = _lowerBound(position);
      _danmakuController?.clear();
      await _applyShader();
    } catch (reason) {
      if (_inactive || _covered || opGeneration != _generation) return;
      _pendingRestorePosition = null;
      _pendingRestoreDeadline = null;
      _resetMpvErrorState();
      playbackError = _friendlyError(reason);
    } finally {
      if (opGeneration == _generation) {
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
  }

  Future<void> setShaderProfile(UpscaleProfile value) async {
    if (value == shaderProfile) return;
    shaderProfile = value;
    if (value != UpscaleProfile.off) preferredShaderProfile = value;
    if (_pipActive) _pipSavedShaderProfile = value;
    onShaderProfileChanged?.call(value);
    _notify();
    if (_pipActive) return;
    await _applyShader();
  }

  Future<void> setShaderTier(ShaderTier value) async {
    if (value == shaderTier) return;
    shaderTier = value;
    onShaderTierChanged?.call(value);
    _notify();
    if (_pipActive) return;
    await _applyShader();
  }

  Future<void> setForceUpscale(bool value) async {
    if (value == forceUpscale) return;
    forceUpscale = value;
    onForceUpscaleChanged?.call(value);
    _notify();
    if (_pipActive) return;
    await _applyShader();
    await _renderer?.reapply();
  }

  Future<void> setHardwareDecoding(
    bool value, {
    bool notifyCallback = true,
  }) async {
    if (hardwareDecoding == value) return;
    hardwareDecoding = value;
    if (notifyCallback) onHardwareDecodingChanged?.call(value);
    _notify('hwdec');
    if (_pipActive) return;
    await _applyDecoding();
    await _applyShader();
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
    if (_pipActive) {
      _pipSavedShaderProfile = profile;
      _pipSavedRtxVsr = vsr;
    }
    _notify();
    if (_pipActive) return;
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
    onLocalCaptionReset?.call('page');
    final previousCid = currentCid;
    final previousPage = currentPage;
    final generation = ++_generation;
    _danmakuCancel?.cancel();
    final danmakuCancel = _danmakuCancel = CancelToken();
    switchingQuality = true;
    switchLabel = '正在切换至 P${page.page}...';
    _resetMpvErrorState();
    _userPaused = false;
    playbackError = null;
    danmakuError = null;
    currentCid = page.cid;
    currentPage = page;
    position = Duration.zero;
    positionNotifier.value = Duration.zero;
    videoShot = null;
    videoShotLoading = false;
    _clearLikeStats();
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
      await _openStream(info, generation: generation);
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
      unawaited(
        _fetchPlayerV2Metadata(
          bvid: detail.bvid,
          cid: page.cid,
          aid: detail.aid,
          generation: generation,
        ),
      );
      await _applyShader();
    } catch (reason) {
      if (!_stale(generation)) {
        currentCid = previousCid;
        currentPage = previousPage;
        _resetMpvErrorState();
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
    _resetMpvErrorState();
    _userPaused = false;
    playbackError = null;
    danmakuError = null;
    completed = false;
    currentCid = cid;
    currentPage = _pageFor(detail, cid);
    position = Duration.zero;
    positionNotifier.value = Duration.zero;
    videoShot = null;
    videoShotLoading = false;
    _clearLikeStats();
    _clearComments();
    _lastPosition = Duration.zero;
    _pendingRestorePosition = null;
    _pendingRestoreDeadline = null;
    _danmakuController?.clear();
    _notify();
    try {
      this.stream = stream;
      selectedQuality = stream.quality;
      await _openStream(stream, generation: generation);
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
      unawaited(
        _fetchPlayerV2Metadata(
          bvid: detail.bvid,
          cid: cid,
          aid: detail.aid,
          generation: generation,
        ),
      );
      await _applyShader();
    } catch (reason) {
      if (!_stale(generation)) {
        _resetMpvErrorState();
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
    if (player == null || detail == null || _disposed || _pipActive) return;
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
      if (_pipActive) {
        await _clearEnhancementsForPip();
        return;
      }
      _appliedShaderSignature = signature;
      PlayerEngine.shaderChainActive = application.files.isNotEmpty;
      _appliedUpscaleSkipped = application.plan.upscaleSkipped;
      _heavyShaderActive = application.plan.heavy;
      shaderNotice = application.plan.notice;
      if (!kReleaseMode) {
        debugPrint(
          '[shader] applied ${application.files.length} file(s) '
          'notice=${application.plan.notice ?? '-'}',
        );
      }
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
    _hwdecProbeTimer = null;
    if (_pipActive ||
        !glslEnabled ||
        !hardwareDecoding ||
        _hwdecFallbackTried ||
        shaders.forceCopyHwdec) {
      return;
    }
    final epoch = _streamEpoch;
    _hwdecProbeTimer = Timer(const Duration(milliseconds: 1500), () async {
      if (_disposed || _pipActive || epoch != _streamEpoch) return;
      // Never re-apply decoding / shaders mid-boost or while at a non-1.0x
      // rate; retry once playback returns to 1.0x.
      if ((rate - 1.0).abs() >= 0.001) {
        _scheduleHwdecProbe(glslEnabled: glslEnabled);
        return;
      }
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
        if (!kReleaseMode) {
          debugPrint(
            '[shader] hwdec probe current=$current interop=$interop dumb=$dumb',
          );
        }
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
    // Speed changes alter the mpv output frame cadence; a 0.75x source looks
    // like a "drop" versus sourceFps and 2.0x/3.0x long-press can legitimately
    // exceed the display refresh. Never downgrade the shader chain while a
    // non-1.0x rate is active or transitioning.
    if ((rate - 1.0).abs() >= 0.001) {
      _dropBaseline = null;
      _badDropSamples = 0;
      return;
    }
    final native = player.platform;
    if (native is! NativePlayer) return;
    try {
      final rawDrops = await native.getProperty('frame-drop-count');
      final rawDecoderDrops = await native.getProperty(
        'decoder-frame-drop-count',
      );
      final voDrops = int.tryParse(rawDrops.trim()) ?? 0;
      final decoderDrops = int.tryParse(rawDecoderDrops.trim()) ?? 0;
      final drops = voDrops + decoderDrops;
      if (rawDrops.trim().isEmpty && rawDecoderDrops.trim().isEmpty) return;
      final baseline = _dropBaseline;
      if (baseline == null) {
        _dropBaseline = drops;
        return;
      }
      _dropBaseline = drops;
      final delta = drops - baseline;
      final rawFps = await native.getProperty('estimated-vf-fps');
      final fps = double.tryParse(rawFps.trim()) ?? 0;
      // High-frame-rate shader decisions use the source FPS only (never
      // multiplied by playback rate); this monitor only runs at 1.0x now.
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
    if (_disposed || _pipActive || epoch != _streamEpoch) return;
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
        upscaling: !_pipActive && effective != UpscaleProfile.off,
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
    if (_disposed || _pipActive || !ready || _player == null) return;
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
      if (_disposed || _pipActive || !ready) return;
      if ((rate - 1.0).abs() >= 0.001) {
        _scheduleShaderReplan();
        return;
      }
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
    _highLikeRepaint.pulse();
    _notify();
  }

  void updateDanmakuOption(DanmakuOption option) {
    // Playback rate is session-owned; style updates keep the current rate so
    // in-flight danmaku keep moving at the active mpv speed.
    final normalized = (option.rate - rate).abs() < 0.001
        ? option
        : option.copyWith(rate: rate);
    danmakuOption = normalized;
    _danmakuController?.updateOption(normalized);
    onDanmakuOptionChanged?.call(normalized);
    _highLikeRepaint.pulse();
    _notify();
  }

  void clearPlaybackError() {
    _resetMpvErrorState();
    playbackError = null;
    _notify();
  }

  Future<void> _disposePlayback() async {
    _interactive.reset();
    _resetMpvErrorState();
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
    _syncDanmakuMaskPlayback();
    completed = false;
    _clearComments();
    _lastPosition = Duration.zero;
    danmakuMask.reset();
  }

  bool _stale(int generation) =>
      _inactive || _covered || generation != _generation;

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

  Future<void> _fetchPlayerV2Metadata({
    required String bvid,
    required int cid,
    required int aid,
    required int generation,
  }) async {
    _playerV2Cancel?.cancel('player_v2_replaced');
    final cancel = _playerV2Cancel = CancelToken();
    subtitles.reset();
    danmakuMask.reset();
    dmMaskMeta = null;
    chapters = const [];
    onDmMaskMetaChanged?.call(null);
    try {
      final meta = await service.fetchPlayerV2Meta(
        bvid,
        cid: cid,
        aid: aid,
        cancelToken: cancel,
      );
      if (_stale(generation) || cancel.isCancelled || _inactive) return;
      subtitles.setTracks(
        meta.subtitles,
        loginRequiredForAi: meta.loginRequiredForAiSubtitle,
      );
      chapters = meta.chapters;
      dmMaskMeta = meta.dmMask;
      danmakuMask.setMetadata(meta.dmMask);
      _syncDanmakuMaskPlayback();
      onDmMaskMetaChanged?.call(meta.dmMask);
      _notify();
    } catch (error) {
      if (_stale(generation) || cancel.isCancelled || _inactive) return;
      debugPrint('[player-v2] fetch failed bvid=$bvid cid=$cid: $error');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _exiting = true;
    _playerCreationGate = null;
    _playerCreationAllowed = null;
    _pipVideoOutputReady = true;
    _pipVideoRebuildFuture = null;
    _playerV2Cancel?.cancel('player_dispose');
    _playerV2Cancel = null;
    subtitles.dispose();
    danmakuMask.dispose();
    dmMaskMeta = null;
    chapters = const [];
    onDmMaskMetaChanged = null;
    onDanmakuSmartMaskChanged = null;
    onDanmakuSmartMaskFeatherChanged = null;
    _interactive.dispose();
    _firstFrameTimeout?.cancel();
    _resetMpvErrorState();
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
    _danmakuController?.tickListenable.removeListener(_onDanmakuTick);
    _danmakuController = null;
    _clearComments();
    videoShot = null;
    _clearLikeStats(notifyHighLike: false);
    _cloudRuleIds.clear();
    video = null;
    stream = null;
    _openedAudioStream = null;
    _openedStreamHeaders = const {};
    onLocalSeek = null;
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
    onAudioNormalizationChanged = null;
    onAudioNormalizationTargetChanged = null;
    onHardwareDecodingChanged = null;
    _disposeVideoTextureReadyListener();
    _renderer?.dispose();
    _renderer = null;
    if (player != null && identical(PlayerEngine.player, player)) {
      unawaited(PlayerEngine.suspend(this));
    }
    _highLikeRepaint.dispose();
    positionNotifier.dispose();
    rateNotifier.dispose();
    super.dispose();
  }
}

class _DanmakuRepaintRelay extends ChangeNotifier {
  void pulse() => notifyListeners();
}

List<MergedDanmakuEntry> _mergeDanmakuInIsolate(
  List<DanmakuComment> comments,
  List<String> textRules,
  List<String> regexRules,
  List<String> userRules,
  bool mergeDuplicates,
) {
  final filter = textRules.isEmpty && regexRules.isEmpty && userRules.isEmpty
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
