import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Color, Size;

import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../models/app_settings.dart';
import '../../models/danmaku_style.dart';
import '../../models/live_room.dart';
import '../constants/api_constants.dart';
import '../content/content_text.dart';
import '../network/api_exception.dart';
import 'live_cache_monitor.dart';
import 'live_timeshift.dart';
import '../player/audio_loudness_normalizer.dart';
import '../player/player_engine.dart';
import '../player/player_video_output.dart';
import '../player/quality_policy.dart';
import '../player/shader_service.dart';
import '../player/super_resolution_renderer.dart';
import '../../utils/memory_probe.dart';
import 'bili_live_service.dart';
import 'live_danmaku_client.dart';

class LiveSession extends ChangeNotifier {
  LiveSession({
    required this.service,
    ShaderService? shaders,
    @visibleForTesting Future<void> Function()? releaseIdleEngine,
    @visibleForTesting Future<void> Function()? ensureMediaKitReady,
    @visibleForTesting Player Function()? createPlayer,
    @visibleForTesting VideoController Function(Player)? createVideoController,
    @visibleForTesting
    this.createCacheStateMonitor,
    @visibleForTesting LiveMonotonicNow? timeshiftMonotonicNow,
    LiveTimeshiftCacheTier liveTimeshiftCacheTier =
        LiveTimeshiftCacheTier.defaultTier,
  }) : shaders = shaders ?? ShaderService.shared,
       _releaseIdleEngine = releaseIdleEngine ?? PlayerEngine.releaseIfIdle,
       _ensureMediaKitReady =
           ensureMediaKitReady ?? PlayerEngine.ensureMediaKitReady,
       _createPlayer = createPlayer ?? _defaultCreatePlayer,
       _createVideoController =
           createVideoController ?? ((player) => VideoController(player)),
       _usesCustomVideoController = createVideoController != null,
       _timeshiftMonotonicNow = timeshiftMonotonicNow ?? _createMonotonicNow(),
       _timeshiftTimeline = LiveTimeshiftTimeline(now: timeshiftMonotonicNow),
       _timeshiftTier = liveTimeshiftCacheTier {
    _timeshiftNotifier = ValueNotifier<LiveTimeshiftSnapshot>(
      LiveTimeshiftSnapshot.initial(_timeshiftTier),
    );
    MemoryProbe.trackLiveSession(this);
  }

  static LiveMonotonicNow _createMonotonicNow() {
    final stopwatch = Stopwatch()..start();
    return () => stopwatch.elapsed;
  }

  static Player _defaultCreatePlayer() => Player(
    configuration: const PlayerConfiguration(
      bufferSize: _liveBufferSizeBytes,
      // Keep release builds at error-only output; heavy mpv info logging can
      // block stdout consumers and stall the UI thread.
      logLevel: MPVLogLevel.error,
    ),
  );

  final BiliLiveService service;
  final ShaderService shaders;
  final Future<void> Function() _releaseIdleEngine;
  final Future<void> Function() _ensureMediaKitReady;
  final Player Function() _createPlayer;
  final VideoController Function(Player) _createVideoController;
  @visibleForTesting
  final LiveCacheStateMonitor Function(Player player, NativePlayer native)?
  createCacheStateMonitor;
  final bool _usesCustomVideoController;
  PlayerVideoOutput? _videoOutput;
  bool _pipVideoOutputReady = true;
  Future<void>? _pipVideoRebuildFuture;
  Future<void> _audioOnlyTail = Future<void>.value();
  int _audioOnlyRevision = 0;
  bool _videoTrackDisabled = false;
  int? _lastPipTargetWidth;
  int? _lastPipTargetHeight;

  /// Serialized playback transition this session waits on before creating a
  /// libmpv player. Set by the page/controller after old-session teardown is
  /// queued; the gate resolves false when the transition was superseded.
  Future<bool>? _playerCreationGate;
  bool Function()? _playerCreationAllowed;

  LivePlayInfo? info;
  LiveRoom? room;
  String? error;
  String? danmakuError;
  bool loading = false;
  bool ready = false;
  bool playing = false;
  bool buffering = false;
  bool danmakuConnected = false;
  bool switching = false;
  bool reconnecting = false;
  int reconnectAttempt = 0;
  bool reconnectFailed = false;
  bool streamEnded = false;
  String? reconnectLabel;
  String? recoveryNotice;
  String? switchLabel;
  bool danmakuVisible = true;
  double danmakuOpacity = 0.85;
  double danmakuArea = 0.85;
  double danmakuFontSize = kDanmakuFontStandard;
  bool danmakuSafeArea = true;
  double volume = 80;
  double lastNonZeroVolume = 80;
  bool muted = false;
  String? shaderLabel;
  String? streamFormat;
  String? streamQuality;
  UpscaleProfile shaderProfile = UpscaleProfile.auto;
  ShaderTier shaderTier = ShaderTier.balanced;
  bool rtxVsr = false;
  VideoOutputDriver outputDriver = VideoOutputDriver.gpuNext;
  bool hardwareDecoding = true;

  /// Account tier used for a single retry when the remembered quality is not
  /// honored by the live play-info response.
  int fallbackQn = 10000;

  /// Last quality the user picked manually, or null when none has been picked.
  int? rememberedQualityQn;

  void Function(int qn)? onQualityChanged;
  void Function(UpscaleProfile)? onShaderProfileChanged;
  void Function(ShaderTier)? onShaderTierChanged;
  void Function(DanmakuOption option)? onDanmakuOptionChanged;

  /// Reports user-initiated volume changes for persistence.
  void Function(double volume, bool muted, bool immediate)? onVolumeUserChanged;

  /// Fired on seek/timeshift/line/quality/room/reconnect changes so optional
  /// local realtime captions clear stale text and reset their sidecar.
  void Function(String reason)? onLocalCaptionReset;
  final chatMessages = <LiveDanmakuMessage>[];
  final _blockedChatUids = <int>{};
  final Map<String, ui.Image> _liveEmoteImages = {};
  final Map<String, Future<ui.Image?>> _liveEmoteLoads = {};
  final Set<String> _failedLiveEmoteUrls = {};

  /// Current-room emote token -> image cache. Equivalent to the shared emote
  /// cache pool: populated from `GetEmoticons` so local optimistic echoes can
  /// render inline emoji and stickers immediately.
  final Map<String, LiveDanmakuEmote> _liveEmotePool = {};
  final List<_PendingSelfEcho> _pendingSelfEchoes = [];
  var _emotePackages = const <LiveEmotePackage>[];

  /// Optional display name for local optimistic echoes.
  String selfName = '';

  /// Test hook forwarded to [LiveDanmakuClient] so loopback WS servers can use
  /// a plain `ws` URI without TLS.
  @visibleForTesting
  Future<WebSocket> Function(Uri uri, Map<String, dynamic> headers)?
  socketConnector;

  /// Increases whenever the chat list changes, including at the 120-message
  /// cap where the length stays the same.
  int chatRevision = 0;

  /// Notifies only the chat panel. Chat traffic must not rebuild the whole
  /// live page (video stage, controls and overlays) every 80ms.
  final ValueNotifier<int> chatRevisionNotifier = ValueNotifier<int>(0);

  /// Header metadata (title / area / live status), isolated from video/chat.
  final ValueNotifier<LiveRoom?> roomNotifier = ValueNotifier<LiveRoom?>(null);

  /// Viewer counters. Updates only the tiny count group in the header.
  final ValueNotifier<LiveRoomStats> roomStatsNotifier =
      ValueNotifier<LiveRoomStats>(const LiveRoomStats());

  /// Room emote catalog for the input-bar emote panel.
  final ValueNotifier<LiveEmoteCatalog> emoteCatalogNotifier =
      ValueNotifier<LiveEmoteCatalog>(const LiveEmoteCatalog());
  LiveStreamSource? activeSource;

  Player? _player;
  LiveCacheStateMonitor? _cacheMonitor;
  StreamSubscription<LiveDemuxerCacheState>? _cacheMonitorStates;
  StreamSubscription<double>? _cacheMonitorSpeeds;
  double? _cacheSpeedBytesPerSecond;
  VideoController? _videoController;
  SuperResolutionRenderer? _renderer;
  Size? _renderViewport;
  double _renderDevicePixelRatio = 1;
  int _sourceWidth = 0;
  int _sourceHeight = 0;
  LiveDanmakuClient? _danmakuClient;
  DanmakuController<String>? _danmakuController;
  final _subscriptions = <StreamSubscription<dynamic>>[];
  final _pendingDanmaku = <LiveDanmakuMessage>[];
  int _receivedDanmakuCount = 0;
  var _sources = const <LiveStreamSource>[];
  int _generation = 0;
  bool _disposed = false;
  bool _exiting = false;
  bool _shaderFramePending = false;
  bool _shaderChainActive = false;
  Completer<bool>? _frameWait;
  DateTime? _lastDanmakuSentAt;
  Timer? _chatNotifyTimer;
  Timer? _hwdecProbeTimer;
  bool _hwdecFallbackTried = false;
  Timer? _reconnectTimer;
  Timer? _errorProbeTimer;
  Timer? _recoveryTimer;
  Timer? _danmakuRetryTimer;
  Timer? _roomInfoTimer;
  int _danmakuRetryAttempt = 0;
  int _danmakuConnectId = 0;
  bool _danmakuEverConnected = false;
  bool _watchedEventSeen = false;
  bool _onlineRankEventSeen = false;
  bool _likeEventSeen = false;
  int _selfUid = 0;

  /// Legacy popularity (heartbeat opcode 3). Debug/backup only; never shown as
  /// online viewers or cumulative watched count.
  int popularity = 0;
  DateTime? _lastProgressAt;
  DateTime? _reconnectSuppressedUntil;
  bool _userPaused = false;
  bool _pipActive = false;
  bool _pipAudioOnly = false;
  LiveTimeshiftCacheTier _timeshiftTier;
  late final ValueNotifier<LiveTimeshiftSnapshot> _timeshiftNotifier;
  final LiveTimeshiftTracker _timeshiftTracker = LiveTimeshiftTracker();
  final LiveMonotonicNow _timeshiftMonotonicNow;
  final LiveTimeshiftTimeline _timeshiftTimeline;
  LiveDemuxerCacheState? _timeshiftCacheState;
  double? _timeshiftPositionSeconds;
  double? _pendingSeekTargetSeconds;
  double? _pendingSeekFromSeconds;
  Duration? _pendingSeekIssuedAt;
  String? _timeshiftBlockedReason;
  String? _timeshiftTransientReason;
  bool _liveEdgeAlignmentPending = false;
  bool _needsReconnectOnResume = false;
  VideoController? _textureReadyController;
  int? _textureReadyControllerId;
  bool _volumeRamping = false;
  bool _volumeFadingOut = false;
  int _volumeRamp = 0;
  bool audioNormalizationEnabled = false;
  AudioNormalizationTarget audioNormalizationTarget =
      AudioNormalizationTarget.standard;
  void Function(bool)? onAudioNormalizationChanged;
  void Function(AudioNormalizationTarget)? onAudioNormalizationTargetChanged;
  bool get audioDynamicsFilterActive =>
      audioNormalizationEnabled && PlayerEngine.supportsAudioDynamicsFilter;
  String _appliedAudioFilter = '';
  static const _reconnectBackoff = [
    Duration(milliseconds: 1200),
    Duration(milliseconds: 2500),
    Duration(milliseconds: 4000),
  ];
  static const _danmakuRetryBackoff = [
    Duration(milliseconds: 1200),
    Duration(milliseconds: 2500),
    Duration(milliseconds: 4000),
    Duration(seconds: 8),
    Duration(seconds: 15),
    Duration(seconds: 30),
  ];

  VideoController? get videoController {
    if (_pipActive && !_pipVideoOutputReady) return null;
    return _videoController;
  }

  /// Whether the currently bound texture ID has rendered at least one real
  /// frame. Scoped to the current controller/texture so rebuilding the video
  /// output never inherits a stale readiness flag.
  bool get currentTextureReady {
    final controller = videoController;
    if (controller == null) return false;
    final id = controller.id.value;
    return id != null && controller.renderedTextureId.value == id;
  }

  bool get pipVideoVisible =>
      ready && currentTextureReady && videoController != null;

  DanmakuOption get danmakuOption => DanmakuOption(
    fontSize: danmakuFontSize,
    area: danmakuArea,
    opacity: danmakuOpacity,
    safeArea: danmakuSafeArea,
    strokeWidth: danmakuStrokeWidthForFontSize(danmakuFontSize),
    fontWeight: 5,
    fontFamily: 'HarmonyOSSansSC',
    fontFamilyFallback: const [
      'Yu Gothic UI',
      'Microsoft YaHei UI',
      'Segoe UI Emoji',
    ],
  );

  void updateDanmakuOption(DanmakuOption option) {
    danmakuFontSize = option.fontSize;
    danmakuArea = option.area;
    danmakuOpacity = option.opacity;
    danmakuSafeArea = option.safeArea;
    final normalized = option.copyWith(
      strokeWidth: danmakuStrokeWidthForFontSize(danmakuFontSize),
    );
    _danmakuController?.updateOption(normalized);
    onDanmakuOptionChanged?.call(normalized);
    _notify();
  }

  Future<void> load(int roomId, {LiveRoom? room, int qn = 10000}) async {
    onLocalCaptionReset?.call('load');
    this.room = room ?? this.room;
    roomNotifier.value = this.room;
    final initialRoom = this.room;
    final initialWatchedText =
        initialRoom?.onlineLabel?.trim() ??
        (initialRoom != null && initialRoom.online > 0
            ? formatCount(initialRoom.online)
            : '');
    roomStatsNotifier.value = LiveRoomStats(
      watchedNum: initialWatchedText.isNotEmpty
          ? (initialRoom?.online ?? 0)
          : 0,
      watchedText: initialWatchedText,
      live: initialRoom?.live ?? false,
    );
    popularity = 0;
    _watchedEventSeen = false;
    _onlineRankEventSeen = false;
    _likeEventSeen = false;
    _danmakuEverConnected = false;
    _pendingSelfEchoes.clear();
    _liveEmotePool.clear();
    _emotePackages = const [];
    emoteCatalogNotifier.value = const LiveEmoteCatalog();
    _roomInfoTimer?.cancel();
    _roomInfoTimer = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _errorProbeTimer?.cancel();
    _errorProbeTimer = null;
    _recoveryTimer?.cancel();
    _recoveryTimer = null;
    reconnecting = false;
    reconnectAttempt = 0;
    reconnectFailed = false;
    streamEnded = false;
    reconnectLabel = null;
    recoveryNotice = null;
    switchLabel = null;
    _userPaused = false;
    _lastProgressAt = DateTime.now();
    _reconnectSuppressedUntil = null;
    loading = true;
    error = null;
    ready = false;
    _danmakuController = null;
    _notify();
    final generation = ++_generation;
    _receivedDanmakuCount = 0;
    _danmakuRetryTimer?.cancel();
    _danmakuRetryTimer = null;
    _danmakuRetryAttempt = 0;
    _beginTimeshiftStreamOpen();
    final existingPlayer = _player;
    if (existingPlayer != null) {
      await _releaseTimeshiftCache(existingPlayer);
    }
    if (_inactive || generation != _generation) return;
    // Warm the mpv instance and connect the danmaku websocket while the play
    // URL request is in flight when roomId is already a real long room ID.
    // Short room IDs wait until playInfo resolves the real room_id.
    final playerReady = _ensurePlayer();
    playerReady.ignore();
    final optimisticDanmaku = roomId >= 100000;
    if (optimisticDanmaku) {
      unawaited(_connectDanmaku(roomId, generation));
    }
    try {
      var value = await _requestPlayInfo(roomId, qn);
      if (_inactive || generation != _generation) return;
      final remembered = rememberedQualityQn;
      if (PlayerQualityPolicy.needsTierFallback(
        rememberedQn: remembered,
        requestedQn: qn,
        actualQn: value.selectedQn,
        tierQn: fallbackQn,
      )) {
        try {
          value = await _requestPlayInfo(roomId, fallbackQn);
        } catch (_) {
          // Keep the first response; the remembered quality is simply not
          // available for this room.
        }
        if (_inactive || generation != _generation) return;
      }
      if (!kReleaseMode) {
        debugPrint(
          '[live-quality] requested=$qn actual=${value.selectedQn} '
          'remembered=$remembered tier=$fallbackQn',
        );
      }
      info = value;
      final realRoomId = value.roomId > 0 ? value.roomId : roomId;
      _updateLiveStatus(value.liveStatus == 1);
      if (!optimisticDanmaku || realRoomId != roomId) {
        unawaited(_connectDanmaku(realRoomId, generation));
      }
      if (value.liveStatus != 1) {
        streamEnded = true;
        throw StateError('主播当前未开播');
      }
      unawaited(_loadLiveEmotes(realRoomId, generation));
      _startRoomInfoRefresh(realRoomId, generation);
      if (value.sources.isEmpty) {
        throw StateError('直播流地址为空');
      }
      _sources = _orderedSources(value.sources);
      final playerReadyOk = await playerReady;
      if (!playerReadyOk ||
          _inactive ||
          generation != _generation) {
        return;
      }
      await _openWorkingSource(generation);
      if (_inactive || generation != _generation || !ready) return;
      unawaited(_applyShader());
    } catch (reason) {
      if (_inactive || generation != _generation) return;
      error = _friendlyError(reason);
      loading = false;
      ready = false;
      _notify();
    }
  }

  Future<LivePlayInfo> _requestPlayInfo(int roomId, int qn) async {
    try {
      return await service.playInfo(roomId, qn: qn);
    } on BiliApiException {
      if (qn != 30000) rethrow;
      try {
        return await service.playInfo(roomId, qn: 20000);
      } on BiliApiException {
        return service.playInfo(roomId, qn: 10000);
      }
    }
  }

  Future<void> retry() async {
    final roomId = info?.roomId ?? room?.roomId;
    if (roomId != null) {
      await load(
        roomId,
        qn: activeSource?.qn ?? info?.selectedQn ?? fallbackQn,
      );
    }
  }

  Future<void> switchSource(LiveStreamSource source) async {
    if (_inactive || activeSource == source) return;
    final player = _player;
    if (player == null) return;
    onLocalCaptionReset?.call('source');
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _errorProbeTimer?.cancel();
    _errorProbeTimer = null;
    await _resetTimeshiftForStreamOpen();
    if (_inactive) return;
    switching = true;
    switchLabel = '正在切换至 线路 ${source.lineIndex + 1}...';
    error = null;
    _notify();
    try {
      await _openSource(source);
      final started = await _awaitFirstFrame(
        _generation,
        timeout: const Duration(seconds: 6),
      );
      if (_inactive) return;
      if (started) {
        activeSource = source;
        streamFormat = source.format.toUpperCase();
        streamQuality = source.quality;
        ready = true;
        reconnecting = false;
        reconnectFailed = false;
        reconnectLabel = null;
        reconnectAttempt = 0;
        _reconnectSuppressedUntil = DateTime.now().add(
          const Duration(seconds: 3),
        );
        _maybeAlignLiveEdgeOnStartup();
      } else if (error == null) {
        error = '切换直播线路失败，请重试';
        ready = false;
      }
    } catch (_) {
      error = '切换直播线路失败，请重试';
      ready = false;
    } finally {
      switching = false;
      switchLabel = null;
      _notify();
    }
  }

  static String qualityLabel(int qn) => switch (qn) {
    30000 => '杜比',
    20000 => '4K',
    10000 => '原画',
    400 => '蓝光',
    250 => '超清',
    150 => '高清',
    80 => '流畅',
    _ => '清晰度',
  };

  Future<void> setQuality(int qn) async {
    final roomId = info?.roomId;
    if (_inactive || roomId == null || qn == activeSource?.qn) return;
    final opGeneration = ++_generation;
    onLocalCaptionReset?.call('quality');
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _errorProbeTimer?.cancel();
    _errorProbeTimer = null;
    switching = true;
    switchLabel = '正在切换至 ${qualityLabel(qn)}...';
    error = null;
    _notify();
    try {
      final next = await service.playInfo(roomId, qn: qn);
      if (_inactive || opGeneration != _generation) return;
      final ordered = _orderedSources(next.sources);
      if (ordered.isEmpty) {
        error = '切换清晰度失败，未返回可用线路';
        return;
      }
      await _resetTimeshiftForStreamOpen();
      if (_inactive || opGeneration != _generation) return;
      final previous = activeSource;
      _sources = ordered;
      info = next;
      final selected = _sources.firstWhere(
        (source) =>
            previous != null &&
            source.format == previous.format &&
            source.codec == previous.codec &&
            source.lineIndex == previous.lineIndex,
        orElse: () => next.bestSource ?? _sources.first,
      );
      await _openSource(selected);
      if (_inactive || opGeneration != _generation) return;
      final started = await _awaitFirstFrame(
        _generation,
        timeout: const Duration(seconds: 6),
      );
      if (_inactive || opGeneration != _generation) return;
      if (started) {
        activeSource = selected;
        streamFormat = selected.format.toUpperCase();
        streamQuality = selected.quality;
        ready = true;
        reconnecting = false;
        reconnectFailed = false;
        reconnectLabel = null;
        reconnectAttempt = 0;
        onQualityChanged?.call(selected.qn);
        _reconnectSuppressedUntil = DateTime.now().add(
          const Duration(seconds: 3),
        );
        _maybeAlignLiveEdgeOnStartup();
      } else if (error == null) {
        error = '切换清晰度失败，请重试';
        ready = false;
      }
    } catch (_) {
      if (_inactive || opGeneration != _generation) return;
      error = '切换清晰度失败，请重试';
      ready = false;
    } finally {
      if (!_inactive && opGeneration == _generation) {
        switching = false;
        switchLabel = null;
        _notify();
      }
    }
  }

  Future<void> selectLine(int index) async {
    final current = activeSource;
    if (current == null) return;
    final match = _sources.firstWhere(
      (source) =>
          source.lineIndex == index &&
          source.format == current.format &&
          source.codec == current.codec,
      orElse: () => current,
    );
    await switchSource(match);
  }

  Future<void> selectFormat(String format) async {
    final current = activeSource;
    if (current == null) return;
    final match = _sources.firstWhere(
      (source) =>
          source.format == format &&
          source.codec == current.codec &&
          source.lineIndex == current.lineIndex,
      orElse: () => _sources.firstWhere(
        (source) => source.format == format,
        orElse: () => current,
      ),
    );
    await switchSource(match);
  }

  Future<void> selectCodec(String codec) async {
    final current = activeSource;
    if (current == null) return;
    final match = _sources.firstWhere(
      (source) =>
          source.codec == codec &&
          source.format == current.format &&
          source.lineIndex == current.lineIndex,
      orElse: () => _sources.firstWhere(
        (source) => source.codec == codec,
        orElse: () => current,
      ),
    );
    await switchSource(match);
  }

  List<LiveStreamSource> get sources => List.unmodifiable(_sources);

  List<int> get lineIndexes =>
      _sources.map((source) => source.lineIndex).toSet().toList()..sort();

  List<String> get formats =>
      _sources.map((source) => source.format).toSet().toList();

  List<String> get codecs =>
      _sources.map((source) => source.codec).toSet().toList();

  Size get viewportPhysicalSize => Size(
    ((_renderViewport?.width ?? 0) * _renderDevicePixelRatio).roundToDouble(),
    ((_renderViewport?.height ?? 0) * _renderDevicePixelRatio).roundToDouble(),
  );

  String get currentStreamUrl => activeSource?.url ?? '';

  Player? get mpvPlayer => _player;

  /// Latest worker-pushed `cache-speed` in bytes/second, or null before the
  /// first sample. Read through the Worker Isolate, never via sync main FFI.
  double? get cacheSpeedBytesPerSecond => _cacheSpeedBytesPerSecond;

  bool get isExiting => _exiting;
  bool get isClosed => _disposed;
  bool get pipActive => _pipActive;
  bool get audioOnly => _pipAudioOnly;

  LiveTimeshiftCacheTier get timeshiftTier => _timeshiftTier;
  ValueListenable<LiveTimeshiftSnapshot> get timeshiftListenable =>
      _timeshiftNotifier;
  LiveTimeshiftSnapshot get timeshift => _timeshiftNotifier.value;

  bool get _inactive => _disposed || _exiting;

  LiveTimeshiftPolicy get _effectiveTimeshiftPolicy =>
      LiveTimeshiftPolicy.forTier(
        _timeshiftTier,
        lowMemory: _pipActive || _pipAudioOnly,
      );

  bool get _shouldResumeRealtimeDanmaku =>
      danmakuVisible &&
      !_inactive &&
      !_pipActive &&
      !_userPaused &&
      !streamEnded &&
      !_timeshiftNotifier.value.isTimeshifted;

  /// Binds the serialized ownership transition this session must await before
  /// creating its player. [isCurrent] checks the controller's transition
  /// epoch after later awaits so a superseded room never creates an orphan
  /// libmpv/ANGLE surface.
  void bindPlaybackTransition({
    required Future<bool> gate,
    required bool Function() isCurrent,
  }) {
    _playerCreationGate = gate;
    _playerCreationAllowed = isCurrent;
  }

  int get activeDanmakuCount {
    final controller = _danmakuController;
    if (controller == null) return 0;
    return controller.scrollDanmaku.length + controller.staticDanmaku.length;
  }

  int get receivedDanmakuCount => _receivedDanmakuCount;

  static const int _liveBufferSizeBytes = 32 * 1024 * 1024;

  LiveTimeshiftSnapshot _computeTimeshiftSnapshot() {
    final policy = _effectiveTimeshiftPolicy;
    if (!policy.enabled) return LiveTimeshiftSnapshot.disabled(_timeshiftTier);
    final blocked = _timeshiftBlockedReason;
    if (blocked != null) {
      return LiveTimeshiftSnapshot.unavailable(_timeshiftTier, blocked);
    }
    final position = _timeshiftPositionSeconds;
    final cache = _timeshiftCacheState;
    final range = position == null ? null : cache?.selectRange(position);
    if (position == null || cache == null || range == null) {
      return LiveTimeshiftSnapshot.unavailable(
        _timeshiftTier,
        _timeshiftTransientReason ??
            (position == null ? '等待播放位置...' : '等待直播时移缓冲...'),
      );
    }
    final frame = _timeshiftTimeline.observe(
      cache: cache,
      positionSeconds: position,
    );
    if (frame == null) {
      return LiveTimeshiftSnapshot.unavailable(
        _timeshiftTier,
        _timeshiftTransientReason ?? '等待直播时移缓冲...',
      );
    }
    final rawWindow = frame.rawWindow;
    final displayWindow = frame.displayWindow;
    final pending = _pendingSeekTargetSeconds;
    final LiveTimeshiftState state;
    if (pending != null) {
      final targetBehind = displayWindow.behindForTarget(pending);
      if (_timeshiftTracker.isEngaged) {
        _timeshiftTracker.anchorSeek(targetBehind);
        state = LiveTimeshiftSeeking(targetBehind);
      } else {
        state = const LiveTimeshiftAtEdge();
      }
    } else {
      state = _timeshiftTracker.update(
        window: displayWindow,
        userPaused: _userPaused,
        playing: playing,
        alignmentPending: _liveEdgeAlignmentPending,
      );
    }
    return LiveTimeshiftSnapshot(
      tier: _timeshiftTier,
      state: state,
      seekableStart: rawWindow.seekableStart,
      seekableEnd: rawWindow.seekableEnd,
      positionSeconds: position,
      estimatedLiveEdge: frame.estimatedLiveEdge,
      displayStart: frame.displayStart,
    );
  }

  void _publishTimeshiftSnapshot([LiveTimeshiftSnapshot? explicit]) {
    if (_inactive) return;
    final snapshot = explicit ?? _computeTimeshiftSnapshot();
    final previous = _timeshiftNotifier.value;
    if (previous == snapshot) return;
    _timeshiftNotifier.value = snapshot;
    if (previous.isTimeshifted != snapshot.isTimeshifted) {
      _onTimeshiftGateChanged(snapshot.isTimeshifted);
    }
  }

  void _onTimeshiftGateChanged(bool suppressed) {
    _pendingDanmaku.clear();
    final controller = _danmakuController;
    if (controller == null) return;
    if (suppressed) {
      controller.pause();
      controller.clear();
    } else if (_shouldResumeRealtimeDanmaku) {
      controller.resume();
    }
  }

  void _clearPendingSeek() {
    _pendingSeekTargetSeconds = null;
    _pendingSeekFromSeconds = null;
    _pendingSeekIssuedAt = null;
  }

  void _setPendingSeek({required double target, required double from}) {
    _pendingSeekFromSeconds = from;
    _pendingSeekTargetSeconds = target;
    _pendingSeekIssuedAt = _timeshiftMonotonicNow();
  }

  static bool _isNonFatalSeekError(String message) {
    final lower = message.toLowerCase();
    return lower.contains('cannot seek backward') ||
        lower.contains('cannot seek in linear');
  }

  void _clearTimeshiftPlaybackState({bool publish = true}) {
    _timeshiftTracker.reset();
    _timeshiftTimeline.reset();
    _timeshiftCacheState = null;
    _timeshiftPositionSeconds = null;
    _clearPendingSeek();
    _timeshiftTransientReason = null;
    _timeshiftBlockedReason = null;
    if (publish) _publishTimeshiftSnapshot();
  }

  void _beginTimeshiftStreamOpen() {
    _clearTimeshiftPlaybackState(publish: false);
    _liveEdgeAlignmentPending = false;
    _needsReconnectOnResume = false;
    _publishTimeshiftSnapshot();
  }

  /// On a fresh live open mpv starts from the first buffered GOP, which can
  /// leave playback several seconds behind the newest buffered live edge.
  /// Once the first real frame is ready, align once to the live edge so normal
  /// playback starts truly live without waiting on any timer.
  void _maybeAlignLiveEdgeOnStartup() {
    if (!_liveEdgeAlignmentPending ||
        !ready ||
        _inactive ||
        _userPaused ||
        _pendingSeekTargetSeconds != null) {
      return;
    }
    if (!_effectiveTimeshiftPolicy.enabled) {
      _liveEdgeAlignmentPending = false;
      return;
    }
    final window = _currentTimeshiftWindow();
    if (window == null) return;
    if (window.behindLiveSeconds <= kLiveEdgeStartupAlignSeconds) {
      _liveEdgeAlignmentPending = false;
      return;
    }
    final player = _player;
    if (player == null) return;
    _liveEdgeAlignmentPending = false;
    final target = window.targetForBehind(0);
    _setPendingSeek(target: target, from: _timeshiftPositionSeconds ?? target);
    _publishTimeshiftSnapshot();
    unawaited(() async {
      try {
        await player.seek(
          Duration(
            microseconds: (target * Duration.microsecondsPerSecond).round(),
          ),
        );
      } catch (error) {
        debugPrint('[live-timeshift] initial live-edge align failed: $error');
        if (_pendingSeekTargetSeconds == target) {
          _clearPendingSeek();
          _publishTimeshiftSnapshot();
        }
      }
    }());
  }

  Future<bool> _applyTimeshiftPolicyToNative(
    NativePlayer native,
    LiveTimeshiftPolicy policy, {
    bool verify = true,
  }) async {
    var ok = true;
    for (final entry in policy.mpvOptions.entries) {
      try {
        await native.command(['set', entry.key, entry.value]);
      } catch (error) {
        ok = false;
        debugPrint(
          '[live-timeshift] set ${entry.key}=${entry.value} failed: $error',
        );
      }
    }
    if (!ok || !verify) return ok;
    for (final key in const [
      'cache',
      'force-seekable',
      'demuxer-max-back-bytes',
    ]) {
      final expected = policy.mpvOptions[key];
      if (expected == null) continue;
      try {
        final actual = (await native.getProperty(key)).trim();
        if (actual.isEmpty) continue;
        if (key == 'demuxer-max-back-bytes') {
          final parsedActual = int.tryParse(actual.split('.').first);
          final parsedExpected = int.tryParse(expected);
          if (parsedActual == null || parsedActual != parsedExpected) {
            debugPrint('[live-timeshift] readback $key=$actual != $expected');
            return false;
          }
        } else {
          final normalized = actual.toLowerCase();
          final wanted = expected.toLowerCase();
          if (normalized != wanted &&
              !(key == 'cache' && normalized == 'auto' && wanted == 'yes')) {
            debugPrint('[live-timeshift] readback $key=$actual != $expected');
            return false;
          }
        }
      } catch (error) {
        debugPrint('[live-timeshift] readback $key failed: $error');
        return false;
      }
    }
    return true;
  }

  Future<bool> _applyCurrentTimeshiftPolicy({bool verify = true}) async {
    final player = _player;
    final native = player?.platform;
    final policy = _effectiveTimeshiftPolicy;
    if (native is! NativePlayer) {
      if (policy.enabled) {
        _timeshiftBlockedReason = '当前平台不支持直播时移缓存';
      }
      _publishTimeshiftSnapshot();
      return !policy.enabled;
    }
    final ok = await _applyTimeshiftPolicyToNative(
      native,
      policy,
      verify: verify,
    );
    if (!ok && policy.enabled) {
      debugPrint('[live-timeshift] policy failed; releasing back cache');
      await _applyTimeshiftPolicyToNative(
        native,
        LiveTimeshiftPolicy.forTier(_timeshiftTier, lowMemory: true),
        verify: false,
      );
      _timeshiftBlockedReason = '时移缓存参数应用失败，已释放缓存';
      _timeshiftCacheState = null;
      _publishTimeshiftSnapshot();
      return false;
    }
    if (ok) _timeshiftBlockedReason = null;
    _publishTimeshiftSnapshot();
    return ok;
  }

  Future<void> _releaseTimeshiftCache(Player player) async {
    final native = player.platform;
    if (native is! NativePlayer) return;
    await _applyTimeshiftPolicyToNative(
      native,
      LiveTimeshiftPolicy.forTier(_timeshiftTier, lowMemory: true),
      verify: false,
    );
  }

  Future<void> _resetTimeshiftForStreamOpen() async {
    _beginTimeshiftStreamOpen();
    final player = _player;
    if (player != null) {
      await _releaseTimeshiftCache(player);
    }
    await _applyCurrentTimeshiftPolicy();
  }

  Future<void> _resetTimeshiftOnExit(Player player) async {
    final native = player.platform;
    if (native is! NativePlayer) return;
    await _applyTimeshiftPolicyToNative(
      native,
      LiveTimeshiftPolicy.forTier(_timeshiftTier, lowMemory: true),
      verify: false,
    );
  }

  Future<void> _enterLowMemoryTimeshiftMode() async {
    final player = _player;
    final snapshot = _timeshiftNotifier.value;
    if (player != null &&
        snapshot.isTimeshifted &&
        snapshot.cachedWindowSeconds > 0) {
      final target = snapshot.window.targetForBehind(0);
      try {
        await player.seek(
          Duration(
            microseconds: (target * Duration.microsecondsPerSecond).round(),
          ),
        );
      } catch (error) {
        debugPrint('[live-timeshift] pre-PiP live edge seek failed: $error');
      }
    }
    _clearTimeshiftPlaybackState(publish: false);
    _liveEdgeAlignmentPending = false;
    _publishTimeshiftSnapshot();
    if (player != null) {
      await _releaseTimeshiftCache(player);
    }
  }

  Future<void> _restoreTimeshiftAfterPip() async {
    _clearTimeshiftPlaybackState(publish: false);
    await _applyCurrentTimeshiftPolicy();
  }

  void _handleDemuxerCacheStateRaw(String raw) {
    if (_inactive) return;
    final parsed = LiveDemuxerCacheState.tryParse(raw);
    if (parsed == null) {
      _timeshiftCacheState = null;
      _timeshiftTransientReason = '无法读取直播缓存状态';
      _publishTimeshiftSnapshot();
      return;
    }
    _handleDemuxerCacheState(parsed);
  }

  void _handleDemuxerCacheState(LiveDemuxerCacheState parsed) {
    if (_inactive) return;
    _timeshiftTransientReason = null;
    _timeshiftCacheState = parsed;
    if (_userPaused && parsed.eof) {
      _needsReconnectOnResume = true;
    }
    _publishTimeshiftSnapshot();
    _maybeAlignLiveEdgeOnStartup();
  }

  void _markTimeshiftMonitorUnavailable(Object error) {
    if (_inactive) return;
    debugPrint('[live-timeshift] cache state monitor unavailable: $error');
    _timeshiftCacheState = null;
    _timeshiftBlockedReason = '当前直播流不支持时移缓存';
    _publishTimeshiftSnapshot();
  }

  void _onPositionChanged(Duration position) {
    final seconds = position.inMicroseconds / Duration.microsecondsPerSecond;
    final pending = _pendingSeekTargetSeconds;
    if (pending != null) {
      final issuedAt = _pendingSeekIssuedAt;
      final timedOut =
          issuedAt != null &&
          (_timeshiftMonotonicNow() - issuedAt) >= kLiveSeekPendingTimeout;
      if (!_pendingSeekArrived(seconds, pending) && !timedOut) {
        // Keep the explicit seeking target state; a stale pre-seek position
        // event must not pull progress back before the target frame lands.
        _publishTimeshiftSnapshot();
        return;
      }
      _clearPendingSeek();
      if (timedOut && _timeshiftTracker.isEngaged) {
        final range = _timeshiftCacheState?.selectRange(seconds);
        if (range != null && range.end - seconds <= kLiveEdgeSnapSeconds) {
          _timeshiftTracker.returnToLiveEdge();
        }
      }
    }
    _timeshiftPositionSeconds = seconds;
    _publishTimeshiftSnapshot();
    _maybeAlignLiveEdgeOnStartup();
  }

  bool _pendingSeekArrived(double seconds, double pending) {
    const tolerance = kLiveSeekArrivalToleranceSeconds;
    if (!_timeshiftTracker.isEngaged) {
      // Returning to live edge: accept target arrival or any forward overshoot.
      return seconds >= pending - tolerance;
    }
    final from = _pendingSeekFromSeconds;
    if (from != null && pending < from - 0.05) {
      // Backward timeshift seek: accept landing or a further-back overshoot.
      return seconds <= pending + tolerance;
    }
    if (from != null && pending > from + 0.05) {
      // Forward timeshift seek: accept landing or a forward overshoot.
      return seconds >= pending - tolerance;
    }
    return (seconds - pending).abs() <= tolerance;
  }

  LiveTimeshiftWindow? _currentTimeshiftWindow() {
    if (!_effectiveTimeshiftPolicy.enabled) return null;
    final position = _timeshiftPositionSeconds;
    final cache = _timeshiftCacheState;
    if (position == null || cache == null) return null;
    return _timeshiftTimeline
        .observe(cache: cache, positionSeconds: position)
        ?.rawWindow;
  }

  LiveTimeshiftWindow? _computeDisplayWindowForTracker() {
    if (!_effectiveTimeshiftPolicy.enabled) return null;
    final position = _timeshiftPositionSeconds;
    final cache = _timeshiftCacheState;
    if (position == null || cache == null) return null;
    return _timeshiftTimeline
        .observe(cache: cache, positionSeconds: position)
        ?.displayWindow;
  }

  Future<void> setTimeshiftCacheTier(LiveTimeshiftCacheTier tier) async {
    if (_timeshiftTier == tier) return;
    final previous = _timeshiftTier;
    _timeshiftTier = tier;
    final player = _player;
    if (_inactive || player == null) {
      _publishTimeshiftSnapshot(LiveTimeshiftSnapshot.initial(tier));
      _notify();
      return;
    }
    if (_pipActive || _pipAudioOnly) {
      _liveEdgeAlignmentPending = false;
      _clearTimeshiftPlaybackState(publish: false);
      _publishTimeshiftSnapshot(LiveTimeshiftSnapshot.disabled(tier));
      _notify();
      return;
    }
    if (tier == LiveTimeshiftCacheTier.off) {
      _liveEdgeAlignmentPending = false;
    }
    final nextPolicy = LiveTimeshiftPolicy.forTier(tier);
    final native = player.platform;
    if (native is! NativePlayer) {
      _timeshiftBlockedReason = '当前平台不支持直播时移缓存';
      _publishTimeshiftSnapshot();
      _notify();
      return;
    }
    if (!nextPolicy.enabled) {
      await _exitTimeshiftForDisable(player);
      _clearTimeshiftPlaybackState(publish: false);
      final ok = await _applyTimeshiftPolicyToNative(native, nextPolicy);
      if (ok) {
        _publishTimeshiftSnapshot(LiveTimeshiftSnapshot.disabled(tier));
      } else {
        await _applyTimeshiftPolicyToNative(
          native,
          LiveTimeshiftPolicy.forTier(tier, lowMemory: true),
          verify: false,
        );
        _timeshiftBlockedReason = '关闭时移缓存失败，请重试';
        _publishTimeshiftSnapshot();
      }
    } else {
      final wasDisabled = !LiveTimeshiftPolicy.forTier(previous).enabled;
      if (wasDisabled) {
        _timeshiftBlockedReason = null;
        _timeshiftTransientReason = null;
        _timeshiftTracker.reset();
        _timeshiftTimeline.reset();
        _timeshiftCacheState = null;
        _pendingSeekTargetSeconds = null;
        _pendingSeekFromSeconds = null;
        _timeshiftPositionSeconds = null;
        _publishTimeshiftSnapshot(
          LiveTimeshiftSnapshot.unavailable(tier, '正在建立时移缓冲...'),
        );
      }
      final ok = await _applyTimeshiftPolicyToNative(native, nextPolicy);
      if (!ok) {
        await _applyTimeshiftPolicyToNative(
          native,
          LiveTimeshiftPolicy.forTier(tier, lowMemory: true),
          verify: false,
        );
        _timeshiftBlockedReason = '时移缓存热更新失败，已释放缓存';
        _timeshiftCacheState = null;
        _publishTimeshiftSnapshot();
      } else {
        _timeshiftBlockedReason = null;
        _publishTimeshiftSnapshot();
      }
    }
    _notify();
  }

  Future<void> _exitTimeshiftForDisable(Player player) async {
    final snapshot = _timeshiftNotifier.value;
    final position = _timeshiftPositionSeconds;
    final range = position == null
        ? null
        : _timeshiftCacheState?.selectRange(position);
    final wasPaused = _userPaused;
    if (range != null && snapshot.isTimeshifted) {
      final target = range.end;
      if ((target - (position ?? target)).abs() > 0.5) {
        try {
          await player.seek(
            Duration(
              microseconds: (target * Duration.microsecondsPerSecond).round(),
            ),
          );
        } catch (error) {
          debugPrint('[live-timeshift] exit seek before disable failed: $error');
        }
      }
    }
    if (wasPaused) {
      _userPaused = false;
      _lastProgressAt = DateTime.now();
      try {
        await player.play();
      } catch (error) {
        debugPrint('[live-timeshift] resume before disable failed: $error');
        _needsReconnectOnResume = true;
      }
    }
  }

  Future<bool> _seekTimeshiftAbsolute(double target) async {
    final player = _player;
    if (_inactive || player == null) return false;
    onLocalCaptionReset?.call('timeshift');
    final window = _currentTimeshiftWindow();
    if (window == null) return false;
    final bofCached = _timeshiftCacheState?.bofCached ?? true;
    final safeStart = window.safeSeekStart(bofCached: bofCached);
    final clampedTarget = target
        .clamp(safeStart, window.seekableEnd)
        .toDouble();
    if ((clampedTarget - window.clampedPosition).abs() < 0.05 &&
        _pendingSeekTargetSeconds == null) {
      final behind = window.behindForTarget(clampedTarget);
      if (behind <= kLiveEdgeSnapSeconds) return true;
      _liveEdgeAlignmentPending = false;
      _timeshiftTracker.anchorSeek(behind);
      _publishTimeshiftSnapshot();
      return true;
    }
    _liveEdgeAlignmentPending = false;
    final trackerWindow = _computeDisplayWindowForTracker();
    _timeshiftTracker.anchorSeek(
      (trackerWindow ?? window).behindForTarget(clampedTarget),
    );
    _setPendingSeek(
      target: clampedTarget,
      from: _timeshiftPositionSeconds ?? clampedTarget,
    );
    _publishTimeshiftSnapshot();
    try {
      await player.seek(
        Duration(
          microseconds: (clampedTarget * Duration.microsecondsPerSecond).round(),
        ),
      );
      return true;
    } catch (error) {
      debugPrint('[live-timeshift] seek to $clampedTarget failed: $error');
      _timeshiftTracker.reset();
      _clearPendingSeek();
      _timeshiftBlockedReason = '当前直播流不支持回看跳转';
      _publishTimeshiftSnapshot();
      return false;
    }
  }

  Future<bool> seekToTimelineFraction(double fraction) async {
    final window = _currentTimeshiftWindow();
    if (window == null) return false;
    final safeFraction = fraction.isFinite
        ? fraction.clamp(0.0, 1.0).toDouble()
        : 0.0;
    final bofCached = _timeshiftCacheState?.bofCached ?? true;
    final target = window.safeTargetForProgress(
      safeFraction,
      bofCached: bofCached,
    );
    if (safeFraction >= kLiveEdgeSnapFraction ||
        window.behindForTarget(target) <= kLiveEdgeSnapSeconds) {
      await returnToLiveEdge();
      return true;
    }
    return _seekTimeshiftAbsolute(target);
  }

  Future<bool> seekToBehindSeconds(double behindSeconds) async {
    final window = _currentTimeshiftWindow();
    if (window == null) return false;
    final safeBehind = behindSeconds.isFinite
        ? math.max(0.0, behindSeconds)
        : 0.0;
    if (safeBehind <= kLiveEdgeSnapSeconds) {
      await returnToLiveEdge();
      return true;
    }
    return _seekTimeshiftAbsolute(window.targetForBehind(safeBehind));
  }

  Future<bool> seekBySeconds(double delta) async {
    final window = _currentTimeshiftWindow();
    if (window == null) return false;
    final safeDelta = delta.isFinite ? delta : 0.0;
    if (!_timeshiftTracker.isEngaged && safeDelta >= 0) {
      await returnToLiveEdge();
      return true;
    }
    final target = (window.clampedPosition + safeDelta)
        .clamp(window.seekableStart, window.seekableEnd)
        .toDouble();
    if (window.behindForTarget(target) <= kLiveEdgeSnapSeconds) {
      await returnToLiveEdge();
      return true;
    }
    return _seekTimeshiftAbsolute(target);
  }

  void _disengageTimeshift() {
    _timeshiftTracker.returnToLiveEdge();
    _liveEdgeAlignmentPending = false;
    _clearPendingSeek();
  }

  Future<void> returnToLiveEdge() async {
    if (_inactive) return;
    if (!_effectiveTimeshiftPolicy.enabled) return;
    onLocalCaptionReset?.call('timeshift');
    final wasPaused = _userPaused || !playing;
    if (_needsReconnectOnResume) {
      _disengageTimeshift();
      if (wasPaused) _userPaused = false;
      _publishTimeshiftSnapshot();
      await _reconnectFromPaused();
      return;
    }
    final player = _player;
    if (player == null) return;
    final window = _currentTimeshiftWindow();
    if (window == null) {
      _disengageTimeshift();
      if (wasPaused) _userPaused = false;
      _publishTimeshiftSnapshot();
      await _reconnectFromPaused();
      return;
    }
    if (wasPaused) _userPaused = false;
    final target = window.targetForBehind(0);
    _disengageTimeshift();
    // Keep the pending target only so stall hysteresis does not re-engage
    // while the edge seek is landing; state stays AtEdge/100% immediately.
    _setPendingSeek(target: target, from: _timeshiftPositionSeconds ?? target);
    _publishTimeshiftSnapshot();
    var ok = true;
    try {
      await player.seek(
        Duration(
          microseconds: (target * Duration.microsecondsPerSecond).round(),
        ),
      );
    } catch (error) {
      debugPrint('[live-timeshift] return to live edge failed: $error');
      ok = false;
    }
    if (!ok) {
      _clearPendingSeek();
      _publishTimeshiftSnapshot();
      await _reconnectFromPaused();
      return;
    }
    if (wasPaused) {
      _lastProgressAt = DateTime.now();
      try {
        await player.play();
      } catch (error) {
        debugPrint('[live-timeshift] resume after return failed: $error');
        await _reconnectFromPaused();
      }
    }
  }

  Future<void> _reconnectFromPaused() async {
    if (_inactive || reconnecting || switching) return;
    onLocalCaptionReset?.call('reconnect');
    _needsReconnectOnResume = false;
    _userPaused = false;
    reconnecting = true;
    reconnectAttempt = 0;
    reconnectFailed = false;
    reconnectLabel = '直播流已断开，正在重连到最新画面...';
    _pendingSeekTargetSeconds = null;
    _pendingSeekFromSeconds = null;
    _timeshiftBlockedReason = '直播流中断，正在重连...';
    _publishTimeshiftSnapshot();
    _notify();
    await _attemptReconnect(manual: true);
  }

  Future<bool> _startCacheStateMonitor(
    Player player,
    NativePlayer native,
  ) async {
    if (_inactive || !identical(_player, player)) return false;
    LiveCacheStateMonitor? monitor;
    StreamSubscription<LiveDemuxerCacheState>? stateSubscription;
    StreamSubscription<double>? speedSubscription;
    try {
      final factory = createCacheStateMonitor;
      if (factory != null) {
        monitor = factory(player, native);
      } else {
        final handle = await native.handle;
        if (_inactive || !identical(_player, player)) return false;
        monitor = LiveCacheStateMonitor(
          libmpvPath: resolveLiveLibmpvPath(),
          parentHandleAddress: handle,
          onRuntimeError: (error) {
            if (_inactive || !identical(_player, player)) return;
            _markTimeshiftMonitorUnavailable(error);
          },
        );
      }
      if (_cacheMonitor != null) {
        await _detachAndCloseCacheMonitor();
      }
      stateSubscription = monitor.states.listen((state) {
        if (_inactive || !identical(_player, player)) return;
        _handleDemuxerCacheState(state);
      });
      speedSubscription = monitor.speeds.listen((speed) {
        if (_inactive || !identical(_player, player)) return;
        _cacheSpeedBytesPerSecond = speed;
      });
      _cacheMonitor = monitor;
      _cacheMonitorStates = stateSubscription;
      _cacheMonitorSpeeds = speedSubscription;
      await monitor.start();
      if (_inactive || !identical(_player, player)) {
        if (identical(_cacheMonitor, monitor)) {
          _cacheMonitor = null;
          _cacheMonitorStates = null;
          _cacheMonitorSpeeds = null;
        }
        await _closeCacheMonitor(monitor, stateSubscription, speedSubscription);
        return false;
      }
      return true;
    } catch (error) {
      if (monitor != null) {
        if (identical(_cacheMonitor, monitor)) {
          _cacheMonitor = null;
          _cacheMonitorStates = null;
          _cacheMonitorSpeeds = null;
        }
        await _closeCacheMonitor(monitor, stateSubscription, speedSubscription);
      }
      _markTimeshiftMonitorUnavailable(error);
      // Monitor startup failure only degrades timeshift availability; live
      // playback continues and never falls back to sync main-thread FFI.
      return true;
    }
  }

  Future<void> _closeCacheMonitor(
    LiveCacheStateMonitor? monitor,
    StreamSubscription<LiveDemuxerCacheState>? stateSubscription,
    StreamSubscription<double>? speedSubscription,
  ) async {
    try {
      await stateSubscription?.cancel();
    } catch (_) {
      // Subscription cancellation during teardown is best effort.
    }
    try {
      await speedSubscription?.cancel();
    } catch (_) {
      // Subscription cancellation during teardown is best effort.
    }
    _cacheSpeedBytesPerSecond = null;
    if (monitor == null) return;
    try {
      await monitor.close();
    } catch (error) {
      debugPrint('[live-timeshift] cache monitor close failed: $error');
    }
  }

  Future<void> _detachAndCloseCacheMonitor() async {
    final monitor = _cacheMonitor;
    final stateSubscription = _cacheMonitorStates;
    final speedSubscription = _cacheMonitorSpeeds;
    _cacheMonitor = null;
    _cacheMonitorStates = null;
    _cacheMonitorSpeeds = null;
    await _closeCacheMonitor(monitor, stateSubscription, speedSubscription);
  }

  Future<bool> _ensurePlayer() async {
    if (_player != null) {
      await _applyCurrentTimeshiftPolicy();
      return true;
    }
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
    await _releaseIdleEngine();
    if (!allowed()) return false;
    await _ensureMediaKitReady();
    // The room may have been left (or another transition superseded this one)
    // while waiting for teardown/libmpv init. Creating the Player now would
    // orphan an mpv instance or race the next room's player.
    if (!allowed()) return false;
    final player = _createPlayer();
    if (!allowed()) {
      unawaited(player.dispose());
      return false;
    }
    _player = player;
    final VideoController controller;
    if (_usesCustomVideoController) {
      controller = _createVideoController(player);
    } else {
      final output = PlayerVideoOutput(player);
      _videoOutput = output;
      controller = output.attach();
    }
    _videoController = controller;
    _attachVideoTextureReadyListener(controller);
    _renderer = SuperResolutionRenderer(videoController: controller);
    final viewport = _renderViewport;
    if (viewport != null) {
      _renderer!.setViewport(viewport, _renderDevicePixelRatio);
    }
    volume = muted ? 0 : volume.clamp(0, 100).toDouble();
    lastNonZeroVolume = lastNonZeroVolume.clamp(0, 100).toDouble();
    if (lastNonZeroVolume <= 0) {
      lastNonZeroVolume = volume > 0 ? volume : 80;
    }
    try {
      await player.setVolume(volume);
    } catch (error) {
      debugPrint('[live] initial volume failed: $error');
    }
    if (!allowed()) {
      _disposeAbandonedPlayer(player);
      return false;
    }
    final native = player.platform;
    if (native is NativePlayer) {
      try {
        await native.command(['set', 'keep-open', 'yes']);
      } catch (error) {
        debugPrint('[live] keep-open failed: $error');
      }
      await _applyCurrentTimeshiftPolicy();
      await PlayerEngine.probeCapabilities(native);
      if (!await _startCacheStateMonitor(player, native)) {
        _disposeAbandonedPlayer(player);
        return false;
      }
    } else {
      await _applyCurrentTimeshiftPolicy();
    }
    if (!allowed()) {
      _disposeAbandonedPlayer(player);
      return false;
    }
    await _applyDecoding();
    if (!allowed()) {
      _disposeAbandonedPlayer(player);
      return false;
    }
    unawaited(_applyAudioFilter());
    _subscriptions.add(
      player.stream.position.listen((value) {
        if (value > Duration.zero) _lastProgressAt = DateTime.now();
        _onPositionChanged(value);
      }),
    );
    _subscriptions.add(
      player.stream.completed.listen((value) {
        if (!value) return;
        if (_userPaused) {
          _needsReconnectOnResume = true;
          return;
        }
        if (!ready ||
            reconnecting ||
            switching ||
            _inactive ||
            streamEnded ||
            _reconnectSuppressed) {
          return;
        }
        unawaited(_startReconnect());
      }),
    );
    _subscriptions.add(
      player.stream.playing.listen((value) {
        playing = value;
        if (value) {
          if (_shouldResumeRealtimeDanmaku) _danmakuController?.resume();
        } else if (_userPaused || streamEnded) {
          _danmakuController?.pause();
        }
        _notify();
      }),
    );
    _subscriptions.add(
      player.stream.buffering.listen((value) {
        buffering = value;
        _notify();
      }),
    );
    _subscriptions.add(
      player.stream.volume.listen((value) {
        if (_volumeRamping || _volumeFadingOut) return;
        volume = value;
        if (value > 0) lastNonZeroVolume = value;
        _notify();
      }),
    );
    _subscriptions.add(
      player.stream.error.listen((value) {
        if (value.isEmpty) return;
        if (_isNonFatalSeekError(value)) {
          debugPrint('[live-timeshift] ignored non-fatal seek error: $value');
          if (_pendingSeekTargetSeconds != null) {
            _clearPendingSeek();
            _publishTimeshiftSnapshot();
          }
          return;
        }
        debugPrint('[live] mpv error: $value');
        if (_userPaused) {
          _needsReconnectOnResume = true;
          return;
        }
        // Live CDNs emit transient decode/network errors while the stream
        // keeps playing; only use the event to stop waiting for the current
        // source. It must not tear down a stream that already has a frame.
        final wait = _frameWait;
        if (!ready && wait != null && !wait.isCompleted) {
          wait.complete(false);
          return;
        }
        _probeAfterError();
      }),
    );
    _subscriptions.add(
      player.stream.log.listen((log) {
        if (_inactive || !identical(_player, player)) return;
        if (!PlayerEngine.isMissingAudioFilterLog(log.text)) return;
        if (!PlayerEngine.supportsAudioDynamicsFilter) return;
        PlayerEngine.disableAudioDynamicsFilter(log.text);
        _appliedAudioFilter = '';
        unawaited(_applyAudioFilter());
        _notify();
      }),
    );
    _subscriptions.add(
      player.stream.videoParams.listen((params) {
        final width = params.w ?? 0;
        final height = params.h ?? 0;
        if (width <= 0 || height <= 0) return;
        _lastProgressAt = DateTime.now();
        _sourceWidth = width;
        _sourceHeight = height;
        _renderer?.update(
          enabled: !_pipActive && (shaderActive || rtxVsr),
          sourceWidth: width,
          sourceHeight: height,
        );
        final wait = _frameWait;
        if (wait != null && !wait.isCompleted) wait.complete(true);
        if (!_shaderFramePending) return;
        _shaderFramePending = false;
        // With enhancement off there is no chain that needs the real source
        // dimensions; the stream-open apply already restored native state.
        if (!shaderActive && !rtxVsr) return;
        if (!kReleaseMode) {
          debugPrint(
            '[shader] live first frame ${width}x$height, re-applying chain',
          );
        }
        unawaited(_applyShader());
      }),
    );
    return true;
  }

  List<LiveStreamSource> _orderedSources(List<LiveStreamSource> sources) {
    // Measured on Windows/mpv: a muxed FLV AVC stream reports video params in
    // about 1-3.5s, while HLS fmp4/ts need to fetch an init/segment first and
    // took 2.5-6.5s for the same room; the FLV HEVC sources produced no video
    // params at all in 12s. Try every AVC source before HEVC, and FLV before
    // HLS, so the fastest supported first frame wins.
    const codecs = ['avc', 'hevc'];
    const formats = ['flv', 'fmp4', 'ts'];
    final ordered = <LiveStreamSource>[];
    for (final codec in codecs) {
      for (final format in formats) {
        ordered.addAll(
          sources.where(
            (source) => source.codec == codec && source.format == format,
          ),
        );
      }
    }
    ordered.addAll(
      sources.where(
        (source) =>
            !codecs.contains(source.codec) && formats.contains(source.format),
      ),
    );
    ordered.addAll(sources.where((source) => !formats.contains(source.format)));
    return ordered;
  }

  Future<void> _openWorkingSource(int generation) async {
    // A bad CDN can leave player.open waiting on no event at all; the list can
    // contain a dozen URLs. Cap the whole walk so a single room cannot keep
    // the page spinning for dozens of seconds.
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    for (final source in _sources) {
      if (_inactive || generation != _generation) return;
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) break;
      error = null;
      ready = false;
      loading = true;
      _notify();
      var opened = true;
      try {
        await _openSource(source).timeout(
          remaining < const Duration(seconds: 8)
              ? remaining
              : const Duration(seconds: 8),
        );
      } catch (_) {
        opened = false;
        // Try the next protocol/quality URL.
      }
      final frameBudget = deadline.difference(DateTime.now());
      final started =
          opened &&
          frameBudget > Duration.zero &&
          await _awaitFirstFrame(
            generation,
            timeout: frameBudget < const Duration(seconds: 6)
                ? frameBudget
                : const Duration(seconds: 6),
          );
      if (_inactive || generation != _generation) return;
      if (started && error == null) {
        activeSource = source;
        streamFormat = source.format.toUpperCase();
        streamQuality = source.quality;
        ready = true;
        loading = false;
        _lastProgressAt = DateTime.now();
        _reconnectSuppressedUntil = DateTime.now().add(
          const Duration(seconds: 3),
        );
        _maybeAlignLiveEdgeOnStartup();
        _notify();
        return;
      }
    }
    throw StateError('直播流无法播放，请重试');
  }

  void _beginFrameWait() {
    final previous = _frameWait;
    if (previous != null && !previous.isCompleted) previous.complete(false);
    _frameWait = Completer<bool>();
  }

  Future<bool> _awaitFirstFrame(
    int generation, {
    required Duration timeout,
  }) async {
    final wait = _frameWait;
    if (wait == null) return false;
    var started = false;
    try {
      started = await wait.future.timeout(timeout, onTimeout: () => false);
    } catch (_) {
      started = false;
    }
    if (identical(_frameWait, wait)) _frameWait = null;
    if (_inactive || generation != _generation) return false;
    return started && error == null;
  }

  Future<void> _openSource(LiveStreamSource source) async {
    if (_inactive) throw StateError('播放页已退出');
    final player = _player;
    if (player == null) throw StateError('直播播放器未初始化');
    final native = player.platform;
    if (native is! NativePlayer) {
      throw UnsupportedError('当前平台不支持直播播放');
    }
    _beginTimeshiftStreamOpen();
    _liveEdgeAlignmentPending = true;
    _beginFrameWait();
    _shaderFramePending = true;
    try {
      await player.open(Media(source.url, httpHeaders: source.headers));
      if (_inactive) await _safeStop(player);
    } on PathAccessException {
      if (_inactive) return;
      await native.command(['change-list', 'http-header-fields', 'clr', '']);
      for (final entry in source.headers.entries) {
        await native.command([
          'change-list',
          'http-header-fields',
          'append',
          '${entry.key}: ${entry.value}',
        ]);
      }
      await native.command(['loadfile', source.url]);
      if (!_inactive) await player.play();
    }
    if (!_inactive && _pipAudioOnly) await _applyVideoTrack(false);
  }

  Future<void> _safeStop(Player player) async {
    try {
      await player.setVolume(0);
    } catch (error) {
      debugPrint('[live] exit mute failed: $error');
    }
    try {
      await player.stop();
    } catch (error) {
      debugPrint('[live] exit stop failed: $error');
    }
  }

  bool get _reconnectSuppressed {
    final until = _reconnectSuppressedUntil;
    return until != null && DateTime.now().isBefore(until);
  }

  void _probeAfterError() {
    if (_inactive ||
        !ready ||
        reconnecting ||
        switching ||
        streamEnded ||
        _userPaused ||
        _reconnectSuppressed) {
      return;
    }
    _errorProbeTimer?.cancel();
    final observedAt = DateTime.now();
    _errorProbeTimer = Timer(const Duration(milliseconds: 800), () {
      _errorProbeTimer = null;
      if (_inactive ||
          !ready ||
          reconnecting ||
          switching ||
          streamEnded ||
          _userPaused) {
        return;
      }
      final last = _lastProgressAt;
      if (last != null && last.isAfter(observedAt)) return;
      unawaited(_startReconnect());
    });
  }

  Future<void> _startReconnect() async {
    if (_inactive ||
        streamEnded ||
        reconnecting ||
        reconnectFailed ||
        switching ||
        _userPaused) {
      return;
    }
    onLocalCaptionReset?.call('reconnect');
    reconnectFailed = false;
    reconnecting = true;
    reconnectAttempt = 0;
    _pendingSeekTargetSeconds = null;
    _pendingSeekFromSeconds = null;
    _timeshiftBlockedReason = '直播流中断，正在重连...';
    _publishTimeshiftSnapshot();
    _queueReconnect();
  }

  void _queueReconnect() {
    if (_inactive || streamEnded) return;
    if (reconnectAttempt >= 3) {
      _failReconnect();
      return;
    }
    final delay = _reconnectBackoff[reconnectAttempt];
    reconnectAttempt++;
    reconnectLabel = '直播流中断，正在重连 ($reconnectAttempt/3)...';
    _notify();
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(delay, () => unawaited(_attemptReconnect()));
  }

  Future<void> _attemptReconnect({bool manual = false}) async {
    _reconnectTimer = null;
    if (_inactive || streamEnded || !reconnecting) return;
    final generation = _generation;
    final roomId = info?.roomId ?? room?.roomId;
    if (roomId == null) {
      _failReconnect();
      return;
    }
    try {
      final next = await service.playInfo(
        roomId,
        qn: activeSource?.qn ?? info?.selectedQn ?? fallbackQn,
      );
      if (_inactive || generation != _generation) return;
      if (next.liveStatus != 1) {
        streamEnded = true;
        reconnecting = false;
        reconnectAttempt = 0;
        reconnectLabel = null;
        _timeshiftBlockedReason = '主播已下播';
        _publishTimeshiftSnapshot();
        _notify();
        return;
      }
      final previous = activeSource;
      _sources = _orderedSources(next.sources);
      info = next;
      if (_sources.isEmpty) {
        _retryOrFail(manual: manual);
        return;
      }
      final selected = _sources.firstWhere(
        (source) =>
            previous != null &&
            source.format == previous.format &&
            source.codec == previous.codec &&
            source.lineIndex == previous.lineIndex,
        orElse: () => next.bestSource ?? _sources.first,
      );
      await _resetTimeshiftForStreamOpen();
      if (_inactive || generation != _generation) return;
      await _openSource(selected);
      final started = await _awaitFirstFrame(
        generation,
        timeout: const Duration(seconds: 6),
      );
      if (_inactive || generation != _generation) return;
      if (started) {
        activeSource = selected;
        streamFormat = selected.format.toUpperCase();
        streamQuality = selected.quality;
        ready = true;
        loading = false;
        reconnecting = false;
        reconnectAttempt = 0;
        reconnectFailed = false;
        reconnectLabel = null;
        recoveryNotice = '已恢复直播';
        _lastProgressAt = DateTime.now();
        _reconnectSuppressedUntil = DateTime.now().add(
          const Duration(seconds: 3),
        );
        _maybeAlignLiveEdgeOnStartup();
        _notify();
        _recoveryTimer?.cancel();
        _recoveryTimer = Timer(const Duration(milliseconds: 1500), () {
          _recoveryTimer = null;
          if (_inactive) return;
          recoveryNotice = null;
          _notify();
        });
        final reconnectRoomId = info?.roomId ?? room?.roomId;
        if (!danmakuConnected) {
          _danmakuRetryAttempt = 0;
          _danmakuRetryTimer?.cancel();
          _danmakuRetryTimer = null;
          if (reconnectRoomId != null) {
            unawaited(_connectDanmaku(reconnectRoomId, _generation));
          }
        }
        if (reconnectRoomId != null && reconnectRoomId > 0) {
          unawaited(_refreshRoomInfo(reconnectRoomId, _generation));
        }
        unawaited(_applyShader());
        return;
      }
    } catch (reason) {
      debugPrint('[live] reconnect attempt $reconnectAttempt failed: $reason');
    }
    if (_inactive || !reconnecting) return;
    _retryOrFail(manual: manual);
  }

  void _retryOrFail({bool manual = false}) {
    if (manual || reconnectAttempt >= 3) {
      _failReconnect();
      return;
    }
    _queueReconnect();
  }

  void _failReconnect() {
    if (_inactive) return;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    reconnecting = false;
    reconnectFailed = true;
    reconnectLabel = null;
    _pendingSeekTargetSeconds = null;
    _pendingSeekFromSeconds = null;
    _timeshiftBlockedReason = '直播流中断，请重试';
    _publishTimeshiftSnapshot();
    _notify();
  }

  Future<void> retryReconnect() async {
    if (_inactive) return;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _errorProbeTimer?.cancel();
    _errorProbeTimer = null;
    reconnectFailed = false;
    reconnecting = false;
    streamEnded = false;
    reconnectAttempt = 0;
    reconnectLabel = null;
    recoveryNotice = null;
    _notify();
    await _startReconnect();
  }

  Future<void> switchReconnectLine() async {
    if (_inactive) return;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _errorProbeTimer?.cancel();
    _errorProbeTimer = null;
    reconnectFailed = false;
    reconnecting = false;
    reconnectLabel = null;
    final current = activeSource;
    final candidates = _sources
        .where((source) => !identical(source, current))
        .toList();
    if (candidates.isEmpty) {
      await retryReconnect();
      return;
    }
    await switchSource(candidates.first);
    if (!_inactive && !ready && error != null) {
      reconnectFailed = true;
      reconnectLabel = null;
      _notify();
    }
  }

  Future<void> _applyVideoTrack(bool enabled) async {
    final native = _player?.platform;
    if (native is! NativePlayer) return;
    try {
      await native.command(['set', 'vid', enabled ? 'auto' : 'no']);
      _videoTrackDisabled = !enabled;
      if (!kReleaseMode) {
        debugPrint('[live] vid=${enabled ? 'auto' : 'no'}');
      }
    } catch (error) {
      debugPrint('[live] set vid ${enabled ? 'auto' : 'no'} failed: $error');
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
      // Recreating the render context creates a new decoder. Keep hardware
      // decoding enabled, but use copy-back on this recycled output: zero-copy
      // D3D11 interop can stop delivering live FLV frames after re-selection.
      await native.command([
        'set',
        'hwdec',
        hardwareDecoding ? 'auto-copy' : 'no',
      ]);
      await native.command(['set', 'vid', 'no']);
      _videoTrackDisabled = true;
      if (_disposed || _pipAudioOnly) return;
      await native.command(['set', 'vid', 'auto']);
      _videoTrackDisabled = false;
      if (!kReleaseMode) {
        debugPrint('[live] vid reselected after video output rebuild');
      }
    } catch (error) {
      debugPrint('[live] vid reselect failed: $error');
    }
  }

  /// Restores video on a rebuilt live output by reloading the active live
  /// source from its current edge. Re-selecting the video track on the
  /// existing FLV demuxer can wait up to a full keyframe interval (~10s with
  /// the live readahead), whereas a fresh load starts from a keyframe.
  Future<void> _reloadActiveSourceForOutput() async {
    final player = _player;
    final source = activeSource;
    final native = player?.platform;
    if (player == null || source == null || native is! NativePlayer) {
      await _restoreVideoTrackForOutput();
      return;
    }
    try {
      final hwdec = hardwareDecoding ? 'auto-copy' : 'no';
      await native.command(['set', 'hwdec', hwdec]);
      await native.command(['set', 'vid', 'no']);
      _videoTrackDisabled = true;
      if (_disposed || _pipAudioOnly) return;
      if (source.headers.isNotEmpty) {
        await native.command(['change-list', 'http-header-fields', 'clr', '']);
        for (final entry in source.headers.entries) {
          await native.command([
            'change-list',
            'http-header-fields',
            'append',
            '${entry.key}: ${entry.value}',
          ]);
        }
      }
      await native.command(['loadfile', source.url]);
      if (_disposed || _pipAudioOnly) return;
      await native.command(['set', 'vid', 'auto']);
      _videoTrackDisabled = false;
      if (!kReleaseMode) {
        debugPrint('[live] video output reloaded live source');
      }
    } catch (error) {
      debugPrint('[live] video output reload failed: $error');
      await _restoreVideoTrackForOutput();
    }
  }

  Future<void> _clearEnhancementsForPip() async {
    _hwdecProbeTimer?.cancel();
    _hwdecProbeTimer = null;
    final player = _player;
    if (player != null) {
      await PlayerEngine.clearShaderChain(player);
    }
    final oldRenderer = _renderer;
    _renderer = null;
    oldRenderer?.dispose();
    _shaderChainActive = false;
    shaderLabel = '原画';
  }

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
    final output = _videoOutput;
    if (_usesCustomVideoController || output == null) {
      _pipVideoOutputReady = true;
      await _renderer?.applyPipSize(width: width, height: height);
      if (!_disposed && !_pipAudioOnly) await _restoreVideoTrackForOutput();
      return;
    }
    // Live FLV streams cannot seek to refresh a frame after a render context
    // is recreated: destroying the context force-disables the video track and
    // the rebuilt output waits for the next live keyframe (several seconds),
    // while zero-copy D3D11 interop can stall entirely. Keep the existing
    // render context while only switching to the small PiP texture; the audio
    // capsule still detaches the output completely.
    if (output.attached && _videoController != null) {
      final controller = _videoController!;
      var renderer = _renderer;
      if (renderer == null) {
        renderer = SuperResolutionRenderer(videoController: controller);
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
      }
      renderer.suspendForPip();
      _pipVideoOutputReady = true;
      await renderer.applyPipSize(width: width, height: height);
      if (_disposed) return;
      _notify();
      return;
    }
    final oldRenderer = _renderer;
    _renderer = null;
    oldRenderer?.dispose();
    final binding = await output.replace(width: width, height: height);
    if (_disposed) {
      await output.detach();
      return;
    }
    if (binding == null || !output.isCurrentGeneration(binding.generation)) {
      return;
    }
    final controller = binding.controller;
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
      await _reloadActiveSourceForOutput();
      if (_disposed) return;
    }
    _notify();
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
      if (!_disposed) _notify();
    }
  }

  void _onVideoTextureRendered() {
    if (_disposed) return;
    _notify();
  }

  Future<void> _detachPipVideoOutputForCapsule() async {
    final pending = _pipVideoRebuildFuture;
    if (pending != null) {
      try {
        await pending;
      } catch (error) {
        debugPrint('[live] pending PiP rebuild before detach failed: $error');
      }
    }
    final output = _videoOutput;
    if (_usesCustomVideoController || output == null) {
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
    _notify();
    await output.detach();
    if (identical(_videoController, oldController) && !output.attached) {
      _videoController = null;
    }
  }

  Future<bool> _restoreVideoOutputForDetail() async {
    final pending = _pipVideoRebuildFuture;
    if (pending != null) {
      try {
        await pending;
      } catch (error) {
        // Continue restoring; fallback path below handles a missing controller.
        debugPrint('[live] pending PiP rebuild before restore failed: $error');
      }
    }
    final output = _videoOutput;
    if (_usesCustomVideoController || output == null) {
      _pipVideoOutputReady = true;
      return false;
    }
    if (_videoController == null) {
      final binding = await output.attachAsync();
      if (_disposed) return false;
      if (binding == null || !output.isCurrentGeneration(binding.generation)) {
        return false;
      }
      final controller = binding.controller;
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
      // Wait for the fresh native render context (texture ID) before the
      // caller re-selects the video track on mpv.
      try {
        await controller.setSize(width: null, height: null);
      } catch (error) {
        debugPrint('[live] video output restore failed: $error');
      }
      _pipVideoOutputReady = true;
      return true;
    }
    _pipVideoOutputReady = true;
    return false;
  }

  /// Enters lightweight mini-PiP mode: shaders are temporarily cleared while
  /// the stream stays running, danmaku rendering/chat accumulation are
  /// suspended and emote image caches are released.
  Future<void> enterPipMode() async {
    if (_pipActive || _disposed) return;
    _pipActive = true;
    _pipVideoOutputReady = false;
    _lastPipTargetWidth = null;
    _lastPipTargetHeight = null;
    await _enterLowMemoryTimeshiftMode();
    if (_disposed) return;
    _chatNotifyTimer?.cancel();
    _chatNotifyTimer = null;
    _pendingDanmaku.clear();
    final controller = _danmakuController;
    _danmakuController = null;
    if (controller != null) {
      controller.pause();
      controller.clear();
    }
    for (final image in _liveEmoteImages.values) {
      DanmakuImageDisposer.enqueue(image);
    }
    _liveEmoteImages.clear();
    _liveEmoteLoads.clear();
    _failedLiveEmoteUrls.clear();
    _liveEmotePool.clear();
    await _clearEnhancementsForPip();
    _notify();
  }

  /// Restores shaders and realtime danmaku/chat processing after PiP.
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
      if (restoredFreshOutput) {
        await _reloadActiveSourceForOutput();
      } else {
        await _restoreVideoTrackForOutput();
      }
      if (_disposed) return;
    }
    await _renderer?.exitPipSize();
    _rebuildLiveEmotePool(_emotePackages);
    await _restoreTimeshiftAfterPip();
    if (_disposed) return;
    _notify();
    await _applyShader();
  }

  /// Audio-only capsule mode: disable the video track so only audio decodes.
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
    _notify();
  }

  /// Directly sizes the live output texture to the mini-PiP surface. Rebuilds
  /// a lightweight VideoController on first PiP layout so the previous render
  /// context's FBO pool is released.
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

  /// Stops the stream, clears shaders, closes the danmaku websocket and
  /// releases the dedicated live libmpv instance immediately.
  Future<void> closeAndRelease() async {
    if (_disposed) return;
    // Let the explicit stop path below issue mute/stop/clearShader exactly once.
    requestExit(silencePlayer: false, resetTimeshift: false);
    // Strictly close and join the cache-state worker before disposing Player.
    await _detachAndCloseCacheMonitor();
    final player = _player;
    if (player != null) {
      await _resetTimeshiftOnExit(player);
      _timeshiftTracker.reset();
      _timeshiftTimeline.reset();
      _pendingSeekTargetSeconds = null;
      _pendingSeekFromSeconds = null;
      _timeshiftCacheState = null;
      _timeshiftPositionSeconds = null;
      _publishTimeshiftSnapshot(LiveTimeshiftSnapshot.disabled(_timeshiftTier));
      await _safeStop(player);
      await PlayerEngine.clearShaderChain(player);
    }
    final client = _danmakuClient;
    _danmakuClient = null;
    if (client != null) {
      try {
        await client.close();
      } catch (error) {
        debugPrint('[live] close danmaku websocket failed: $error');
      }
    }
    _player = null;
    _videoController = null;
    _videoOutput = null;
    _disposeVideoTextureReadyListener();
    _renderer?.dispose();
    _renderer = null;
    if (player != null) {
      try {
        await player.dispose();
      } catch (error) {
        debugPrint('[live] close player dispose failed: $error');
      }
    }
    dispose();
  }

  void attachDanmakuController(DanmakuController<String> controller) {
    if (_pipActive) return;
    _danmakuController = controller;
    controller.updateOption(danmakuOption);
    if (_shouldResumeRealtimeDanmaku) {
      controller.resume();
    } else {
      controller.pause();
    }
    if (_timeshiftNotifier.value.isTimeshifted) {
      _pendingDanmaku.clear();
      return;
    }
    if (_pendingDanmaku.isEmpty) return;
    // The controller is created inside DanmakuScreen.initState, before its
    // first layout has calculated the danmaku tracks. Replaying the backlog
    // synchronously there throws LateInitializationError and kills the overlay.
    // Show only the newest messages after the first frame instead.
    final pending = List<LiveDanmakuMessage>.of(_pendingDanmaku);
    _pendingDanmaku.clear();
    final replay = pending.length > 20
        ? pending.sublist(pending.length - 20)
        : pending;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (_inactive || !identical(_danmakuController, controller)) return;
      for (final message in replay) {
        _addDanmaku(message);
      }
    });
  }

  void detachDanmakuController(DanmakuController<String> controller) {
    if (_danmakuController == controller) _danmakuController = null;
  }

  Future<void> _connectDanmaku(int roomId, int generation) async {
    final old = _danmakuClient;
    _danmakuClient = null;
    await old?.close();
    if (_inactive || generation != _generation) return;
    final connectId = ++_danmakuConnectId;
    danmakuError = null;
    danmakuConnected = false;
    late final LiveDanmakuClient client;
    bool current() =>
        !_inactive &&
        generation == _generation &&
        connectId == _danmakuConnectId &&
        identical(_danmakuClient, client);
    try {
      final info = await service.danmakuInfo(roomId);
      if (_inactive ||
          generation != _generation ||
          connectId != _danmakuConnectId) {
        return;
      }
      final buvid = await service.client.cookies.read('buvid3') ?? '';
      final sessdata = await service.client.cookies.read('SESSDATA');
      final rawUid = (sessdata != null && sessdata.isNotEmpty)
          ? await service.client.cookies.read('DedeUserID')
          : null;
      if (_inactive ||
          generation != _generation ||
          connectId != _danmakuConnectId) {
        return;
      }
      final uid = int.tryParse(rawUid ?? '') ?? 0;
      _selfUid = uid;
      if (!kReleaseMode) {
        debugPrint(
          '[live-danmaku] room=$roomId hosts=${info.hosts.length} '
          'uid=${uid > 0 ? 'logged-in' : 'anonymous'}',
        );
      }
      client = LiveDanmakuClient(
        roomId: roomId,
        info: info,
        buvid: buvid,
        uid: uid,
        socketConnector: socketConnector,
        onMessage: (rawMessage) {
          if (!current()) return;
          if (_pipActive) {
            // PiP keeps only the stream and the websocket heartbeat alive;
            // chat/emote/danmaku processing is suspended to protect CPU.
            _receivedDanmakuCount++;
            return;
          }
          if (rawMessage.uid > 0 && _blockedChatUids.contains(rawMessage.uid)) {
            return;
          }
          final pending = _matchPendingSelfEcho(rawMessage);
          if (pending != null) {
            pending.echoReceived = true;
            if (pending.localInserted) {
              _removePendingSelfEcho(pending);
              return;
            }
            _removePendingSelfEcho(pending);
          }
          _receivedDanmakuCount++;
          _appendChatMessage(_enrichLiveMessage(rawMessage));
        },
        onState: (connected) {
          if (!current()) return;
          danmakuConnected = connected;
          if (connected) {
            _danmakuRetryAttempt = 0;
            danmakuError = null;
            _danmakuRetryTimer?.cancel();
            _danmakuRetryTimer = null;
            if (_danmakuEverConnected) {
              unawaited(
                _refreshRoomInfo(this.info?.roomId ?? roomId, generation),
              );
            } else {
              _danmakuEverConnected = true;
            }
          } else {
            _scheduleDanmakuRetry(this.info?.roomId ?? roomId, generation);
          }
          _notify();
        },
        onWatchedChange: (change) {
          if (!current()) return;
          _handleWatchedChange(change, generation);
        },
        onOnlineRankCount: (count) {
          if (!current()) return;
          _handleOnlineRankCount(count, generation);
        },
        onLikeCount: (likes) {
          if (!current()) return;
          _handleLikeCount(likes, generation);
        },
        onRoomChange: (change) {
          if (!current()) return;
          _applyRoomChange(change, generation);
        },
        onLiveStatus: (live) {
          if (!current()) return;
          _applyLiveStatusEvent(live, generation);
        },
        onPopularity: (popularity) {
          if (!current()) return;
          _handlePopularity(popularity, generation);
        },
        onError: (message) {
          if (!current()) return;
          danmakuError = message;
          _scheduleDanmakuRetry(this.info?.roomId ?? roomId, generation);
          _notify();
        },
      );
      if (connectId != _danmakuConnectId) {
        await client.close();
        return;
      }
      _danmakuClient = client;
      await client.connect();
    } catch (reason) {
      if (_inactive ||
          generation != _generation ||
          connectId != _danmakuConnectId) {
        return;
      }
      danmakuError = reason is BiliApiException ? reason.message : '直播弹幕连接失败';
      debugPrint('[live-danmaku] connect error: $reason');
      _scheduleDanmakuRetry(info?.roomId ?? roomId, generation);
      _notify();
    }
  }

  void _scheduleDanmakuRetry(int roomId, int generation) {
    if (_inactive ||
        generation != _generation ||
        _danmakuRetryTimer != null ||
        _danmakuRetryAttempt >= _danmakuRetryBackoff.length) {
      return;
    }
    final delay = _danmakuRetryBackoff[_danmakuRetryAttempt++];
    _danmakuRetryTimer = Timer(delay, () {
      _danmakuRetryTimer = null;
      if (_inactive || generation != _generation) return;
      unawaited(_connectDanmaku(roomId, generation));
    });
    if (!kReleaseMode) {
      debugPrint('[live-danmaku] retry scheduled in ${delay.inMilliseconds}ms');
    }
  }

  @visibleForTesting
  void seedPlaybackForPipTest({
    required Player player,
    required LiveRoom room,
    LivePlayInfo? info,
    bool playing = true,
    PlayerVideoOutput? videoOutput,
    List<LiveStreamSource> sources = const [],
    LiveStreamSource? activeSource,
    LiveTimeshiftCacheTier? timeshiftTier,
    bool autoCompleteFrames = false,
  }) {
    _player = player;
    this.room = room;
    if (info != null) this.info = info;
    if (timeshiftTier != null) {
      _timeshiftTier = timeshiftTier;
      _publishTimeshiftSnapshot(LiveTimeshiftSnapshot.initial(timeshiftTier));
    }
    if (sources.isNotEmpty) {
      _sources = _orderedSources(sources);
    }
    if (activeSource != null) {
      this.activeSource = activeSource;
    }
    roomNotifier.value = room;
    ready = true;
    this.playing = playing;
    _sourceWidth = 1920;
    _sourceHeight = 1080;
    if (autoCompleteFrames) {
      _subscriptions.add(
        player.stream.videoParams.listen((params) {
          final width = params.w ?? 0;
          final height = params.h ?? 0;
          if (width <= 0 || height <= 0) return;
          _sourceWidth = width;
          _sourceHeight = height;
          final wait = _frameWait;
          if (wait != null && !wait.isCompleted) wait.complete(true);
        }),
      );
    }
    if (videoOutput != null) {
      _videoOutput = videoOutput;
      _videoController = videoOutput.controller;
      _pipVideoOutputReady = true;
      final controller = _videoController;
      if (controller != null) {
        _attachVideoTextureReadyListener(controller);
      }
    }
  }

  @visibleForTesting
  void applyDemuxerCacheStateForTest(String raw) {
    _handleDemuxerCacheStateRaw(raw);
  }

  @visibleForTesting
  void applyPositionForTest(Duration position) {
    _onPositionChanged(position);
  }

  @visibleForTesting
  void ingestDanmakuForTest(LiveDanmakuMessage message) {
    _appendChatMessage(_enrichLiveMessage(message));
  }

  @visibleForTesting
  void seedTimeshiftSnapshotForTest(LiveTimeshiftSnapshot snapshot) {
    _timeshiftNotifier.value = snapshot;
  }

  /// Manual recovery entry for the live chat panel.
  Future<void> retryDanmaku() async {
    final roomId = info?.roomId ?? room?.roomId;
    if (_inactive || roomId == null) return;
    _danmakuRetryTimer?.cancel();
    _danmakuRetryTimer = null;
    _danmakuRetryAttempt = 0;
    danmakuError = null;
    await _connectDanmaku(roomId, _generation);
  }

  void _appendChatMessage(LiveDanmakuMessage message) {
    if (_pipActive) return;
    chatMessages.add(message);
    chatRevision++;
    if (chatMessages.length > 120) chatMessages.removeAt(0);
    if (danmakuVisible && !_timeshiftNotifier.value.isTimeshifted) {
      if (_danmakuController == null) {
        if (_pendingDanmaku.length >= 200) _pendingDanmaku.removeAt(0);
        _pendingDanmaku.add(message);
      } else {
        _addDanmaku(message);
      }
    }
    _scheduleChatNotify();
  }

  void _setRoom(LiveRoom? next) {
    room = next;
    if (!_disposed) roomNotifier.value = next;
  }

  void _setStats(LiveRoomStats next) {
    if (_disposed) return;
    if (roomStatsNotifier.value != next) roomStatsNotifier.value = next;
  }

  void _updateLiveStatus(bool live) {
    final current = room;
    if (current != null && current.live != live) {
      _setRoom(current.copyWith(live: live));
    }
    final stats = roomStatsNotifier.value;
    if (stats.live != live) _setStats(stats.copyWith(live: live));
  }

  void _handleWatchedChange(LiveWatchedChange change, int generation) {
    if (_inactive || generation != _generation) return;
    _watchedEventSeen = true;
    if (change.textSmall.isEmpty && change.num <= 0) return;
    final stats = roomStatsNotifier.value;
    _setStats(
      stats.copyWith(
        watchedNum: change.num > 0 ? change.num : stats.watchedNum,
        watchedText: change.textSmall,
      ),
    );
  }

  void _handleOnlineRankCount(LiveOnlineRankCount change, int generation) {
    if (_inactive || generation != _generation) return;
    final stats = roomStatsNotifier.value;
    final hasOnline = change.hasOnline;
    if (hasOnline) {
      _onlineRankEventSeen = true;
      final text = change.onlineCountText.isNotEmpty
          ? change.onlineCountText
          : formatCount(change.onlineCount!);
      if (stats.onlineCountText == text &&
          stats.onlineCount == change.onlineCount) {
        return;
      }
      _setStats(
        stats.copyWith(onlineCount: change.onlineCount, onlineCountText: text),
      );
      return;
    }
    // High-energy count is only a last-resort fallback and must never
    // overwrite an existing real online viewer value.
    if (stats.hasOnlineCount || !change.hasHighEnergy) return;
    final fallbackText = change.highEnergyText.isNotEmpty
        ? change.highEnergyText
        : formatCount(change.highEnergyCount!);
    _setStats(
      stats.copyWith(
        onlineCount: change.highEnergyCount,
        onlineCountText: fallbackText,
      ),
    );
  }

  void _handleLikeCount(int likes, int generation) {
    if (_inactive || generation != _generation || likes <= 0) return;
    _likeEventSeen = true;
    final stats = roomStatsNotifier.value;
    if (stats.likeCount == likes) return;
    _setStats(stats.copyWith(likeCount: likes));
  }

  void _handlePopularity(int value, int generation) {
    if (_inactive || generation != _generation || value <= 0) return;
    // Legacy heartbeat popularity: keep only as separate debug state so it can
    // never cause the visible online/watched counters to jump.
    popularity = value;
  }

  void _applyRoomChange(LiveRoomChange change, int generation) {
    if (_inactive || generation != _generation) return;
    final current = room;
    final base =
        current ??
        LiveRoom(
          roomId: info?.roomId ?? 0,
          uid: 0,
          title: '',
          coverUrl: '',
          ownerName: '',
          ownerFace: '',
          areaName: '',
          areaId: 0,
          parentAreaId: 0,
          online: 0,
          live: roomStatsNotifier.value.live,
        );
    _setRoom(
      base.copyWith(
        title: change.title.isNotEmpty ? change.title : base.title,
        areaName: change.areaName.isNotEmpty ? change.areaName : base.areaName,
        parentAreaName: change.parentAreaName.isNotEmpty
            ? change.parentAreaName
            : base.parentAreaName,
        areaId: change.areaId > 0 ? change.areaId : base.areaId,
        parentAreaId: change.parentAreaId > 0
            ? change.parentAreaId
            : base.parentAreaId,
      ),
    );
  }

  void _applyLiveStatusEvent(bool live, int generation) {
    if (_inactive || generation != _generation) return;
    final wasEnded = streamEnded;
    _updateLiveStatus(live);
    if (live) {
      if (wasEnded) {
        streamEnded = false;
        _notify();
        unawaited(retryReconnect());
      }
    } else if (!wasEnded) {
      streamEnded = true;
      _notify();
    }
  }

  void _startRoomInfoRefresh(int roomId, int generation) {
    _roomInfoTimer?.cancel();
    unawaited(_refreshRoomInfo(roomId, generation));
    _roomInfoTimer = Timer.periodic(const Duration(seconds: 45), (_) {
      if (_inactive || generation != _generation) return;
      unawaited(_refreshRoomInfo(roomId, generation));
    });
  }

  @visibleForTesting
  Future<void> refreshRoomInfoForTest() async {
    final roomId = info?.roomId ?? room?.roomId;
    if (roomId == null || roomId <= 0) return;
    await _refreshRoomInfo(roomId, _generation);
  }

  Future<void> _refreshRoomInfo(int roomId, int generation) async {
    if (_inactive || generation != _generation) return;
    try {
      final snapshot = await service.roomInfo(roomId);
      if (_inactive || generation != _generation) return;
      final current = room;
      final base =
          current ??
          LiveRoom(
            roomId: snapshot.roomId > 0 ? snapshot.roomId : roomId,
            uid: snapshot.uid,
            title: '',
            coverUrl: '',
            ownerName: '',
            ownerFace: '',
            areaName: '',
            areaId: 0,
            parentAreaId: 0,
            online: 0,
            live: snapshot.live,
          );
      final next = base.copyWith(
        title: snapshot.title.isNotEmpty ? snapshot.title : base.title,
        coverUrl: base.coverUrl.isEmpty && snapshot.coverUrl.isNotEmpty
            ? snapshot.coverUrl
            : null,
        areaName: snapshot.areaName.isNotEmpty
            ? snapshot.areaName
            : base.areaName,
        parentAreaName: snapshot.parentAreaName.isNotEmpty
            ? snapshot.parentAreaName
            : base.parentAreaName,
        areaId: snapshot.areaId > 0 ? snapshot.areaId : base.areaId,
        parentAreaId: snapshot.parentAreaId > 0
            ? snapshot.parentAreaId
            : base.parentAreaId,
        live: snapshot.live,
      );
      _setRoom(next);
      final stats = roomStatsNotifier.value;
      var nextStats = stats.copyWith(live: snapshot.live);
      if (!_watchedEventSeen && snapshot.watchedText.isNotEmpty) {
        nextStats = nextStats.copyWith(
          watchedNum: snapshot.watchedNum > 0
              ? snapshot.watchedNum
              : nextStats.watchedNum,
          watchedText: snapshot.watchedText,
        );
      }
      if (!_onlineRankEventSeen && snapshot.hasOnline) {
        final onlineText = snapshot.onlineCountText.isNotEmpty
            ? snapshot.onlineCountText
            : formatCount(snapshot.onlineCount!);
        nextStats = nextStats.copyWith(
          onlineCount: snapshot.onlineCount,
          onlineCountText: onlineText,
        );
      }
      if (!_likeEventSeen && snapshot.likeCount > 0) {
        nextStats = nextStats.copyWith(likeCount: snapshot.likeCount);
      }
      _setStats(nextStats);
    } catch (error) {
      debugPrint('[live-room] refresh failed: $error');
    }
  }

  Future<void> _loadLiveEmotes(int roomId, int generation) async {
    if (_inactive || generation != _generation) return;
    emoteCatalogNotifier.value = const LiveEmoteCatalog(loading: true);
    try {
      final catalog = await service.liveEmotes(roomId);
      if (_inactive || generation != _generation) return;
      _emotePackages = catalog.packages;
      _rebuildLiveEmotePool(catalog.packages);
      emoteCatalogNotifier.value = catalog;
    } catch (error) {
      if (_inactive || generation != _generation) return;
      final message = error is BiliApiException
          ? (error.code == -101 ? '登录后可加载直播间表情' : error.message)
          : '表情加载失败，请重试';
      emoteCatalogNotifier.value = LiveEmoteCatalog(error: message);
    }
  }

  Future<void> ensureLiveEmotesLoaded() async {
    final current = emoteCatalogNotifier.value;
    if (current.loading ||
        current.packages.isNotEmpty ||
        current.error == null) {
      return;
    }
    final roomId = info?.roomId ?? room?.roomId;
    if (roomId == null || roomId <= 0) return;
    await _loadLiveEmotes(roomId, _generation);
  }

  Future<void> reloadLiveEmotes() async {
    final roomId = info?.roomId ?? room?.roomId;
    if (roomId == null || roomId <= 0) return;
    await _loadLiveEmotes(roomId, _generation);
  }

  void _rebuildLiveEmotePool(List<LiveEmotePackage> packages) {
    _liveEmotePool.clear();
    for (final package in packages) {
      for (final item in package.emotes) {
        if (item.url.isEmpty) continue;
        final token = item.token;
        if (token.isNotEmpty) {
          _liveEmotePool[token] = item.toDanmakuEmote(text: token);
        }
        final descript = item.descript.trim();
        if (descript.isNotEmpty && !_liveEmotePool.containsKey(descript)) {
          _liveEmotePool[descript] = item.toDanmakuEmote(text: descript);
        }
      }
    }
  }

  Map<String, LiveDanmakuEmote> _emotesForText(String text) {
    if (text.isEmpty || _liveEmotePool.isEmpty) {
      return const <String, LiveDanmakuEmote>{};
    }
    final selected = <String, LiveDanmakuEmote>{};
    for (final entry in _liveEmotePool.entries) {
      if (entry.key.isNotEmpty && text.contains(entry.key)) {
        selected[entry.key] = entry.value;
      }
    }
    return selected;
  }

  LiveDanmakuMessage _enrichLiveMessage(LiveDanmakuMessage message) {
    var enriched = message;
    if (enriched.emotes.isEmpty &&
        enriched.primaryEmote == null &&
        enriched.stickerEmote == null) {
      final poolEmotes = _emotesForText(enriched.text);
      if (poolEmotes.isNotEmpty) {
        enriched = enriched.copyWith(emotes: poolEmotes);
      }
    }
    if (enriched.stickerEmote == null &&
        enriched.primaryEmote == null &&
        enriched.emoticonUnique.isNotEmpty) {
      LiveEmoteItem? match;
      for (final package in _emotePackages) {
        for (final item in package.emotes) {
          if (item.emoticonUnique == enriched.emoticonUnique) {
            match = item;
            break;
          }
        }
        if (match != null) break;
      }
      if (match != null && match.url.isNotEmpty) {
        enriched = enriched.copyWith(stickerEmote: match.toDanmakuEmote());
      }
    }
    return enriched;
  }

  _PendingSelfEcho? _matchPendingSelfEcho(LiveDanmakuMessage message) {
    if (_pendingSelfEchoes.isEmpty) return null;
    final now = DateTime.now();
    _pendingSelfEchoes.removeWhere((entry) => entry.expiresAt.isBefore(now));
    for (final pending in _pendingSelfEchoes) {
      final self =
          message.sentFromMe ||
          (_selfUid > 0 && message.uid == _selfUid) ||
          _selfUid == 0;
      if (!self) continue;
      final rndMatch =
          pending.rnd > 0 &&
          message.rnd != null &&
          message.rnd == '${pending.rnd}';
      if (rndMatch) return pending;
      if (pending.dmType == 1) {
        if (pending.emoticonUnique.isNotEmpty &&
            message.emoticonUnique == pending.emoticonUnique) {
          return pending;
        }
        if (pending.stickerUrl.isNotEmpty &&
            (message.primaryEmote?.url == pending.stickerUrl ||
                message.stickerEmote?.url == pending.stickerUrl)) {
          return pending;
        }
        if (message.emoticonUnique.isEmpty &&
            message.primaryEmote == null &&
            message.text.trim() == pending.displayName) {
          return pending;
        }
      } else if (message.text.trim() == pending.text) {
        return pending;
      }
    }
    return null;
  }

  void _removePendingSelfEcho(_PendingSelfEcho pending) {
    _pendingSelfEchoes.remove(pending);
  }

  Map<String, LiveDanmakuEmote> _selectLiveEmotes(LiveDanmakuMessage message) {
    final text = message.text;
    final selected = <String, LiveDanmakuEmote>{};
    for (final entry in message.emotes.entries) {
      if (entry.key.isEmpty || !text.contains(entry.key)) continue;
      final emote = entry.value;
      if (emote.url.isEmpty) continue;
      selected[entry.key] = emote;
    }
    if (selected.isEmpty) {
      final primary = message.stickerEmote ?? message.primaryEmote;
      if (primary != null && primary.url.isNotEmpty) {
        final key = primary.text.isNotEmpty ? primary.text : '[表情]';
        selected[key] = LiveDanmakuEmote(
          text: key,
          url: primary.url,
          width: primary.width,
          height: primary.height,
        );
      }
    }
    return selected;
  }

  DanmakuContentItem<String> _buildLiveDanmakuContent(
    LiveDanmakuMessage message,
    Map<String, ui.Image> images,
  ) {
    final color = Color(0xFF000000 | message.color);
    final selected = _selectLiveEmotes(message);
    if (selected.isEmpty) {
      return DanmakuContentItem<String>(message.text, color: color);
    }
    final primary = message.stickerEmote ?? message.primaryEmote;
    var text = message.text;
    if (message.emotes.entries.every((entry) => !text.contains(entry.key)) &&
        primary != null) {
      text = selected.keys.first;
    }
    final emotes = <String, DanmakuEmote>{
      for (final entry in selected.entries)
        entry.key: DanmakuEmote(
          text: entry.key,
          url: entry.value.url,
          width: entry.value.width,
          height: entry.value.height,
          image: images[entry.value.url],
        ),
    };
    return DanmakuContentItem<String>(text, color: color, emotes: emotes);
  }

  Future<ui.Image?> _loadLiveEmoteImage(String url) async {
    if (_pipActive) return null;
    final cached = _liveEmoteImages[url];
    if (cached != null) return cached;
    if (_failedLiveEmoteUrls.contains(url)) return null;
    final pending = _liveEmoteLoads[url];
    if (pending != null) return pending;
    final future = _fetchLiveEmoteImage(url);
    _liveEmoteLoads[url] = future;
    try {
      return await future;
    } finally {
      _liveEmoteLoads.remove(url);
    }
  }

  Future<ui.Image?> _fetchLiveEmoteImage(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) return null;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 8));
      request.headers.set(
        HttpHeaders.refererHeader,
        'https://live.bilibili.com/',
      );
      request.headers.set(HttpHeaders.userAgentHeader, ApiConstants.userAgent);
      final response = await request.close().timeout(
        const Duration(seconds: 8),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await response.drain<void>();
        _failedLiveEmoteUrls.add(url);
        return null;
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(const Duration(seconds: 10))) {
        bytes.add(chunk);
        if (bytes.length > 4 * 1024 * 1024) {
          _failedLiveEmoteUrls.add(url);
          return null;
        }
      }
      if (_inactive) return null;
      final codec = await ui.instantiateImageCodec(bytes.takeBytes());
      try {
        final frame = await codec.getNextFrame();
        final image = frame.image;
        if (_inactive || _pipActive) {
          image.dispose();
          return null;
        }
        _liveEmoteImages[url] = image;
        return image;
      } finally {
        codec.dispose();
      }
    } catch (_) {
      _failedLiveEmoteUrls.add(url);
      return null;
    } finally {
      client.close(force: true);
    }
  }

  void _addDanmaku(LiveDanmakuMessage message) {
    if (_pipActive || _timeshiftNotifier.value.isTimeshifted) return;
    final controller = _danmakuController;
    if (controller == null) return;
    final selected = _selectLiveEmotes(message);
    if (selected.isEmpty) {
      controller.addDanmaku(_buildLiveDanmakuContent(message, const {}));
      return;
    }
    unawaited(() async {
      final images = <String, ui.Image>{};
      for (final emote in selected.values) {
        final image = await _loadLiveEmoteImage(emote.url);
        if (image != null) images[emote.url] = image;
        if (_inactive ||
            !identical(_danmakuController, controller) ||
            _timeshiftNotifier.value.isTimeshifted) {
          return;
        }
      }
      controller.addDanmaku(_buildLiveDanmakuContent(message, images));
    }());
  }

  bool get shaderActive {
    final currentRoom = room;
    final effective = ShaderService.resolveProfile(
      shaderProfile,
      currentRoom?.areaId ?? 0,
      liveParentAreaId: currentRoom?.parentAreaId,
    );
    return effective != UpscaleProfile.off;
  }

  void setRenderViewport(Size logicalSize, double devicePixelRatio) {
    _renderViewport = logicalSize;
    _renderDevicePixelRatio = devicePixelRatio;
    _renderer?.setViewport(logicalSize, devicePixelRatio);
  }

  Future<void> setShaderProfile(UpscaleProfile value) async {
    if (shaderProfile == value) return;
    shaderProfile = value;
    onShaderProfileChanged?.call(value);
    if (_pipActive) return;
    await _applyShader();
  }

  Future<void> setShaderTier(ShaderTier value) async {
    if (shaderTier == value) return;
    shaderTier = value;
    onShaderTierChanged?.call(value);
    if (_pipActive) return;
    await _applyShader();
  }

  Future<void> cycleShader() async {
    final currentRoom = room;
    final effective = ShaderService.resolveProfile(
      shaderProfile,
      currentRoom?.areaId ?? 0,
      liveParentAreaId: currentRoom?.parentAreaId,
    );
    final order = [
      UpscaleProfile.anime4k,
      UpscaleProfile.videoFsr,
      UpscaleProfile.off,
    ];
    final index = order.indexOf(effective);
    shaderProfile = order[(index + 1) % order.length];
    onShaderProfileChanged?.call(shaderProfile);
    if (_pipActive) return;
    await _applyShader();
  }

  void toggleDanmaku() {
    danmakuVisible = !danmakuVisible;
    if (danmakuVisible) {
      if (_shouldResumeRealtimeDanmaku) {
        _danmakuController?.resume();
      } else {
        _danmakuController?.pause();
      }
    } else {
      _danmakuController?.clear();
      _danmakuController?.pause();
    }
    _notify();
  }

  void _checkSendThrottle() {
    final now = DateTime.now();
    final last = _lastDanmakuSentAt;
    if (last != null) {
      final elapsed = now.difference(last);
      if (elapsed < const Duration(seconds: 1)) {
        final wait = (1000 - elapsed.inMilliseconds).clamp(1, 1000);
        throw StateError('发送太频繁，请 ${(wait / 1000).toStringAsFixed(1)} 秒后再试');
      }
    }
  }

  /// Sends a chat danmaku with a client-side one-second anti-spam window and
  /// inserts an optimistic local echo after the API accepts it.
  ///
  /// Failed requests do not consume the window, so a risk-control rejection
  /// can be retried immediately after the user adjusts the text.
  Future<void> sendDanmaku(String text) async {
    final roomId = info?.roomId ?? room?.roomId;
    if (roomId == null || roomId <= 0) throw StateError('直播间尚未就绪');
    final value = text.trim();
    if (value.isEmpty) throw StateError('弹幕内容不能为空');
    if (value.runes.length > 20) throw StateError('直播弹幕不能超过 20 字');
    _checkSendThrottle();
    final last = _lastDanmakuSentAt;
    _lastDanmakuSentAt = DateTime.now();
    final pending = _PendingSelfEcho(
      dmType: 0,
      text: value,
      displayName: value,
      emoticonUnique: '',
      stickerUrl: '',
      expiresAt: DateTime.now().add(const Duration(seconds: 15)),
    );
    _pendingSelfEchoes.add(pending);
    try {
      final result = await service.sendDanmaku(
        roomId: roomId,
        message: value,
        dmType: 0,
      );
      pending.rnd = result.rnd;
      if (_inactive) {
        _removePendingSelfEcho(pending);
        return;
      }
      if (pending.echoReceived) {
        _removePendingSelfEcho(pending);
        return;
      }
      _appendChatMessage(
        LiveDanmakuMessage(
          text: value,
          userName: selfName.isNotEmpty ? selfName : '我',
          color: 0xFFFFFF,
          uid: _selfUid,
          emotes: _emotesForText(value),
          sentFromMe: true,
          rnd: '${result.rnd}',
        ),
      );
      pending.localInserted = true;
    } catch (_) {
      _lastDanmakuSentAt = last;
      _removePendingSelfEcho(pending);
      rethrow;
    }
  }

  /// Sends a standalone unlocked sticker with `dm_type = 1` and the emote's
  /// `emoticon_unique` as `msg`, then inserts an image-bearing local echo.
  Future<void> sendLiveEmote(LiveEmoteItem item) async {
    if (item.isLocked) throw StateError(item.unlockHint);
    if (item.isInlineEmoji) {
      throw StateError('该表情需插入输入框后发送');
    }
    final unique = item.emoticonUnique.trim();
    if (unique.isEmpty) throw StateError('该表情暂不支持发送');
    final roomId = info?.roomId ?? room?.roomId;
    if (roomId == null || roomId <= 0) throw StateError('直播间尚未就绪');
    _checkSendThrottle();
    final last = _lastDanmakuSentAt;
    _lastDanmakuSentAt = DateTime.now();
    final pending = _PendingSelfEcho(
      dmType: 1,
      text: item.displayName,
      displayName: item.displayName,
      emoticonUnique: unique,
      stickerUrl: item.url,
      expiresAt: DateTime.now().add(const Duration(seconds: 15)),
    );
    _pendingSelfEchoes.add(pending);
    try {
      final result = await service.sendDanmaku(
        roomId: roomId,
        message: unique,
        dmType: 1,
      );
      pending.rnd = result.rnd;
      if (_inactive) {
        _removePendingSelfEcho(pending);
        return;
      }
      if (pending.echoReceived) {
        _removePendingSelfEcho(pending);
        return;
      }
      _appendChatMessage(
        LiveDanmakuMessage(
          text: item.displayName,
          userName: selfName.isNotEmpty ? selfName : '我',
          color: 0xFFFFFF,
          uid: _selfUid,
          stickerEmote: item.toDanmakuEmote(),
          emoticonUnique: unique,
          sentFromMe: true,
          rnd: '${result.rnd}',
        ),
      );
      pending.localInserted = true;
    } catch (_) {
      _lastDanmakuSentAt = last;
      _removePendingSelfEcho(pending);
      rethrow;
    }
  }

  /// Removes every chat message from [uid] and drops that user's future
  /// comments from both the chat stream and the video canvas.
  void blockChatUser(int uid) {
    if (uid <= 0 || !_blockedChatUids.add(uid)) return;
    final before = chatMessages.length;
    chatMessages.removeWhere((message) => message.uid == uid);
    if (chatMessages.length != before) chatRevision++;
    _scheduleChatNotify();
  }

  void clearChat() {
    if (chatMessages.isEmpty) return;
    chatMessages.clear();
    chatRevision++;
    _scheduleChatNotify();
  }

  Future<void> togglePlay() async {
    final player = _player;
    if (player == null || _inactive) return;
    // Keep the command target aligned with the same `playing` field rendered
    // by the dock (and the stream listener) instead of reading a second
    // player.state source that can race with the UI. Explicit play()/pause()
    // calls, matching PlayerSession, avoid playOrPause's internal toggle race.
    final wasPlaying = playing;
    final previousUserPaused = _userPaused;
    if (!wasPlaying &&
        (_needsReconnectOnResume || _timeshiftCacheState?.eof == true)) {
      _userPaused = false;
      _disengageTimeshift();
      _publishTimeshiftSnapshot();
      await _reconnectFromPaused();
      return;
    }
    if (wasPlaying) {
      _userPaused = true;
      _liveEdgeAlignmentPending = false;
      try {
        await player.pause();
      } catch (_) {
        _userPaused = previousUserPaused;
        rethrow;
      }
      _publishTimeshiftSnapshot();
      return;
    }
    _lastProgressAt = DateTime.now();
    if (_userPaused) {
      // Evaluate the accumulated pause lag before clearing the pause flag so
      // a long pause deterministically enters timeshifted on resume.
      _publishTimeshiftSnapshot();
    }
    _userPaused = false;
    try {
      await player.play();
    } catch (error) {
      debugPrint('[live] resume play failed: $error');
      _userPaused = false;
      await _reconnectFromPaused();
    }
    _publishTimeshiftSnapshot();
  }

  Future<void> _applyAudioFilter() async {
    final player = _player;
    if (player == null || _inactive) return;
    final native = player.platform;
    if (native is! NativePlayer) return;
    final filter = AudioLoudnessNormalizer.buildAudioFilterGraph(
      enabled: audioNormalizationEnabled,
      hasMetadata: false,
      target: audioNormalizationTarget,
      dynamicsSupported: PlayerEngine.supportsAudioDynamicsFilter,
    );
    if (_appliedAudioFilter == filter) return;
    try {
      await native.command(['set', 'af', filter]);
      _appliedAudioFilter = filter;
      if (!kReleaseMode) {
        debugPrint('[live-audio] af=${filter.isEmpty ? "(off)" : filter}');
      }
    } catch (error) {
      debugPrint('[live-audio] apply af failed: $error');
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

  /// Locks the live session synchronously and silences its own mpv instance.
  ///
  /// Only the underlying player is touched; [volume], [muted],
  /// [lastNonZeroVolume] and persistence keep the user's saved state. The
  /// Player itself is disposed by [dispose] so the route transition can keep
  /// the frozen frame.
  void requestExit({bool silencePlayer = true, bool resetTimeshift = true}) {
    if (_exiting) return;
    _exiting = true;
    _generation++;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _errorProbeTimer?.cancel();
    _errorProbeTimer = null;
    _recoveryTimer?.cancel();
    _recoveryTimer = null;
    _danmakuRetryTimer?.cancel();
    _danmakuRetryTimer = null;
    _roomInfoTimer?.cancel();
    _roomInfoTimer = null;
    _hwdecProbeTimer?.cancel();
    _hwdecProbeTimer = null;
    final wait = _frameWait;
    if (wait != null && !wait.isCompleted) wait.complete(false);
    _frameWait = null;
    _volumeRamp++;
    _volumeRamping = false;
    _volumeFadingOut = true;
    final player = _player;
    if (player != null && resetTimeshift) {
      unawaited(_resetTimeshiftOnExit(player));
      _timeshiftTracker.reset();
      _timeshiftTimeline.reset();
      _pendingSeekTargetSeconds = null;
      _pendingSeekFromSeconds = null;
      _timeshiftCacheState = null;
      _timeshiftPositionSeconds = null;
      _publishTimeshiftSnapshot(LiveTimeshiftSnapshot.disabled(_timeshiftTier));
    }
    if (player != null && silencePlayer) {
      unawaited(
        player.setVolume(0).catchError((Object error) {
          debugPrint('[live] exit mute failed: $error');
        }),
      );
      unawaited(
        player.pause().catchError((Object error) {
          debugPrint('[live] exit pause failed: $error');
        }),
      );
    }
    // A late `completed` event must not trigger the reconnect loop while the
    // live page is leaving.
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    _subscriptions.clear();
  }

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
      debugPrint('[live] volume ramp failed: $error');
    } finally {
      if (ramp == _volumeRamp) _volumeRamping = false;
    }
  }

  Future<void> adjustVolume(double delta) =>
      setVolumeSmooth((volume + delta).clamp(0, 100).toDouble());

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

  Future<void> _applyShader() async {
    final player = _player;
    final value = info;
    final currentRoom = room;
    if (player == null ||
        value == null ||
        currentRoom == null ||
        _pipActive ||
        _disposed) {
      return;
    }
    final effective = ShaderService.resolveProfile(
      shaderProfile,
      currentRoom.areaId,
      liveParentAreaId: currentRoom.parentAreaId > 0
          ? currentRoom.parentAreaId
          : value.parentAreaId,
    );
    _renderer?.update(
      enabled: effective != UpscaleProfile.off || rtxVsr,
      sourceWidth: _sourceWidth,
      sourceHeight: _sourceHeight,
    );
    if (effective == UpscaleProfile.off && !rtxVsr && !_shaderChainActive) {
      // Default live path: nothing to mount and no chain to clear. Skip the
      // fbo/scale/cscale/glsl batch that would otherwise run after open and
      // again after the first frame; only a stale VSR `vf` needs clearing.
      final native = player.platform;
      if (native is NativePlayer) {
        try {
          await native.command(['set', 'vf', '']);
        } catch (error) {
          debugPrint('[shader] live clear vf failed: $error');
        }
      }
      shaderLabel = effective.label;
      _hwdecProbeTimer?.cancel();
      _notify();
      return;
    }
    shaderLabel = '超分加载中…';
    _notify();
    try {
      final application = await shaders.apply(
        player,
        profile: shaderProfile,
        tid: currentRoom.areaId,
        tier: shaderTier,
        rtxVsr: rtxVsr,
        hardwareDecoding: hardwareDecoding,
        liveParentAreaId: currentRoom.parentAreaId > 0
            ? currentRoom.parentAreaId
            : value.parentAreaId,
        sourceWidth: _sourceWidth,
        sourceHeight: _sourceHeight,
        viewportWidth: ((_renderViewport?.width ?? 0) * _renderDevicePixelRatio)
            .round(),
        viewportHeight:
            ((_renderViewport?.height ?? 0) * _renderDevicePixelRatio).round(),
        preferZeroCopy: true,
        isLive: true,
      );
      if (_pipActive) {
        await _clearEnhancementsForPip();
        return;
      }
      _shaderChainActive = application.files.isNotEmpty;
      shaderLabel = application.plan.profile.label;
      _scheduleHwdecProbe(glslEnabled: application.files.isNotEmpty);
      if (!kReleaseMode) {
        debugPrint(
          '[shader] live applied ${application.plan.profile.name} '
          'tier=${application.plan.tier.name}',
        );
      }
    } catch (reason, stack) {
      shaderLabel = '原画';
      debugPrint('[shader] live apply failed: $reason');
      debugPrintStack(
        label: '[shader] live apply failure stack',
        stackTrace: stack,
      );
      // Shader failure must not stop the live stream.
    }
    _notify();
  }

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
    final generation = _generation;
    _hwdecProbeTimer = Timer(const Duration(milliseconds: 1500), () async {
      if (_inactive || _pipActive || generation != _generation) return;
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
            '[live-render] hwdec-current=$current interop=$interop '
            'dumb=$dumb',
          );
        }
        if (current == 'no' || dumb == 'yes') {
          _hwdecFallbackTried = true;
          shaders.markCopyFallback('live current=$current dumb=$dumb');
          await _applyDecoding();
          await _applyShader();
        }
      } catch (error) {
        debugPrint('[live-render] hwdec probe failed: $error');
      }
    });
  }

  Future<void> applyPipeline({
    required UpscaleProfile profile,
    required ShaderTier tier,
    required bool vsr,
    required VideoOutputDriver driver,
    required bool hardwareDecode,
  }) async {
    shaderProfile = profile;
    shaderTier = tier;
    rtxVsr = vsr;
    outputDriver = driver;
    hardwareDecoding = hardwareDecode;
    _notify();
    if (_pipActive) return;
    await _applyDecoding();
    await _applyShader();
  }

  Future<void> _applyDecoding() async {
    final player = _player;
    if (player == null || _inactive) return;
    try {
      await shaders.applyDecoding(
        player,
        outputDriver: outputDriver,
        hardwareDecoding: hardwareDecoding,
        upscaling: !_pipActive && shaderActive,
        preferZeroCopy: true,
      );
    } catch (error, stack) {
      debugPrint('[shader] live decoding apply failed: $error');
      debugPrintStack(
        label: '[shader] live decoding failure stack',
        stackTrace: stack,
      );
      shaderLabel = '解码设置应用失败：$error';
    }
    _notify();
  }

  /// Chat can arrive dozens of times per second; coalesce rebuilds so the
  /// video texture and controls are not rebuilt once per danmaku message.
  void _scheduleChatNotify() {
    if (_pipActive || _chatNotifyTimer != null) return;
    _chatNotifyTimer = Timer(const Duration(milliseconds: 80), () {
      _chatNotifyTimer = null;
      if (_inactive) return;
      chatRevisionNotifier.value = chatRevision;
    });
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  static String _friendlyError(Object reason) {
    if (reason is BiliApiException) return reason.message;
    if (reason is StateError) return reason.message;
    if (reason is FormatException) return reason.message;
    return '直播加载失败，请重试';
  }

  @override
  void dispose() {
    _disposed = true;
    _exiting = true;
    _playerCreationGate = null;
    _playerCreationAllowed = null;
    _generation++;
    _chatNotifyTimer?.cancel();
    _chatNotifyTimer = null;
    chatRevisionNotifier.dispose();
    roomNotifier.dispose();
    roomStatsNotifier.dispose();
    emoteCatalogNotifier.dispose();
    _hwdecProbeTimer?.cancel();
    _hwdecProbeTimer = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _errorProbeTimer?.cancel();
    _errorProbeTimer = null;
    _recoveryTimer?.cancel();
    _recoveryTimer = null;
    _danmakuRetryTimer?.cancel();
    _danmakuRetryTimer = null;
    _roomInfoTimer?.cancel();
    _roomInfoTimer = null;
    final wait = _frameWait;
    if (wait != null && !wait.isCompleted) wait.complete(false);
    _frameWait = null;
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    _subscriptions.clear();
    unawaited(_danmakuClient?.close());
    _danmakuClient = null;
    _danmakuController = null;
    for (final image in _liveEmoteImages.values) {
      DanmakuImageDisposer.enqueue(image);
    }
    _liveEmoteImages.clear();
    _liveEmoteLoads.clear();
    _failedLiveEmoteUrls.clear();
    _liveEmotePool.clear();
    _pendingSelfEchoes.clear();
    _emotePackages = const [];
    chatMessages.clear();
    _blockedChatUids.clear();
    _pendingDanmaku.clear();
    _sources = const [];
    info = null;
    room = null;
    activeSource = null;
    onQualityChanged = null;
    onShaderProfileChanged = null;
    onShaderTierChanged = null;
    onDanmakuOptionChanged = null;
    onVolumeUserChanged = null;
    onAudioNormalizationChanged = null;
    onAudioNormalizationTargetChanged = null;
    final monitor = _cacheMonitor;
    final stateSubscription = _cacheMonitorStates;
    final speedSubscription = _cacheMonitorSpeeds;
    _cacheMonitor = null;
    _cacheMonitorStates = null;
    _cacheMonitorSpeeds = null;
    final player = _player;
    _player = null;
    _videoController = null;
    _videoOutput = null;
    _pipVideoOutputReady = true;
    _pipVideoRebuildFuture = null;
    _appliedAudioFilter = '';
    _disposeVideoTextureReadyListener();
    _renderer?.dispose();
    _renderer = null;
    if (monitor != null || player != null) {
      // Never block the synchronous dispose caller on the Worker Isolate; the
      // monitor close is chained before Player disposal.
      unawaited(() async {
        await _closeCacheMonitor(
          monitor,
          stateSubscription,
          speedSubscription,
        );
        if (player == null) return;
        try {
          await _resetTimeshiftOnExit(player);
          await player.dispose();
        } catch (error) {
          debugPrint('[live] dispose player failed: $error');
        }
      }());
    }
    _timeshiftNotifier.dispose();
    super.dispose();
  }

  void _disposeAbandonedPlayer(Player player) {
    LiveCacheStateMonitor? monitor;
    StreamSubscription<LiveDemuxerCacheState>? stateSubscription;
    StreamSubscription<double>? speedSubscription;
    if (identical(_player, player)) {
      monitor = _cacheMonitor;
      stateSubscription = _cacheMonitorStates;
      speedSubscription = _cacheMonitorSpeeds;
      _cacheMonitor = null;
      _cacheMonitorStates = null;
      _cacheMonitorSpeeds = null;
      _player = null;
      _videoController = null;
      _videoOutput = null;
      _pipVideoOutputReady = true;
      _renderer?.dispose();
      _renderer = null;
    }
    unawaited(() async {
      await _closeCacheMonitor(monitor, stateSubscription, speedSubscription);
      try {
        await player.dispose();
      } catch (error) {
        debugPrint('[live] abandoned player dispose failed: $error');
      }
    }());
  }

  @visibleForTesting
  Future<bool> ensurePlayerForTest() => _ensurePlayer();
}

class _PendingSelfEcho {
  _PendingSelfEcho({
    required this.dmType,
    required this.text,
    required this.displayName,
    required this.emoticonUnique,
    required this.stickerUrl,
    required this.expiresAt,
  });

  final int dmType;
  final String text;
  final String displayName;
  final String emoticonUnique;
  final String stickerUrl;
  final DateTime expiresAt;
  int rnd = 0;
  bool localInserted = false;
  bool echoReceived = false;
}
