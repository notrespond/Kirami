import 'dart:async';

import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/widgets/matte_popover.dart';
import '../../../core/widgets/pili_context_menu.dart';
import '../../../core/widgets/pili_loader.dart';
import '../../../core/widgets/pili_player_top_bar.dart';
import '../../../core/widgets/pili_popover_menu.dart';
import '../../../core/widgets/pili_stats_overlay.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/window_manager.dart';

import '../../../core/content/content_text.dart';
import '../../../core/player/player_engine.dart';
import '../../../core/player/player_hold_boost_controller.dart';
import '../../../core/player/player_volume_persistence.dart';
import '../../../core/player/quality_policy.dart';
import '../../../core/player/shader_service.dart';
import '../../../core/storage/player_volume_store.dart';
import '../../../core/window/desktop_window.dart';
import '../../../core/window/player_fullscreen_controller.dart';
import '../../../models/app_settings.dart';
import '../../../models/danmaku_comment.dart';
import '../../../models/playback_stream.dart' show QualityOption;
import '../../../models/shortcut_bindings.dart';
import '../../../providers/account_provider.dart';
import '../../../providers/app_providers.dart';
import '../../../providers/app_settings_provider.dart';
import '../../../providers/history_provider.dart';
import '../../../providers/player_providers.dart';
import '../../../providers/player_volume_provider.dart';
import '../../../providers/watched_episodes_provider.dart';
import '../../../ui/widgets/bili_network_image.dart';
import '../../../ui/widgets/kirami_chrome_fade.dart';

import 'package:bilipure/core/widgets/pili_toast.dart';

import '../../../ui/widgets/player_feedback.dart';
import '../../../ui/widgets/player_osd_overlay.dart';
import '../../../ui/widgets/player_speed_boost_badge.dart';
import '../../../ui/widgets/player_exit_scope.dart';
import '../../../ui/widgets/player_stage_overlays.dart';
import '../../../utils/first_frame_profiler.dart';
import '../../../utils/keyboard_focus.dart';
import '../danmaku/anime_danmaku_controller.dart';
import '../danmaku/anime_danmaku_service.dart';
import '../engine/anime_prefetch_policy.dart';
import '../engine/anime_source_fallback.dart';
import '../engine/webview_sniff_resolver.dart' show WebViewSniffResolver;
import 'anime_audio_menu.dart';
import 'anime_filter_chip.dart';
import 'anime_shader_menu.dart';
import 'anime_source_display.dart';
import 'anime_source_picker.dart';
import '../models/anime_item.dart';
import '../models/anime_source.dart';
import '../models/anime_stream_models.dart';
import '../models/anime_watch_keys.dart';
import '../models/anime_watch_progress.dart';
import '../models/pgc_models.dart';
import '../state/anime_playback_session.dart';
import '../state/anime_providers.dart';
import '../state/anime_source_health_provider.dart';

class AnimePlayerPage extends ConsumerStatefulWidget {
  const AnimePlayerPage({super.key, required this.request});

  final AnimePlaybackRequest request;

  @override
  ConsumerState<AnimePlayerPage> createState() => _AnimePlayerPageState();
}

class _AnimePlayerPageState extends ConsumerState<AnimePlayerPage>
    with WidgetsBindingObserver {
  late final AnimePlaybackSession _session;
  late final AnimeDanmakuController _danmaku;
  CancelToken? _danmakuCancel;
  Timer? _danmakuRetryTimer;
  String? _danmakuEpisodeUrl;
  bool _danmakuLoading = false;
  bool _danmakuFailed = false;
  int _danmakuRetryAttempts = 0;
  static const int _maxDanmakuRetries = 2;
  int _danmakuLoadId = 0;
  Duration _danmakuOffset = Duration.zero;
  final _centerFeedbackKey = GlobalKey<PlayerCenterPlaybackIndicatorState>();
  late final DesktopWindow _window;
  late final PlayerFullscreenController _fullscreenController;
  final _osd = PlayerOsdController();
  late final PlayerHoldBoostController _holdBoost;
  ListenerId? _windowListener;
  late final AnimeProgressController _progress;
  late final ImmersivePlayerController _immersive;
  Timer? _progressTimer;

  AnimeSource? _source;
  AnimeDetail? _detail;
  late AnimeSearchHit _currentHit;
  PgcSeason? _pgcSeason;
  PgcEpisode? _pgcEpisode;
  PgcPlaybackInfo? _pgcPlayback;
  bool _pgcOfficialActive = false;
  bool _pgcRestricted = false;
  int _switchToken = 0;
  String? _pendingSourceId;
  String? _pendingSourceLabel;
  String _pgcNotice = '';
  String _effectiveProgressKey = '';
  int _routeIndex = 0;
  int _episodeIndex = 0;
  AnimeEpisode? _currentEpisode;
  String? _playingEpisodeUrl;
  String? _loadError;
  String? _streamError;
  bool _loadingDetail = true;
  bool _resolving = false;
  bool _fallbackLoading = false;
  bool _fullscreen = false;
  bool _animateChrome = false;
  bool _completionHandled = false;
  CancelToken? _prefetchCancel;
  CancelToken? _streamCancel;
  CancelToken? _fallbackCancel;
  CancelToken? _earlyPrefetchCancel;
  bool _earlyPrefetchStarted = false;
  AnimeSource? _streamLoadSource;
  AnimeEpisode? _streamLoadEpisode;
  int _streamLoadRouteIndex = 0;
  int _streamLoadEpisodeIndex = 0;
  String? _streamLoadUrl;
  DateTime? _streamLoadStartedAt;
  bool _earlySniffRetryTried = false;
  bool _retryingEarlyStream = false;
  int _prefetchGeneration = 0;
  String? _prefetchedEpisodeUrl;
  DateTime? _prefetchedAt;
  DateTime? _prefetchFailedAt;
  bool _prefetchRefreshed = false;
  int _lastPrefetchCheckSecond = -1;
  String _status = '正在解析线路…';
  String _fallbackStatus = '正在查找其他番源…';
  String? _fallbackNotice;
  final Set<String> _fallbackTried = <String>{};
  int _failedRouteIndex = 0;
  int _failedEpisodeIndex = 0;
  int _failedRouteCount = 0;
  String _failedEpisodeTitle = '';
  AnimeSource? _failedSource;
  AnimeDetail? _failedDetail;
  AnimeSearchHit? _failedHit;
  bool _shaderMenuOpen = false;
  bool _audioMenuOpen = false;
  bool _statsVisible = false;
  bool _shaderEnabled = false;
  UpscaleProfile _shaderProfile = UpscaleProfile.anime4k;
  bool _shaderBusy = false;
  String? _shaderNotice;
  Timer? _shaderNoticeTimer;
  int _shaderApplyGeneration = 0;
  late final PlayerVolumePersistence _volumePersistence;
  String _activeVolumeKey = '';

  String _resolveVolumeKey() {
    final key = PlayerVolumeKeys.anime(
      _effectiveProgressKey,
      seasonId: widget.request.pgc?.seasonId ?? 0,
      title: _currentHit.title,
    );
    return key.isEmpty ? PlayerVolumeKeys.animeDefault : key;
  }
  final _playerStackKey = GlobalKey();
  final _stageKey = GlobalKey();
  final _controlBarKey = GlobalKey();
  final _shaderButtonKey = GlobalKey();
  double _shaderMenuLeft = 12;
  double _shaderMenuBottom = 80;
  final _audioButtonKey = GlobalKey();
  double _audioMenuLeft = 12;
  double _audioMenuBottom = 80;
  bool _showEpisodePanel = true;
  bool _sidebarBeforeFullscreen = true;
  bool _fullscreenSidebarOpen = false;
  bool _controlsVisible = true;
  Timer? _hideControlsTimer;
  bool _hoverTopBar = false;
  bool _hoverBottomBar = false;
  bool _isExiting = false;
  bool _isDisposed = false;
  bool _pgcFirstFrameMarked = false;
  final CancelToken _pageCancel = CancelToken();

  /// Hard liveness gate for every asynchronous continuation. `mounted` alone
  /// stays true during the 200 ms route exit animation, so it is not enough.
  bool get _isAlive => mounted && !_isExiting && !_isDisposed;

  String get _sourceLabel {
    final pending = _pendingSourceLabel;
    if (pending != null && pending.isNotEmpty) return pending;
    if (_pgcOfficialActive) return 'B站官源';
    return _source?.name ?? (widget.request.isPgc ? 'B站官源' : '');
  }

  bool get _isPgcMovie => widget.request.isPgc && _pgcSeason?.isMovie == true;

  String get _coverUrl {
    if (widget.request.coverUrl.isNotEmpty) return widget.request.coverUrl;
    return _pgcSeason?.coverUrl ?? widget.request.hit.coverUrl;
  }

  String get _displayTitle {
    final requested = widget.request.displayTitle;
    if (requested.isNotEmpty) return requested;
    final season = _pgcSeason?.title ?? '';
    return season.isNotEmpty ? season : widget.request.hit.title;
  }

  AppSettings _effectiveSettings(AppSettings settings) =>
      settings.copyWith(animeShaderEnabled: _shaderEnabled);

  @override
  void initState() {
    super.initState();
    _currentHit = widget.request.hit;
    _effectiveProgressKey = widget.request.progressKey.isNotEmpty
        ? widget.request.progressKey
        : widget.request.isPgc
        ? 'pgc:${widget.request.pgc!.seasonId}'
        : '';
    _window = ref.read(desktopWindowProvider);
    _progress = ref.read(animeProgressProvider.notifier);
    _immersive = ref.read(immersivePlayerProvider.notifier);
    _fullscreenController = PlayerFullscreenController(
      window: _window,
      onUiFullscreen: _applyFullscreenUi,
      themeBackground: () => mounted
          ? Theme.of(context).scaffoldBackgroundColor
          : const Color(0xFF0B0B0E),
    )..attach();
    _activeVolumeKey = _resolveVolumeKey();
    final settings = ref.read(appSettingsProvider);
    final initialVolume = ref.read(playerVolumesProvider.notifier).resolve(
      _activeVolumeKey,
      fallbackVolume: settings.playerVolume,
      fallbackMuted: settings.playerMuted,
    );
    _volumePersistence = PlayerVolumePersistence(
      (volume, muted) => ref
          .read(playerVolumesProvider.notifier)
          .setVolumeState(_activeVolumeKey, volume: volume, muted: muted),
    );
    _session = AnimePlaybackSession(
      httpClient: ref.read(animeHttpClientProvider),
    )..setInitialVolume(
        volume: initialVolume.volume,
        muted: initialVolume.muted,
      )
     ..audioNormalizationEnabled = settings.audioNormalizationEnabled
     ..audioNormalizationTarget = settings.audioNormalizationTarget
     ..addListener(_onSessionChanged);
    _session.onVolumeUserChanged = (volume, muted, immediate) {
      _volumePersistence.schedule(
        volume: volume,
        muted: muted,
        immediate: immediate,
      );
    };
    _session.onAudioNormalizationChanged = (value) {
      unawaited(
        ref
            .read(appSettingsProvider.notifier)
            .setAudioNormalizationEnabled(value),
      );
    };
    _session.onAudioNormalizationTargetChanged = (target) {
      unawaited(
        ref
            .read(appSettingsProvider.notifier)
            .setAudioNormalizationTarget(target),
      );
    };
    _danmaku = AnimeDanmakuController()
      ..applySettings(ref.read(appSettingsProvider))
      ..setVisible(ref.read(appSettingsProvider).animeDanmakuEnabled);
    _session.danmakuVisible = _danmaku.visible;
    _session.positionNotifier.addListener(_onPlaybackPosition);
    _session.rateNotifier.addListener(_onSessionRateChanged);
    _holdBoost = PlayerHoldBoostController(
      readRate: () => _session.rate,
      applyRate: _setPlaybackRate,
      onShortSeek: _seekForwardShort,
      canBoost: _canHoldBoost,
      keyMatcher: (key) =>
          ref.read(appSettingsProvider).shortcuts.isHoldBoostKey(key),
    );
    WidgetsBinding.instance.addObserver(this);
    FocusManager.instance.addListener(_onFocusChanged);
    if (_window.enabled) {
      _windowListener = _window.addWindowListener(_onWindowEvent);
    }
    // HardwareKeyboard's return value does not stop the focus tree; only the
    // early focus handler runs before Shortcuts/FocusTraversal.
    FocusManager.instance.addEarlyKeyEventHandler(_handleEarlyKey);
    HardwareKeyboard.instance.addHandler(_handleHardwareKey);
    // Do not let the shell search field keep keyboard focus: its editable
    // guard would swallow Esc and leave the player stuck.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) FocusManager.instance.primaryFocus?.unfocus();
    });
    _progressTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      _saveProgress();
    });
    unawaited(_loadDetail());
  }

  void _setPlaybackRate(double value) {
    final next = value.clamp(0.5, 3.0).toDouble();
    _danmaku.setRate(next);
    unawaited(_session.setRate(next));
  }

  void _onSessionRateChanged() {
    _danmaku.setRate(_session.rateNotifier.value);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _holdBoost.cancelAndRestore();
    }
  }

  void _onFocusChanged() {
    if (!mounted) return;
    if (isEditableTextFocused() ||
        !isPlayerRouteCurrent(context) ||
        isKeyboardFocusOutsideRoute(context)) {
      _holdBoost.cancelAndRestore();
    }
  }

  void _onWindowEvent(WindowEvent event) {
    if (event is WindowBlurredEvent ||
        event is WindowMinimizedEvent ||
        event is WindowClosedEvent) {
      _holdBoost.cancelAndRestore();
    }
  }

  bool _canHoldBoost() {
    if (!mounted || !_isAlive || _isDisposed || _isExiting) return false;
    if (_resolving || _streamError != null) return false;
    if (_session.completed || _session.loading || _session.isExiting) {
      return false;
    }
    if (!isPlayerRouteCurrent(context)) return false;
    if (isKeyboardFocusOutsideRoute(context)) return false;
    if (isEditableTextFocused()) return false;
    return true;
  }

  void _seekForwardShort() {
    unawaited(_session.seek(_session.position + const Duration(seconds: 5)));
  }

  @override
  void dispose() {
    _holdBoost.cancelAndRestore();
    _holdBoost.dispose();
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeListener(_onFocusChanged);
    final windowListener = _windowListener;
    if (windowListener != null) {
      _window.removeWindowListener(windowListener);
      _windowListener = null;
    }
    _isDisposed = true;
    _fullscreenController.dispose();
    _pageCancel.cancel('player_dispose');
    _volumePersistence.dispose();
    _cancelPrefetch();
    _cancelFallback('player_dispose');
    _streamCancel?.cancel('player_dispose');
    _streamCancel = null;
    WebViewSniffResolver.disposeIfIdle();
    // Progress is saved on the exit path (`_handleBack`) and by the 5 s timer.
    // Calling `_saveProgress()` here would mutate a Riverpod notifier during
    // widget disposal, which Riverpod rejects.
    unawaited(_progress.flush());
    _progressTimer?.cancel();
    _shaderNoticeTimer?.cancel();
    _shaderNoticeTimer = null;
    _hideControlsTimer?.cancel();
    _hideControlsTimer = null;
    FocusManager.instance.removeEarlyKeyEventHandler(_handleEarlyKey);
    HardwareKeyboard.instance.removeHandler(_handleHardwareKey);
    _danmakuRetryTimer?.cancel();
    _danmakuRetryTimer = null;
    _danmakuCancel?.cancel();
    _danmakuCancel = null;
    _session.positionNotifier.removeListener(_onPlaybackPosition);
    _session.rateNotifier.removeListener(_onSessionRateChanged);
    _danmaku.dispose();
    _session
      ..removeListener(_onSessionChanged)
      ..dispose();
    final immersive = _immersive;
    final wasFullscreen = _fullscreen;
    final wasExiting = _isExiting;
    if (!wasExiting && wasFullscreen) {
      // Unexpected teardown while fullscreen: Riverpod forbids notifier writes
      // during dispose, so reset the shared flag after this frame.
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => immersive.setValue(false),
      );
    }
    _osd.dispose();
    super.dispose();
  }

  void _onPlaybackPosition() {
    if (_isExiting || _isDisposed) return;
    _danmaku.advance(_session.positionNotifier.value);
    final second = _session.position.inSeconds;
    if (second != _lastPrefetchCheckSecond) {
      _lastPrefetchCheckSecond = second;
      _maybePrefetchNext();
      _maybeEarlyPrefetchNext();
    }
  }

  void _cancelPrefetch() {
    _prefetchGeneration++;
    _earlyPrefetchCancel?.cancel('episode changed');
    _earlyPrefetchCancel = null;
    _earlyPrefetchStarted = false;
    _prefetchCancel?.cancel('episode changed');
    _prefetchCancel = null;
    _prefetchedEpisodeUrl = null;
    _prefetchedAt = null;
    _prefetchFailedAt = null;
    _prefetchRefreshed = false;
    _lastPrefetchCheckSecond = -1;
  }

  /// Resolves the next episode's page and playlist after the current episode
  /// has passed 75% (or has under three minutes left). It never downloads a
  /// media segment and never changes the visible playback state.
  void _maybePrefetchNext() {
    if (!_isAlive) return;
    final detail = _detail;
    final source = _source;
    final next = _nextEpisode();
    if (detail == null || source == null || next == null) return;
    final duration = _session.effectiveDuration;
    final position = _session.position;
    if (duration <= Duration.zero) return;
    final remaining = duration - position;
    final episode = detail.routes[next.$1].episodes[next.$2];
    final now = DateTime.now();
    final isNewEpisode = _prefetchedEpisodeUrl != episode.url;
    final action = decideAnimePrefetch(
      position: position,
      duration: duration,
      isNewEpisode: isNewEpisode,
      refreshed: _prefetchRefreshed,
      prefetchedAt: _prefetchedAt,
      failedAt: _prefetchFailedAt,
      now: now,
      inFlight: _prefetchCancel != null,
      ready: _session.ready,
      completed: _session.completed,
      hasError: _session.error != null || _streamError != null,
      busy: _resolving || _fallbackLoading || _loadingDetail,
      hasNext: true,
    );
    if (action == AnimePrefetchAction.none) return;

    final fetchNew = action == AnimePrefetchAction.fetch;
    final generation = ++_prefetchGeneration;
    final token = _prefetchCancel = CancelToken();
    if (fetchNew) {
      _prefetchedEpisodeUrl = episode.url;
      _prefetchedAt = null;
      _prefetchRefreshed = false;
    }
    unawaited(() async {
      try {
        await ref
            .read(animeSourceParserProvider)
            .prefetchStream(source, episode, cancelToken: token)
            .timeout(const Duration(seconds: 30));
        if (!_isAlive || generation != _prefetchGeneration) return;
        _prefetchedAt = DateTime.now();
        _prefetchFailedAt = null;
        if (action == AnimePrefetchAction.refresh ||
            remaining <= const Duration(minutes: 3)) {
          _prefetchRefreshed = true;
        }
        debugPrint(
          '[anime] next episode prefetched ${episode.title} '
          '(${episode.url})',
        );
      } catch (error) {
        if (!token.isCancelled) {
          token.cancel('prefetch failed');
          debugPrint('[anime] next episode prefetch failed: $error');
        }
        if (!_isAlive || generation != _prefetchGeneration) return;
        _prefetchFailedAt = DateTime.now();
        if (fetchNew) {
          _prefetchedEpisodeUrl = null;
          _prefetchedAt = null;
        }
      } finally {
        if (generation == _prefetchGeneration) {
          _prefetchCancel = null;
        }
      }
    }());
  }

  /// Low-priority next-episode sniff after the current stream has played for
  /// 10 seconds. Any episode switch/foreground resolve cancels it.
  void _maybeEarlyPrefetchNext() {
    if (!_isAlive) return;
    if (_earlyPrefetchStarted ||
        !_session.ready ||
        !_session.playing ||
        _session.position < const Duration(seconds: 10)) {
      return;
    }
    if (!ref.read(appSettingsProvider).animeWebViewSniffEnabled) return;
    final source = _source;
    final detail = _detail;
    final next = _nextEpisode();
    if (source == null || detail == null || next == null) return;
    final episode = detail.routes[next.$1].episodes[next.$2];
    _earlyPrefetchStarted = true;
    final token = _earlyPrefetchCancel = CancelToken();
    unawaited(() async {
      try {
        await ref
            .read(animeSourceParserProvider)
            .prefetchStream(source, episode, cancelToken: token)
            .timeout(const Duration(seconds: 20));
        debugPrint('[anime] early prefetched next episode ${episode.title}');
      } catch (error) {
        if (!token.isCancelled) {
          debugPrint('[anime] early prefetch skipped: $error');
        }
      } finally {
        if (identical(_earlyPrefetchCancel, token)) {
          _earlyPrefetchCancel = null;
        }
      }
    }());
  }

  void _onSessionChanged() {
    if (!_isAlive) return;
    if (_session.completed || _resolving || _streamError != null) {
      _holdBoost.cancelAndRestore();
    }
    if (_session.firstFrameReady && !_pgcFirstFrameMarked) {
      _pgcFirstFrameMarked = true;
      FirstFrameProfiler.instance.mark(
        'pgc_first_frame',
        detail: 'pos=${_session.position.inMilliseconds}ms',
      );
    }
    if (_session.ready && _streamError != null) {
      _streamError = null;
    }
    _danmaku.setPlaying(_session.playing);
    _maybeRetryEarlyStreamFailure();
    if (!_session.playing) {
      _earlyPrefetchCancel?.cancel('paused');
      _earlyPrefetchCancel = null;
      _earlyPrefetchStarted = false;
    }
    _maybeLoadDanmaku();
    if (_session.completed && !_completionHandled) {
      _completionHandled = true;
      _saveProgress(completed: true);
      final next = _nextEpisode();
      if (next != null) {
        _osd.showMessage('即将播放下一集', Icons.skip_next_rounded);
        unawaited(_playEpisode(next.$1, next.$2));
      } else {
        _osd.showMessage('已看完本集', Icons.check_circle_outline_rounded);
      }
    }
    if (_fullscreen) {
      if (!_session.playing) {
        _hideControlsTimer?.cancel();
        _hideControlsTimer = null;
        _controlsVisible = true;
      } else if (_controlsVisible && _hideControlsTimer == null) {
        _scheduleControlsHide();
      }
    }
    setState(() {});
  }

  /// A sniffed CDN URL can be rejected by mpv after the resolver already
  /// returned it. If the first frame never arrives within five seconds, drop
  /// the cache entry, block that URL for this session and retry silently once.
  void _maybeRetryEarlyStreamFailure() {
    if (!_isAlive) return;
    if (_fallbackLoading || _resolving) return;
    if (_retryingEarlyStream || _earlySniffRetryTried) return;
    if (_session.error == null || _session.firstFrameReady) return;
    if (!ref.read(appSettingsProvider).animeWebViewSniffEnabled) return;
    final started = _streamLoadStartedAt;
    final url = _streamLoadUrl;
    final source = _streamLoadSource;
    final episode = _streamLoadEpisode;
    if (started == null || url == null || source == null || episode == null) {
      return;
    }
    if (DateTime.now().difference(started) > const Duration(seconds: 5)) {
      return;
    }
    _earlySniffRetryTried = true;
    unawaited(_retryEarlyStream());
  }

  Future<void> _retryEarlyStream() async {
    final url = _streamLoadUrl;
    final source = _streamLoadSource;
    final episode = _streamLoadEpisode;
    if (url == null || source == null || episode == null || !_isAlive) return;
    final parser = ref.read(animeSourceParserProvider);
    parser.blockStreamUrl(url);
    parser.invalidateStream(source, episode);
    setState(() {
      _streamError = null;
      _session.error = null;
      _resolving = true;
      _status = '直链被拒绝，正在重新嗅探…';
    });
    _retryingEarlyStream = true;
    try {
      await _playEpisode(
        _streamLoadRouteIndex,
        _streamLoadEpisodeIndex,
        initialPosition: _session.position,
        force: true,
        sourceOverride: source,
        detailOverride: _detail,
        hitOverride: _currentHit,
      );
    } finally {
      _retryingEarlyStream = false;
    }
  }

  Color _shaderAccent(BuildContext context) =>
      _episodePanelTheme(context).colorScheme.primary;

  void _updateShaderAnchor({bool notify = false}) {
    final button =
        _shaderButtonKey.currentContext?.findRenderObject() as RenderBox?;
    final stack =
        _playerStackKey.currentContext?.findRenderObject() as RenderBox?;
    final bar = _controlBarKey.currentContext?.findRenderObject() as RenderBox?;
    if (button == null || stack == null) return;
    final buttonTopLeft = button.localToGlobal(Offset.zero, ancestor: stack);
    final barTopLeft = bar?.localToGlobal(Offset.zero, ancestor: stack);
    final rightInset = _fullscreen && _fullscreenSidebarOpen ? 300.0 : 0.0;
    final videoRight =
        (bar == null ? stack.size.width : barTopLeft!.dx + bar.size.width) -
        rightInset;
    const panelWidth = AnimeShaderMenu.menuWidth;
    final desiredLeft =
        buttonTopLeft.dx + button.size.width / 2 - panelWidth / 2;
    final minLeft = 12.0;
    final maxLeft = videoRight - panelWidth - 12;
    final effectiveMax = maxLeft < minLeft ? minLeft : maxLeft;
    final rawLeft = desiredLeft < minLeft
        ? minLeft
        : desiredLeft > effectiveMax
        ? effectiveMax
        : desiredLeft;
    final rawBottom = stack.size.height - buttonTopLeft.dy + 8;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final stackOrigin = stack.localToGlobal(Offset.zero);
    final left =
        snapPopoverCoordinate(stackOrigin.dx + rawLeft, dpr) - stackOrigin.dx;
    final snappedBottomGlobal = snapPopoverCoordinate(
      stackOrigin.dy + stack.size.height - rawBottom,
      dpr,
    );
    final bottom = (stackOrigin.dy + stack.size.height) - snappedBottomGlobal;
    final changed =
        (left - _shaderMenuLeft).abs() > 0.5 ||
        (bottom - _shaderMenuBottom).abs() > 0.5;
    _shaderMenuLeft = left;
    _shaderMenuBottom = bottom;
    if (notify && changed && mounted) setState(() {});
  }

  void _toggleShaderMenu() {
    if (_shaderBusy) return;
    if (_shaderMenuOpen) {
      _closeShaderMenu();
      return;
    }
    _closeAudioMenu();
    _updateShaderAnchor();
    setState(() => _shaderMenuOpen = true);
    _showControlsTemporarily();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _shaderMenuOpen) _updateShaderAnchor(notify: true);
    });
  }

  void _closeShaderMenu() {
    if (!_shaderMenuOpen) return;
    setState(() => _shaderMenuOpen = false);
    _scheduleControlsHide();
  }

  void _updateAudioAnchor({bool notify = false}) {
    final button =
        _audioButtonKey.currentContext?.findRenderObject() as RenderBox?;
    final stack =
        _playerStackKey.currentContext?.findRenderObject() as RenderBox?;
    final bar = _controlBarKey.currentContext?.findRenderObject() as RenderBox?;
    if (stack == null || (button == null && bar == null)) return;
    final anchor = button ?? bar!;
    final anchorTopLeft = anchor.localToGlobal(Offset.zero, ancestor: stack);
    final barTopLeft = bar?.localToGlobal(Offset.zero, ancestor: stack);
    final rightInset = _fullscreen && _fullscreenSidebarOpen ? 300.0 : 0.0;
    final videoRight =
        (bar == null ? stack.size.width : barTopLeft!.dx + bar.size.width) -
        rightInset;
    const panelWidth = 236.0;
    final desiredLeft =
        button != null
        ? anchorTopLeft.dx + anchor.size.width / 2 - panelWidth / 2
        : videoRight - panelWidth - 12;
    const minLeft = 12.0;
    final maxLeft = videoRight - panelWidth - 12;
    final effectiveMax = maxLeft < minLeft ? minLeft : maxLeft;
    final left = desiredLeft < minLeft
        ? minLeft
        : desiredLeft > effectiveMax
        ? effectiveMax
        : desiredLeft;
    final bottom = stack.size.height - anchorTopLeft.dy + 8;
    final changed =
        (left - _audioMenuLeft).abs() > 0.5 ||
        (bottom - _audioMenuBottom).abs() > 0.5;
    _audioMenuLeft = left;
    _audioMenuBottom = bottom;
    if (notify && changed && mounted) setState(() {});
  }

  void _toggleAudioMenu() {
    if (_audioMenuOpen) {
      _closeAudioMenu();
      return;
    }
    if (_shaderMenuOpen) _closeShaderMenu();
    _updateAudioAnchor();
    setState(() => _audioMenuOpen = true);
    _showControlsTemporarily();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _audioMenuOpen) _updateAudioAnchor(notify: true);
    });
  }

  void _closeAudioMenu() {
    if (!_audioMenuOpen) return;
    setState(() => _audioMenuOpen = false);
    _scheduleControlsHide();
  }

  String _audioStatusLabel(bool dynamicsSupported) {
    if (!_session.audioNormalizationEnabled) return '已关闭';
    if (!dynamicsSupported) return '滤镜不可用';
    return _session.currentLoudnessGain.statusLabel(
      enabled: true,
      dynamicsSupported: true,
      dynamicFilterActive: _session.audioDynamicsFilterActive,
    );
  }

  void _toggleEpisodePanel(bool wide, {bool fullscreen = false}) {
    if (fullscreen) {
      setState(() => _fullscreenSidebarOpen = !_fullscreenSidebarOpen);
      _showControlsTemporarily();
      return;
    }
    if (wide) {
      setState(() => _showEpisodePanel = !_showEpisodePanel);
      return;
    }
    final detail = _detail;
    if (detail != null) _showEpisodeSheet(detail);
  }

  void _closeFullscreenSidebar() {
    if (!_fullscreenSidebarOpen) return;
    setState(() => _fullscreenSidebarOpen = false);
    _showControlsTemporarily();
  }

  bool _stale(int token) => !_isAlive || token != _switchToken;

  void _cancelFallback([String reason = 'fallback_cancelled']) {
    _fallbackCancel?.cancel(reason);
    _fallbackCancel = null;
  }

  CancelToken _newFallbackCancel([String reason = 'fallback_replaced']) {
    _cancelFallback(reason);
    final token = CancelToken();
    if (_pageCancel.isCancelled) {
      token.cancel('page_exit');
    } else {
      _pageCancel.whenCancel.then((_) {
        if (!token.isCancelled) token.cancel('page_exit');
      });
    }
    _fallbackCancel = token;
    return token;
  }

  void _clearEarlyRetryTracking() {
    _streamLoadSource = null;
    _streamLoadEpisode = null;
    _streamLoadUrl = null;
    _streamLoadStartedAt = null;
  }

  void _abortActiveResolveAndLoad({
    required String reason,
    required bool stopPlayer,
  }) {
    _streamCancel?.cancel(reason);
    _streamCancel = null;
    _cancelPrefetch();
    _clearEarlyRetryTracking();
    _session.cancelLoad(stopPlayer: stopPlayer);
  }

  Duration _switchResumePosition() {
    final position = _session.position;
    if (position <= const Duration(seconds: 3)) return Duration.zero;
    final duration = _session.effectiveDuration;
    if (duration > Duration.zero &&
        duration - position < const Duration(seconds: 10)) {
      return Duration.zero;
    }
    return position;
  }

  void _showSwitchFailure(String message, {required VoidCallback onNext}) {
    if (!_isAlive) return;
    PiliToast.show(
      context,
      message,
      kind: PiliToastKind.error,
      action: PiliToastAction(label: '切换下一源', onPressed: onNext),
    );
  }

  void _showControlsTemporarily() {
    if (!_fullscreen) return;
    _hideControlsTimer?.cancel();
    _hideControlsTimer = null;
    if (!_controlsVisible && mounted) {
      setState(() => _controlsVisible = true);
    }
    _scheduleControlsHide();
  }

  bool get _controlsBlocked =>
      !_session.playing ||
      _shaderMenuOpen ||
      _audioMenuOpen ||
      _fullscreenSidebarOpen ||
      _resolving ||
      _fallbackLoading ||
      _streamError != null ||
      _session.error != null ||
      _hoverTopBar ||
      _hoverBottomBar;

  void _scheduleControlsHide() {
    _hideControlsTimer?.cancel();
    _hideControlsTimer = null;
    if (!_fullscreen || !mounted) return;
    if (_controlsBlocked) return;
    _hideControlsTimer = Timer(const Duration(milliseconds: 2500), () {
      if (!mounted || !_fullscreen) return;
      _hideControlsTimer = null;
      if (_controlsBlocked) {
        _scheduleControlsHide();
        return;
      }
      if (_controlsVisible) setState(() => _controlsVisible = false);
    });
  }

  Future<void> _handleBack() async {
    if (_fullscreen) {
      await _fullscreenController.exit();
      return;
    }
    if (_isExiting || !mounted) return;
    _holdBoost.cancelAndRestore();
    _isExiting = true;
    // Irreversible lock first: cancel every in-flight request/prefetch and
    // silence mpv synchronously. The session flag rejects any later play()
    // that was already queued in the async start chain.
    _pageCancel.cancel('player_exit');
    _cancelPrefetch();
    _cancelFallback('player_exit');
    _streamCancel?.cancel('player_exit');
    _streamCancel = null;
    WebViewSniffResolver.disposeIfIdle();
    _danmakuRetryTimer?.cancel();
    _danmakuRetryTimer = null;
    _danmakuCancel?.cancel('player_exit');
    _danmakuCancel = null;
    _danmakuLoadId++;
    _danmakuLoading = false;
    _progressTimer?.cancel();
    _progressTimer = null;
    _hideControlsTimer?.cancel();
    _hideControlsTimer = null;
    _shaderNoticeTimer?.cancel();
    _shaderNoticeTimer = null;
    // Flush a debounced volume change, then lock the session and mute/pause the
    // underlying mpv in the same turn; never await the acknowledgement so a
    // stuck command cannot block the route exit.
    unawaited(_volumePersistence.flush());
    _session.requestExit();
    // Persist progress before leaving so the detail page shows the new time.
    // Progress is advisory: an exception here must not block the exit.
    try {
      _saveProgress();
    } catch (error) {
      debugPrint('[anime] exit progress save failed: $error');
    }
    if (!mounted) return;
    popPlayerRoute(context);
  }

  Future<void> _setAnimeShaderTier(ShaderTier? tier) async {
    setState(() {
      _shaderEnabled = tier != null;
    });
    _session.tierExplicit = tier != null;
    try {
      // The enabled state is session-local by design. Persist only the tier
      // preference, keeping the stored enabled flag off for the next entry.
      await ref
          .read(appSettingsProvider.notifier)
          .setAnimeShader(enabled: false, tier: tier);
    } catch (error) {
      if (mounted) _showShaderNotice('超分设置保存失败');
    }
    if (mounted) {
      await _applyShaderFromSettings(ref.read(appSettingsProvider));
    }
  }

  Future<void> _setAnimeShaderProfile(UpscaleProfile profile) async {
    if (profile == _shaderProfile && _shaderEnabled) return;
    setState(() {
      _shaderProfile = profile;
      _shaderEnabled = true;
    });
    await _applyShaderFromSettings(ref.read(appSettingsProvider));
  }

  Future<void> _setForceUpscale(bool value) async {
    try {
      await ref.read(appSettingsProvider.notifier).setForceUpscale(value);
    } catch (error) {
      if (mounted) _showShaderNotice('超分设置保存失败');
      return;
    }
    if (mounted) {
      await _applyShaderFromSettings(ref.read(appSettingsProvider));
    }
  }

  Future<void> _applyShaderFromSettings(AppSettings settings) async {
    if (!mounted) return;
    final generation = ++_shaderApplyGeneration;
    setState(() => _shaderBusy = true);
    _session.shaderProfile = _shaderProfile;
    final applied = await _session.applySettings(_effectiveSettings(settings));
    if (!mounted || generation != _shaderApplyGeneration) return;
    setState(() => _shaderBusy = false);
    _showShaderNotice(
      applied
          ? (_session.shaderNotice ?? _shaderNoticeText(settings))
          : '超分切换失败',
    );
  }

  String _shaderNoticeText(AppSettings settings) {
    if (!_shaderEnabled) return '画质增强已关闭';
    final label = _shaderProfile == UpscaleProfile.videoFsr
        ? 'FSR + CAS'
        : 'Anime4K';
    return '$label · ${settings.animeShaderTier.label}';
  }

  void _showShaderNotice(String text) {
    _shaderNoticeTimer?.cancel();
    if (!mounted) return;
    setState(() => _shaderNotice = text);
    _shaderNoticeTimer = Timer(const Duration(milliseconds: 2200), () {
      if (!mounted) return;
      setState(() => _shaderNotice = null);
    });
  }

  void _toggleStats() {
    if (!mounted) return;
    setState(() => _statsVisible = !_statsVisible);
  }

  String _statsPipelineLabel() {
    if (_session.biliStream != null) return 'B 站官源';
    if (_session.adFilterActive) return '127.0.0.1 内存环回';
    return '番源直连';
  }

  String _statsShaderLabel(AppSettings settings) {
    if (settings.rtxVsr) return 'RTX VSR';
    if (!_shaderEnabled) return '原画关闭';
    return '${_shaderProfile.label} · ${settings.animeShaderTier.label}'
        '${settings.forceUpscale ? ' · 强制超分' : ''}';
  }

  PiliStatsMetadata _statsMetadata() {
    final settings = ref.read(appSettingsProvider);
    final episode = _currentEpisode;
    final loopback = _session.adFilterActive;
    final cache = loopback
        ? ref.read(animeSourceParserProvider).playlistCache
        : null;
    return PiliStatsMetadata(
      pipelineLabel: _statsPipelineLabel(),
      mediaLabel: '$_sourceLabel · ${episode?.title ?? '--'}',
      viewportWidth: _session.viewportPhysicalSize.width.round(),
      viewportHeight: _session.viewportPhysicalSize.height.round(),
      copyLink: _session.currentStreamUrl,
      streamUrl: _session.currentStreamUrl,
      streamInfo: <String>[
        if (_sourceLabel.isNotEmpty) _sourceLabel,
        if (episode != null) episode.title,
        if (_session.biliStream != null) 'qn=${_session.biliStream!.quality}',
        if (_session.currentStreamUrl.isNotEmpty) _session.currentStreamUrl,
        _statsShaderLabel(settings),
      ].join(' · '),
      shaderLabel: _statsShaderLabel(settings),
      activeDanmaku: _danmaku.activeCount,
      totalDanmaku: _danmaku.count,
      danmakuVisible: _session.danmakuVisible,
      danmakuOffset: _danmaku.offset,
      loopbackUsedBytes: cache?.bytes,
      loopbackLimitBytes: loopback ? 8 * 1024 * 1024 : null,
    );
  }

  Future<void> _showCanvasMenu(TapDownDetails details) async {
    final streamInfo = _statsMetadata().streamInfo;
    final link = _session.currentStreamUrl;
    final selected = await showPiliContextMenu<String>(
      context: context,
      globalPosition: details.globalPosition,
      items: [
        PiliPopoverMenuItem(
          value: 'link',
          label: '复制播放地址',
          icon: Icons.link_rounded,
          enabled: link.isNotEmpty,
        ),
        PiliPopoverMenuItem(
          value: 'stream',
          label: '复制流信息',
          icon: Icons.stream_rounded,
          enabled: streamInfo.isNotEmpty,
        ),
        PiliPopoverMenuItem(
          value: 'stats',
          label: '详细统计信息',
          icon: Icons.monitor_heart_outlined,
          selected: _statsVisible,
        ),
      ],
    );
    if (!mounted || selected == null) return;
    if (selected == 'link' && link.isNotEmpty) {
      await Clipboard.setData(ClipboardData(text: link));
      if (mounted) PiliToast.show(context, '播放地址已复制');
    } else if (selected == 'stream' && streamInfo.isNotEmpty) {
      await Clipboard.setData(ClipboardData(text: streamInfo));
      if (mounted) PiliToast.show(context, '流信息已复制');
    } else if (selected == 'stats') {
      _toggleStats();
    }
  }

  Future<void> _loadDetail() async {
    if (widget.request.pgc != null) {
      await _loadPgcDetail();
      return;
    }
    if (!_isAlive) return;
    try {
      final state = await ref.read(animeSourcesProvider.future);
      if (!_isAlive) return;
      final parser = ref.read(animeSourceParserProvider);
      final candidates = [
        widget.request.hit,
        ...widget.request.alternateHits,
      ];
      Object? lastError;
      (AnimeSource, AnimeDetail)? resolved;
      for (final hit in candidates) {
        if (!_isAlive) return;
        AnimeSource? source;
        for (final item in state.sources) {
          if (item.id == hit.sourceId) {
            source = item;
            break;
          }
        }
        if (source == null || !state.isEnabled(source.id)) continue;
        try {
          final detail = await parser.detail(
            source,
            hit,
            cancelToken: _pageCancel,
          );
          if (!_isAlive) return;
          resolved = (source, detail);
          break;
        } catch (error) {
          lastError = error;
        }
      }
      if (!_isAlive) return;
      if (resolved == null) {
        if (_fullscreen) _exitFullscreen();
        setState(() {
          _loadingDetail = false;
          _loadError = lastError == null
              ? '该源已不存在或已停用，请重新选择番源'
              : '$lastError';
        });
        return;
      }
      final (source, detail) = resolved;
      final selection = _initialSelection(detail);
      setState(() {
        _source = source;
        _detail = detail;
        _routeIndex = selection.$1;
        _episodeIndex = selection.$2;
        _loadingDetail = false;
        _loadError = null;
      });
      await _playEpisode(
        selection.$1,
        selection.$2,
        initialPosition: Duration(milliseconds: widget.request.startPositionMs),
      );
    } catch (error) {
      if (!_isAlive) return;
      if (_fullscreen) _exitFullscreen();
      setState(() {
        _loadingDetail = false;
        _loadError = '$error';
      });
    }
  }

  Future<void> _loadPgcDetail() async {
    final pgc = widget.request.pgc!;
    if (!_isAlive) return;
    final profiler = FirstFrameProfiler.instance;
    profiler.mark('pgc_detail_load_start', detail: 'season=${pgc.seasonId}');
    try {
      final adapter = await ref.read(piliBiliPgcAdapterProvider.future);
      if (!_isAlive) return;
      profiler.mark('pgc_adapter_ready');
      final season = pgc.seasonId > 0
          ? await adapter.fetchSeason(pgc.seasonId, cancelToken: _pageCancel)
          : await adapter.fetchSeasonByEpisode(
              pgc.epId,
              cancelToken: _pageCancel,
            );
      if (!_isAlive) return;
      profiler.mark(
        'pgc_season_ready',
        detail: 'episodes=${season.episodes.length}',
      );
      _effectiveProgressKey = 'pgc:${season.seasonId}';
      final record = _pgcRecord(season.seasonId);
      final cloudProgress = season.progress;
      final historyEntry = ref
          .read(historyProvider.notifier)
          .findEntry(seasonId: season.seasonId);
      var episode = pgc.epId > 0 ? season.episodeById(pgc.epId) : null;
      if (episode?.isExtra == true) episode = null;
      if (episode == null) {
        final cloudEpId = cloudProgress?.lastEpId ?? 0;
        final historyIsNewer =
            historyEntry != null &&
            (record == null || historyEntry.updatedAt.isAfter(record.updatedAt));
        if (historyIsNewer) {
          episode = (cloudEpId > 0 ? season.episodeById(cloudEpId) : null) ??
              (historyEntry.epId > 0
                  ? season.episodeById(historyEntry.epId)
                  : null);
        }
        episode ??= record == null ? null : _pgcEpisodeFromRecord(season, record);
        if (episode == null && cloudEpId > 0) {
          episode = season.episodeById(cloudEpId);
        }
        episode ??= season.firstEpisode;
      }
      if (episode == null) {
        throw const PgcPlaybackException(-1, '该季没有可播放的正片');
      }
      final selected = episode;
      Duration start = Duration.zero;
      var autoResumed = false;
      if (pgc.epId > 0 && pgc.startPositionMs > 0) {
        start = Duration(milliseconds: pgc.startPositionMs);
        autoResumed = start >= const Duration(seconds: 3);
      } else {
        final localStart =
            record != null &&
                record.episodeUrl == selected.playbackUrl &&
                !record.completed
            ? Duration(milliseconds: record.positionMs)
            : Duration.zero;
        final cloudStart =
            cloudProgress != null &&
                cloudProgress.lastEpId == selected.epId &&
                cloudProgress.lastTimeSeconds > 0
            ? Duration(seconds: cloudProgress.lastTimeSeconds)
            : (historyEntry != null &&
                      historyEntry.epId == selected.epId &&
                      !historyEntry.completed
                  ? historyEntry.position
                  : Duration.zero);
        final preferCloud =
            cloudStart > Duration.zero &&
            (localStart <= Duration.zero ||
                (historyEntry != null &&
                    record != null &&
                    historyEntry.updatedAt.isAfter(record.updatedAt)) ||
                (record == null));
        final candidate = preferCloud ? cloudStart : localStart;
        if (candidate >= const Duration(seconds: 3) &&
            (selected.duration <= Duration.zero ||
                candidate < selected.duration - const Duration(seconds: 2))) {
          start = candidate;
          autoResumed = true;
        }
      }
      setState(() {
        _pgcSeason = season;
        _pgcEpisode = selected;
        _shaderProfile = season.isAnimeLike
            ? UpscaleProfile.anime4k
            : UpscaleProfile.videoFsr;
        _detail = _officialPgcDetail(season, selected);
        _routeIndex = 0;
        _episodeIndex = selected.index;
        _currentEpisode = _detail!.routes.first.episodes[selected.index];
        _loadingDetail = false;
        _loadError = null;
      });
      if (!_isAlive) return;
      profiler.mark('pgc_episode_ready', detail: 'ep=${selected.epId}');
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_isAlive) profiler.mark('pgc_full_ui_painted');
      });
      await _playPgcEpisode(
        selected,
        initialPosition: start,
        autoResumed: autoResumed,
      );
    } catch (error) {
      if (!_isAlive) return;
      if (_fullscreen) _exitFullscreen();
      setState(() {
        _loadingDetail = false;
        _loadError = '$error';
      });
    }
  }

  AnimeWatchProgress? _pgcRecord(int seasonId) {
    final records =
        ref.read(animeProgressProvider).asData?.value ??
        const <AnimeWatchProgress>[];
    for (final record in records) {
      if (record.key == 'pgc:$seasonId') return record;
    }
    return null;
  }

  PgcEpisode? _pgcEpisodeFromRecord(
    PgcSeason season,
    AnimeWatchProgress record,
  ) {
    final prefix = 'pgc:ep:';
    if (record.episodeUrl.startsWith(prefix)) {
      final epId = int.tryParse(record.episodeUrl.substring(prefix.length));
      if (epId != null && epId > 0) return season.episodeById(epId);
    }
    if (record.episodeIndex >= 0 &&
        record.episodeIndex < season.episodes.length) {
      return season.episodes[record.episodeIndex];
    }
    return null;
  }

  AnimeDetail _officialPgcDetail(PgcSeason season, PgcEpisode current) {
    return AnimeDetail(
      title: season.title,
      detailUrl: 'https://www.bilibili.com/bangumi/play/ss${season.seasonId}',
      coverUrl: season.coverUrl,
      routes: [
        AnimeRoute(
          name: 'B站官源',
          episodes: [
            for (final episode in season.episodes)
              AnimeEpisode(
                title: episode.displayTitle,
                url: episode.playbackUrl,
                index: episode.index,
              ),
          ],
        ),
      ],
    );
  }

  Future<void> _playPgcEpisode(
    PgcEpisode episode, {
    Duration initialPosition = Duration.zero,
    bool force = false,
    bool autoResumed = false,
  }) async {
    if (!_isAlive) return;
    final season = _pgcSeason;
    if (season == null) return;
    if (!force && _playingEpisodeUrl == episode.playbackUrl && _session.ready) {
      return;
    }
    _holdBoost.cancelAndRestore();
    _cancelFallback('play_pgc');
    _streamCancel?.cancel('play_pgc');
    _streamCancel = null;
    final token = ++_switchToken;
    final switchingEpisode = _pgcEpisode?.epId != episode.epId;
    final announceResume =
        _playingEpisodeUrl != null &&
        initialPosition > const Duration(seconds: 3);
    _saveProgress();
    _danmakuRetryTimer?.cancel();
    _danmakuRetryTimer = null;
    _danmakuCancel?.cancel();
    _danmakuCancel = null;
    _danmakuLoadId++;
    _danmakuLoading = false;
    _danmakuFailed = false;
    _danmakuRetryAttempts = 0;
    _danmakuEpisodeUrl = null;
    if (switchingEpisode) {
      _danmakuOffset = Duration.zero;
      _danmaku.setOffset(Duration.zero);
    }
    _danmaku.clear();
    setState(() {
      _pgcEpisode = episode;
      _pgcFirstFrameMarked = false;
      _routeIndex = 0;
      _episodeIndex = episode.index;
      _detail = _officialPgcDetail(season, episode);
      _currentEpisode = _detail!.routes.first.episodes[episode.index];
      _source = null;
      _pgcOfficialActive = false;
      _pendingSourceId = 'bili_pgc';
      _pendingSourceLabel = 'B站官源';
      _pgcNotice = '';
      _fallbackLoading = false;
      _resolving = true;
      _streamError = null;
      _fallbackNotice = null;
      _status = '正在切换至 ${episode.displayTitle}…';
    });
    _showControlsTemporarily();
    unawaited(_session.pauseForSwitch());
    final settings = _effectiveSettings(ref.read(appSettingsProvider));
    _session.shaderProfile = _shaderProfile;
    final qn = _pgcInitialQn(settings);
    final profiler = FirstFrameProfiler.instance;
    profiler.mark('pgc_playurl_request', detail: 'ep=${episode.epId} qn=$qn');
    try {
      final service = await ref.read(biliPgcPlaybackServiceProvider.future);
      if (_stale(token)) return;
      final info = await service.fetchPlayUrl(
        epId: episode.epId,
        qn: qn,
        cancelToken: _pageCancel,
      );
      if (_stale(token)) return;
      profiler.mark(
        'pgc_playurl_ready',
        detail: 'qn=${info.actualQn} preview=${info.isPreview}',
      );
      _pgcPlayback = info;
      if (!info.playable) {
        if (!_isAlive) return;
        setState(() => _resolving = false);
        await _fallbackFromPgc(
          episode,
          initialPosition,
          _pgcRestrictionText(info),
        );
        return;
      }
      final stream = info.stream;
      if (stream != null) {
        final videoUrl =
            (stream.videoFor(stream.quality) ?? stream.bestVideo).preferredUrl;
        final headers = await service.streamHeaders(Uri.parse(videoUrl));
        if (_stale(token)) return;
        profiler.mark('pgc_stream_headers_ready');
        setState(() => _status = '正在切换至 B 站官源 · ${episode.displayTitle}');
        profiler.mark('pgc_load_start');
        await _session
            .loadBiliDash(
              stream,
              headers: headers,
              settings: settings,
              startAt: initialPosition,
              knownDuration: info.duration,
            )
            .timeout(const Duration(seconds: 30));
        profiler.mark('pgc_load_returned');
      } else {
        final url = info.durlUrls.first;
        final headers = await service.streamHeaders(Uri.parse(url));
        if (_stale(token)) return;
        await _session
            .load(
              AnimeResolvedStream(
                url: url,
                kind: AnimeStreamKind.unknown,
                headers: headers,
                knownDuration: info.duration,
              ),
              startAt: initialPosition,
              settings: settings,
            )
            .timeout(const Duration(seconds: 30));
      }
      if (_stale(token)) return;
      if (_session.error != null) {
        setState(() {
          _resolving = false;
          _pendingSourceId = null;
          _pendingSourceLabel = null;
        });
        await _fallbackFromPgc(episode, initialPosition, _session.error!);
        return;
      }
      setState(() {
        _pgcOfficialActive = true;
        _pgcRestricted = false;
        _pendingSourceId = null;
        _pendingSourceLabel = null;
        _resolving = false;
        _loadingDetail = false;
        _streamError = null;
        _playingEpisodeUrl = episode.playbackUrl;
        _status = 'B 站官源 · ${episode.displayTitle}';
      });
      profiler.mark('pgc_ui_active');
      if (announceResume && mounted) {
        PiliToast.show(
          context,
          '已切换至「B站官源」 · 续播 '
          '${formatSeconds(initialPosition.inSeconds)}',
          kind: PiliToastKind.success,
        );
      } else if (mounted &&
          autoResumed &&
          initialPosition >= const Duration(seconds: 3)) {
        PiliToast.show(
          context,
          '已续播至 ${formatSeconds(initialPosition.inSeconds)}',
          kind: PiliToastKind.info,
          icon: Icons.history_rounded,
        );
      }
      _maybeLoadDanmaku();
      _saveProgress();
      final actualQn = _pgcPlayback?.actualQn ?? 0;
      if (actualQn > 0) {
        unawaited(
          ref
              .read(appSettingsProvider.notifier)
              .setLastVideoQualityQn(actualQn),
        );
      }
    } on PgcPlaybackException catch (error) {
      if (_stale(token)) return;
      setState(() {
        _resolving = false;
        _pendingSourceId = null;
        _pendingSourceLabel = null;
      });
      final reason = error.isRegionRestricted ? '该集在当前地区不可观看' : error.message;
      await _fallbackFromPgc(episode, initialPosition, reason);
    } catch (error) {
      if (_stale(token)) return;
      if (error is TimeoutException) {
        _session.cancelLoad(stopPlayer: true);
      }
      setState(() {
        _resolving = false;
        _pendingSourceId = null;
        _pendingSourceLabel = null;
      });
      await _fallbackFromPgc(
        episode,
        initialPosition,
        error is TimeoutException ? 'B 站官源加载超时' : '$error',
      );
    }
  }

  Future<void> _switchPgcQuality(int qn) async {
    if (!_isAlive) return;
    final episode = _pgcEpisode;
    final current = _pgcPlayback;
    if (episode == null || current == null) return;
    if (qn == current.actualQn) return;
    final position = _session.position;
    final wasPlaying = _session.playing;
    final token = ++_switchToken;
    final settings = _effectiveSettings(ref.read(appSettingsProvider));
    _session.shaderProfile = _shaderProfile;
    setState(() {
      _resolving = true;
      _pendingSourceId = 'bili_pgc';
      _pendingSourceLabel = 'B站官源';
      _status = '正在切换清晰度…';
    });
    unawaited(_session.pauseForSwitch());
    try {
      final service = await ref.read(biliPgcPlaybackServiceProvider.future);
      final info = await service.fetchPlayUrl(
        epId: episode.epId,
        qn: qn,
        cancelToken: _pageCancel,
      );
      if (_stale(token)) return;
      if (!info.playable || info.stream == null) {
        throw PgcPlaybackException(
          -1,
          info.isPreview ? '该清晰度仅试看' : '该清晰度暂不可用',
          isPreview: info.isPreview,
        );
      }
      final stream = info.stream!;
      final videoUrl =
          (stream.videoFor(stream.quality) ?? stream.bestVideo).preferredUrl;
      final headers = await service.streamHeaders(Uri.parse(videoUrl));
      if (_stale(token)) return;
      await _session
          .loadBiliDash(
            stream,
            headers: headers,
            settings: settings,
            startAt: position,
            knownDuration: info.duration,
            playWhenReady: wasPlaying,
          )
          .timeout(const Duration(seconds: 30));
      if (_stale(token)) return;
      if (_session.error != null) {
        throw PgcPlaybackException(-1, _session.error!);
      }
      await ref
          .read(appSettingsProvider.notifier)
          .setLastVideoQualityQn(info.actualQn);
      if (_stale(token)) return;
      setState(() {
        _pgcPlayback = info;
        _resolving = false;
        _pendingSourceId = null;
        _pendingSourceLabel = null;
        _pgcOfficialActive = true;
        _playingEpisodeUrl = episode.playbackUrl;
        _status = 'B 站官源 · ${episode.displayTitle}';
      });
    } on PgcPlaybackException catch (error) {
      if (_stale(token)) return;
      setState(() {
        _resolving = false;
        _pendingSourceId = null;
        _pendingSourceLabel = null;
      });
      if (mounted) {
        PiliToast.show(context, error.message, kind: PiliToastKind.error);
      }
    } catch (error) {
      if (_stale(token)) return;
      setState(() {
        _resolving = false;
        _pendingSourceId = null;
        _pendingSourceLabel = null;
      });
      if (mounted) {
        PiliToast.show(context, '清晰度切换失败：$error', kind: PiliToastKind.error);
      }
    }
  }

  Future<void> _selectPgcOfficial() async {
    final episode = _pgcEpisode;
    if (episode == null) return;
    await _playPgcEpisode(
      episode,
      initialPosition: _switchResumePosition(),
      force: true,
    );
  }

  Future<void> _selectPgcSource(AnimeSource source) async {
    if (!_isAlive) return;
    final season = _pgcSeason;
    final episode = _pgcEpisode;
    if (season == null || episode == null) return;
    PiliToast.dismiss();
    final stopHungPlayer =
        !_session.ready ||
        _session.loading ||
        _session.error != null ||
        _streamError != null;
    _abortActiveResolveAndLoad(
      reason: 'select_pgc_source',
      stopPlayer: stopHungPlayer,
    );
    if (!stopHungPlayer) {
      unawaited(_session.pauseForSwitch());
    }
    final position = _switchResumePosition();
    final token = ++_switchToken;
    final fallbackCancel = _newFallbackCancel('select_pgc_source');
    setState(() {
      _resolving = false;
      _streamError = null;
      _fallbackNotice = null;
      _fallbackLoading = true;
      _fallbackStatus = '正在搜索 ${source.name}…';
      _pendingSourceId = source.id;
      _pendingSourceLabel = source.name;
      _pgcNotice = '';
    });
    try {
      final parser = ref.read(animeSourceParserProvider);
      final fallback = AnimeSourceFallback(
        search: parser.search,
        detail: parser.detail,
      );
      final result = await fallback.findCandidateForSource(
        source: source,
        title: season.title,
        preferredEpisodeIndex: episode.index,
        currentRouteEpisodeCount: season.episodes.length,
        episodeTitle: episode.displayTitle,
        year: season.year,
        onStatus: (status) {
          if (_stale(token)) return;
          setState(() => _fallbackStatus = status);
        },
        cancelToken: fallbackCancel,
      );
      if (_stale(token)) return;
      final candidate = result.candidate;
      if (candidate == null) {
        if (!mounted || !_isAlive) return;
        setState(() {
          _fallbackLoading = false;
          _resolving = false;
          _pendingSourceId = null;
          _pendingSourceLabel = null;
          _fallbackNotice = '${source.name} 没有匹配到当前集';
        });
        PiliToast.show(
          context,
          '${source.name} 没有匹配到当前集',
          kind: PiliToastKind.warning,
          action: PiliToastAction(
            label: '换下一源',
            onPressed: () => unawaited(_switchToNextSource()),
          ),
        );
        return;
      }
      setState(() {
        _fallbackLoading = false;
        _pgcOfficialActive = false;
      });
      await _playEpisode(
        candidate.routeIndex,
        candidate.episodeIndex,
        initialPosition: position,
        force: true,
        sourceOverride: candidate.source,
        detailOverride: candidate.detail,
        hitOverride: candidate.hit,
      );
    } catch (error) {
      if (_stale(token)) return;
      setState(() {
        _fallbackLoading = false;
        _pendingSourceId = null;
        _pendingSourceLabel = null;
        _fallbackNotice = '${source.name} 切换失败：$error';
      });
      _showSwitchFailure(
        '${source.name} 切换失败：$error',
        onNext: () => unawaited(_switchToNextSource()),
      );
    }
  }

  Future<void> _searchPgcSourceAgain() async {
    if (!_isAlive) return;
    final season = _pgcSeason;
    final episode = _pgcEpisode;
    if (season == null || episode == null) return;
    final sources = ref.read(animeRankedSourcesProvider);
    if (sources.isEmpty) {
      PiliToast.show(context, '请先在源管理中启用番源');
      return;
    }
    final hit = await showAnimeSourcePicker(
      context,
      title: season.title,
      sources: sources,
    );
    if (hit == null || !_isAlive) return;
    final source = sources.where((item) => item.id == hit.sourceId).firstOrNull;
    if (source == null) return;
    PiliToast.dismiss();
    final stopHungPlayer =
        !_session.ready ||
        _session.loading ||
        _session.error != null ||
        _streamError != null;
    _abortActiveResolveAndLoad(
      reason: 'search_pgc_source',
      stopPlayer: stopHungPlayer,
    );
    if (!stopHungPlayer) {
      unawaited(_session.pauseForSwitch());
    }
    final token = ++_switchToken;
    final fallbackCancel = _newFallbackCancel('search_pgc_source');
    final position = _switchResumePosition();
    setState(() {
      _resolving = false;
      _streamError = null;
      _fallbackNotice = null;
      _fallbackLoading = true;
      _fallbackStatus = '正在检查 ${source.name}…';
      _pendingSourceId = source.id;
      _pendingSourceLabel = source.name;
    });
    try {
      final parser = ref.read(animeSourceParserProvider);
      final detail = await parser.detail(
        source,
        hit,
        cancelToken: fallbackCancel,
      );
      if (_stale(token)) return;
      final match = matchFallbackEpisode(
        detail,
        preferredIndex: episode.index,
        currentRouteEpisodeCount: season.episodes.length,
        episodeTitle: episode.displayTitle,
      );
      if (match == null) {
        if (!mounted || !_isAlive) return;
        setState(() {
          _fallbackLoading = false;
          _resolving = false;
          _pendingSourceId = null;
          _pendingSourceLabel = null;
          _fallbackNotice = '${source.name} 没有匹配到当前集';
        });
        PiliToast.show(
          context,
          '${source.name} 没有匹配到当前集',
          kind: PiliToastKind.warning,
          action: PiliToastAction(
            label: '换下一源',
            onPressed: () => unawaited(_switchToNextSource()),
          ),
        );
        return;
      }
      setState(() {
        _fallbackLoading = false;
        _pgcOfficialActive = false;
      });
      await _playEpisode(
        match.routeIndex,
        match.episodeIndex,
        initialPosition: position,
        force: true,
        sourceOverride: source,
        detailOverride: detail,
        hitOverride: hit,
      );
    } catch (error) {
      if (_stale(token)) return;
      setState(() {
        _fallbackLoading = false;
        _pendingSourceId = null;
        _pendingSourceLabel = null;
        _fallbackNotice = '${source.name} 切换失败：$error';
      });
      _showSwitchFailure(
        '${source.name} 切换失败：$error',
        onNext: () => unawaited(_switchToNextSource()),
      );
    }
  }

  int _pgcInitialQn(AppSettings settings) {
    final vip = ref.read(accountProvider).asData?.value?.vip.isActive ?? false;
    return PlayerQualityPolicy.videoInitialQn(
      remembered: settings.lastVideoQualityQn,
      vip: vip,
    );
  }

  String _pgcRestrictionText(PgcPlaybackInfo info) {
    if (info.isPreview) return '该集仅试看，正在自动匹配内置片源…';
    if (info.canWatchReason.trim().isNotEmpty) {
      return '${info.canWatchReason}，正在自动匹配内置片源…';
    }
    if (info.message.trim().isNotEmpty) {
      return '${info.message}，正在自动匹配内置片源…';
    }
    return '该集 B 站官源暂不可用，正在自动匹配内置片源…';
  }

  Future<void> _fallbackFromPgc(
    PgcEpisode episode,
    Duration initialPosition,
    String reason,
  ) async {
    if (!_isAlive) return;
    _holdBoost.cancelAndRestore();
    setState(() {
      _pgcOfficialActive = false;
      _pgcRestricted = true;
      _pendingSourceId = null;
      _pendingSourceLabel = null;
      _pgcNotice = reason;
      _status = reason;
    });
    PiliToast.show(context, reason, kind: PiliToastKind.warning);
    await _autoFindPgcSource(episode, initialPosition);
  }

  Future<void> _autoFindPgcSource(
    PgcEpisode episode,
    Duration initialPosition,
  ) async {
    if (!_isAlive) return;
    final season = _pgcSeason;
    if (season == null) return;
    final token = ++_switchToken;
    final sources = ref.read(animeRankedSourcesProvider);
    if (sources.isEmpty) {
      setState(() {
        _streamError = '该集 B 站官源受限，且没有已启用的内置番源';
        _resolving = false;
        _pendingSourceId = null;
        _pendingSourceLabel = null;
      });
      return;
    }
    setState(() {
      _streamError = null;
      _fallbackLoading = true;
      _fallbackNotice = null;
      _fallbackStatus = '正在自动匹配内置片源…';
      _resolving = true;
    });
    final fallbackCancel = _newFallbackCancel('auto_find_pgc');
    unawaited(_session.pauseForSwitch());
    try {
      final parser = ref.read(animeSourceParserProvider);
      final fallback = AnimeSourceFallback(
        search: parser.search,
        detail: parser.detail,
      );
      final result = await fallback.findCandidate(
        sources: sources,
        excludedSourceIds: const {},
        title: season.title,
        preferredEpisodeIndex: episode.index,
        currentRouteEpisodeCount: season.episodes.length,
        episodeTitle: episode.displayTitle,
        year: season.year,
        onStatus: (status) {
          if (_stale(token)) return;
          setState(() => _fallbackStatus = status);
        },
        cancelToken: fallbackCancel,
      );
      if (_stale(token)) return;
      final candidate = result.candidate;
      if (candidate == null) {
        if (!mounted || !_isAlive) return;
        setState(() {
          _fallbackLoading = false;
          _resolving = false;
          _streamError = '没有找到可用的第三方片源';
          _fallbackNotice = result.errors.isEmpty
              ? null
              : result.errors.take(2).join('；');
        });
        PiliToast.show(
          context,
          '没有找到可用的第三方片源',
          kind: PiliToastKind.error,
          action: PiliToastAction(
            label: '切换下一源',
            onPressed: () => unawaited(_switchToNextSource()),
          ),
        );
        return;
      }
      setState(() {
        _fallbackLoading = false;
        _resolving = false;
        _pendingSourceId = candidate.source.id;
        _pendingSourceLabel = candidate.source.name;
        _status = '正在切换到 ${candidate.source.name}…';
      });
      await _playEpisode(
        candidate.routeIndex,
        candidate.episodeIndex,
        initialPosition: initialPosition,
        force: true,
        sourceOverride: candidate.source,
        detailOverride: candidate.detail,
        hitOverride: candidate.hit,
      );
    } catch (error) {
      if (_stale(token)) return;
      setState(() {
        _fallbackLoading = false;
        _resolving = false;
        _pendingSourceId = null;
        _pendingSourceLabel = null;
        _streamError = '自动匹配片源失败：$error';
      });
      _showSwitchFailure(
        '自动匹配片源失败：$error',
        onNext: () => unawaited(_switchToNextSource()),
      );
    }
  }

  (int, int) _initialSelection(AnimeDetail detail) {
    if (widget.request.episodeUrl.isNotEmpty) {
      for (var route = 0; route < detail.routes.length; route++) {
        final episodes = detail.routes[route].episodes;
        for (var index = 0; index < episodes.length; index++) {
          if (episodes[index].url == widget.request.episodeUrl) {
            return (route, index);
          }
        }
      }
    }
    final route = widget.request.routeIndex.clamp(0, detail.routes.length - 1);
    final episode = widget.request.episodeIndex.clamp(
      0,
      detail.routes[route].episodes.length - 1,
    );
    return (route, episode);
  }

  void _rememberFailure({
    required AnimeSource source,
    required AnimeDetail detail,
    required AnimeSearchHit hit,
    required AnimeRoute route,
    required int routeIndex,
    required int episodeIndex,
    required AnimeEpisode episode,
  }) {
    _failedSource = source;
    _failedDetail = detail;
    _failedHit = hit;
    _failedRouteIndex = routeIndex;
    _failedEpisodeIndex = episodeIndex;
    _failedRouteCount = route.episodes.length;
    _failedEpisodeTitle = episode.title;
  }

  Future<void> _playEpisode(
    int routeIndex,
    int episodeIndex, {
    Duration initialPosition = Duration.zero,
    bool force = false,
    AnimeSource? sourceOverride,
    AnimeDetail? detailOverride,
    AnimeSearchHit? hitOverride,
  }) async {
    if (!_isAlive) return;
    _holdBoost.cancelAndRestore();
    final pgcSeason = _pgcSeason;
    if (widget.request.isPgc &&
        _pgcOfficialActive &&
        pgcSeason != null &&
        routeIndex == 0) {
      if (episodeIndex < 0 || episodeIndex >= pgcSeason.episodes.length) return;
      await _playPgcEpisode(
        pgcSeason.episodes[episodeIndex],
        initialPosition: initialPosition,
        force: force,
      );
      return;
    }
    final detail = detailOverride ?? _detail;
    final source = sourceOverride ?? _source;
    if (detail == null || source == null) return;
    if (routeIndex < 0 || routeIndex >= detail.routes.length) return;
    final route = detail.routes[routeIndex];
    if (episodeIndex < 0 || episodeIndex >= route.episodes.length) return;
    final episode = route.episodes[episodeIndex];
    if (!force &&
        _playingEpisodeUrl == episode.url &&
        _session.ready &&
        _session.error == null &&
        initialPosition == Duration.zero) {
      return;
    }
    if (!_retryingEarlyStream) {
      _earlySniffRetryTried = false;
      _streamLoadSource = null;
      _streamLoadEpisode = null;
      _streamLoadUrl = null;
      _streamLoadStartedAt = null;
    }
    final token = ++_switchToken;
    _cancelFallback('play_episode');
    final switchingEpisode = _playingEpisodeUrl != episode.url;
    final previousPgcEpisode = _pgcEpisode;
    final mappedPgc = widget.request.isPgc && pgcSeason != null
        ? _pgcEpisodeForExternal(pgcSeason, route, episode)
        : null;
    final pgcChanged = mappedPgc != null && mappedPgc.epId != _pgcEpisode?.epId;
    if (switchingEpisode) {
      // A prefetch for the previous "next episode" is no longer relevant; the
      // parser cache may still answer this new resolve instantly.
      _cancelPrefetch();
    }
    _saveProgress();
    if (mappedPgc != null) _pgcEpisode = mappedPgc;
    if (switchingEpisode) {
      _danmakuRetryTimer?.cancel();
      _danmakuRetryTimer = null;
      _danmakuCancel?.cancel();
      _danmakuCancel = null;
      _danmakuLoadId++;
      _danmakuLoading = false;
      _danmakuFailed = false;
      _danmakuRetryAttempts = 0;
      _danmakuEpisodeUrl = null;
      if (pgcChanged || pgcSeason == null) {
        _danmakuOffset = Duration.zero;
        _danmaku.setOffset(Duration.zero);
      }
      _danmaku.clear();
    }
    final previousRoute = _routeIndex;
    final previousEpisode = _episodeIndex;
    final previousEpisodeObj = _currentEpisode;
    final episodeLabel = episode.title.trim().isEmpty
        ? '第 ${episodeIndex + 1} 集'
        : episode.title.trim();
    final abortActiveLoad = _session.loading || _session.error != null;
    if (abortActiveLoad) {
      _session.cancelLoad(stopPlayer: !_session.ready);
    }
    setState(() {
      _routeIndex = routeIndex;
      _episodeIndex = episodeIndex;
      _fallbackLoading = false;
      _resolving = true;
      _streamError = null;
      _fallbackNotice = null;
      _status = '正在切换至 $episodeLabel…';
    });
    _showControlsTemporarily();
    if (!abortActiveLoad) {
      unawaited(_session.pauseForSwitch());
    }
    AnimeResolvedStream? resolvedStream;
    try {
      final parser = ref.read(animeSourceParserProvider);
      final health = ref.read(animeSourceHealthProvider.notifier);
      // A new play/switch always starts from a fresh token; the previous
      // caller stops waiting immediately without cancelling a shared request
      // that another (prefetch) caller may still need.
      _streamCancel?.cancel();
      final streamCancel = _streamCancel = CancelToken();
      final stream = await parser.resolveStream(
        source,
        episode,
        cancelToken: streamCancel,
      );
      resolvedStream = stream;
      if (_stale(token)) return;
      _streamLoadSource = source;
      _streamLoadEpisode = episode;
      _streamLoadRouteIndex = routeIndex;
      _streamLoadEpisodeIndex = episodeIndex;
      _streamLoadUrl = stream.url;
      _streamLoadStartedAt = DateTime.now();
      final playlistSnapshot = parser.playlistSnapshotFor(stream);
      _completionHandled = false;
      setState(() => _status = '正在切换至 ${route.name} · ${episode.title}');
      _session.shaderProfile = _shaderProfile;
      await _session
          .load(
            stream,
            startAt: initialPosition,
            settings: _effectiveSettings(ref.read(appSettingsProvider)),
            playlistSnapshot: playlistSnapshot,
          )
          .timeout(const Duration(seconds: 30));
      if (_stale(token)) return;
      if (_earlySniffRetryTried && !_retryingEarlyStream) {
        // The early-failure retry path owns the UI for this attempt.
        return;
      }
      if (_session.error != null) {
        health.recordFailure(source.id);
        _rememberFailure(
          source: source,
          detail: detail,
          hit: hitOverride ?? _currentHit,
          route: route,
          routeIndex: routeIndex,
          episodeIndex: episodeIndex,
          episode: episode,
        );
        setState(() {
          _routeIndex = previousRoute;
          _episodeIndex = previousEpisode;
          _currentEpisode = previousEpisodeObj;
          _pgcEpisode = previousPgcEpisode;
          _resolving = false;
          _pendingSourceId = null;
          _pendingSourceLabel = null;
          _streamError = _session.error;
        });
        _showControlsTemporarily();
        _showSwitchFailure(
          _session.error!,
          onNext: () => unawaited(_switchToNextSource()),
        );
        return;
      }
      setState(() {
        _source = source;
        _detail = detail;
        _currentHit = hitOverride ?? _currentHit;
        _currentEpisode = episode;
        _playingEpisodeUrl = episode.url;
        _resolving = false;
        _pendingSourceId = null;
        _pendingSourceLabel = null;
        _loadingDetail = false;
        _loadError = null;
        _streamError = null;
        _fallbackTried.clear();
      });
      health.recordSuccess(source.id);
      if (_session.adSkipped > Duration.zero) {
        final seconds = (_session.adSkipped.inMilliseconds / 1000)
            .toStringAsFixed(1);
        _osd.showMessage('已跳过 ${seconds}s 广告', Icons.auto_awesome_rounded);
      }
      if (sourceOverride != null &&
          initialPosition > const Duration(seconds: 3) &&
          mounted) {
        PiliToast.show(
          context,
          '已切换至「${source.name}」 · 续播 ${formatSeconds(initialPosition.inSeconds)}',
          kind: PiliToastKind.success,
        );
      }
      _maybeLoadDanmaku();
      _saveProgress();
    } on TimeoutException {
      if (_stale(token)) return;
      _streamCancel?.cancel('timeout');
      _streamCancel = null;
      _session.cancelLoad(stopPlayer: true);
      // A resolve failure is already recorded by AnimeSourceParser; only add
      // a second failure when the playback load itself failed.
      if (resolvedStream != null) {
        ref.read(animeSourceHealthProvider.notifier).recordFailure(source.id);
      }
      _rememberFailure(
        source: source,
        detail: detail,
        hit: hitOverride ?? _currentHit,
        route: route,
        routeIndex: routeIndex,
        episodeIndex: episodeIndex,
        episode: episode,
      );
      setState(() {
        _routeIndex = previousRoute;
        _episodeIndex = previousEpisode;
        _currentEpisode =
            detail.routes[previousRoute].episodes[previousEpisode];
        _pgcEpisode = previousPgcEpisode;
        _resolving = false;
        _pendingSourceId = null;
        _pendingSourceLabel = null;
        _streamError = '加载超时，请重试或切换下一源';
      });
      _showControlsTemporarily();
      _showSwitchFailure(
        '加载超时：${episode.title}',
        onNext: () => unawaited(_switchToNextSource()),
      );
    } catch (error) {
      if (_stale(token)) return;
      if (_session.loading) {
        _session.cancelLoad(stopPlayer: !_session.ready);
      }
      if (resolvedStream != null) {
        ref.read(animeSourceHealthProvider.notifier).recordFailure(source.id);
      }
      _rememberFailure(
        source: source,
        detail: detail,
        hit: hitOverride ?? _currentHit,
        route: route,
        routeIndex: routeIndex,
        episodeIndex: episodeIndex,
        episode: episode,
      );
      setState(() {
        _routeIndex = previousRoute;
        _episodeIndex = previousEpisode;
        _currentEpisode =
            detail.routes[previousRoute].episodes[previousEpisode];
        _pgcEpisode = previousPgcEpisode;
        _resolving = false;
        _pendingSourceId = null;
        _pendingSourceLabel = null;
        _streamError = '$error';
      });
      _showControlsTemporarily();
      _showSwitchFailure(
        '切换失败：$error',
        onNext: () => unawaited(_switchToNextSource()),
      );
      if (error is AnimeStreamException &&
          error.sniffSettingRequired &&
          mounted) {
        // Last toast wins: give the actionable path instead of only the
        // generic switch-failure toast.
        PiliToast.show(
          context,
          '该源需要动态嗅探，当前未开启',
          kind: PiliToastKind.warning,
          action: PiliToastAction(
            label: '开启并重试',
            onPressed: () {
              unawaited(() async {
                await ref
                    .read(appSettingsProvider.notifier)
                    .setAnimeWebViewSniffEnabled(true);
                if (!mounted || _stale(token)) return;
                await _playEpisode(
                  routeIndex,
                  episodeIndex,
                  initialPosition: initialPosition,
                  force: true,
                  sourceOverride: sourceOverride,
                  detailOverride: detailOverride,
                  hitOverride: hitOverride,
                );
              }());
            },
          ),
        );
      }
    }
  }

  void _retryDetail() {
    if (!_isAlive) return;
    if (_fullscreen) _exitFullscreen();
    setState(() {
      _loadingDetail = true;
      _loadError = null;
      _streamError = null;
    });
    unawaited(_loadDetail());
  }

  void _retryCurrent() {
    if (!_isAlive) return;
    if (_fallbackLoading) _cancelFallback('retry_current');
    PiliToast.dismiss();
    final failed = _streamError != null;
    if (failed) {
      _invalidateStream(
        _failedSource,
        _failedDetail,
        _failedRouteIndex,
        _failedEpisodeIndex,
      );
    } else if (_session.error != null) {
      // mpv reported an error after the stream had already loaded; force a
      // fresh resolve instead of replaying the cached signed URL.
      _invalidateStream(_source, _detail, _routeIndex, _episodeIndex);
    }
    unawaited(
      _playEpisode(
        failed ? _failedRouteIndex : _routeIndex,
        failed ? _failedEpisodeIndex : _episodeIndex,
        force: true,
        sourceOverride: failed ? _failedSource : null,
        detailOverride: failed ? _failedDetail : null,
        hitOverride: failed ? _failedHit : null,
      ),
    );
  }

  void _invalidateStream(
    AnimeSource? source,
    AnimeDetail? detail,
    int routeIndex,
    int episodeIndex,
  ) {
    if (source == null || detail == null) return;
    if (routeIndex < 0 || routeIndex >= detail.routes.length) return;
    final episodes = detail.routes[routeIndex].episodes;
    if (episodeIndex < 0 || episodeIndex >= episodes.length) return;
    ref
        .read(animeSourceParserProvider)
        .invalidateStream(source, episodes[episodeIndex]);
  }

  Future<void> _switchToNextSource() async {
    if (!_isAlive || _fallbackLoading) return;
    PiliToast.dismiss();
    _holdBoost.cancelAndRestore();
    final token = ++_switchToken;
    if (widget.request.isPgc && _pgcOfficialActive && _pgcEpisode != null) {
      _abortActiveResolveAndLoad(
        reason: 'switch_next_source_pgc',
        stopPlayer:
            !_session.ready ||
            _session.loading ||
            _session.error != null ||
            _streamError != null,
      );
      await _fallbackFromPgc(_pgcEpisode!, _session.position, '正在自动匹配内置片源…');
      return;
    }
    final sources = ref.read(animeRankedSourcesProvider);
    if (sources.isEmpty) {
      setState(() {
        _fallbackNotice = '没有可用的番源';
        _resolving = false;
      });
      PiliToast.show(context, '没有可用的番源', kind: PiliToastKind.error);
      return;
    }
    final failed = _streamError != null;
    final failedSource = failed ? _failedSource : null;
    final stopHungPlayer =
        !_session.ready ||
        _session.loading ||
        _session.error != null ||
        failed;
    _abortActiveResolveAndLoad(
      reason: 'switch_next_source',
      stopPlayer: stopHungPlayer,
    );
    if (!stopHungPlayer) {
      unawaited(_session.pauseForSwitch());
    }
    final fallbackCancel = _newFallbackCancel('switch_next_source');
    final currentSourceId =
        failedSource?.id ?? _source?.id ?? widget.request.hit.sourceId;
    if (currentSourceId.isNotEmpty) _fallbackTried.add(currentSourceId);
    if (failedSource != null) _fallbackTried.add(failedSource.id);
    final detail = failed && _failedDetail != null ? _failedDetail : _detail;
    final int targetRoute;
    final int targetEpisode;
    final int targetCount;
    final String targetTitle;
    if (widget.request.isPgc && _pgcEpisode != null) {
      targetRoute = 0;
      targetEpisode = _pgcEpisode!.index;
      targetCount = _pgcSeason?.episodes.length ?? 0;
      targetTitle = _pgcEpisode!.displayTitle;
    } else if (failed) {
      targetRoute = _failedRouteIndex;
      targetEpisode = _failedEpisodeIndex;
      targetCount = _failedRouteCount;
      targetTitle = _failedEpisodeTitle.trim();
    } else if (detail != null) {
      targetRoute = _routeIndex;
      targetEpisode = _episodeIndex;
      targetCount = targetRoute >= 0 && targetRoute < detail.routes.length
          ? detail.routes[targetRoute].episodes.length
          : 0;
      targetTitle = _currentEpisode?.title.trim() ?? '';
    } else {
      targetRoute = widget.request.routeIndex;
      targetEpisode = widget.request.episodeIndex;
      targetCount = 0;
      targetTitle = '';
    }
    final episodeTitle = targetTitle.isNotEmpty
        ? targetTitle
        : '第 ${targetEpisode + 1} 集';
    final position = _switchResumePosition();
    setState(() {
      _resolving = false;
      _streamError = null;
      _fallbackLoading = true;
      _fallbackStatus = '正在查找其他番源…';
      _fallbackNotice = null;
    });
    _showControlsTemporarily();
    try {
      final parser = ref.read(animeSourceParserProvider);
      final fallback = AnimeSourceFallback(
        search: parser.search,
        detail: parser.detail,
      );
      final result = await fallback.findCandidate(
        sources: sources,
        excludedSourceIds: _fallbackTried,
        title: _displayTitle,
        preferredEpisodeIndex: targetEpisode,
        currentRouteEpisodeCount: targetCount,
        episodeTitle: episodeTitle,
        onStatus: (status) {
          if (_stale(token)) return;
          setState(() => _fallbackStatus = status);
        },
        cancelToken: fallbackCancel,
      );
      if (_stale(token)) return;
      _fallbackTried.addAll(result.attemptedSourceIds);
      final candidate = result.candidate;
      if (candidate == null) {
        if (!mounted || !_isAlive) return;
        setState(() {
          _fallbackLoading = false;
          _resolving = false;
          _pendingSourceId = null;
          _pendingSourceLabel = null;
          _fallbackNotice = '没有找到其他可用番源';
          if (!_session.ready && _loadError == null) {
            _streamError = '没有找到其他可用番源';
          }
        });
        PiliToast.show(
          context,
          '没有找到其他可用番源',
          kind: PiliToastKind.warning,
          action: PiliToastAction(
            label: '重试',
            onPressed: () => unawaited(_switchToNextSource()),
          ),
        );
        return;
      }
      setState(() {
        _fallbackLoading = false;
        _pendingSourceId = candidate.source.id;
        _pendingSourceLabel = candidate.source.name;
        _status = '正在切换到 ${candidate.source.name}…';
      });
      await _playEpisode(
        candidate.routeIndex,
        candidate.episodeIndex,
        initialPosition: position,
        force: true,
        sourceOverride: candidate.source,
        detailOverride: candidate.detail,
        hitOverride: candidate.hit,
      );
    } catch (error) {
      if (_stale(token)) return;
      setState(() {
        _fallbackLoading = false;
        _pendingSourceId = null;
        _pendingSourceLabel = null;
        _fallbackNotice = '换源失败：$error';
        if (!_session.ready && _loadError == null) {
          _streamError = '换源失败：$error';
        }
      });
      _showSwitchFailure(
        '换源失败：$error',
        onNext: () => unawaited(_switchToNextSource()),
      );
    }
  }

  (int, int)? _nextEpisode() {
    if (widget.request.isPgc && _pgcSeason?.isMovie == true) return null;
    final season = _pgcSeason;
    if (widget.request.isPgc && _pgcOfficialActive && season != null) {
      final index = (_pgcEpisode?.index ?? -1) + 1;
      return index > 0 && index < season.episodes.length ? (0, index) : null;
    }
    final detail = _detail;
    if (detail == null) return null;
    final route = detail.routes[_routeIndex];
    if (_episodeIndex + 1 < route.episodes.length) {
      return (_routeIndex, _episodeIndex + 1);
    }
    if (_routeIndex + 1 < detail.routes.length) {
      return (_routeIndex + 1, 0);
    }
    return null;
  }

  (int, int)? _previousEpisode() {
    if (widget.request.isPgc && _pgcSeason?.isMovie == true) return null;
    final season = _pgcSeason;
    if (widget.request.isPgc && _pgcOfficialActive && season != null) {
      final index = (_pgcEpisode?.index ?? 0) - 1;
      return index >= 0 && index < season.episodes.length ? (0, index) : null;
    }
    if (_episodeIndex > 0) return (_routeIndex, _episodeIndex - 1);
    if (_routeIndex > 0) {
      final previousRoute = _detail?.routes[_routeIndex - 1];
      if (previousRoute != null && previousRoute.episodes.isNotEmpty) {
        return (_routeIndex - 1, previousRoute.episodes.length - 1);
      }
    }
    return null;
  }

  String _episodeLabel((int, int)? position) {
    if (position == null) return '';
    final detail = _detail;
    if (detail == null ||
        position.$1 < 0 ||
        position.$1 >= detail.routes.length) {
      return '';
    }
    final episodes = detail.routes[position.$1].episodes;
    if (position.$2 < 0 || position.$2 >= episodes.length) return '';
    final title = episodes[position.$2].title.trim();
    return title.isEmpty ? '第 ${position.$2 + 1} 集' : title;
  }

  PgcEpisode? _pgcEpisodeForExternal(
    PgcSeason season,
    AnimeRoute route,
    AnimeEpisode episode,
  ) {
    final number = extractEpisodeNumber(episode.title);
    if (number != null) {
      final match = season.episodeByNumber(number);
      if (match != null) return match;
    }
    if (route.episodes.length == season.episodes.length &&
        episode.index >= 0 &&
        episode.index < season.episodes.length) {
      return season.episodes[episode.index];
    }
    if (episode.index >= 0) {
      return season.episodeByNumber(episode.index + 1);
    }
    return null;
  }

  String _watchMediaKey() {
    if (_effectiveProgressKey.isNotEmpty) return _effectiveProgressKey;
    final resolvedSeasonId = widget.request.seasonId > 0
        ? widget.request.seasonId
        : _pgcSeason?.seasonId ?? 0;
    return animeProgressKey(
      seasonId: resolvedSeasonId,
      ruleId: _source?.id ?? '',
      detailUrl: _currentHit.detailUrl,
    );
  }

  String? _currentEpisodeWatchKey() {
    final pgc = _pgcEpisode;
    if (pgc != null) {
      final seasonId = pgc.seasonId > 0
          ? pgc.seasonId
          : (widget.request.seasonId > 0
                ? widget.request.seasonId
                : _pgcSeason?.seasonId ?? 0);
      if (seasonId <= 0 || pgc.epId <= 0) return null;
      return pgcEpisodeWatchKey(seasonId, pgc.epId);
    }
    final episode = _currentEpisode;
    if (episode == null) return null;
    return _sourceEpisodeWatchKey(_routeIndex, episode);
  }

  String _sourceEpisodeWatchKey(int routeIndex, AnimeEpisode episode) {
    final sourceId = _source?.id ?? widget.request.hit.sourceId;
    final bangumiId = widget.request.hit.vodId.isNotEmpty
        ? widget.request.hit.vodId
        : widget.request.hit.detailUrl;
    return animeEpisodeWatchKey(
      sourceId: sourceId,
      bangumiId: bangumiId,
      routeIndex: routeIndex,
      episodeUrl: episode.url,
      episodeIndex: episode.index,
      episodeTitle: episode.title,
    );
  }

  bool _watchedThresholdReached({required bool completed}) {
    if (completed) return true;
    final position = _session.position;
    if (position >= const Duration(seconds: 5)) return true;
    final total = _session.effectiveDuration.inMilliseconds;
    if (total <= 0) return false;
    return position.inMilliseconds / total >= 0.03;
  }

  void _saveProgress({bool completed = false}) {
    if (_resolving) return;
    final source = _source;
    final episode = _currentEpisode;
    final detail = _detail;
    final pgcEpisode = _pgcEpisode;
    if (pgcEpisode == null &&
        (source == null || episode == null || detail == null)) {
      return;
    }
    final route = detail == null ? null : detail.routes[_routeIndex];
    final key = _watchMediaKey();
    final watchedKey = _currentEpisodeWatchKey();
    if (watchedKey != null &&
        _watchedThresholdReached(completed: completed)) {
      ref
          .read(watchedEpisodesProvider.notifier)
          .markWatched(key, watchedKey);
    }
    final resolvedSeasonId = widget.request.seasonId > 0
        ? widget.request.seasonId
        : _pgcSeason?.seasonId ?? 0;
    _progress.recordProgress(
      AnimeWatchProgress(
        key: key,
        kind: widget.request.isPgc || resolvedSeasonId > 0 ? 'pgc' : 'rule',
        title: _displayTitle,
        coverUrl: _coverUrl,
        seasonId: resolvedSeasonId,
        ruleId: source?.id ?? (widget.request.isPgc ? 'bili_pgc' : ''),
        ruleName: _sourceLabel,
        detailUrl: _currentHit.detailUrl,
        roadName: route?.name ?? 'B站官源',
        routeIndex: _routeIndex,
        episodeIndex: pgcEpisode?.index ?? _episodeIndex,
        episodeTitle: pgcEpisode?.displayTitle ?? episode?.title ?? '',
        episodeNumber: pgcEpisode?.number ?? (_episodeIndex + 1),
        episodeUrl: pgcEpisode?.playbackUrl ?? episode?.url ?? '',
        positionMs: _session.position.inMilliseconds,
        durationMs: _session.effectiveDuration.inMilliseconds,
        completed: completed,
        updatedAt: DateTime.now(),
      ),
    );
    if (pgcEpisode != null &&
        (pgcEpisode.bvid.isNotEmpty || resolvedSeasonId > 0)) {
      unawaited(
        ref
            .read(historyProvider.notifier)
            .record(
              bvid: pgcEpisode.bvid,
              aid: pgcEpisode.aid,
              cid: pgcEpisode.cid,
              partTitle: pgcEpisode.displayTitle,
              title: _displayTitle,
              coverUrl: _coverUrl,
              ownerName: 'B站番剧',
              kind: 'pgc',
              seasonId: resolvedSeasonId,
              epId: pgcEpisode.epId,
              subType: _pgcSeason?.seasonType ?? 0,
              duration: _session.effectiveDuration,
              position: _session.position,
              qualityLabel: _sourceLabel,
              completed: completed,
              forceCloud: completed,
            ),
      );
    }
  }

  KeyEventResult _handleEarlyKey(KeyEvent event) => _handleKey(event)
      ? KeyEventResult.handled
      : KeyEventResult.ignored;

  bool _handleHardwareKey(KeyEvent event) {
    if (FocusManager.instance.primaryFocus != null) return false;
    return _handleKey(event);
  }

  bool _handleKey(KeyEvent event) {
    if (!mounted || _isExiting || _isDisposed) return false;
    void cancelBoostIfActive() {
      if (_holdBoost.isRightKeyDown || _holdBoost.isBoosting) {
        _holdBoost.cancelAndRestore();
      }
    }

    // Dialogs and other routes above the player own their keys.
    if (!isPlayerRouteCurrent(context)) {
      cancelBoostIfActive();
      return false;
    }
    // Context menus are root-overlay entries without their own route.
    if (isKeyboardFocusOutsideRoute(context)) {
      cancelBoostIfActive();
      return false;
    }
    if (isEditableTextFocused()) {
      cancelBoostIfActive();
      return releaseTextInputOnEscape(event);
    }
    final down = event is KeyDownEvent;
    final repeat = event is KeyRepeatEvent;
    final key = event.logicalKey;
    final hardware = HardwareKeyboard.instance;
    final hasOtherModifiers =
        hardware.isControlPressed ||
        hardware.isAltPressed ||
        hardware.isMetaPressed;

    if (ref.read(shortcutRecordingActiveProvider)) {
      cancelBoostIfActive();
      return false;
    }
    final shortcuts = ref.read(appSettingsProvider).shortcuts;
    if (key == LogicalKeyboardKey.escape) {
      if (down) {
        if (_audioMenuOpen) {
          _closeAudioMenu();
        } else if (_shaderMenuOpen) {
          _closeShaderMenu();
        } else if (_fullscreenSidebarOpen) {
          _closeFullscreenSidebar();
        } else if (_fullscreen) {
          _exitFullscreen();
        } else {
          unawaited(_handleBack());
        }
      }
      return true;
    }
    if (shortcuts.matches(ShortcutAction.toggleStats, event, hardware)) {
      if (down) _toggleStats();
      return true;
    }
    if (shortcuts.matches(ShortcutAction.togglePlay, event, hardware)) {
      if (down) _togglePlayback();
      return true;
    }
    if (shortcuts.matches(ShortcutAction.toggleMute, event, hardware)) {
      if (down) _toggleMuteShortcut();
      return true;
    }
    if (shortcuts.matches(ShortcutAction.toggleFullscreen, event, hardware)) {
      if (down) _toggleFullscreen();
      return true;
    }
    if (shortcuts.matches(ShortcutAction.previousItem, event, hardware)) {
      if (down) {
        final previous = _previousEpisode();
        if (previous != null) {
          unawaited(_playEpisode(previous.$1, previous.$2));
        }
      }
      return true;
    }
    if (shortcuts.matches(ShortcutAction.nextItem, event, hardware)) {
      if (down) {
        cancelBoostIfActive();
        final next = _nextEpisode();
        if (next != null) unawaited(_playEpisode(next.$1, next.$2));
      }
      return true;
    }
    if (shortcuts.matches(ShortcutAction.seekBackward, event, hardware)) {
      if (down || repeat) {
        unawaited(
          _session.seek(_session.position - const Duration(seconds: 5)),
        );
      }
      return true;
    }
    if (shortcuts.isHoldBoostKey(
      key,
      allowNumpad6Fallback:
          !(key == LogicalKeyboardKey.numpad6 &&
              shortcuts.isKeyBound(key, hardware)),
    )) {
      final modifiersOk = shortcuts.holdBoostModifiersMatch(key, hardware);
      return _holdBoost.handleKeyEvent(
        event,
        inputFocused: false,
        blocked: false,
        hasModifiers: !modifiersOk && !_holdBoost.isRightKeyDown,
      );
    }
    if (shortcuts.matches(ShortcutAction.volumeUp, event, hardware)) {
      if (down || repeat) _adjustVolume(5);
      return true;
    }
    if (shortcuts.matches(ShortcutAction.volumeDown, event, hardware)) {
      if (down || repeat) _adjustVolume(-5);
      return true;
    }
    // Conflict-free secondary / hardware fallbacks.
    if (key == LogicalKeyboardKey.mediaPlayPause) {
      if (down) _togglePlayback();
      return true;
    }
    if (key == LogicalKeyboardKey.f11) {
      if (down) _toggleFullscreen();
      return true;
    }
    final shift = hardware.isShiftPressed;
    if (key == LogicalKeyboardKey.pageDown ||
        (shift && !hasOtherModifiers && key == LogicalKeyboardKey.arrowRight)) {
      if (down) {
        cancelBoostIfActive();
        final next = _nextEpisode();
        if (next != null) unawaited(_playEpisode(next.$1, next.$2));
      }
      return true;
    }
    if (key == LogicalKeyboardKey.pageUp ||
        (shift && !hasOtherModifiers && key == LogicalKeyboardKey.arrowLeft)) {
      if (down) {
        final previous = _previousEpisode();
        if (previous != null) {
          unawaited(_playEpisode(previous.$1, previous.$2));
        }
      }
      return true;
    }
    return false;
  }

  void _adjustVolume(double delta) {
    final value = (_session.volume + delta).clamp(0, 100).toDouble();
    unawaited(_session.setVolumeSmooth(value));
    _osd.showVolume(value, muted: value <= 0);
  }

  void _toggleMuteShortcut() {
    final muted = _session.volume > 0;
    final target = muted
        ? 0.0
        : (_session.lastNonZeroVolume > 0 ? _session.lastNonZeroVolume : 80.0);
    unawaited(_session.toggleMute());
    _osd.showVolume(target, muted: muted);
  }

  void _applyFullscreenUi(bool value) {
    if (!mounted || _isDisposed) return;
    if (value && !_fullscreen) {
      _sidebarBeforeFullscreen = _showEpisodePanel;
    }
    _animateChrome = !value && _fullscreen;
    _hideControlsTimer?.cancel();
    _hideControlsTimer = null;
    setState(() {
      _fullscreen = value;
      _fullscreenSidebarOpen = false;
      _shaderMenuOpen = false;
      _audioMenuOpen = false;
      _controlsVisible = true;
      _hoverTopBar = false;
      _hoverBottomBar = false;
      _showEpisodePanel = value ? false : _sidebarBeforeFullscreen;
    });
    _immersive.setValue(value);
    if (value) _scheduleControlsHide();
  }

  void _toggleFullscreen() {
    unawaited(_fullscreenController.toggle());
  }

  void _exitFullscreen() {
    unawaited(_fullscreenController.exit());
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(historyCloudSyncProvider);
    final profiler = FirstFrameProfiler.instance;
    final buildWatch = profiler.enabled ? (Stopwatch()..start()) : null;
    ref.listen(appSettingsProvider, (previous, next) {
      _danmaku
        ..applySettings(next)
        ..setVisible(next.animeDanmakuEnabled);
      _session.danmakuVisible = next.animeDanmakuEnabled;
      if (previous == null) return;
      if (previous.audioNormalizationEnabled != next.audioNormalizationEnabled ||
          previous.audioNormalizationTarget != next.audioNormalizationTarget) {
        unawaited(
          _session.updateAudioNormalization(
            enabled: next.audioNormalizationEnabled,
            target: next.audioNormalizationTarget,
          ),
        );
      }
      if (previous.animeShaderTier != next.animeShaderTier) {
        // A settings-side tier change is explicit only while enhancement is
        // on. Turning enhancement off clears the per-session choice, so a
        // later profile selection inherits the default danmaku budget rule.
        _session.tierExplicit = _shaderEnabled;
      }
      final shaderChanged =
          previous.animeShaderTier != next.animeShaderTier ||
          previous.forceUpscale != next.forceUpscale ||
          previous.rtxVsr != next.rtxVsr ||
          previous.hardwareDecoding != next.hardwareDecoding ||
          previous.outputDriver != next.outputDriver;
      if (shaderChanged) unawaited(_applyShaderFromSettings(next));
    });
    final settings = ref.watch(appSettingsProvider);
    if (_shaderMenuOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _shaderMenuOpen) _updateShaderAnchor(notify: true);
      });
    }
    if (_audioMenuOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _audioMenuOpen) _updateAudioAnchor(notify: true);
      });
    }
    final fullscreen =
        _fullscreen && _detail != null && !_loadingDetail && _loadError == null;
    final page = PlayerExitMouseListener(
      onExit: _handleBack,
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) return;
          unawaited(_handleBack());
        },
        child: Scaffold(
          backgroundColor: const Color(0xFF0B0B0E),
          body: fullscreen
              ? _buildFullscreen(_detail!, settings)
              : SafeArea(
                  child: Stack(
                    key: _playerStackKey,
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(
                        child: _loadingDetail
                            ? const Center(child: PiliLoader.animePage())
                            : _loadError != null
                            ? _buildError()
                            : _buildPlayer(),
                      ),
                      ..._buildPlayerOverlays(settings),
                    ],
                  ),
                ),
        ),
      ),
    );
    if (buildWatch != null) {
      buildWatch.stop();
      profiler.recordBuildDuration(
        widget.request.isPgc ? 'pgc_page' : 'anime_page',
        buildWatch.elapsedMicroseconds / 1000.0,
      );
    }
    return page;
  }

  List<Widget> _buildPlayerOverlays(AppSettings settings) {
    return [
      if (_audioMenuOpen && !_loadingDetail && _loadError == null) ...[
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _closeAudioMenu,
          ),
        ),
        Positioned(
          left: _audioMenuLeft,
          bottom: _audioMenuBottom,
          child: ValueListenableBuilder<bool>(
            valueListenable: PlayerEngine.audioDynamicsSupportedListenable,
            builder: (context, dynamicsSupported, _) =>
                TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: const Duration(milliseconds: 150),
                  curve: Curves.easeOutCubic,
                  builder: (context, value, child) => Opacity(
                    opacity: value,
                    child: Transform.scale(
                      scale: 0.96 + 0.04 * value,
                      alignment: Alignment.bottomCenter,
                      child: child,
                    ),
                  ),
                  child: AnimeAudioMenu(
                    enabled: _session.audioNormalizationEnabled,
                    target: _session.audioNormalizationTarget,
                    statusLabel: _audioStatusLabel(dynamicsSupported),
                    onEnabledChanged: (value) => unawaited(
                      _session.updateAudioNormalization(
                        enabled: value,
                        notifyCallback: true,
                      ),
                    ),
                    onTargetChanged: (target) => unawaited(
                      _session.updateAudioNormalization(
                        target: target,
                        notifyCallback: true,
                      ),
                    ),
                    onClose: _closeAudioMenu,
                  ),
                ),
          ),
        ),
      ],
      if (_shaderMenuOpen && !_loadingDetail && _loadError == null) ...[
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _closeShaderMenu,
          ),
        ),
        Positioned(
          left: _shaderMenuLeft,
          bottom: _shaderMenuBottom,
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: kMattePopoverEnterDuration,
            curve: kMattePopoverEnterCurve,
            builder: (context, value, child) => Opacity(
              opacity: value,
              child: child,
            ),
            child: RepaintBoundary(
              child: AnimeShaderMenu(
                enabled: _shaderEnabled,
                profile: _shaderProfile,
                tier: settings.animeShaderTier,
                forceUpscale: settings.forceUpscale,
                accent: _shaderAccent(context),
                busy: _shaderBusy,
                onProfile: (profile) =>
                    unawaited(_setAnimeShaderProfile(profile)),
                onTier: (tier) => unawaited(_setAnimeShaderTier(tier)),
                onOff: () => unawaited(_setAnimeShaderTier(null)),
                onForce: (value) => unawaited(_setForceUpscale(value)),
                onClose: _closeShaderMenu,
              ),
            ),
          ),
        ),
      ],
      if (_shaderNotice != null)
        Positioned(
          left: 16,
          bottom: 76,
          child: IgnorePointer(child: _ShaderNotice(text: _shaderNotice!)),
        ),
    ];
  }

  Widget _controlsFade(Widget child) {
    return AnimatedOpacity(
      opacity: _controlsVisible ? 1 : 0,
      duration: Duration(milliseconds: _controlsVisible ? 150 : 250),
      curve: Curves.easeOutCubic,
      child: IgnorePointer(ignoring: !_controlsVisible, child: child),
    );
  }

  void _togglePlayback() {
    if (!_session.ready) return;
    _centerFeedbackKey.currentState?.trigger(!_session.playing);
    unawaited(_session.togglePlay());
  }

  void _handleStageTap() {
    if (_audioMenuOpen) {
      _closeAudioMenu();
      return;
    }
    if (_shaderMenuOpen) {
      _closeShaderMenu();
      return;
    }
    if (_fullscreen && _fullscreenSidebarOpen) {
      _closeFullscreenSidebar();
      return;
    }
    _togglePlayback();
  }

  Widget _buildFullscreen(AnimeDetail detail, AppSettings settings) {
    return Stack(
      key: _playerStackKey,
      clipBehavior: Clip.none,
      fit: StackFit.expand,
      children: [
        MouseRegion(
          cursor: _controlsVisible
              ? SystemMouseCursors.basic
              : SystemMouseCursors.none,
          onHover: (_) => _showControlsTemporarily(),
          child: GestureDetector(
            key: const Key('anime-tap-toggle'),
            behavior: HitTestBehavior.opaque,
            // Clicking the canvas releases any text editor so its editable
            // priority cannot keep swallowing player shortcuts.
            onTapDown: (_) => FocusManager.instance.primaryFocus?.unfocus(),
            onTap: _handleStageTap,
            onDoubleTap: _toggleFullscreen,
            child: _buildStage(fill: true),
          ),
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: _controlsFade(
            MouseRegion(
              onEnter: (_) {
                _hoverTopBar = true;
                _showControlsTemporarily();
              },
              onExit: (_) {
                _hoverTopBar = false;
                _scheduleControlsHide();
              },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {},
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0xC9000000), Colors.transparent],
                    ),
                  ),
                  child: _buildTopBar(detail),
                ),
              ),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: _controlsFade(
            MouseRegion(
              onEnter: (_) {
                _hoverBottomBar = true;
                _showControlsTemporarily();
              },
              onExit: (_) {
                _hoverBottomBar = false;
                _scheduleControlsHide();
              },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {},
                child: _buildControlBar(wide: true, fullscreen: true),
              ),
            ),
          ),
        ),
        AnimatedPositioned(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          top: 0,
          bottom: 0,
          width: 300,
          right: _fullscreenSidebarOpen ? 0 : -304,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: const Color(0xFF1B1B1F),
              border: Border(
                left: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
              ),
              boxShadow: const [
                BoxShadow(
                  color: Colors.black54,
                  blurRadius: 30,
                  offset: Offset(-10, 0),
                ),
              ],
            ),
            child: Theme(
              data: _episodePanelTheme(context),
              child: _buildSidePanel(detail),
            ),
          ),
        ),
        ..._buildPlayerOverlays(settings),
      ],
    );
  }

  Widget _buildError() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _loadError!,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12.5, color: Colors.white70),
            ),
            const SizedBox(height: 12),
            if (_fallbackLoading)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: PiliLoader.stream(),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      _fallbackStatus,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: Colors.white54,
                      ),
                    ),
                  ),
                ],
              )
            else
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  TextButton(
                    onPressed: () => unawaited(_handleBack()),
                    child: const Text('返回'),
                  ),
                  TextButton(onPressed: _retryDetail, child: const Text('重试')),
                  FilledButton(
                    onPressed: () => unawaited(_switchToNextSource()),
                    child: const Text('切换下一源'),
                  ),
                ],
              ),
            if (!_fallbackLoading && _fallbackNotice != null) ...[
              const SizedBox(height: 8),
              Text(
                _fallbackNotice!,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11, color: Colors.white54),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSidePanel(AnimeDetail detail, {bool sidePanel = false}) {
    final season = _pgcSeason;
    final watchedKeys =
        ref.watch(watchedEpisodesProvider).asData?.value[_watchMediaKey()] ??
        const <String>{};
    if (widget.request.isPgc && season != null) {
      return AnimePgcPanel(
        season: season,
        watchedKeys: watchedKeys,
        currentEpisodeIndex: _pgcEpisode?.index ?? _episodeIndex,
        officialActive: _pendingSourceId == null
            ? _pgcOfficialActive
            : _pendingSourceId == 'bili_pgc',
        currentSourceId: _pendingSourceId ?? _source?.id ?? 'bili_pgc',
        sourceLabel: _sourceLabel,
        officialRestricted:
            _pgcRestricted || (_pgcPlayback != null && !_pgcPlayback!.playable),
        sources: ref.watch(animeRankedSourcesProvider),
        notice: _pgcNotice,
        onOfficial: () => unawaited(_selectPgcOfficial()),
        onSource: (source) => unawaited(_selectPgcSource(source)),
        onNextSource: () => unawaited(_switchToNextSource()),
        onEpisode: (episode) => unawaited(_playPgcEpisode(episode)),
        onSearchAgain: () => unawaited(_searchPgcSourceAgain()),
        sidePanel: sidePanel,
      );
    }
    return AnimeEpisodePanel(
      detail: detail,
      routeIndex: _routeIndex,
      episodeIndex: _episodeIndex,
      sourceName: _source?.name ?? widget.request.hit.sourceName,
      watchedKeys: watchedKeys,
      episodeWatchKey: _sourceEpisodeWatchKey,
      onSwitchSource: () => unawaited(_switchToNextSource()),
      sidePanel: sidePanel,
      onRoute: (index) => setState(() {
        _routeIndex = index;
        _episodeIndex = 0;
      }),
      onEpisode: (index) => unawaited(_playEpisode(_routeIndex, index)),
    );
  }

  Widget _buildPlayer() {
    final detail = _detail!;
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 980;
        return Column(
          children: [
            KiramiChromeFade(
              animate: _animateChrome,
              child: _buildTopBar(detail),
            ),
            Expanded(
              child: Row(
                children: [
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        GestureDetector(
                          key: const Key('anime-tap-toggle'),
                          behavior: HitTestBehavior.opaque,
                          onTapDown: (_) =>
                              FocusManager.instance.primaryFocus?.unfocus(),
                          onTap: _handleStageTap,
                          onDoubleTap: _toggleFullscreen,
                          child: _buildStage(),
                        ),
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: _buildControlBar(wide: wide),
                        ),
                      ],
                    ),
                  ),
                  if (wide && _showEpisodePanel)
                    KiramiChromeFade(
                      animate: _animateChrome,
                      child: SizedBox(
                        width: 300,
                        child: Theme(
                          data: _episodePanelTheme(context),
                          child: _buildSidePanel(detail, sidePanel: true),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildTopBar(AnimeDetail detail) {
    return PiliPlayerTopBar(
      title: _displayTitle,
      subtitle:
          '$_sourceLabel · ${detail.routes[_routeIndex].name} · '
          '${_currentEpisode?.title ?? '尚未播放'}',
      dark: true,
      onBack: () => unawaited(_handleBack()),
    );
  }

  Widget _buildStage({bool fill = false}) {
    final controller = PlayerEngine.videoController;
    final showStreamError =
        !_resolving &&
        !_fallbackLoading &&
        (_streamError ?? _session.error) != null;
    final stageLoading =
        !showStreamError &&
        (_resolving || _fallbackLoading || _session.loading);
    Widget sizedVideo(Video video) => LayoutBuilder(
      builder: (context, constraints) {
        _session.setRenderViewport(
          Size(constraints.maxWidth, constraints.maxHeight),
          MediaQuery.devicePixelRatioOf(context),
        );
        _session.setDisplayPhysicalSize(View.of(context).display.size);
        return video;
      },
    );
    return Container(
      key: _stageKey,
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (controller != null)
            LayoutBuilder(
              builder: (context, constraints) {
                var stageWidth = constraints.maxWidth;
                var stageHeight = constraints.maxHeight;
                if (!fill) {
                  const aspect = 16 / 9;
                  if (stageWidth / stageHeight > aspect) {
                    stageWidth = stageHeight * aspect;
                  } else {
                    stageHeight = stageWidth / aspect;
                  }
                }
                return Center(
                  child: SizedBox(
                    width: stageWidth,
                    height: stageHeight,
                    child: sizedVideo(
                      Video(
                        key: const Key('anime-video'),
                        controller: controller,
                        controls: NoVideoControls,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                );
              },
            )
          else if (!stageLoading && !showStreamError)
            // The overlay already owns the centre loader while a stream is
            // resolving; painting a second one here produces two overlapping
            // spinners during engine startup.
            const Center(
              child: PiliLoader.video(size: 48, dark: true),
            ),
          if (_session.ready && _danmaku.visible)
            RepaintBoundary(
              child: IgnorePointer(
                child: DanmakuScreen<DanmakuComment>(
                  key: const ValueKey('anime-danmaku'),
                  option: _danmaku.option,
                  createdController: _danmaku.attach,
                ),
              ),
            ),
          PlayerStageLoadingOverlay(
            active: stageLoading,
            firstFrameReady: _session.firstFrameReady,
            player: _session.mpvPlayer,
            phaseText: _fallbackLoading ? _fallbackStatus : _status,
            switching: _playingEpisodeUrl != null || _pendingSourceId != null,
          ),
          BiliBufferingGate(
            buffering: _session.buffering,
            player: _session.mpvPlayer,
            enabled: _session.ready && !_resolving && !_fallbackLoading,
          ),
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onSecondaryTapDown: _showCanvasMenu,
            ),
          ),
          Center(
            child: PlayerCenterPlaybackIndicator(
              key: _centerFeedbackKey,
              accent: Theme.of(context).colorScheme.primary,
            ),
          ),
          if (_statsVisible && _session.ready)
            Positioned.fill(
              child: PiliStatsOverlay(
                metadata: _statsMetadata,
                reader: MediaKitMpvStatsReader(
                  playerProvider: () => _session.mpvPlayer,
                ),
                onClose: _toggleStats,
              ),
            ),
          if ((_resolving || _fallbackLoading || _session.loading) &&
              _session.firstFrameReady &&
              _session.ready)
            Positioned(
              top: 12,
              left: 0,
              right: 0,
              child: Center(
                child: BiliStatusPill(
                  text: _fallbackLoading ? _fallbackStatus : _status,
                ),
              ),
            ),
          if (showStreamError)
            Center(
              child: Container(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                constraints: const BoxConstraints(maxWidth: 380),
                decoration: BoxDecoration(
                  color: const Color(0xCC1A1A20),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.white12),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _streamError ?? _session.error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: Colors.white70,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton(
                          onPressed: _resolving ? null : _retryCurrent,
                          child: const Text('重试'),
                        ),
                        const SizedBox(width: 6),
                        FilledButton(
                          onPressed: () => unawaited(_switchToNextSource()),
                          child: const Text('切换下一源'),
                        ),
                      ],
                    ),
                    if (_fallbackNotice != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        _fallbackNotice!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 10.5,
                          color: Colors.white54,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          PlayerSpeedBoostBadge(
            controller: _holdBoost,
            topOffset: _fullscreen && _controlsVisible ? 68 : 22,
          ),
          PlayerOsdOverlay(controller: _osd),
        ],
      ),
    );
  }

  Widget _buildControlBar({required bool wide, bool fullscreen = false}) {
    return AnimatedBuilder(
      animation: _session,
      builder: (context, _) {
        final duration = _session.effectiveDuration;
        final settings = ref.watch(appSettingsProvider);
        final skipAds = settings.animeSkipAds;
        final danmakuEnabled = settings.animeDanmakuEnabled;
        final previous = _previousEpisode();
        final next = _nextEpisode();
        final previousLabel = _episodeLabel(previous);
        final nextLabel = _episodeLabel(next);
        final accent = _shaderAccent(context);
        return Container(
          key: _controlBarKey,
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.transparent, Color(0xD1000000)],
            ),
          ),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final narrow = width < 720;
              final tight = width < 460;
              final controlSize = tight ? 28.0 : 32.0;
              final iconSize = tight ? 17.0 : 19.0;
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedBuilder(
                    animation: _session.bufferedNotifier,
                    builder: (context, _) => ValueListenableBuilder<Duration>(
                      valueListenable: _session.positionNotifier,
                      builder: (context, position, _) => _AnimeProgressBar(
                        position: position,
                        duration: duration,
                        buffered: _session.buffered,
                        onSeek: (fraction) {
                          if (duration.inMilliseconds <= 0) return;
                          unawaited(
                            _session.seek(
                              Duration(
                                milliseconds:
                                    (duration.inMilliseconds * fraction)
                                        .round(),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 2),
                  SizedBox(
                    height: 38,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        if (!_isPgcMovie)
                          _ControlIconButton(
                            icon: Icons.skip_previous_rounded,
                            tooltip: previousLabel.isEmpty
                                ? '上一集'
                                : '上一集 · $previousLabel',
                            size: controlSize,
                            iconSize: iconSize,
                            enabled: previous != null,
                            onTap: previous == null
                                ? null
                                : () => unawaited(
                                    _playEpisode(previous.$1, previous.$2),
                                  ),
                          ),
                        _ControlIconButton(
                          icon: _session.playing
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          tooltip: _session.playing ? '暂停' : '播放',
                          size: controlSize,
                          iconSize: iconSize,
                          onTap: () => unawaited(_session.togglePlay()),
                        ),
                        if (!_isPgcMovie)
                          _ControlIconButton(
                            icon: Icons.skip_next_rounded,
                            tooltip: nextLabel.isEmpty
                                ? '下一集'
                                : '下一集 · $nextLabel',
                            size: controlSize,
                            iconSize: iconSize,
                            enabled: next != null,
                            onTap: next == null
                                ? null
                                : () =>
                                      unawaited(_playEpisode(next.$1, next.$2)),
                          ),
                        if (!tight) ...[
                          const SizedBox(width: 10),
                          _TimeStamp(
                            positionNotifier: _session.positionNotifier,
                            duration: duration,
                            compact: narrow,
                          ),
                        ],
                        const Spacer(),
                        if (!narrow) ...[
                          if (_pgcOfficialActive &&
                              (_pgcPlayback?.qualities.isNotEmpty ??
                                  false)) ...[
                            _PgcQualityButton(
                              qualities: _pgcPlayback!.qualities,
                              selectedQn:
                                  _session.biliQuality ??
                                  _pgcPlayback!.actualQn,
                              accent: accent,
                              onSelected: (qn) =>
                                  unawaited(_switchPgcQuality(qn)),
                            ),
                            const SizedBox(width: 6),
                          ],
                          _VolumeControl(
                            volume: _session.volume,
                            onChanged: (value) =>
                                unawaited(_session.setVolume(value)),
                            onCommit: () => unawaited(_volumePersistence.flush()),
                            onToggleMute: () =>
                                unawaited(_session.toggleMute()),
                          ),
                          const SizedBox(width: 6),
                          ValueListenableBuilder<double>(
                            valueListenable: _session.rateNotifier,
                            builder: (context, rate, _) => _RateButton(
                              rate: rate,
                              accent: accent,
                              onSelected: _setPlaybackRate,
                            ),
                          ),
                          const SizedBox(width: 6),
                        ] else
                          _ControlIconButton(
                            icon: _session.volume <= 0
                                ? Icons.volume_off_rounded
                                : Icons.volume_up_rounded,
                            tooltip: '音量',
                            size: controlSize,
                            iconSize: iconSize,
                            onTap: () => unawaited(_session.toggleMute()),
                          ),
                        AnimeShaderButton(
                          key: _shaderButtonKey,
                          enabled: _shaderEnabled,
                          profile: _shaderProfile,
                          tier: settings.animeShaderTier,
                          accent: accent,
                          busy: _shaderBusy,
                          compact: narrow,
                          onTap: _toggleShaderMenu,
                        ),
                        const SizedBox(width: 4),
                        if (!tight) ...[
                          _ControlIconButton(
                            key: _audioButtonKey,
                            icon: Icons.graphic_eq_rounded,
                            tooltip: settings.audioNormalizationEnabled
                                ? '自动音量均衡：开'
                                : '自动音量均衡：关',
                            size: controlSize,
                            iconSize: iconSize,
                            active: settings.audioNormalizationEnabled,
                            onTap: _toggleAudioMenu,
                          ),
                          const SizedBox(width: 4),
                        ],
                        if (!narrow) ...[
                          _DanmakuMenuButton(
                            enabled: danmakuEnabled,
                            offset: _danmakuOffset,
                            size: controlSize,
                            iconSize: iconSize,
                            onToggle: () => unawaited(_toggleDanmaku()),
                            onOffset: _setDanmakuOffset,
                          ),
                          _ControlIconButton(
                            icon: Icons.ad_units_rounded,
                            tooltip: skipAds ? '跳过广告：开' : '跳过广告：关',
                            size: controlSize,
                            iconSize: iconSize,
                            active: skipAds,
                            inactiveColor: Colors.white30,
                            onTap: () => unawaited(_toggleSkipAds()),
                          ),
                        ] else
                          ValueListenableBuilder<double>(
                            valueListenable: _session.rateNotifier,
                            builder: (context, currentRate, _) =>
                                PiliPopoverMenu<String>(
                            tooltip: '更多播放选项',
                            width: 190,
                            onSelected: (value) {
                              if (value.startsWith('rate:')) {
                                final rate = double.tryParse(
                                  value.substring('rate:'.length),
                                );
                                if (rate != null) {
                                  _setPlaybackRate(rate);
                                }
                                return;
                              }
                              if (value.startsWith('offset:')) {
                                final seconds = double.tryParse(
                                  value.substring('offset:'.length),
                                );
                                if (seconds != null) {
                                  _setDanmakuOffset(
                                    Duration(
                                      milliseconds: (seconds * 1000).round(),
                                    ),
                                  );
                                }
                                return;
                              }
                              switch (value) {
                                case 'audio':
                                  _toggleAudioMenu();
                                case 'danmaku':
                                  unawaited(_toggleDanmaku());
                                case 'ads':
                                  unawaited(_toggleSkipAds());
                              }
                            },
                            items: [
                              PiliPopoverMenuItem(
                                value: 'audio',
                                label: settings.audioNormalizationEnabled
                                    ? '自动音量均衡：开'
                                    : '自动音量均衡：关',
                                icon: Icons.graphic_eq_rounded,
                                dividerAfter: true,
                              ),
                              for (final value in const [
                                0.75,
                                1.0,
                                1.25,
                                1.5,
                                2.0,
                              ])
                                PiliPopoverMenuItem(
                                  value: 'rate:$value',
                                  label: '${value}x',
                                  selected:
                                      (currentRate - value).abs() < 0.001,
                                  dividerAfter: value == 2.0,
                                ),
                              PiliPopoverMenuItem(
                                value: 'danmaku',
                                label: danmakuEnabled ? '关闭弹幕' : '开启弹幕',
                                icon: danmakuEnabled
                                    ? Icons.chat_bubble_rounded
                                    : Icons.chat_bubble_outline_rounded,
                                dividerAfter: true,
                              ),
                              for (final value in const [
                                -2.0,
                                -0.5,
                                0.0,
                                0.5,
                                2.0,
                              ])
                                PiliPopoverMenuItem(
                                  value: 'offset:$value',
                                  label: value == 0
                                      ? '弹幕偏移 0.0s'
                                      : '弹幕偏移 ${value > 0 ? '+' : ''}${value.toStringAsFixed(1)}s',
                                  selected:
                                      (_danmakuOffset.inMilliseconds -
                                              value * 1000)
                                          .abs() <
                                      1,
                                ),
                              PiliPopoverMenuItem(
                                value: 'ads',
                                label: skipAds ? '不跳过广告' : '跳过广告',
                                icon: Icons.ad_units_rounded,
                              ),
                            ],
                            trigger: SizedBox(
                              width: controlSize,
                              height: 38,
                              child: Icon(
                                Icons.tune_rounded,
                                size: iconSize,
                                color: Colors.white70,
                              ),
                            ),
                          ),
                          ),
                        _ControlIconButton(
                          icon: Icons.view_sidebar_outlined,
                          tooltip: '线路 / 选集',
                          size: controlSize,
                          iconSize: iconSize,
                          active: fullscreen
                              ? _fullscreenSidebarOpen
                              : (wide && _showEpisodePanel),
                          onTap: () =>
                              _toggleEpisodePanel(wide, fullscreen: fullscreen),
                        ),
                        const SizedBox(width: 4),
                        _ControlIconButton(
                          icon: _fullscreen
                              ? Icons.fullscreen_exit_rounded
                              : Icons.fullscreen_rounded,
                          tooltip: _fullscreen ? '退出全屏' : '全屏',
                          size: controlSize,
                          iconSize: iconSize,
                          onTap: _toggleFullscreen,
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  void _maybeLoadDanmaku() {
    if (!_isAlive) return;
    final episode = _currentEpisode;
    if (episode == null) return;
    if (!ref.read(appSettingsProvider).animeDanmakuEnabled) {
      _danmaku.setVisible(false);
      _session.danmakuVisible = false;
      return;
    }
    if (!_session.ready || _session.effectiveDuration <= Duration.zero) return;
    if (_danmakuEpisodeUrl == episode.url || _danmakuLoading) return;
    unawaited(_loadDanmaku());
  }

  Future<bool> _loadDanmaku({
    bool announceMiss = false,
    bool isRetry = false,
  }) async {
    if (!_isAlive) return false;
    final episode = _currentEpisode;
    final detail = _detail;
    if (episode == null || detail == null || _danmakuLoading) return false;
    if (!isRetry) {
      _danmakuRetryAttempts = 0;
    }
    _danmakuRetryTimer?.cancel();
    _danmakuRetryTimer = null;
    final loadId = ++_danmakuLoadId;
    _danmakuLoading = true;
    _danmakuFailed = false;
    _danmakuEpisodeUrl = episode.url;
    _danmakuCancel?.cancel();
    final cancel = _danmakuCancel = CancelToken();
    final route = detail.routes[_routeIndex];
    final enabled = ref.read(appSettingsProvider).animeDanmakuEnabled;
    if (!enabled) {
      _danmakuLoading = false;
      _danmaku.setVisible(false);
      _session.danmakuVisible = false;
      return false;
    }
    _danmaku.setVisible(true);
    _session.danmakuVisible = true;
    _danmaku.clear(notify: false);
    final profiler = FirstFrameProfiler.instance;
    final pgcEpisode = _pgcEpisode;
    profiler.mark(
      'danmaku_load_start',
      detail: 'cid=${pgcEpisode?.cid ?? 0} attempt=${_danmakuRetryAttempts + 1}',
    );
    try {
      final service = await ref.read(animeDanmakuServiceProvider.future);
      if (cancel.isCancelled || !_isAlive || loadId != _danmakuLoadId) {
        return false;
      }
      profiler.mark('danmaku_service_ready');
      final title = detail.title.isNotEmpty ? detail.title : _displayTitle;
      final result = await service.load(
        AnimeDanmakuQuery(
          title: title,
          episodeTitle: episode.title,
          episodeIndex: _episodeIndex,
          routeEpisodeCount: route.episodes.length,
          seasonId: widget.request.seasonId,
          officialCid: pgcEpisode?.cid ?? 0,
          officialAid: pgcEpisode?.aid ?? 0,
          officialBvid: pgcEpisode?.bvid ?? '',
          duration: _session.effectiveDuration,
        ),
        cancelToken: cancel,
      );
      if (cancel.isCancelled || !_isAlive || loadId != _danmakuLoadId) {
        return false;
      }
      if (result == null) {
        _danmakuRetryAttempts = 0;
        _danmakuFailed = false;
        _danmaku.clear();
        if (announceMiss) {
          _osd.showMessage('未匹配到弹幕', Icons.chat_bubble_outline_rounded);
        }
        return false;
      }
      _danmakuRetryAttempts = 0;
      _danmakuFailed = false;
      _danmaku.setComments(
        result.comments,
        position: _session.position,
        label: result.providerLabel,
      );
      profiler.mark(
        'danmaku_loaded',
        detail:
            'count=${result.comments.length} '
            'provider=${result.providerLabel}',
      );
      return true;
    } catch (error) {
      if (!_isAlive || cancel.isCancelled || loadId != _danmakuLoadId) {
        return false;
      }
      _danmakuFailed = true;
      debugPrint(
        '[anime-danmaku] load failed '
        '(attempt ${_danmakuRetryAttempts + 1}): $error',
      );
      if (_danmakuRetryAttempts < _maxDanmakuRetries) {
        final delay = Duration(seconds: _danmakuRetryAttempts == 0 ? 2 : 5);
        _danmakuRetryAttempts++;
        _danmakuRetryTimer = Timer(delay, () {
          _danmakuRetryTimer = null;
          if (!_isAlive || _danmakuLoading) return;
          if (!ref.read(appSettingsProvider).animeDanmakuEnabled) return;
          if (_currentEpisode?.url != episode.url) return;
          unawaited(_loadDanmaku(isRetry: true));
        });
      } else if (announceMiss) {
        _osd.showMessage('弹幕加载失败', Icons.error_outline_rounded);
      }
      return false;
    } finally {
      if (loadId == _danmakuLoadId) _danmakuLoading = false;
    }
  }

  void _setDanmakuOffset(Duration value) {
    _danmaku.setOffset(value);
    setState(() => _danmakuOffset = _danmaku.offset);
    final ms = _danmaku.offset.inMilliseconds;
    final text = ms == 0
        ? '弹幕偏移已重置'
        : '弹幕偏移 ${ms > 0 ? '+' : ''}${(ms / 1000).toStringAsFixed(1)}s';
    _osd.showMessage(text, Icons.chat_bubble_outline_rounded);
  }

  Future<void> _toggleDanmaku() async {
    final enabled = ref.read(appSettingsProvider).animeDanmakuEnabled;
    final next = !enabled;
    await ref.read(appSettingsProvider.notifier).setAnimeDanmakuEnabled(next);
    if (!_isAlive) return;
    _danmaku.setVisible(next);
    _session.danmakuVisible = next;
    if (!next) {
      _danmakuRetryTimer?.cancel();
      _danmakuRetryTimer = null;
      _danmakuCancel?.cancel();
      _danmakuCancel = null;
      _danmakuLoadId++;
      _danmakuLoading = false;
      _danmakuFailed = false;
      _danmakuRetryAttempts = 0;
      _danmakuEpisodeUrl = null;
      _osd.showMessage('已关闭弹幕', Icons.chat_bubble_outline_rounded);
      return;
    }
    if (_danmaku.hasComments) {
      _osd.showMessage('已开启弹幕', Icons.chat_bubble_rounded);
      return;
    }
    if (_danmakuLoading) return;
    if (!_session.ready || _session.effectiveDuration <= Duration.zero) {
      _osd.showMessage('已开启弹幕', Icons.chat_bubble_rounded);
      _maybeLoadDanmaku();
      return;
    }
    if (_danmakuEpisodeUrl == _currentEpisode?.url && !_danmakuFailed) {
      _osd.showMessage('未匹配到弹幕', Icons.chat_bubble_outline_rounded);
      return;
    }
    final matched = await _loadDanmaku(announceMiss: true);
    if (matched && _isAlive) {
      _osd.showMessage('已开启弹幕', Icons.chat_bubble_rounded);
    }
  }

  Future<void> _toggleSkipAds() async {
    final enabled = ref.read(appSettingsProvider).animeSkipAds;
    final next = !enabled;
    await ref.read(appSettingsProvider.notifier).setAnimeSkipAds(next);
    if (!_isAlive) return;
    final episode = _currentEpisode;
    if (episode != null) {
      await _playEpisode(
        _routeIndex,
        _episodeIndex,
        initialPosition: _session.position,
        force: true,
      );
    }
    if (_isAlive) {
      _osd.showMessage(next ? '已开启跳过广告' : '已关闭跳过广告', Icons.ad_units_rounded);
    }
  }

  void _showEpisodeSheet(AnimeDetail detail) {
    final season = _pgcSeason;
    final watchedKeys =
        ref.watch(watchedEpisodesProvider).asData?.value[_watchMediaKey()] ??
        const <String>{};
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1B1B1F),
      builder: (context) => SizedBox(
        height: 440,
        child: Theme(
          data: _episodePanelTheme(context),
          child: widget.request.isPgc && season != null
              ? AnimePgcPanel(
                  season: season,
                  watchedKeys: watchedKeys,
                  currentEpisodeIndex: _pgcEpisode?.index ?? _episodeIndex,
                  officialActive: _pendingSourceId == null
                      ? _pgcOfficialActive
                      : _pendingSourceId == 'bili_pgc',
                  currentSourceId:
                      _pendingSourceId ?? _source?.id ?? 'bili_pgc',
                  sourceLabel: _sourceLabel,
                  officialRestricted:
                      _pgcRestricted ||
                      (_pgcPlayback != null && !_pgcPlayback!.playable),
                  sources: ref.read(animeRankedSourcesProvider),
                  notice: _pgcNotice,
                  onOfficial: () {
                    Navigator.of(context).pop();
                    unawaited(_selectPgcOfficial());
                  },
                  onSource: (source) {
                    Navigator.of(context).pop();
                    unawaited(_selectPgcSource(source));
                  },
                  onNextSource: () {
                    Navigator.of(context).pop();
                    unawaited(_switchToNextSource());
                  },
                  onEpisode: (episode) {
                    Navigator.of(context).pop();
                    unawaited(_playPgcEpisode(episode));
                  },
                  onSearchAgain: () {
                    Navigator.of(context).pop();
                    unawaited(_searchPgcSourceAgain());
                  },
                )
              : AnimeEpisodePanel(
                  detail: detail,
                  routeIndex: _routeIndex,
                  episodeIndex: _episodeIndex,
                  sourceName: _source?.name ?? widget.request.hit.sourceName,
                  watchedKeys: watchedKeys,
                  episodeWatchKey: _sourceEpisodeWatchKey,
                  onSwitchSource: () {
                    Navigator.of(context).pop();
                    unawaited(_switchToNextSource());
                  },
                  onRoute: (index) => setState(() {
                    _routeIndex = index;
                    _episodeIndex = 0;
                  }),
                  onEpisode: (index) {
                    Navigator.of(context).pop();
                    unawaited(_playEpisode(_routeIndex, index));
                  },
                ),
        ),
      ),
    );
  }
}

class _AnimeProgressBar extends StatefulWidget {
  const _AnimeProgressBar({
    required this.position,
    required this.duration,
    required this.buffered,
    required this.onSeek,
  });

  final Duration position;
  final Duration duration;
  final Duration buffered;
  final ValueChanged<double> onSeek;

  @override
  State<_AnimeProgressBar> createState() => _AnimeProgressBarState();
}

class _AnimeProgressBarState extends State<_AnimeProgressBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _hoverCtrl;
  double? _hoverFraction;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    _hoverCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 140),
    );
  }

  @override
  void dispose() {
    _hoverCtrl.dispose();
    super.dispose();
  }

  void _seekAt(double dx, double width) {
    if (width <= 0) return;
    final fraction = (dx / width).clamp(0.0, 1.0);
    setState(() => _hoverFraction = fraction);
    widget.onSeek(fraction);
  }

  @override
  Widget build(BuildContext context) {
    final primary = _episodePanelTheme(context).colorScheme.primary;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final progress = widget.duration.inMilliseconds <= 0
            ? 0.0
            : (widget.position.inMilliseconds / widget.duration.inMilliseconds)
                  .clamp(0.0, 1.0);
        final buffered = widget.duration.inMilliseconds <= 0
            ? 0.0
            : (widget.buffered.inMilliseconds / widget.duration.inMilliseconds)
                  .clamp(0.0, 1.0);
        final fraction = _hoverFraction;
        return MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => _hoverCtrl.forward(),
          onExit: (_) {
            _hoverCtrl.reverse();
            if (!_dragging) setState(() => _hoverFraction = null);
          },
          onHover: (event) {
            if (width <= 0) return;
            setState(
              () => _hoverFraction = (event.localPosition.dx / width).clamp(
                0.0,
                1.0,
              ),
            );
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (details) => _seekAt(details.localPosition.dx, width),
            onHorizontalDragStart: (details) {
              setState(() => _dragging = true);
              _seekAt(details.localPosition.dx, width);
            },
            onHorizontalDragUpdate: (details) =>
                _seekAt(details.localPosition.dx, width),
            onHorizontalDragEnd: (_) => setState(() => _dragging = false),
            onHorizontalDragCancel: () => setState(() => _dragging = false),
            child: SizedBox(
              height: 20,
              width: double.infinity,
              child: AnimatedBuilder(
                animation: _hoverCtrl,
                builder: (context, _) {
                  final t = Curves.easeOutCubic.transform(_hoverCtrl.value);
                  final trackHeight = 3 + 2 * t;
                  final showThumb = t > 0.01 || _dragging;
                  final top = (20 - trackHeight) / 2;
                  return Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.centerLeft,
                    children: [
                      Positioned(
                        left: 0,
                        right: 0,
                        top: top,
                        height: trackHeight,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.10),
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                      Positioned(
                        left: 0,
                        width: width * buffered,
                        top: top,
                        height: trackHeight,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.22),
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                      Positioned(
                        left: 0,
                        width: width * progress,
                        top: top,
                        height: trackHeight,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: primary,
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                      if (showThumb)
                        Positioned(
                          left: (width * progress - 6).clamp(
                            0.0,
                            width <= 12 ? 0.0 : width - 12,
                          ),
                          top: 4,
                          child: Container(
                            width: 12,
                            height: 12,
                            decoration: const BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      if (fraction != null)
                        Positioned(
                          left: (width * fraction - 24).clamp(
                            0.0,
                            width <= 48 ? 0.0 : width - 48,
                          ),
                          top: -24,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1B1B1F),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.10),
                              ),
                            ),
                            child: Text(
                              formatSeconds(
                                (widget.duration.inMilliseconds *
                                        fraction /
                                        1000)
                                    .round(),
                              ),
                              style: const TextStyle(
                                fontSize: 10.5,
                                height: 1.1,
                                color: Color(0xFFE4E4E7),
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}

class _DanmakuMenuButton extends StatefulWidget {
  const _DanmakuMenuButton({
    required this.enabled,
    required this.offset,
    required this.size,
    required this.iconSize,
    required this.onToggle,
    required this.onOffset,
  });

  final bool enabled;
  final Duration offset;
  final double size;
  final double iconSize;
  final VoidCallback onToggle;
  final ValueChanged<Duration> onOffset;

  @override
  State<_DanmakuMenuButton> createState() => _DanmakuMenuButtonState();
}

class _DanmakuMenuButtonState extends State<_DanmakuMenuButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final seconds = widget.offset.inMilliseconds / 1000;
    final offsetLabel = seconds == 0
        ? '偏移 0.0s'
        : '偏移 ${seconds > 0 ? '+' : ''}${seconds.toStringAsFixed(1)}s';
    return PiliPopoverMenu<String>(
      tooltip: '弹幕设置 · $offsetLabel',
      width: 190,
      onSelected: (value) {
        if (value == 'toggle') {
          widget.onToggle();
          return;
        }
        final ms = double.tryParse(value);
        if (ms != null) {
          widget.onOffset(Duration(milliseconds: (ms * 1000).round()));
        }
      },
      items: [
        PiliPopoverMenuItem(
          value: 'toggle',
          label: widget.enabled ? '关闭弹幕' : '开启弹幕',
          icon: widget.enabled
              ? Icons.chat_bubble_rounded
              : Icons.chat_bubble_outline_rounded,
          dividerAfter: true,
        ),
        for (final value in const [-2.0, -0.5, 0.0, 0.5, 2.0])
          PiliPopoverMenuItem(
            value: '$value',
            label: value == 0
                ? '偏移 0.0s'
                : '偏移 ${value > 0 ? '+' : ''}${value.toStringAsFixed(1)}s',
            selected: (seconds - value).abs() < 0.001,
          ),
      ],
      trigger: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOutCubic,
          width: widget.size,
          height: widget.size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: widget.enabled && _hover
                ? Colors.white.withValues(alpha: 0.10)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(
            widget.enabled
                ? Icons.chat_bubble_rounded
                : Icons.chat_bubble_outline_rounded,
            size: widget.iconSize,
            color: widget.enabled
                ? Colors.white
                : _hover
                ? Colors.white70
                : Colors.white30,
          ),
        ),
      ),
    );
  }
}

class _ControlIconButton extends StatefulWidget {
  const _ControlIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.enabled = true,
    this.active = false,
    this.size = 32,
    this.iconSize = 19,
    this.inactiveColor = Colors.white70,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool enabled;
  final bool active;
  final double size;
  final double iconSize;
  final Color inactiveColor;

  @override
  State<_ControlIconButton> createState() => _ControlIconButtonState();
}

class _ControlIconButtonState extends State<_ControlIconButton> {
  bool _hover = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled && widget.onTap != null;
    final color = !enabled
        ? Colors.white24
        : _hover
        ? Colors.white
        : widget.active
        ? Colors.white
        : widget.inactiveColor;
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() {
          _hover = false;
          _pressed = false;
        }),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
          onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
          onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
          onTap: enabled ? widget.onTap : null,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            curve: Curves.easeOutCubic,
            width: widget.size,
            height: widget.size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: enabled && (_pressed || _hover)
                  ? Colors.white.withValues(alpha: _pressed ? 0.16 : 0.10)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(widget.icon, size: widget.iconSize, color: color),
          ),
        ),
      ),
    );
  }
}

class _TimeStamp extends StatelessWidget {
  const _TimeStamp({
    required this.positionNotifier,
    required this.duration,
    required this.compact,
  });

  final ValueListenable<Duration> positionNotifier;
  final Duration duration;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Duration>(
      valueListenable: positionNotifier,
      builder: (context, position, _) => Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: formatSeconds(position.inSeconds),
              style: const TextStyle(color: Color(0xFFE4E4E7)),
            ),
            TextSpan(
              text: ' / ${formatSeconds(duration.inSeconds)}',
              style: const TextStyle(color: Color(0xFF8E8E96)),
            ),
          ],
        ),
        maxLines: 1,
        style: TextStyle(
          fontSize: compact ? 9.5 : 11,
          height: 1,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _VolumeControl extends StatefulWidget {
  const _VolumeControl({
    required this.volume,
    required this.onChanged,
    required this.onToggleMute,
    this.onCommit,
  });

  final double volume;
  final ValueChanged<double> onChanged;
  final VoidCallback onToggleMute;
  final VoidCallback? onCommit;

  @override
  State<_VolumeControl> createState() => _VolumeControlState();
}

class _VolumeControlState extends State<_VolumeControl> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Listener(
        onPointerSignal: (event) {
          if (event is! PointerScrollEvent) return;
          final delta = event.scrollDelta.dy;
          if (delta == 0) return;
          widget.onChanged((widget.volume - delta.sign * 5).clamp(0.0, 100.0));
          widget.onCommit?.call();
        },
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOutCubic,
              width: _hover ? 68 : 0,
              height: 16,
              clipBehavior: Clip.hardEdge,
              decoration: const BoxDecoration(),
              child: SizedBox(
                width: 68,
                child: _MiniVolumeBar(
                  value: widget.volume,
                  onChanged: widget.onChanged,
                  onCommit: widget.onCommit,
                ),
              ),
            ),
            const SizedBox(width: 6),
            _ControlIconButton(
              icon: widget.volume <= 0
                  ? Icons.volume_off_rounded
                  : Icons.volume_up_rounded,
              tooltip: '音量',
              size: 32,
              iconSize: 19,
              onTap: widget.onToggleMute,
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniVolumeBar extends StatelessWidget {
  const _MiniVolumeBar({
    required this.value,
    required this.onChanged,
    this.onCommit,
  });

  final double value;
  final ValueChanged<double> onChanged;
  final VoidCallback? onCommit;

  void _seek(double dx, double width) {
    if (width <= 0) return;
    onChanged((dx / width * 100).clamp(0.0, 100.0));
  }

  @override
  Widget build(BuildContext context) {
    final primary = _episodePanelTheme(context).colorScheme.primary;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final fraction = (value / 100).clamp(0.0, 1.0);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (details) => _seek(details.localPosition.dx, width),
          onTapUp: (_) => onCommit?.call(),
          onHorizontalDragUpdate: (details) =>
              _seek(details.localPosition.dx, width),
          onHorizontalDragEnd: (_) => onCommit?.call(),
          onHorizontalDragCancel: () => onCommit?.call(),
          child: SizedBox(
            height: 16,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                Positioned(
                  left: 0,
                  right: 0,
                  top: 6.5,
                  height: 3,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  width: width * fraction,
                  top: 6.5,
                  height: 3,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: primary,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                Positioned(
                  left: (width * fraction - 4).clamp(
                    0.0,
                    width <= 8 ? 0.0 : width - 8,
                  ),
                  top: 4,
                  child: Container(
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _PgcQualityButton extends StatefulWidget {
  const _PgcQualityButton({
    required this.qualities,
    required this.selectedQn,
    required this.accent,
    required this.onSelected,
  });

  final List<QualityOption> qualities;
  final int selectedQn;
  final Color accent;
  final ValueChanged<int> onSelected;

  @override
  State<_PgcQualityButton> createState() => _PgcQualityButtonState();
}

class _PgcQualityButtonState extends State<_PgcQualityButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.qualities
        .where((option) => option.qn == widget.selectedQn)
        .map((option) => option.label)
        .firstOrNull;
    final label = selected ?? '清晰度';
    return PiliPopoverMenu<int>(
      tooltip: '清晰度',
      width: 190,
      onSelected: widget.onSelected,
      items: [
        for (final option in widget.qualities)
          PiliPopoverMenuItem(
            value: option.qn,
            label: option.label,
            selected: option.qn == widget.selectedQn,
          ),
      ],
      trigger: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOutCubic,
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _hover
                ? Colors.white.withValues(alpha: 0.10)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            label,
            maxLines: 1,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              color: widget.accent,
            ),
          ),
        ),
      ),
    );
  }
}

class _RateButton extends StatefulWidget {
  const _RateButton({
    required this.rate,
    required this.accent,
    required this.onSelected,
  });

  final double rate;
  final Color accent;
  final ValueChanged<double> onSelected;

  @override
  State<_RateButton> createState() => _RateButtonState();
}

class _RateButtonState extends State<_RateButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final active = widget.rate != 1;
    return PiliPopoverMenu<double>(
      tooltip: '倍速',
      width: 150,
      onSelected: widget.onSelected,
      items: [
        for (final value in const [0.75, 1.0, 1.25, 1.5, 2.0])
          PiliPopoverMenuItem(
            value: value,
            label: '${value}x',
            selected: (value - widget.rate).abs() < 0.001,
          ),
      ],
      trigger: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOutCubic,
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _hover
                ? Colors.white.withValues(alpha: 0.10)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            '${widget.rate}x',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: active ? widget.accent : const Color(0xFFB4B4BE),
            ),
          ),
        ),
      ),
    );
  }
}

class _ShaderNotice extends StatelessWidget {
  const _ShaderNotice({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final accent = _episodePanelTheme(context).colorScheme.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xF21B1B1F),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        boxShadow: const [
          BoxShadow(
            color: Colors.black54,
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.hd_rounded, size: 14, color: accent),
          const SizedBox(width: 6),
          Text(
            text,
            style: const TextStyle(fontSize: 11, color: Color(0xFFE4E4E7)),
          ),
        ],
      ),
    );
  }
}

ThemeData _episodePanelTheme(BuildContext context) {
  final theme = Theme.of(context);
  return theme.copyWith(
    colorScheme: ColorScheme.fromSeed(
      seedColor: theme.colorScheme.primary,
      brightness: Brightness.dark,
    ),
  );
}

class AnimePgcPanel extends StatefulWidget {
  const AnimePgcPanel({
    super.key,
    required this.season,
    required this.currentEpisodeIndex,
    required this.officialActive,
    required this.currentSourceId,
    required this.sourceLabel,
    required this.officialRestricted,
    required this.sources,
    required this.notice,
    required this.onOfficial,
    required this.onSource,
    required this.onNextSource,
    required this.onEpisode,
    required this.onSearchAgain,
    this.watchedKeys = const <String>{},
    this.sidePanel = false,
  });

  final PgcSeason season;
  final int currentEpisodeIndex;
  final Set<String> watchedKeys;
  final bool officialActive;
  final String currentSourceId;
  final String sourceLabel;
  final bool officialRestricted;
  final List<AnimeSource> sources;
  final String notice;
  final VoidCallback onOfficial;
  final ValueChanged<AnimeSource> onSource;
  final VoidCallback onNextSource;
  final ValueChanged<PgcEpisode> onEpisode;
  final VoidCallback onSearchAgain;
  final bool sidePanel;

  @override
  State<AnimePgcPanel> createState() => _AnimePgcPanelState();
}

class _AnimePgcPanelState extends State<AnimePgcPanel> {
  final _scroll = ScrollController();
  final _currentKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensureCurrent());
  }

  @override
  void didUpdateWidget(covariant AnimePgcPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentEpisodeIndex != widget.currentEpisodeIndex) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _ensureCurrent());
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _ensureCurrent() {
    if (!mounted) return;
    final target = _currentKey.currentContext;
    if (target == null) return;
    Scrollable.ensureVisible(
      target,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      alignment: 0.5,
    );
  }

  static const _officialChoice = 'official';
  static const _slowHeaderChoice = 'slow-header';
  static const _sourceChoicePrefix = 'source:';

  AnimeSource? _currentSource() {
    for (final source in widget.sources) {
      if (source.id == widget.currentSourceId) return source;
    }
    return null;
  }

  int _latencyRank(AnimeSource source) {
    if (source.latencyMs < 0) return 0x7fffffff;
    if (source.latencyMs == 0) return 0x3fffffff;
    return source.latencyMs;
  }

  List<AnimeSource> _sortByLatency(Iterable<AnimeSource> sources) {
    final indexed = sources.toList().asMap().entries.toList();
    indexed.sort((a, b) {
      final rank = _latencyRank(a.value).compareTo(_latencyRank(b.value));
      if (rank != 0) return rank;
      return a.key.compareTo(b.key);
    });
    return [for (final entry in indexed) entry.value];
  }

  String _latencyLabel(AnimeSource source) =>
      formatAnimeLatencyLabel(source.latencyMs, probeError: source.probeError);

  Color _latencyTone(int latencyMs) {
    if (latencyMs < 0) return const Color(0xFFD98A8A);
    if (latencyMs == 0) return const Color(0xFF6A6A74);
    if (latencyMs < 300) return const Color(0xFF7BCF9B);
    if (latencyMs <= 800) return const Color(0xFFE8C46A);
    if (latencyMs <= 2500) return const Color(0xFFE0A070);
    return const Color(0xFFD98A8A);
  }

  void _selectChoice(String value) {
    if (value == _officialChoice) {
      widget.onOfficial();
      return;
    }
    if (!value.startsWith(_sourceChoicePrefix)) return;
    final id = value.substring(_sourceChoicePrefix.length);
    for (final source in widget.sources) {
      if (source.id == id) {
        widget.onSource(source);
        return;
      }
    }
  }

  PiliPopoverMenuItem<String> _sourceItem(
    AnimeSource source, {
    required bool selected,
    required bool slow,
  }) {
    final tone = _latencyTone(source.latencyMs);
    return PiliPopoverMenuItem(
      value: '$_sourceChoicePrefix${source.id}',
      label: formatSourceDisplayName(source.name),
      tooltip: source.name,
      key: ValueKey('pgc-source-${source.id}'),
      selected: selected,
      opacity: slow ? 0.55 : 1,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _latencyLabel(source),
            style: TextStyle(
              fontFamily: 'Consolas',
              fontSize: 11.5,
              color: const Color(0xFF8E8E96),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(width: 6),
          _PgcLatencyDot(color: tone),
        ],
      ),
    );
  }

  Widget _buildSourceChooser(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final officialLabel = widget.officialRestricted ? 'B站官源（受限）' : 'B站官源';
    final current = _currentSource();
    final officialActive = widget.officialActive;
    final currentLabel = officialActive
        ? officialLabel
        : (current?.name ?? widget.sourceLabel);
    final normal = <AnimeSource>[];
    final slow = <AnimeSource>[];
    for (final source in widget.sources) {
      if (source.latencyMs < 0 || source.latencyMs > 2500) {
        slow.add(source);
      } else {
        normal.add(source);
      }
    }
    final normalSorted = _sortByLatency(normal);
    final slowSorted = _sortByLatency(slow);
    final items = <PiliPopoverMenuItem<String>>[
      PiliPopoverMenuItem(
        value: _officialChoice,
        label: officialLabel,
        selected: officialActive,
        key: const ValueKey('pgc-source-official'),
      ),
      for (final source in normalSorted)
        _sourceItem(
          source,
          selected: !officialActive && source.id == widget.currentSourceId,
          slow: false,
        ),
      if (slowSorted.isNotEmpty) ...[
        const PiliPopoverMenuItem(
          value: _slowHeaderChoice,
          label: '较慢 / 备用源',
          key: ValueKey('pgc-source-slow-header'),
          isHeader: true,
          enabled: false,
        ),
        for (final source in slowSorted)
          _sourceItem(
            source,
            selected: !officialActive && source.id == widget.currentSourceId,
            slow: true,
          ),
      ],
    ];
    final currentLatency = officialActive ? null : current?.latencyMs;
    final currentProbeError = officialActive ? '' : (current?.probeError ?? '');

    return Row(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) => PiliPopoverMenu<String>(
              width: constraints.maxWidth,
              tooltip: currentLabel,
              items: items,
              onSelected: _selectChoice,
              trigger: _PgcSourceSelector(
                key: const Key('pgc-source-selector'),
                label: formatSourceDisplayName(currentLabel),
                latencyMs: currentLatency,
                probeError: currentProbeError,
                official: officialActive,
                total: widget.sources.length + 1,
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        _PgcNextSourceButton(
          key: const Key('pgc-next-source'),
          accent: cs.primary,
          onTap: widget.onNextSource,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final season = widget.season;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xFF1B1B1F),
        border: widget.sidePanel
            ? Border(
                left: BorderSide(color: Colors.white.withValues(alpha: 0.06)),
              )
            : null,
      ),
      child: ListView(
        controller: _scroll,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Tooltip(
                      message: widget.sourceLabel,
                      waitDuration: const Duration(milliseconds: 400),
                      child: Text(
                        formatSourceDisplayName(widget.sourceLabel),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: Color(0xFFE4E4E7),
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.season.isMovie
                          ? '电影 · 共 ${widget.season.episodes.length} 集'
                          : '共 ${widget.season.episodes.length} 集',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 10,
                        color: Color(0xFF8E8E96),
                      ),
                    ),
                  ],
                ),
              ),
              TextButton.icon(
                onPressed: widget.onSearchAgain,
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 28),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  foregroundColor: const Color(0xFFB4B4BE),
                  textStyle: const TextStyle(fontSize: 11),
                ),
                icon: const Icon(Icons.search_rounded, size: 14),
                label: const Text('改词重搜'),
              ),
            ],
          ),
          if (widget.notice.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              widget.notice,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10.5, color: cs.primary),
            ),
          ],
          const SizedBox(height: 8),
          Container(height: 1, color: Colors.white.withValues(alpha: 0.06)),
          const SizedBox(height: 14),
          const _SectionLabel('播放源'),
          const SizedBox(height: 8),
          _buildSourceChooser(context),
          if (season.isMovie) ...[
            const SizedBox(height: 18),
            _PgcMovieInfo(season: season),
          ] else ...[
            const SizedBox(height: 18),
            _SectionLabel('选集 (${season.episodes.length})'),
            const SizedBox(height: 8),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              padding: EdgeInsets.zero,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                crossAxisSpacing: 8,
                mainAxisSpacing: 8,
                mainAxisExtent: 36,
              ),
              itemCount: season.episodes.length,
              itemBuilder: (context, index) {
                final episode = season.episodes[index];
                final selected = index == widget.currentEpisodeIndex;
                return _EpisodeTile(
                  key: selected
                      ? _currentKey
                      : ValueKey('pgc-episode-${episode.epId}'),
                  title: episode.displayTitle,
                  selected: selected,
                  watched: !selected &&
                      widget.watchedKeys.contains(
                        pgcEpisodeWatchKey(widget.season.seasonId, episode.epId),
                      ),
                  onTap: () => widget.onEpisode(episode),
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}

class _PgcSourceSelector extends StatefulWidget {
  const _PgcSourceSelector({
    super.key,
    required this.label,
    required this.latencyMs,
    this.probeError = '',
    required this.official,
    required this.total,
  });

  final String label;
  final int? latencyMs;
  final String probeError;
  final bool official;
  final int total;

  @override
  State<_PgcSourceSelector> createState() => _PgcSourceSelectorState();
}

class _PgcSourceSelectorState extends State<_PgcSourceSelector> {
  bool _hover = false;

  Color _tone(Color accent) {
    if (widget.official) return accent;
    final latency = widget.latencyMs;
    if (latency == null || latency == 0) return const Color(0xFF6A6A74);
    if (latency < 0) return const Color(0xFFD98A8A);
    if (latency < 300) return const Color(0xFF7BCF9B);
    if (latency <= 800) return const Color(0xFFE8C46A);
    if (latency <= 2500) return const Color(0xFFE0A070);
    return const Color(0xFFD98A8A);
  }

  String? get _latencyText {
    if (widget.official) return null;
    final latency = widget.latencyMs;
    if (latency == null) return null;
    return formatAnimeLatencyLabel(latency, probeError: widget.probeError);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOutCubic,
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: const Color(0xFF202026),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: _hover
                ? cs.primary.withValues(alpha: 0.40)
                : Colors.white.withValues(alpha: 0.08),
          ),
        ),
        child: Row(
          children: [
            _PgcLatencyDot(color: _tone(cs.primary)),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFFF4F4F5),
                ),
              ),
            ),
            if (_latencyText != null) ...[
              const SizedBox(width: 8),
              Text(
                _latencyText!,
                style: const TextStyle(
                  fontFamily: 'Consolas',
                  fontSize: 11.5,
                  color: Color(0xFF8E8E96),
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
            const SizedBox(width: 8),
            _PgcSourceCountBadge(total: widget.total),
            const SizedBox(width: 6),
            const Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 16,
              color: Color(0xFF8E8E96),
            ),
          ],
        ),
      ),
    );
  }
}

class _PgcSourceCountBadge extends StatelessWidget {
  const _PgcSourceCountBadge({required this.total});

  final int total;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 18,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: Text(
        '共$total源',
        style: const TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w500,
          color: Color(0xFF8E8E96),
        ),
      ),
    );
  }
}

class _PgcLatencyDot extends StatelessWidget {
  const _PgcLatencyDot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 6,
    height: 6,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}

class _PgcNextSourceButton extends StatefulWidget {
  const _PgcNextSourceButton({
    super.key,
    required this.accent,
    required this.onTap,
  });

  final Color accent;
  final VoidCallback onTap;

  @override
  State<_PgcNextSourceButton> createState() => _PgcNextSourceButtonState();
}

class _PgcNextSourceButtonState extends State<_PgcNextSourceButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '切换下一可用源',
      waitDuration: const Duration(milliseconds: 400),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            curve: Curves.easeOutCubic,
            width: 38,
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFF202026),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: _hover
                    ? widget.accent.withValues(alpha: 0.40)
                    : Colors.white.withValues(alpha: 0.08),
              ),
            ),
            child: const Icon(
              Icons.swap_horiz_rounded,
              size: 18,
              color: Color(0xFFE4E4E7),
            ),
          ),
        ),
      ),
    );
  }
}

class _PgcMovieInfo extends StatelessWidget {
  const _PgcMovieInfo({required this.season});

  final PgcSeason season;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final meta = [
      if (season.year.isNotEmpty) season.year,
      if (season.score != null) '${season.score!.toStringAsFixed(1)} 分',
      if (season.area.isNotEmpty) season.area,
    ].join(' · ');
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF222228),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(7),
            child: SizedBox(
              width: 70,
              height: 94,
              child: BiliNetworkImage(
                url: season.coverUrl,
                fit: BoxFit.cover,
                memCacheWidth: 160,
                preset: BiliImagePreset.bangumiPoster,
                fallback: ColoredBox(color: cs.surfaceContainerHigh),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  season.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFFF4F4F6),
                  ),
                ),
                if (meta.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    meta,
                    style: TextStyle(fontSize: 10.5, color: cs.primary),
                  ),
                ],
                if (season.summary.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    season.summary,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 10.5,
                      height: 1.45,
                      color: Color(0xFFB4B4BE),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class AnimeEpisodePanel extends StatefulWidget {
  const AnimeEpisodePanel({
    super.key,
    required this.detail,
    required this.routeIndex,
    required this.episodeIndex,
    required this.sourceName,
    required this.onSwitchSource,
    required this.onRoute,
    required this.onEpisode,
    this.watchedKeys = const <String>{},
    this.episodeWatchKey,
    this.sidePanel = false,
  });

  final AnimeDetail detail;
  final int routeIndex;
  final int episodeIndex;
  final String sourceName;
  final VoidCallback onSwitchSource;
  final ValueChanged<int> onRoute;
  final ValueChanged<int> onEpisode;
  final Set<String> watchedKeys;
  final String Function(int routeIndex, AnimeEpisode episode)? episodeWatchKey;
  final bool sidePanel;

  @override
  State<AnimeEpisodePanel> createState() => _AnimeEpisodePanelState();
}

class _AnimeEpisodePanelState extends State<AnimeEpisodePanel> {
  static const _segmentSize = 50;
  final _scroll = ScrollController();
  final _currentKey = GlobalKey();
  bool _descending = false;
  int _segmentStart = 0;

  @override
  void initState() {
    super.initState();
    _segmentStart = _segmentStartFor(widget.episodeIndex);
    if (widget.episodeIndex >= 6) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _ensureCurrentVisible();
      });
    }
  }

  @override
  void didUpdateWidget(covariant AnimeEpisodePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.routeIndex != widget.routeIndex) {
      _segmentStart = _segmentStartFor(widget.episodeIndex);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
      });
      return;
    }
    if (oldWidget.episodeIndex != widget.episodeIndex) {
      final segment = _segmentStartFor(widget.episodeIndex);
      if (segment != _segmentStart) _segmentStart = segment;
      if (widget.episodeIndex >= 6) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _ensureCurrentVisible();
        });
      }
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  int _segmentStartFor(int index) => (index ~/ _segmentSize) * _segmentSize;

  void _ensureCurrentVisible() {
    final target = _currentKey.currentContext;
    if (target == null) return;
    Scrollable.ensureVisible(
      target,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      alignment: 0.5,
    );
  }

  void _locateCurrent() {
    final segment = _segmentStartFor(widget.episodeIndex);
    if (segment != _segmentStart) {
      setState(() => _segmentStart = segment);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _ensureCurrentVisible();
      });
      return;
    }
    _ensureCurrentVisible();
  }

  void _selectSegment(int start) {
    setState(() => _segmentStart = start);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  void _toggleSort(int total) {
    setState(() {
      _descending = !_descending;
      if (total > _segmentSize) {
        _segmentStart = _descending
            ? ((total - 1) ~/ _segmentSize) * _segmentSize
            : 0;
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.detail.routes.isEmpty) return const SizedBox.shrink();
    final routeIndex = widget.routeIndex.clamp(
      0,
      widget.detail.routes.length - 1,
    );
    final route = widget.detail.routes[routeIndex];
    final total = route.episodes.length;
    var start = _segmentStart;
    if (start >= total) start = 0;
    final end = start + _segmentSize < total ? start + _segmentSize : total;
    var indices = [for (var index = start; index < end; index++) index];
    if (_descending) indices = indices.reversed.toList();
    final hasSegments = total > _segmentSize;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xFF1B1B1F),
        border: widget.sidePanel
            ? Border(
                left: BorderSide(color: Colors.white.withValues(alpha: 0.06)),
              )
            : null,
      ),
      child: ListView(
        controller: _scroll,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.sourceName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: Color(0xFFE4E4E7),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${route.name} · 共 $total 集',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 10,
                        color: Color(0xFF8E8E96),
                      ),
                    ),
                  ],
                ),
              ),
              TextButton.icon(
                onPressed: widget.onSwitchSource,
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 28),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  foregroundColor: const Color(0xFFB4B4BE),
                  textStyle: const TextStyle(fontSize: 11),
                ),
                icon: const Icon(Icons.swap_horiz_rounded, size: 14),
                label: const Text('换源'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(height: 1, color: Colors.white.withValues(alpha: 0.06)),
          const SizedBox(height: 14),
          const _SectionLabel('线路'),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var index = 0; index < widget.detail.routes.length; index++)
                AnimeFilterChip(
                  label: widget.detail.routes[index].name,
                  selected: index == widget.routeIndex,
                  borderRadius: 8,
                  maxWidth: 190,
                  onTap: () => widget.onRoute(index),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(child: _SectionLabel('选集 ($total)')),
              _PanelIconButton(
                icon: Icons.swap_vert_rounded,
                tooltip: _descending ? '改为正序' : '改为倒序',
                selected: _descending,
                onTap: () => _toggleSort(total),
              ),
              const SizedBox(width: 2),
              _PanelIconButton(
                icon: Icons.my_location_rounded,
                tooltip: '定位当前集',
                onTap: _locateCurrent,
              ),
            ],
          ),
          if (hasSegments) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (var segment = 0; segment < total; segment += _segmentSize)
                  AnimeFilterChip(
                    label:
                        '${segment + 1}-'
                        '${segment + _segmentSize < total ? segment + _segmentSize : total}',
                    selected: segment == start,
                    height: 26,
                    borderRadius: 8,
                    onTap: () => _selectSegment(segment),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
              mainAxisExtent: 36,
            ),
            itemCount: indices.length,
            itemBuilder: (context, position) {
              final index = indices[position];
              final episode = route.episodes[index];
              final selected = index == widget.episodeIndex;
              return _EpisodeTile(
                key: selected
                    ? _currentKey
                    : ValueKey('episode-$routeIndex-$index'),
                title: episode.title.isEmpty
                    ? '第 ${index + 1} 集'
                    : episode.title,
                selected: selected,
                watched: !selected &&
                    widget.watchedKeys.contains(
                      widget.episodeWatchKey?.call(routeIndex, episode),
                    ),
                onTap: () => widget.onEpisode(index),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w500,
        color: Color(0xFF8E8E96),
      ),
    );
  }
}

class _PanelIconButton extends StatefulWidget {
  const _PanelIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.selected = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool selected;

  @override
  State<_PanelIconButton> createState() => _PanelIconButtonState();
}

class _PanelIconButtonState extends State<_PanelIconButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _hover
                  ? Colors.white.withValues(alpha: 0.08)
                  : Colors.transparent,
              shape: BoxShape.circle,
            ),
            child: Icon(
              widget.icon,
              size: 16,
              color: widget.selected
                  ? const Color(0xFFFFFFFF)
                  : const Color(0xFFB4B4BE),
            ),
          ),
        ),
      ),
    );
  }
}

class _EpisodeTile extends StatefulWidget {
  const _EpisodeTile({
    super.key,
    required this.title,
    required this.selected,
    required this.watched,
    required this.onTap,
  });

  final String title;
  final bool selected;
  final bool watched;
  final VoidCallback onTap;

  @override
  State<_EpisodeTile> createState() => _EpisodeTileState();
}

class _EpisodeTileState extends State<_EpisodeTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final background = widget.selected
        ? primary.withValues(alpha: 0.20)
        : _hover
        ? const Color(0xFF2C2C36)
        : const Color(0xFF222228);
    final border = widget.selected
        ? primary.withValues(alpha: 0.50)
        : _hover
        ? Colors.white.withValues(alpha: 0.14)
        : Colors.white.withValues(alpha: 0.06);
    final textColor = widget.selected || _hover
        ? const Color(0xFFF4F4F6)
        : widget.watched
        ? const Color(0xFF7E7E8A)
        : const Color(0xFFC8C8D0);
    return Tooltip(
      message: widget.title,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: border),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (widget.selected) ...[
                    Container(
                      key: const ValueKey('episode-current-dot'),
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: primary,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                  ],
                  Flexible(
                    child: Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: widget.selected
                            ? FontWeight.w500
                            : FontWeight.w500,
                        color: textColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
