import 'dart:async';
import 'dart:io';
import 'dart:ui' show Color, Size;

import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../models/app_settings.dart';
import '../../models/live_room.dart';
import '../network/api_exception.dart';
import '../player/player_engine.dart';
import '../player/quality_policy.dart';
import '../player/shader_service.dart';
import '../player/super_resolution_renderer.dart';
import '../../utils/memory_probe.dart';
import 'bili_live_service.dart';
import 'live_danmaku_client.dart';

class LiveSession extends ChangeNotifier {
  LiveSession({required this.service, ShaderService? shaders})
    : shaders = shaders ?? ShaderService.shared {
    MemoryProbe.trackLiveSession(this);
  }

  final BiliLiveService service;
  final ShaderService shaders;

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
  double danmakuFontSize = 18;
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
  final chatMessages = <LiveDanmakuMessage>[];
  final _blockedChatUids = <int>{};

  /// Increases whenever the chat list changes, including at the 120-message
  /// cap where the length stays the same.
  int chatRevision = 0;

  /// Notifies only the chat panel. Chat traffic must not rebuild the whole
  /// live page (video stage, controls and overlays) every 80ms.
  final ValueNotifier<int> chatRevisionNotifier = ValueNotifier<int>(0);
  LiveStreamSource? activeSource;

  Player? _player;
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
  Completer<bool>? _frameWait;
  DateTime? _lastDanmakuSentAt;
  Timer? _chatNotifyTimer;
  Timer? _hwdecProbeTimer;
  bool _hwdecFallbackTried = false;
  Timer? _reconnectTimer;
  Timer? _errorProbeTimer;
  Timer? _recoveryTimer;
  Timer? _danmakuRetryTimer;
  int _danmakuRetryAttempt = 0;
  int _danmakuConnectId = 0;
  DateTime? _lastProgressAt;
  DateTime? _reconnectSuppressedUntil;
  bool _userPaused = false;
  bool _volumeRamping = false;
  bool _volumeFadingOut = false;
  int _volumeRamp = 0;
  static const _reconnectBackoff = [
    Duration(milliseconds: 1200),
    Duration(milliseconds: 2500),
    Duration(milliseconds: 4000),
  ];

  VideoController? get videoController => _videoController;

  DanmakuOption get danmakuOption => DanmakuOption(
    fontSize: danmakuFontSize,
    area: danmakuArea,
    opacity: danmakuOpacity,
    safeArea: danmakuSafeArea,
    strokeWidth: 2.2,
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
    _danmakuController?.updateOption(option);
    onDanmakuOptionChanged?.call(option);
    _notify();
  }

  Future<void> load(int roomId, {LiveRoom? room, int qn = 10000}) async {
    this.room = room ?? this.room;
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
    _notify();
    final generation = ++_generation;
    _receivedDanmakuCount = 0;
    _danmakuRetryTimer?.cancel();
    _danmakuRetryTimer = null;
    _danmakuRetryAttempt = 0;
    // Warm the mpv instance and connect the danmaku websocket while the play
    // URL request is in flight; neither depends on the stream being ready.
    final playerReady = _ensurePlayer();
    playerReady.ignore();
    unawaited(_connectDanmaku(roomId, generation));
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
      debugPrint(
        '[live-quality] requested=$qn actual=${value.selectedQn} '
        'remembered=$remembered tier=$fallbackQn',
      );
      info = value;
      if (value.liveStatus != 1) {
        streamEnded = true;
        throw StateError('主播当前未开播');
      }
      if (value.sources.isEmpty) {
        throw StateError('直播流地址为空');
      }
      _sources = _orderedSources(value.sources);
      await playerReady;
      if (_inactive || generation != _generation) return;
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
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _errorProbeTimer?.cancel();
    _errorProbeTimer = null;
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
      if (_inactive) return;
      final previous = activeSource;
      _sources = _orderedSources(next.sources);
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
      final started = await _awaitFirstFrame(
        _generation,
        timeout: const Duration(seconds: 6),
      );
      if (_inactive) return;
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
      } else if (error == null) {
        error = '切换清晰度失败，请重试';
        ready = false;
      }
    } catch (_) {
      error = '切换清晰度失败，请重试';
      ready = false;
    } finally {
      switching = false;
      switchLabel = null;
      _notify();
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

  bool get isExiting => _exiting;

  bool get _inactive => _disposed || _exiting;

  int get activeDanmakuCount {
    final controller = _danmakuController;
    if (controller == null) return 0;
    return controller.scrollDanmaku.length + controller.staticDanmaku.length;
  }

  int get receivedDanmakuCount => _receivedDanmakuCount;

  Future<void> _ensurePlayer() async {
    if (_player != null) return;
    await PlayerEngine.ensureMediaKitReady();
    // The room may have been left while libmpv was loading. Creating the
    // Player now would orphan an mpv instance that `dispose()` has already
    // missed.
    if (_inactive) return;
    final player = Player(configuration: const PlayerConfiguration());
    _player = player;
    final controller = VideoController(player);
    _videoController = controller;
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
    if (_inactive) {
      _disposeAbandonedPlayer(player);
      return;
    }
    final native = player.platform;
    if (native is NativePlayer) {
      try {
        await native.command(['set', 'keep-open', 'yes']);
      } catch (error) {
        debugPrint('[live] keep-open failed: $error');
      }
    }
    await _applyDecoding();
    if (_inactive) {
      _disposeAbandonedPlayer(player);
      return;
    }
    _subscriptions.add(
      player.stream.position.listen((value) {
        if (value > Duration.zero) _lastProgressAt = DateTime.now();
      }),
    );
    _subscriptions.add(
      player.stream.completed.listen((value) {
        if (!value) return;
        if (!ready ||
            reconnecting ||
            switching ||
            _inactive ||
            streamEnded ||
            _userPaused ||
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
          _danmakuController?.resume();
        } else {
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
        debugPrint('[live] mpv error: $value');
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
      player.stream.videoParams.listen((params) {
        final width = params.w ?? 0;
        final height = params.h ?? 0;
        if (width <= 0 || height <= 0) return;
        _lastProgressAt = DateTime.now();
        _sourceWidth = width;
        _sourceHeight = height;
        _renderer?.update(
          enabled: shaderActive || rtxVsr,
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
        debugPrint(
          '[shader] live first frame ${width}x$height, re-applying chain',
        );
        unawaited(_applyShader());
      }),
    );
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
    reconnectFailed = false;
    reconnecting = true;
    reconnectAttempt = 0;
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

  Future<void> _attemptReconnect() async {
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
        _notify();
        return;
      }
      final previous = activeSource;
      _sources = _orderedSources(next.sources);
      info = next;
      if (_sources.isEmpty) {
        _retryOrFail();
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
        _notify();
        _recoveryTimer?.cancel();
        _recoveryTimer = Timer(const Duration(milliseconds: 1500), () {
          _recoveryTimer = null;
          if (_inactive) return;
          recoveryNotice = null;
          _notify();
        });
        if (!danmakuConnected) {
          _danmakuRetryAttempt = 0;
          _danmakuRetryTimer?.cancel();
          _danmakuRetryTimer = null;
          final reconnectRoomId = info?.roomId ?? room?.roomId;
          if (reconnectRoomId != null) {
            unawaited(_connectDanmaku(reconnectRoomId, _generation));
          }
        }
        unawaited(_applyShader());
        return;
      }
    } catch (reason) {
      debugPrint('[live] reconnect attempt $reconnectAttempt failed: $reason');
    }
    if (_inactive || !reconnecting) return;
    _retryOrFail();
  }

  void _retryOrFail() {
    if (reconnectAttempt >= 3) {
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

  void attachDanmakuController(DanmakuController<String> controller) {
    _danmakuController = controller;
    controller.updateOption(danmakuOption);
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
      final rawUid = await service.client.cookies.read('DedeUserID');
      if (_inactive ||
          generation != _generation ||
          connectId != _danmakuConnectId) {
        return;
      }
      final uid = int.tryParse(rawUid ?? '') ?? 0;
      debugPrint(
        '[live-danmaku] room=$roomId hosts=${info.hosts.length} '
        'uid=${uid > 0 ? 'logged-in' : 'anonymous'}',
      );
      client = LiveDanmakuClient(
        roomId: roomId,
        info: info,
        buvid: buvid,
        uid: uid,
        onMessage: (message) {
          if (!current()) return;
          if (message.uid > 0 && _blockedChatUids.contains(message.uid)) {
            return;
          }
          _receivedDanmakuCount++;
          chatMessages.add(message);
          chatRevision++;
          if (chatMessages.length > 120) chatMessages.removeAt(0);
          if (danmakuVisible) {
            if (_danmakuController == null) {
              if (_pendingDanmaku.length >= 200) _pendingDanmaku.removeAt(0);
              _pendingDanmaku.add(message);
            } else {
              _addDanmaku(message);
            }
          }
          _scheduleChatNotify();
        },
        onState: (connected) {
          if (!current()) return;
          danmakuConnected = connected;
          if (connected) {
            _danmakuRetryAttempt = 0;
            danmakuError = null;
            _danmakuRetryTimer?.cancel();
            _danmakuRetryTimer = null;
          } else {
            _scheduleDanmakuRetry(roomId, generation);
          }
          _notify();
        },
        onError: (message) {
          if (!current()) return;
          danmakuError = message;
          _scheduleDanmakuRetry(roomId, generation);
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
      _scheduleDanmakuRetry(roomId, generation);
      _notify();
    }
  }

  void _scheduleDanmakuRetry(int roomId, int generation) {
    if (_inactive ||
        generation != _generation ||
        _danmakuRetryTimer != null ||
        _danmakuRetryAttempt >= _reconnectBackoff.length) {
      return;
    }
    final delay = _reconnectBackoff[_danmakuRetryAttempt++];
    _danmakuRetryTimer = Timer(delay, () {
      _danmakuRetryTimer = null;
      if (_inactive || generation != _generation) return;
      unawaited(_connectDanmaku(roomId, generation));
    });
    debugPrint('[live-danmaku] retry scheduled in ${delay.inMilliseconds}ms');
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

  void _addDanmaku(LiveDanmakuMessage message) {
    final value = message.color;
    _danmakuController?.addDanmaku(
      DanmakuContentItem<String>(
        message.text,
        color: Color(0xFF000000 | value),
      ),
    );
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
    await _applyShader();
  }

  Future<void> setShaderTier(ShaderTier value) async {
    if (shaderTier == value) return;
    shaderTier = value;
    onShaderTierChanged?.call(value);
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
    await _applyShader();
  }

  void toggleDanmaku() {
    danmakuVisible = !danmakuVisible;
    if (danmakuVisible) {
      _danmakuController?.resume();
    } else {
      _danmakuController?.clear();
      _danmakuController?.pause();
    }
    _notify();
  }

  /// Sends a chat danmaku with a client-side one-second anti-spam window.
  ///
  /// Failed requests do not consume the window, so a risk-control rejection
  /// can be retried immediately after the user adjusts the text.
  Future<void> sendDanmaku(String text) async {
    final roomId = info?.roomId ?? room?.roomId;
    if (roomId == null || roomId <= 0) throw StateError('直播间尚未就绪');
    final value = text.trim();
    if (value.isEmpty) throw StateError('弹幕内容不能为空');
    if (value.runes.length > 20) throw StateError('直播弹幕不能超过 20 字');
    final now = DateTime.now();
    final last = _lastDanmakuSentAt;
    if (last != null) {
      final elapsed = now.difference(last);
      if (elapsed < const Duration(seconds: 1)) {
        final wait = (1000 - elapsed.inMilliseconds).clamp(1, 1000);
        throw StateError('发送太频繁，请 ${(wait / 1000).toStringAsFixed(1)} 秒后再试');
      }
    }
    _lastDanmakuSentAt = now;
    try {
      await service.sendDanmaku(roomId: roomId, message: value);
    } catch (_) {
      _lastDanmakuSentAt = last;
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
    final wasPlaying = player.state.playing;
    await player.playOrPause();
    _userPaused = wasPlaying;
    if (!_userPaused) _lastProgressAt = DateTime.now();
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
  void requestExit() {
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
    _hwdecProbeTimer?.cancel();
    _hwdecProbeTimer = null;
    final wait = _frameWait;
    if (wait != null && !wait.isCompleted) wait.complete(false);
    _frameWait = null;
    _volumeRamp++;
    _volumeRamping = false;
    _volumeFadingOut = true;
    final player = _player;
    if (player != null) {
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
    if (player == null || value == null || currentRoom == null) return;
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
    if (effective == UpscaleProfile.off &&
        !rtxVsr &&
        !PlayerEngine.shaderChainActive) {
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
      PlayerEngine.shaderChainActive = application.files.isNotEmpty;
      shaderLabel = application.plan.profile.label;
      _scheduleHwdecProbe(glslEnabled: application.files.isNotEmpty);
      debugPrint(
        '[shader] live applied ${application.plan.profile.name} '
        'tier=${application.plan.tier.name}',
      );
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
    if (!glslEnabled ||
        !hardwareDecoding ||
        _hwdecFallbackTried ||
        shaders.forceCopyHwdec) {
      return;
    }
    final generation = _generation;
    _hwdecProbeTimer = Timer(const Duration(milliseconds: 1500), () async {
      if (_inactive || generation != _generation) return;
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
          '[live-render] hwdec-current=$current interop=$interop '
          'dumb=$dumb',
        );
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
        upscaling: shaderActive,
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
    if (_chatNotifyTimer != null) return;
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
    _generation++;
    _chatNotifyTimer?.cancel();
    _chatNotifyTimer = null;
    chatRevisionNotifier.dispose();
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
    final player = _player;
    _player = null;
    _videoController = null;
    _renderer?.dispose();
    _renderer = null;
    if (player != null) unawaited(player.dispose());
    super.dispose();
  }

  void _disposeAbandonedPlayer(Player player) {
    if (identical(_player, player)) {
      _player = null;
      _videoController = null;
      _renderer?.dispose();
      _renderer = null;
    }
    unawaited(player.dispose());
  }
}
