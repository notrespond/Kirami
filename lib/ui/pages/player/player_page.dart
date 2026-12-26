import 'dart:async';

import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/asr/local_asr_subtitle_controller.dart';
import '../../../core/content/bili_emote_parser.dart';
import '../../../core/widgets/pili_loader.dart';
import '../../../core/widgets/pili_player_top_bar.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/window_manager.dart';
import 'package:bilipure/core/widgets/pili_toast.dart';

import '../../../core/content/content_text.dart';
import '../../widgets/external_link_popconfirm.dart';
import '../../../core/content/watch_keys.dart';
import '../../../core/player/active_player_registry.dart';
import '../../../core/player/playback_session_controller.dart';
import '../../../core/player/player_hold_boost_controller.dart';
import '../../../core/player/player_session.dart';
import '../../../core/player/player_volume_persistence.dart';
import '../../../core/storage/player_volume_store.dart';
import '../../../providers/player_volume_provider.dart';
import '../../../core/player/quality_policy.dart';
import '../../../core/player/shader_service.dart';
import '../../../core/player/video_link.dart';
import '../../../core/router/app_route_observer.dart';
import '../../../core/widgets/pili_context_menu.dart';
import '../../../core/widgets/pili_text_context_menu.dart';
import '../../../core/widgets/pili_popover_menu.dart';
import '../../../core/widgets/pili_stats_overlay.dart';
import '../../../core/window/desktop_window.dart';
import '../../../core/window/player_fullscreen_controller.dart';
import '../../../models/app_settings.dart';
import '../../../models/danmaku_comment.dart';
import '../../../models/danmaku_style.dart';
import '../../../models/player_route_preview.dart';
import '../../../models/shortcut_bindings.dart';
import '../../../models/video_detail.dart';
import '../../../providers/account_provider.dart';
import '../../../providers/app_providers.dart';
import '../../../providers/app_settings_provider.dart';
import '../../../providers/content_providers.dart';
import '../../../providers/cover_theme_provider.dart';
import '../../../providers/download_provider.dart';
import '../../../providers/history_provider.dart';
import '../../../providers/local_asr_provider.dart';
import '../../../providers/player_providers.dart';
import '../../../providers/recent_video_provider.dart';
import '../../../providers/watch_later_provider.dart';
import '../../../providers/watched_episodes_provider.dart';
import '../../../utils/first_frame_profiler.dart';
import '../../../utils/keyboard_focus.dart';
import '../../../widgets/resize_throttle_boundary.dart';
import '../../widgets/bili_subtitle_overlay.dart';
import '../../widgets/bili_network_image.dart';
import '../../widgets/comment_cloud_link_cards.dart';
import '../../widgets/content_state.dart';
import '../../widgets/danmaku_hover_card.dart';
import '../../widgets/danmaku_mask_clipper.dart';
import '../../widgets/download_manager_modal.dart';
import '../../widgets/kirami_chrome_fade.dart';
import '../../widgets/bili_motion.dart' show kDockHide, kDockWake, kCurveM3;

import '../../widgets/idle_controls.dart';
import '../../widgets/interactive_overlay.dart';
import '../../widgets/player_dock_interaction.dart';
import '../../widgets/player_exit_scope.dart';
import '../../widgets/player_feedback.dart';
import '../../widgets/player_osd_overlay.dart';
import '../../widgets/player_speed_boost_badge.dart';
import '../../widgets/player_stage_overlays.dart';
import '../../widgets/skeleton/bili_matte_skeleton.dart';
import '../../widgets/skeleton/delayed_skeleton_switcher.dart';
import '../../widgets/floating_glass_player_dock.dart';
import '../../widgets/video_detail_actions.dart';
import 'player_sidebar.dart';

class PlayerPage extends ConsumerStatefulWidget {
  const PlayerPage({
    super.key,
    this.bvid,
    this.cid,
    this.preview,
    this.initialPosition = Duration.zero,
    this.watchLaterQueue = false,
  });

  final String? bvid;
  final int? cid;
  final PlayerRoutePreview? preview;
  final Duration initialPosition;
  final bool watchLaterQueue;

  @override
  ConsumerState<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends ConsumerState<PlayerPage> with RouteAware {
  final _contentKey = GlobalKey<_PlayerContentState>();
  PageRoute<dynamic>? _observedRoute;
  PlayerSession? _session;
  String? _sessionBvid;
  int? _sessionCid;
  bool _fullscreen = false;
  late final ImmersivePlayerController _immersive;
  late final DesktopWindow _window;
  late final PlayerFullscreenController _fullscreenController;
  late final CoverThemeController _coverTheme;
  late final HistoryController _history;
  late final RecentVideoController _recentVideos;
  late final PlaybackSessionController _playback;
  late final String _coverOwner;
  late final AppSettingsController _settingsController;
  late final LocalAsrController _localAsr;
  DateTime _lastHistoryWrite = DateTime.fromMillisecondsSinceEpoch(0);
  String? _recordedRecentBvid;
  int? _recordedRecentCid;
  String? _recordedRecentTitle;
  bool _completionHandled = false;
  bool _lastSessionPlaying = false;
  bool _lastSessionCompleted = false;
  int? _lastSessionCid;
  bool _resumeToastShownForSession = false;
  bool _enteringPip = false;
  final Object _pipToken = Object();
  Timer? _historyTimer;
  Timer? _coverTimer;
  Timer? _danmakuSaveTimer;
  DanmakuOption? _pendingDanmakuOption;
  String? _prefetchedRelated;
  int _lastPerformanceHintSerial = 0;
  String _activeVolumeKey = '';
  late final PlayerVolumePersistence _volumePersistence;

  @override
  void initState() {
    super.initState();
    FirstFrameProfiler.instance.startIfIdle(label: 'player-init');
    final initWatch = Stopwatch()..start();
    _volumePersistence = PlayerVolumePersistence(
      (volume, muted) => ref
          .read(playerVolumesProvider.notifier)
          .setVolumeState(_activeVolumeKey, volume: volume, muted: muted),
    );
    _coverOwner = 'player-${identityHashCode(this)}';
    _coverTheme = ref.read(coverThemeProvider.notifier);
    _history = ref.read(historyProvider.notifier);
    _recentVideos = ref.read(recentVideoProvider.notifier);
    _playback = ref.read(playbackSessionProvider);
    _immersive = ref.read(immersivePlayerProvider.notifier);
    _window = ref.read(desktopWindowProvider);
    _fullscreenController = PlayerFullscreenController(
      window: _window,
      onUiFullscreen: (value) {
        if (!mounted) return;
        _fullscreen = value;
        _immersive.setValue(value);
      },
      themeBackground: () => mounted
          ? Theme.of(context).scaffoldBackgroundColor
          : const Color(0xFF0B0B0E),
    )..attach();
    _settingsController = ref.read(appSettingsProvider.notifier);
    _localAsr = ref.read(localAsrControllerProvider);
    unawaited(_localAsr.manager.refreshLocalState());
    _historyTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) _recordHistory();
    });
    FirstFrameProfiler.instance.mark(
      'initState_sync',
      milliseconds: initWatch.elapsedMilliseconds,
    );
  }

  Animation<double>? _probeRouteAnimation;
  bool _probeRouteEndMarked = false;
  ProviderSubscription<dynamic>? _relatedPrefetchSub;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute<dynamic> && !identical(route, _observedRoute)) {
      if (_observedRoute != null) appRouteObserver.unsubscribe(this);
      _observedRoute = route;
      appRouteObserver.subscribe(this, route);
    }
    final animation = route?.animation;
    if (animation == null) {
      if (!_probeRouteEndMarked) {
        _probeRouteEndMarked = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          FirstFrameProfiler.instance.mark('route_anim_end');
        });
      }
      return;
    }
    if (!identical(animation, _probeRouteAnimation)) {
      _probeRouteAnimation?.removeStatusListener(_onProbeRouteStatus);
      _probeRouteAnimation = animation;
      animation.addStatusListener(_onProbeRouteStatus);
    }
    if (animation.status == AnimationStatus.completed) {
      _onProbeRouteStatus(AnimationStatus.completed);
    }
  }

  void _onProbeRouteStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || _probeRouteEndMarked) return;
    _probeRouteEndMarked = true;
    FirstFrameProfiler.instance.mark('route_anim_end');
  }

  @override
  void didPushNext() {
    // Entering PiP navigates away while keeping the stream alive; it must not
    // be treated as a page covering and pausing the player.
    if (_enteringPip) return;
    // Another page (e.g. search opened from a comment keyword) covers the
    // player: pause playback immediately instead of leaving audio running.
    _session?.suspendForCover();
  }

  @override
  void didPopNext() {
    // Back on the player. If the shared engine was taken by another video
    // opened from search, resumeAfterCover reacquires it and reopens the
    // stream at the saved position so playback works again.
    unawaited(_session?.resumeAfterCover());
  }

  @override
  void didUpdateWidget(covariant PlayerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bvid != widget.bvid || oldWidget.cid != widget.cid) {
      _resetSession();
    }
  }

  void _resetSession() {
    unawaited(_volumePersistence.flush());
    _recordHistory(force: true);
    final recentSnapshot = _captureRecentVideoSnapshot(_session);
    final recentVideos = _recentVideos;
    if (recentSnapshot != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        recentVideos.updateSnapshot(
          bvid: recentSnapshot.bvid,
          aid: recentSnapshot.aid,
          cid: recentSnapshot.cid,
          title: recentSnapshot.title,
          ownerName: recentSnapshot.ownerName,
          ownerAvatar: recentSnapshot.ownerAvatar,
          ownerMid: recentSnapshot.ownerMid,
          position: recentSnapshot.position,
          duration: recentSnapshot.duration,
          completed: recentSnapshot.completed,
        );
      });
    }
    _relatedPrefetchSub?.close();
    _relatedPrefetchSub = null;
    final session = _session;
    if (session != null) {
      session.removeListener(_onSessionChanged);
      session.positionNotifier.removeListener(_onSessionPositionChanged);
      session.rateNotifier.removeListener(_onSessionRateChanged);
      session.onLocalCaptionReset = null;
      session.onLocalSeek = null;
      _localAsr.setLookaheadSource(session, null);
      unawaited(_localAsr.disable(owner: session));
      if (identical(ActivePlayerRegistry.session, session)) {
        ActivePlayerRegistry.session = null;
      }
      ref.read(playbackSessionProvider).detachVideoSession(session);
      session.dispose();
    }
    _session = null;
    _sessionBvid = null;
    _sessionCid = null;
    _recordedRecentBvid = null;
    _recordedRecentCid = null;
    _recordedRecentTitle = null;
    _completionHandled = false;
    _lastSessionPlaying = false;
    _lastSessionCompleted = false;
    _lastSessionCid = null;
    _resumeToastShownForSession = false;
  }

  void _applySettingsToSession(PlayerSession session, AppSettings settings) {
    session
      ..filter = settings.filter
      ..mergeDuplicateDanmaku = settings.danmakuMergeDuplicates
      ..danmakuOption = session.danmakuOption.copyWith(
        opacity: settings.danmakuOpacity,
        area: settings.danmakuArea,
        safeArea: settings.danmakuSafeArea,
        fontSize: settings.danmakuFontSize,
        strokeWidth: danmakuStrokeWidthForFontSize(settings.danmakuFontSize),
        shadowBlurRadius: settings.danmakuPerformanceMode
            ? 0
            : PlayerSession.defaultDanmakuShadowBlurRadius,
      )
      ..sendMode = settings.danmakuSendMode
      ..sendColor = Color(0xFF000000 | settings.danmakuSendColor);
    session.subtitles.applyPreferences(
      fontSize: settings.biliSubtitleFontSize,
      bgOpacity: settings.biliSubtitleBgOpacity,
      preferredLang: settings.biliSubtitlePreferredLang,
    );
    if (session.danmakuSmartMask != settings.danmakuSmartMask) {
      session.setDanmakuSmartMask(
        settings.danmakuSmartMask,
        notifyCallback: false,
      );
    }
    if (session.danmakuSmartMaskFeather != settings.danmakuSmartMaskFeather) {
      session.setDanmakuSmartMaskFeather(
        settings.danmakuSmartMaskFeather,
        notifyCallback: false,
      );
    }
  }

  void _bindSessionCallbacks(PlayerSession session) {
    session.subtitles.onPreferencesChanged =
        ({double? fontSize, double? bgOpacity, String? preferredLang}) {
          unawaited(
            _settingsController.setBiliSubtitlePreferences(
              fontSize: fontSize,
              bgOpacity: bgOpacity,
              preferredLang: preferredLang,
            ),
          );
        };
    session.onDanmakuOptionChanged = _scheduleDanmakuSave;
    session.onDanmakuMergeDuplicatesChanged = (value) {
      unawaited(_settingsController.setDanmakuMergeDuplicates(value));
    };
    session.onDanmakuPerformanceModeChanged = (value) {
      unawaited(_settingsController.setDanmakuPerformanceMode(value));
    };
    session.onDanmakuSmartMaskChanged = (value) {
      unawaited(_settingsController.setDanmakuSmartMask(value));
    };
    session.onDanmakuSmartMaskFeatherChanged = (value) {
      unawaited(_settingsController.setDanmakuSmartMaskFeather(value));
    };
    session.onAudioNormalizationChanged = (value) {
      unawaited(_settingsController.setAudioNormalizationEnabled(value));
    };
    session.onAudioNormalizationTargetChanged = (target) {
      unawaited(_settingsController.setAudioNormalizationTarget(target));
    };
    session.onHardwareDecodingChanged = (value) {
      unawaited(_settingsController.setHardwareDecoding(value));
    };
    session.onDanmakuSendChanged = (mode, color) {
      unawaited(_settingsController.setDanmakuSendMode(mode));
      unawaited(_settingsController.setDanmakuSendColor(color));
    };
    session.onShaderProfileChanged = (profile) {
      unawaited(
        ref.read(appSettingsProvider.notifier).setShaderProfile(profile),
      );
    };
    session.onShaderTierChanged = (tier) {
      unawaited(ref.read(appSettingsProvider.notifier).setShaderTier(tier));
    };
    session.onForceUpscaleChanged = (value) {
      unawaited(ref.read(appSettingsProvider.notifier).setForceUpscale(value));
    };
    session.onVolumeUserChanged = (volume, muted, immediate) {
      _volumePersistence.schedule(
        volume: volume,
        muted: muted,
        immediate: immediate,
      );
    };
    session.onQualityChanged = (qn) {
      unawaited(_settingsController.setLastVideoQualityQn(qn));
    };
    session.onFilterChanged = (filter) {
      unawaited(
        ref.read(appSettingsProvider.notifier).setDanmakuFilter(filter),
      );
    };
    session.onResolveResumePosition = _resolveAutoResumePosition;
    session.onLocalCaptionReset = (reason) {
      _localAsr.resetForMediaChange(owner: session, reason: reason);
    };
    session.onLocalSeek = (target) {
      _localAsr.syncPlaybackPosition(
        owner: session,
        position: target,
        paused: !session.playing,
        explicitSeek: true,
        rate: session.rate,
        buffering: session.buffering,
        heavyShaderActive: session.heavyShaderActive,
      );
    };
  }

  void _onSessionPositionChanged() {
    final session = _session;
    if (session == null || !_localAsr.isOwnerSelected(session)) return;
    _localAsr.syncPlaybackPosition(
      owner: session,
      position: session.positionNotifier.value,
      paused: !session.playing,
      rate: session.rate,
      buffering: session.buffering,
      heavyShaderActive: session.heavyShaderActive,
    );
  }

  void _onSessionRateChanged() {
    final session = _session;
    if (session == null || !_localAsr.isOwnerSelected(session)) return;
    _localAsr.syncSession(
      owner: session,
      playing: session.playing,
      muted: session.muted,
      volume: session.volume,
      pipActive: session.pipActive || _enteringPip,
      rate: session.rate,
      buffering: session.buffering,
      heavyShaderActive: session.heavyShaderActive,
    );
  }

  void _syncLocalAsr(PlayerSession session) {
    _localAsr.setMediaTitle(session.video?.title);
    final audio = session.activeAudioStream;
    if (session.ready && audio != null) {
      final preferred = audio.preferredUrl;
      final backupCandidates = [audio.baseUrl, ...audio.backupUrls]
          .where((u) => u.isNotEmpty && u != preferred)
          .toList(growable: false);
      final headers = session.activeStreamHeaders;
      var userAgent = '';
      var referer = '';
      var cookie = '';
      final extra = <String>[];
      for (final entry in headers.entries) {
        final k = entry.key.toLowerCase();
        if (k == 'user-agent') {
          userAgent = entry.value;
        } else if (k == 'referer' || k == 'referrer') {
          referer = entry.value;
        } else if (k == 'cookie') {
          cookie = entry.value;
        } else if (entry.value.isNotEmpty) {
          extra.add('${entry.key}: ${entry.value}');
        }
      }
      _localAsr.setLookaheadSource(
        session,
        AsrLookaheadSource(
          mediaUrl: preferred,
          backupUrl: backupCandidates.isNotEmpty ? backupCandidates.first : '',
          userAgent: userAgent,
          referer: referer,
          cookie: cookie,
          headers: extra,
          positionMs: session.position.inMilliseconds,
          isPgc: false,
        ),
      );
    } else {
      _localAsr.setLookaheadSource(session, null);
    }
    _localAsr.syncSession(
      owner: session,
      playing: session.playing,
      muted: session.muted,
      volume: session.volume,
      pipActive: session.pipActive || _enteringPip,
      rate: session.rate,
      buffering: session.buffering,
      heavyShaderActive: session.heavyShaderActive,
    );
  }

  void _adoptExistingSession(
    PlayerSession session,
    String parsed,
    AppSettings settings,
  ) {
    _session = session;
    _sessionBvid = parsed;
    _sessionCid = widget.cid;
    _activeVolumeKey = PlayerVolumeKeys.video(parsed);
    _completionHandled = false;
    _lastSessionPlaying = session.playing;
    _lastSessionCompleted = session.completed;
    _lastSessionCid = session.currentCid;
    _resumeToastShownForSession = true;
    _recordedRecentBvid = null;
    _recordedRecentCid = null;
    _recordedRecentTitle = null;
    // Flip the session out of PiP synchronously so the rebuilt stage attaches
    // danmaku/mask immediately; shader re-apply continues asynchronously.
    unawaited(session.exitPipMode());
    _applySettingsToSession(session, settings);
    _bindSessionCallbacks(session);
    session.addListener(_onSessionChanged);
    session.positionNotifier.addListener(_onSessionPositionChanged);
    session.rateNotifier.addListener(_onSessionRateChanged);
    ActivePlayerRegistry.session = session;
    ActivePlayerRegistry.lastBvid = parsed;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(_session, session)) return;
      _playback.restoreVideoToPage(session);
      _playback.registerPagePipStarter(_pipToken, _startPip);
    });
  }

  ({
    String bvid,
    int aid,
    int? cid,
    String title,
    String ownerName,
    String ownerAvatar,
    int ownerMid,
    Duration? position,
    Duration duration,
    bool? completed,
  })?
  _captureRecentVideoSnapshot(PlayerSession? session) {
    final video = session?.video;
    if (session == null || video == null) return null;
    final cid = session.currentCid ?? video.cid;
    final ready = session.ready;
    return (
      bvid: video.bvid,
      aid: video.aid,
      cid: cid > 0 ? cid : null,
      title: video.title,
      ownerName: video.ownerName,
      ownerAvatar: video.ownerFace,
      ownerMid: video.ownerMid,
      position: ready ? session.position : null,
      duration: session.duration > Duration.zero
          ? session.duration
          : video.duration,
      completed: ready ? session.completed : null,
    );
  }

  void _syncRecentVideoMetadata(PlayerSession session) {
    final video = session.video;
    if (video == null) return;
    final cid = session.currentCid ?? video.cid;
    if (video.bvid == _recordedRecentBvid &&
        cid == _recordedRecentCid &&
        video.title == _recordedRecentTitle) {
      return;
    }
    _recordedRecentBvid = video.bvid;
    _recordedRecentCid = cid;
    _recordedRecentTitle = video.title;
    final recentVideos = _recentVideos;
    final bvid = video.bvid;
    final aid = video.aid;
    final validCid = cid > 0 ? cid : null;
    final title = video.title;
    final ownerName = video.ownerName;
    final ownerAvatar = video.ownerFace;
    final ownerMid = video.ownerMid;
    final duration = session.duration > Duration.zero
        ? session.duration
        : video.duration;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      recentVideos.updateSnapshot(
        bvid: bvid,
        aid: aid,
        cid: validCid,
        title: title,
        ownerName: ownerName,
        ownerAvatar: ownerAvatar,
        ownerMid: ownerMid,
        duration: duration,
      );
    });
  }

  ({
    String bvid,
    int aid,
    int cid,
    String partTitle,
    String title,
    String coverUrl,
    String ownerName,
    int ownerMid,
    Duration duration,
    Duration position,
    String qualityLabel,
    bool completed,
  })?
  _captureHistorySnapshot(PlayerSession? session) {
    final video = session?.video;
    if (session == null || video == null || !session.ready) return null;
    return (
      bvid: video.bvid,
      aid: video.aid,
      cid: session.currentCid ?? video.cid,
      partTitle: session.currentPage?.part ?? '',
      title: video.title,
      coverUrl: video.pic,
      ownerName: video.ownerName,
      ownerMid: video.ownerMid,
      duration: session.duration,
      position: session.position,
      qualityLabel: session.qualityLabel,
      completed: session.completed,
    );
  }

  @override
  void dispose() {
    appRouteObserver.unsubscribe(this);
    _observedRoute = null;
    _fullscreenController.dispose();
    _probeRouteAnimation?.removeStatusListener(_onProbeRouteStatus);
    _probeRouteAnimation = null;
    _relatedPrefetchSub?.close();
    _relatedPrefetchSub = null;
    _volumePersistence.dispose();
    _historyTimer?.cancel();
    _coverTimer?.cancel();
    _danmakuSaveTimer?.cancel();
    final pending = _pendingDanmakuOption;
    _pendingDanmakuOption = null;
    final wasFullscreen = _fullscreen;
    final immersive = _immersive;
    final coverTheme = _coverTheme;
    final settingsController = _settingsController;
    final history = _history;
    final recentVideos = _recentVideos;
    final wasExiting = _isExiting;
    final session = _session;
    final keptForPip = _playback.isPipSession(session);
    final historySnapshot = !wasExiting && !keptForPip
        ? _captureHistorySnapshot(session)
        : null;
    final recentSnapshot = !wasExiting && !keptForPip
        ? _captureRecentVideoSnapshot(session)
        : null;
    if (session != null) {
      session.removeListener(_onSessionChanged);
      session.positionNotifier.removeListener(_onSessionPositionChanged);
      session.rateNotifier.removeListener(_onSessionRateChanged);
      session.onLocalCaptionReset = null;
      session.onLocalSeek = null;
      _localAsr.setLookaheadSource(session, null);
      unawaited(_localAsr.disable(owner: session));
    }
    if (keptForPip) {
      // The detail page UI (comments, recommendations, cover, emote panels)
      // disposes normally; only the lightweight playback session lives on in
      // PlaybackSessionController for the mini window.
      _playback.clearPagePipStarter(_pipToken);
      _session = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (pending != null) {
          unawaited(
            settingsController.setDanmakuPreferences(
              opacity: pending.opacity,
              area: pending.area,
              safeArea: pending.safeArea,
              fontSize: pending.fontSize,
            ),
          );
        }
        if (wasFullscreen) immersive.setValue(false);
        coverTheme.clear(_coverOwner);
      });
      super.dispose();
      return;
    }
    if (identical(ActivePlayerRegistry.session, session)) {
      ActivePlayerRegistry.session = null;
    }
    session?.dispose();
    _session = null;
    // Riverpod forbids notifier writes during dispose: clear the controller
    // entry after this frame without retaining the disposed session.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _playback.clearPagePipStarter(_pipToken);
      if (session != null) _playback.detachVideoSession(session);
      if (!wasExiting) {
        if (pending != null) {
          unawaited(
            settingsController.setDanmakuPreferences(
              opacity: pending.opacity,
              area: pending.area,
              safeArea: pending.safeArea,
              fontSize: pending.fontSize,
            ),
          );
        }
        if (historySnapshot != null) {
          unawaited(
            history
                .record(
                  bvid: historySnapshot.bvid,
                  aid: historySnapshot.aid,
                  cid: historySnapshot.cid,
                  partTitle: historySnapshot.partTitle,
                  title: historySnapshot.title,
                  coverUrl: historySnapshot.coverUrl,
                  ownerName: historySnapshot.ownerName,
                  ownerMid: historySnapshot.ownerMid,
                  duration: historySnapshot.duration,
                  position: historySnapshot.position,
                  qualityLabel: historySnapshot.qualityLabel,
                  completed: historySnapshot.completed,
                  forceCloud: true,
                )
                .catchError((Object _) {}),
          );
        }
        if (recentSnapshot != null) {
          recentVideos.updateSnapshot(
            bvid: recentSnapshot.bvid,
            aid: recentSnapshot.aid,
            cid: recentSnapshot.cid,
            title: recentSnapshot.title,
            ownerName: recentSnapshot.ownerName,
            ownerAvatar: recentSnapshot.ownerAvatar,
            ownerMid: recentSnapshot.ownerMid,
            position: recentSnapshot.position,
            duration: recentSnapshot.duration,
            completed: recentSnapshot.completed,
          );
        }
        if (wasFullscreen) immersive.setValue(false);
        coverTheme.clear(_coverOwner);
      } else {
        coverTheme.clear(_coverOwner);
      }
    });
    super.dispose();
  }

  void _scheduleDanmakuSave(DanmakuOption option) {
    _pendingDanmakuOption = option;
    _danmakuSaveTimer?.cancel();
    _danmakuSaveTimer = Timer(const Duration(milliseconds: 250), () {
      _danmakuSaveTimer = null;
      final value = _pendingDanmakuOption;
      _pendingDanmakuOption = null;
      if (value == null) return;
      unawaited(
        _settingsController.setDanmakuPreferences(
          opacity: value.opacity,
          area: value.area,
          safeArea: value.safeArea,
          fontSize: value.fontSize,
        ),
      );
    });
  }

  void _recordHistory({bool force = false}) {
    final session = _session;
    final video = session?.video;
    if (session == null || video == null || !session.ready) return;
    final now = DateTime.now();
    if (!force &&
        !session.completed &&
        now.difference(_lastHistoryWrite) < const Duration(seconds: 5)) {
      return;
    }
    _lastHistoryWrite = now;
    final cid = session.currentCid;
    // The unexpected-teardown path records history from a post-frame callback
    // after this state is disposed; `ref` is invalid there.
    if (mounted && cid != null && _watchedThresholdReached(session)) {
      final bvid = video.bvid;
      ref
          .read(watchedEpisodesProvider.notifier)
          .markWatched(ugcMediaWatchKey(bvid), ugcPageWatchKey(bvid, cid));
    }
    unawaited(
      _history
          .record(
            bvid: video.bvid,
            aid: video.aid,
            cid: cid ?? video.cid,
            partTitle: session.currentPage?.part ?? '',
            title: video.title,
            coverUrl: video.pic,
            ownerName: video.ownerName,
            ownerMid: video.ownerMid,
            duration: session.duration,
            position: session.position,
            qualityLabel: session.qualityLabel,
            completed: session.completed,
            forceCloud: force,
          )
          .catchError((Object _) {}),
    );
  }

  Future<({Duration position, int? cid})?> _resolveAutoResumePosition(
    VideoDetail detail,
    int cid,
  ) async {
    final localEntry = mounted ? _history.findEntry(bvid: detail.bvid) : null;
    var localDuration = Duration.zero;
    if (localEntry != null &&
        !localEntry.completed &&
        localEntry.position >= const Duration(seconds: 3) &&
        (localEntry.cid <= 0 || localEntry.cid == cid)) {
      final total = localEntry.duration > Duration.zero
          ? localEntry.duration
          : detail.duration;
      if (total <= Duration.zero ||
          localEntry.position < total - const Duration(seconds: 2)) {
        localDuration = localEntry.position;
      }
    }

    final account = mounted ? ref.read(accountProvider).asData?.value : null;
    if (account != null && cid > 0) {
      try {
        final syncService = await ref.read(historySyncServiceProvider.future);
        final cloud = await syncService.fetchVideoProgress(
          detail.bvid,
          cid: cid,
          aid: detail.aid,
        );
        if (cloud != null && cloud.lastPlayTimeMs >= 3000) {
          final targetCid = cloud.lastPlayCid > 0 ? cloud.lastPlayCid : cid;
          final cloudPos = Duration(milliseconds: cloud.lastPlayTimeMs);
          if (localDuration > Duration.zero &&
              localEntry != null &&
              localEntry.cid == targetCid &&
              DateTime.now().difference(localEntry.updatedAt) <
                  const Duration(seconds: 30) &&
              localDuration > cloudPos) {
            return (position: localDuration, cid: targetCid);
          }
          return (position: cloudPos, cid: targetCid);
        }
      } catch (_) {
        // Auto-resume falls back to local history silently when offline.
      }
    }

    if (localDuration > Duration.zero) {
      return (
        position: localDuration,
        cid: localEntry != null && localEntry.cid > 0 ? localEntry.cid : null,
      );
    }
    return null;
  }

  static bool _watchedThresholdReached(PlayerSession session) {
    if (session.completed) return true;
    final position = session.position;
    if (position >= const Duration(seconds: 5)) return true;
    final total = session.duration.inMilliseconds;
    if (total <= 0) return false;
    return position.inMilliseconds / total >= 0.03;
  }

  void _onSessionChanged() {
    final changedSession = _session;
    if (changedSession != null) _syncLocalAsr(changedSession);
    if (_isExiting) return;
    final session = _session;
    if (session == null) return;
    final pausedTransition = _lastSessionPlaying && !session.playing;
    final completedTransition = !_lastSessionCompleted && session.completed;
    final cidTransition =
        _lastSessionCid != null &&
        session.currentCid != null &&
        _lastSessionCid != session.currentCid;
    _lastSessionPlaying = session.playing;
    _lastSessionCompleted = session.completed;
    _lastSessionCid = session.currentCid;
    _recordHistory(
      force: pausedTransition || completedTransition || cidTransition,
    );
    _syncRecentVideoMetadata(session);
    final resumed = session.resumedFromPosition;
    if (session.ready &&
        resumed != null &&
        resumed >= const Duration(seconds: 3) &&
        !_resumeToastShownForSession) {
      _resumeToastShownForSession = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        PiliToast.show(
          context,
          '已续播至 ${formatSeconds(resumed.inSeconds)}',
          kind: PiliToastKind.info,
          icon: Icons.history_rounded,
        );
      });
    }
    _showPerformanceHint(session);
    if (!session.completed) {
      _completionHandled = false;
      return;
    }
    if (session.isInteractive && !session.isInteractiveEnded) return;
    if (_completionHandled || !widget.watchLaterQueue) return;
    _completionHandled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final next = ref.read(watchLaterQueueProvider.notifier).next();
      if (next == null) {
        context.go('/watch-later');
      } else {
        context.go('/player?bvid=$next&playlist=watchlater');
      }
    });
  }

  void _showPerformanceHint(PlayerSession session) {
    final hint = session.performanceHint;
    if (hint == null ||
        session.performanceHintSerial == _lastPerformanceHintSerial) {
      return;
    }
    _lastPerformanceHintSerial = session.performanceHintSerial;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      PiliToast.show(
        context,
        hint,
        kind: PiliToastKind.warning,
        icon: Icons.speed_rounded,
        action: PiliToastAction(
          label: '切换效率档',
          onPressed: () {
            if (!mounted || !identical(_session, session)) return;
            unawaited(
              session.applyPipeline(
                profile: UpscaleProfile.videoFsr,
                tier: ShaderTier.fast,
                vsr: session.rtxVsr,
                driver: session.outputDriver,
                hardwareDecode: session.hardwareDecoding,
              ),
            );
          },
        ),
      );
    });
  }

  bool _isExiting = false;

  Future<void> _startPip() async {
    if (_enteringPip || _isExiting) return;
    final session = _session;
    if (session == null || session.isClosed) return;
    _enteringPip = true;
    _localAsr.onPipEntered(owner: session);
    try {
      _contentKey.currentState?.cancelHoldBoost();
      if (_fullscreen) {
        await _fullscreenController.exit();
        if (!mounted) return;
      }
      unawaited(_volumePersistence.flush());
      _flushPendingDanmaku();
      _recordHistory(force: true);
      _coverTheme.clear(_coverOwner);
      await _playback.enterVideoPip(
        title: session.video?.title ?? widget.preview?.title ?? '',
        coverUrl: session.video?.pic ?? '',
      );
      if (!mounted) return;
      if (!_playback.isPipSession(session)) {
        _enteringPip = false;
        return;
      }
      context.go('/');
    } catch (_) {
      _enteringPip = false;
      if (mounted) {
        PiliToast.show(context, '无法开启小窗', icon: Icons.error_outline_rounded);
      }
    }
  }

  void _flushPendingDanmaku() {
    final pending = _pendingDanmakuOption;
    if (pending == null) return;
    _pendingDanmakuOption = null;
    _danmakuSaveTimer?.cancel();
    _danmakuSaveTimer = null;
    unawaited(
      _settingsController.setDanmakuPreferences(
        opacity: pending.opacity,
        area: pending.area,
        safeArea: pending.safeArea,
        fontSize: pending.fontSize,
      ),
    );
  }

  /// Single exit path for the back button, Esc, PopScope and mouse side
  /// buttons. Audio is paused in the same turn as the click; fullscreen
  /// bookkeeping and progress persistence run alongside it, then the route
  /// pops over the frozen last frame.
  Future<void> _exitPlayer() async {
    if (_isExiting || !mounted) return;
    _contentKey.currentState?.cancelHoldBoost();
    _isExiting = true;
    final session = _session;
    unawaited(_localAsr.disable(owner: session));
    // Flush a volume change that may still be inside the 200 ms debounce
    // window, then start the fade/pause before any transition work.
    unawaited(_volumePersistence.flush());
    _flushPendingDanmaku();
    _coverTheme.clear(_coverOwner);
    // Do not await the mpv acknowledgement: a stuck command must never block
    // the route exit; dispose() stops the stream. The session lock rejects any
    // play() that was already queued in the async start chain.
    session?.requestExit();
    // Leaving fullscreen first keeps the window from resizing mid-transition.
    if (_fullscreen) {
      await _fullscreenController.exit();
    }
    if (!mounted) return;
    _recordHistory(force: true);
    final recentSnapshot = _captureRecentVideoSnapshot(session);
    if (recentSnapshot != null) {
      _recentVideos.updateSnapshot(
        bvid: recentSnapshot.bvid,
        aid: recentSnapshot.aid,
        cid: recentSnapshot.cid,
        title: recentSnapshot.title,
        ownerName: recentSnapshot.ownerName,
        ownerAvatar: recentSnapshot.ownerAvatar,
        ownerMid: recentSnapshot.ownerMid,
        position: recentSnapshot.position,
        duration: recentSnapshot.duration,
        completed: recentSnapshot.completed,
      );
    }
    popPlayerRoute(context);
  }

  Future<void> _handleBackRequest() async {
    if (_fullscreen) {
      await _fullscreenController.exit();
      return;
    }
    await _exitPlayer();
  }

  Widget _buildFallbackTopBar() {
    return PiliPlayerTopBar(
      title: widget.preview?.title ?? '',
      subtitle: widget.preview?.upName,
      onBack: () => unawaited(_handleBackRequest()),
    );
  }

  void _toggleFullscreen() {
    if (ref.read(monitorModeProvider)) {
      ref.read(monitorModeProvider.notifier).setValue(false);
    }
    unawaited(_fullscreenController.toggle());
  }

  void _prefetchRelated(String bvid) {
    if (_prefetchedRelated == bvid) return;
    _prefetchedRelated = bvid;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Related videos are only visible on the third sidebar tab; warm the
      // request after playback starts so opening it never waits on the CDN, and
      // release the subscription when leaving this page.
      _relatedPrefetchSub?.close();
      _relatedPrefetchSub = ref.listenManual(
        relatedVideosProvider(bvid),
        (_, _) {},
      );
    });
  }

  void _scheduleCover(String url) {
    _coverTimer?.cancel();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!ref.read(appSettingsProvider).followCoverColor) return;
      // Let the first painted frame settle before decoding a cover palette.
      _coverTimer = Timer(const Duration(milliseconds: 300), () {
        if (!mounted) return;
        if (!ref.read(appSettingsProvider).followCoverColor) return;
        ref
            .read(coverThemeProvider.notifier)
            .applyCover(owner: _coverOwner, url: url);
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    FirstFrameProfiler.instance.recordBuild(
      _session?.lastNotifySource ?? 'page',
    );
    final bvid = widget.bvid?.trim();
    if (bvid == null || bvid.isEmpty) {
      return const ContentState(
        icon: Icons.play_circle_outline_rounded,
        title: '尚未选择视频',
        description: '在顶部搜索框输入 BV 号或 B 站视频链接即可开始播放。',
      );
    }
    final parsed = extractBvid(bvid);
    if (parsed == null) {
      return ContentState(
        icon: Icons.link_off_rounded,
        title: '无法识别视频地址',
        description: '请检查 BV 号或链接是否完整。',
        action: TextButton.icon(
          onPressed: () => popPlayerRoute(context),
          icon: const Icon(Icons.arrow_back_rounded, size: 18),
          label: const Text('返回'),
        ),
      );
    }
    ref.watch(historyCloudSyncProvider);
    final immersive = ref.watch(immersivePlayerProvider);
    final monitor = ref.watch(monitorModeProvider);
    final settings = ref.watch(appSettingsProvider);
    _fullscreen = immersive;
    final existingSession = _playback.videoSessionFor(parsed, widget.cid);
    if (existingSession != null) {
      if (!identical(_session, existingSession)) {
        _adoptExistingSession(existingSession, parsed, settings);
      }
    } else if (_sessionBvid != parsed || _sessionCid != widget.cid) {
      _resetSession();
    }
    ref.listen(appSettingsProvider, (previous, next) {
      final session = _session;
      if (session == null || identical(previous, next)) return;
      if (previous?.followCoverColor == true && !next.followCoverColor) {
        ref.read(coverThemeProvider.notifier).clear(_coverOwner);
      }
      final filterChanged =
          !_sameList(previous?.filterTextRules, next.filterTextRules) ||
          !_sameList(previous?.filterRegexRules, next.filterRegexRules) ||
          !_sameList(previous?.filterUserRules, next.filterUserRules);
      if (filterChanged) session.updateFilter(next.filter);
      if (previous?.danmakuMergeDuplicates != next.danmakuMergeDuplicates &&
          session.mergeDuplicateDanmaku != next.danmakuMergeDuplicates) {
        session.setMergeDuplicateDanmaku(next.danmakuMergeDuplicates);
      }
      if (previous?.danmakuPerformanceMode != next.danmakuPerformanceMode &&
          session.danmakuPerformanceMode != next.danmakuPerformanceMode) {
        session.setDanmakuPerformanceMode(next.danmakuPerformanceMode);
      }
      if (previous?.danmakuSmartMask != next.danmakuSmartMask &&
          session.danmakuSmartMask != next.danmakuSmartMask) {
        session.setDanmakuSmartMask(
          next.danmakuSmartMask,
          notifyCallback: false,
        );
      }
      if (previous?.danmakuSmartMaskFeather != next.danmakuSmartMaskFeather &&
          session.danmakuSmartMaskFeather != next.danmakuSmartMaskFeather) {
        session.setDanmakuSmartMaskFeather(
          next.danmakuSmartMaskFeather,
          notifyCallback: false,
        );
      }
      if (previous?.audioNormalizationEnabled !=
              next.audioNormalizationEnabled ||
          previous?.audioNormalizationTarget != next.audioNormalizationTarget) {
        unawaited(
          session.updateAudioNormalization(
            enabled: next.audioNormalizationEnabled,
            target: next.audioNormalizationTarget,
          ),
        );
      }
      if (previous?.biliSubtitleFontSize != next.biliSubtitleFontSize ||
          previous?.biliSubtitleBgOpacity != next.biliSubtitleBgOpacity ||
          previous?.biliSubtitlePreferredLang !=
              next.biliSubtitlePreferredLang) {
        session.subtitles.applyPreferences(
          fontSize: next.biliSubtitleFontSize,
          bgOpacity: next.biliSubtitleBgOpacity,
          preferredLang: next.biliSubtitlePreferredLang,
        );
      }
      final shaderProfileChanged =
          previous?.shaderProfile != next.shaderProfile;
      final pipelineChanged =
          shaderProfileChanged ||
          previous?.shaderTier != next.shaderTier ||
          previous?.forceUpscale != next.forceUpscale ||
          previous?.rtxVsr != next.rtxVsr ||
          previous?.outputDriver != next.outputDriver ||
          previous?.hardwareDecoding != next.hardwareDecoding;
      if (pipelineChanged) {
        // Keep the session-local shader toggle untouched when unrelated
        // pipeline fields (such as hardwareDecoding or driver) change.
        final targetProfile = shaderProfileChanged
            ? next.shaderProfile
            : session.shaderProfile;
        session.preferredShaderProfile = next.shaderProfile;
        unawaited(
          session.applyPipeline(
            profile: targetProfile,
            tier: next.shaderTier,
            forceUpscale: next.forceUpscale,
            vsr: next.rtxVsr,
            driver: next.outputDriver,
            hardwareDecode: next.hardwareDecoding,
          ),
        );
      }
    });
    final service = ref.watch(playbackServiceProvider);
    return service.when(
      data: (value) {
        if (_session == null) {
          _sessionBvid = parsed;
          _sessionCid = widget.cid;
          final account =
              ref.read(accountProvider).asData?.value ??
              ref.read(accountProvider.notifier).lastAccount;
          final tierQn = PlayerQualityPolicy.videoTierQn(
            vip: account?.vip.isActive ?? false,
          );
          final rememberedQuality = settings.lastVideoQualityQn;
          final volumeKey = PlayerVolumeKeys.video(parsed);
          _activeVolumeKey = volumeKey;
          final volumeEntry = ref
              .read(playerVolumesProvider.notifier)
              .resolve(
                volumeKey,
                fallbackVolume: settings.playerVolume,
                fallbackMuted: settings.playerMuted,
              );
          final session = PlayerSession(service: value);
          // Enhancement is session-local by design: every entry starts off,
          // and a manual pick in this session stays until the page closes.
          session
            ..shaderProfile = UpscaleProfile.off
            ..preferredShaderProfile = settings.shaderProfile
            ..shaderTier = settings.shaderTier
            ..forceUpscale = settings.forceUpscale
            ..rtxVsr = settings.rtxVsr
            ..outputDriver = settings.outputDriver
            ..hardwareDecoding = settings.hardwareDecoding
            ..volume = volumeEntry.muted ? 0 : volumeEntry.volume
            ..lastNonZeroVolume = volumeEntry.volume > 0
                ? volumeEntry.volume
                : 80
            ..muted = volumeEntry.muted
            ..audioNormalizationEnabled = settings.audioNormalizationEnabled
            ..audioNormalizationTarget = settings.audioNormalizationTarget;
          session.subtitles.applyPreferences(
            fontSize: settings.biliSubtitleFontSize,
            bgOpacity: settings.biliSubtitleBgOpacity,
            preferredLang: settings.biliSubtitlePreferredLang,
          );
          session
            ..preferredQn = rememberedQuality ?? tierQn
            ..fallbackQn = tierQn
            ..rememberedQualityQn = rememberedQuality
            ..filter = settings.filter
            ..mergeDuplicateDanmaku = settings.danmakuMergeDuplicates
            ..danmakuOption = session.danmakuOption.copyWith(
              opacity: settings.danmakuOpacity,
              area: settings.danmakuArea,
              safeArea: settings.danmakuSafeArea,
              fontSize: settings.danmakuFontSize,
              strokeWidth: danmakuStrokeWidthForFontSize(
                settings.danmakuFontSize,
              ),
              shadowBlurRadius: settings.danmakuPerformanceMode
                  ? 0
                  : PlayerSession.defaultDanmakuShadowBlurRadius,
            )
            ..sendMode = settings.danmakuSendMode
            ..sendColor = Color(0xFF000000 | settings.danmakuSendColor);
          session.setDanmakuSmartMask(
            settings.danmakuSmartMask,
            notifyCallback: false,
          );
          session.setDanmakuSmartMaskFeather(
            settings.danmakuSmartMaskFeather,
            notifyCallback: false,
          );
          _bindSessionCallbacks(session);
          _session = session;
          _completionHandled = false;
          _lastSessionPlaying = false;
          _lastSessionCompleted = false;
          _lastSessionCid = null;
          _resumeToastShownForSession = false;
          session.initialPosition = widget.initialPosition;
          session.addListener(_onSessionChanged);
          session.positionNotifier.addListener(_onSessionPositionChanged);
          session.rateNotifier.addListener(_onSessionRateChanged);
          ActivePlayerRegistry.session = session;
          ActivePlayerRegistry.lastBvid = parsed;
          final openPreview = widget.preview;
          final openCid = widget.cid;
          final openInitialPosition = widget.initialPosition;
          final recentVideos = _recentVideos;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || !identical(_session, session) || session.isClosed) {
              return;
            }
            // Serialize prior-session teardown before this video may acquire
            // the shared engine; session.load() starts metadata fetches while
            // PlayerSession._ensurePlayer awaits the transition gate.
            final transition = _playback.prepareForNewVideo(parsed, openCid);
            final epoch = _playback.transitionEpoch;
            session.bindPlaybackTransition(
              gate: transition,
              isCurrent: () => _playback.isTransitionCurrent(epoch),
            );
            unawaited(session.load(parsed, cid: openCid));
            unawaited(
              transition.then((ready) {
                if (!ready ||
                    !mounted ||
                    !identical(_session, session) ||
                    session.isClosed ||
                    !_playback.isTransitionCurrent(epoch)) {
                  return;
                }
                _playback.registerVideoSession(
                  session,
                  bvid: parsed,
                  cid: openCid,
                  title: openPreview?.title ?? '',
                );
                _playback.registerPagePipStarter(_pipToken, _startPip);
              }),
            );
          });
          WidgetsBinding.instance.addPostFrameCallback((_) {
            recentVideos.recordOpen(
              bvid: parsed,
              aid: openPreview?.aid ?? 0,
              cid: openCid,
              title: openPreview?.title ?? '',
              ownerName: openPreview?.upName ?? '',
              ownerAvatar: openPreview?.upAvatar ?? '',
              ownerMid: openPreview?.upMid ?? 0,
              initialPosition: openInitialPosition > Duration.zero
                  ? openInitialPosition
                  : null,
            );
          });
        }
        final video = _session!.video;
        if (_session!.ready && video != null) _prefetchRelated(video.bvid);
        if (settings.followCoverColor && video != null) {
          _scheduleCover(video.pic);
        }
        return PlayerExitMouseListener(
          onExit: _handleBackRequest,
          child: PlayerExitScope(
            onExit: _handleBackRequest,
            child: PopScope(
              canPop: false,
              onPopInvokedWithResult: (didPop, result) {
                if (didPop) return;
                unawaited(_handleBackRequest());
              },
              child: ListenableBuilder(
                listenable: _session!,
                builder: (context, _) => _PlayerContent(
                  key: _contentKey,
                  session: _session!,
                  preview: widget.preview,
                  immersive: immersive,
                  monitor: monitor,
                  localAsr: _localAsr,
                  localAsrThreads: settings.offlineAsrThreads,
                  onToggleFullscreen: _toggleFullscreen,
                  onExit: _handleBackRequest,
                  onStartPip: () => unawaited(_startPip()),
                ),
              ),
            ),
          ),
        );
      },
      loading: () => Column(
        children: [
          _buildFallbackTopBar(),
          const Expanded(child: Center(child: PiliLoader.video())),
        ],
      ),
      error: (error, _) => Column(
        children: [
          _buildFallbackTopBar(),
          Expanded(
            child: ContentState(
              icon: Icons.cloud_off_rounded,
              title: '网络尚未就绪',
              description: '无法初始化视频请求，请检查网络后重试。',
              action: TextButton.icon(
                onPressed: () {
                  ref.invalidate(networkProvider);
                  ref.invalidate(playbackServiceProvider);
                },
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('重试'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlayerContent extends StatefulWidget {
  const _PlayerContent({
    super.key,
    required this.session,
    required this.preview,
    required this.immersive,
    required this.monitor,
    required this.localAsr,
    required this.localAsrThreads,
    required this.onToggleFullscreen,
    required this.onExit,
    required this.onStartPip,
  });

  final PlayerSession session;
  final PlayerRoutePreview? preview;
  final bool immersive;
  final bool monitor;
  final LocalAsrController localAsr;
  final int localAsrThreads;
  final VoidCallback onToggleFullscreen;
  final VoidCallback onExit;
  final VoidCallback onStartPip;

  @override
  State<_PlayerContent> createState() => _PlayerContentState();
}

class _PlayerContentState extends State<_PlayerContent> {
  String? _lastDanmakuError;
  final _stageKey = GlobalKey<_VideoStageState>();
  bool _animateChrome = false;

  @override
  void didUpdateWidget(covariant _PlayerContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasImmersive = oldWidget.immersive || oldWidget.monitor;
    final isImmersive = widget.immersive || widget.monitor;
    if (wasImmersive && !isImmersive) {
      _animateChrome = true;
    } else if (!wasImmersive && isImmersive) {
      _animateChrome = false;
    }
  }

  void _showSeekNotice(Duration target) {
    _stageKey.currentState?.showSeekNotice(target);
  }

  void cancelHoldBoost() {
    _stageKey.currentState?.cancelHoldBoost();
  }

  Widget _buildTopBar() {
    final video = widget.session.video;
    return PiliPlayerTopBar(
      title: video?.title ?? widget.preview?.title ?? '',
      subtitle: video?.ownerName ?? widget.preview?.upName,
      onBack: widget.onExit,
    );
  }

  @override
  Widget build(BuildContext context) {
    FirstFrameProfiler.instance.recordBuild(
      'content:${widget.session.lastNotifySource}',
    );
    final session = widget.session;
    final danmakuError = session.danmakuError;
    if (danmakuError != null && danmakuError != _lastDanmakuError) {
      _lastDanmakuError = danmakuError;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        PiliToast.show(
          context,
          danmakuError,
          icon: Icons.subtitles_off_rounded,
        );
      });
    } else if (danmakuError == null) {
      _lastDanmakuError = null;
    }
    if (session.error != null) {
      return Column(
        children: [
          _buildTopBar(),
          Expanded(
            child: ContentState(
              icon: Icons.error_outline_rounded,
              title: '视频加载失败',
              description: session.error,
              action: TextButton.icon(
                onPressed: session.retry,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('重试'),
              ),
            ),
          ),
        ],
      );
    }
    final sidebar = PlayerSidebar(
      session: session,
      preview: widget.preview,
      onSeek: _showSeekNotice,
    );
    // One stage instance for both layouts. The shared GlobalKey lets Flutter
    // move the mounted Video subtree between the fullscreen Stack and the
    // normal column without recreating libmpv's texture widget.
    final stage = _VideoStage(
      key: _stageKey,
      session: session,
      localAsr: widget.localAsr,
      localAsrThreads: widget.localAsrThreads,
      isFullscreen: widget.immersive,
      onToggleFullscreen: widget.onToggleFullscreen,
      onExit: widget.onExit,
      onStartPip: widget.onStartPip,
      borderRadius: widget.immersive || widget.monitor ? 0 : 16,
    );
    if (widget.immersive || widget.monitor) {
      return Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(
            color: Colors.black,
            child: Center(child: stage),
          ),
          // Keep the sidebar's data providers warm while the video is
          // fullscreen; scroll offsets restore from PageStorage on exit.
          Offstage(
            offstage: true,
            child: TickerMode(
              enabled: false,
              child: SizedBox(width: 420, height: 620, child: sidebar),
            ),
          ),
        ],
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 1024;
        final left = SingleChildScrollView(
          child: _VideoColumn(
            session: session,
            preview: widget.preview,
            stage: stage,
            onExit: widget.onExit,
            animateChrome: _animateChrome,
          ),
        );
        if (wide) {
          return Padding(
            padding: const EdgeInsets.all(20),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 68, child: left),
                const SizedBox(width: 20),
                Expanded(
                  flex: 32,
                  child: SizedBox(
                    height: constraints.maxHeight - 40,
                    child: KiramiChromeFade(
                      animate: _animateChrome,
                      child: ResizeThrottleBoundary(child: sidebar),
                    ),
                  ),
                ),
              ],
            ),
          );
        }
        return SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _VideoColumn(
                session: session,
                preview: widget.preview,
                stage: stage,
                onExit: widget.onExit,
                animateChrome: _animateChrome,
              ),
              const SizedBox(height: 20),
              SizedBox(
                height: 620,
                child: KiramiChromeFade(
                  animate: _animateChrome,
                  child: ResizeThrottleBoundary(child: sidebar),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _VideoColumn extends StatelessWidget {
  const _VideoColumn({
    required this.session,
    required this.preview,
    required this.stage,
    required this.onExit,
    required this.animateChrome,
  });

  final PlayerSession session;
  final PlayerRoutePreview? preview;
  final Widget stage;
  final VoidCallback onExit;
  final bool animateChrome;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      KiramiChromeFade(
        animate: animateChrome,
        child: PiliPlayerTopBar(
          title: session.video?.title ?? preview?.title ?? '',
          subtitle: session.video?.ownerName ?? preview?.upName,
          onBack: onExit,
        ),
      ),
      stage,
      const SizedBox(height: 14),
      KiramiChromeFade(
        animate: animateChrome,
        child: PlayerVideoInfoCard(
          key: ValueKey(session.video?.bvid ?? preview?.bvid ?? ''),
          session: session,
          preview: preview,
        ),
      ),
    ],
  );
}

class _VideoStage extends ConsumerStatefulWidget {
  const _VideoStage({
    super.key,
    required this.session,
    required this.localAsr,
    required this.localAsrThreads,
    required this.isFullscreen,
    required this.onToggleFullscreen,
    required this.onExit,
    required this.onStartPip,
    this.borderRadius = 16,
  });

  final PlayerSession session;
  final LocalAsrController localAsr;
  final int localAsrThreads;
  final bool isFullscreen;
  final VoidCallback onToggleFullscreen;
  final VoidCallback onExit;
  final VoidCallback onStartPip;
  final double borderRadius;

  @override
  ConsumerState<_VideoStage> createState() => _VideoStageState();
}

class _VideoStageState extends ConsumerState<_VideoStage>
    with WidgetsBindingObserver {
  final _interaction = PlayerDockInteraction();
  final _playerBoxKey = GlobalKey();
  final _centerFeedbackKey = GlobalKey<PlayerCenterPlaybackIndicatorState>();
  final _osd = PlayerOsdController();
  late final PlayerHoldBoostController _holdBoost;
  DesktopWindow? _window;
  ListenerId? _windowListener;
  int? _lastBoostWatchCid;
  bool _lastSessionCompleted = false;
  bool _lastSwitchingQuality = false;
  Timer? _hoverClearTimer;
  DanmakuItem<DanmakuComment>? _hoveredDanmaku;
  bool _hoverCard = false;
  bool _statsVisible = false;

  @override
  void initState() {
    super.initState();
    _holdBoost = PlayerHoldBoostController(
      readRate: () => widget.session.rate,
      applyRate: (rate) => unawaited(widget.session.setRate(rate)),
      onShortSeek: () => _seekBy(5),
      canBoost: _canHoldBoost,
      keyMatcher: (key) => ref
          .read(appSettingsProvider)
          .shortcuts
          .isHoldBoostKey(
            key,
            allowNumpad6Fallback: !widget.session.isInteractiveAtDecision,
          ),
    );
    _lastBoostWatchCid = widget.session.currentCid;
    _lastSessionCompleted = widget.session.completed;
    _lastSwitchingQuality = widget.session.switchingQuality;
    widget.session.addListener(_onSessionChanged);
    WidgetsBinding.instance.addObserver(this);
    FocusManager.instance.addListener(_onFocusChanged);
    final window = ref.read(desktopWindowProvider);
    _window = window;
    if (window.enabled) {
      _windowListener = window.addWindowListener(_onWindowEvent);
    }
    // Returning true from a HardwareKeyboard handler only marks the event as
    // handled for native embedding; it does not stop the focus tree. The early
    // focus handler is the only hook that runs before Shortcuts/FocusTraversal
    // and can truly swallow arrow keys, Space and PageUp/Down.
    FocusManager.instance.addEarlyKeyEventHandler(_handleEarlyKey);
    // Fallback for the brief window where no node owns the primary focus:
    // FocusManager skips early handlers then, so keep a hardware path.
    HardwareKeyboard.instance.addHandler(_handleHardwareKey);
    // Opening the player from the global search field leaves focus in that
    // field, which makes the editable guard swallow every player shortcut.
    // Drop that focus once the stage is mounted; shortcuts are global, so the
    // stage itself does not need to own the focus node.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) FocusManager.instance.primaryFocus?.unfocus();
    });
  }

  void cancelHoldBoost() {
    _holdBoost.cancelAndRestore();
  }

  bool _canHoldBoost() {
    if (!mounted) return false;
    if (_interaction.popoverOpen) return false;
    if (!isPlayerRouteCurrent(context)) return false;
    if (isKeyboardFocusOutsideRoute(context)) return false;
    if (isEditableTextFocused()) return false;
    final session = widget.session;
    if (session.completed ||
        session.switchingQuality ||
        session.isInteractiveAtDecision) {
      return false;
    }
    return true;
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
    if (event is WindowClosedEvent) {
      // Immediately silence mpv and abort translation/sidecar before Flutter
      // engine teardown so active HTTPS sockets never cause ghost audio.
      widget.session.requestExit(silencePlayer: true);
      unawaited(
        ref.read(localAsrControllerProvider).disable(owner: widget.session),
      );
    }
  }

  void _onSessionChanged() {
    final session = widget.session;
    final cid = session.currentCid;
    final completed = session.completed;
    final switching = session.switchingQuality;
    final cidChanged = _lastBoostWatchCid != null && cid != _lastBoostWatchCid;
    if (cidChanged ||
        (completed && !_lastSessionCompleted) ||
        (switching && !_lastSwitchingQuality) ||
        session.isInteractiveAtDecision) {
      _holdBoost.cancelAndRestore();
    }
    _lastBoostWatchCid = cid;
    _lastSessionCompleted = completed;
    _lastSwitchingQuality = switching;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _holdBoost.cancelAndRestore();
    }
  }

  @override
  void didUpdateWidget(covariant _VideoStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session) {
      _holdBoost.cancelAndRestore();
      oldWidget.session.removeListener(_onSessionChanged);
      widget.session.addListener(_onSessionChanged);
      _lastBoostWatchCid = widget.session.currentCid;
      _lastSessionCompleted = widget.session.completed;
      _lastSwitchingQuality = widget.session.switchingQuality;
    }
  }

  @override
  void dispose() {
    _holdBoost.cancelAndRestore();
    _holdBoost.dispose();
    widget.session.removeListener(_onSessionChanged);
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeListener(_onFocusChanged);
    final windowListener = _windowListener;
    if (windowListener != null) {
      _window?.removeWindowListener(windowListener);
      _windowListener = null;
    }
    FocusManager.instance.removeEarlyKeyEventHandler(_handleEarlyKey);
    HardwareKeyboard.instance.removeHandler(_handleHardwareKey);
    _osd.dispose();
    _hoverClearTimer?.cancel();
    _resumeHoveredDanmaku();
    _interaction.dispose();
    super.dispose();
  }

  void _resumeHoveredDanmaku() {
    final item = _hoveredDanmaku;
    if (item != null) widget.session.resumeDanmaku(item);
  }

  void _scheduleHoverClear() {
    _hoverClearTimer?.cancel();
    _hoverClearTimer = Timer(const Duration(milliseconds: 180), () {
      if (!mounted || _hoverCard) return;
      _clearHoveredDanmaku();
    });
  }

  void _clearHoveredDanmaku() {
    _hoverClearTimer?.cancel();
    _resumeHoveredDanmaku();
    if (!mounted) return;
    setState(() => _hoveredDanmaku = null);
  }

  void _onDanmakuHover(PointerHoverEvent event) {
    if (_hoverCard) return;
    final item = widget.session.findDanmakuAt(event.localPosition);
    if (item == null) {
      _scheduleHoverClear();
      return;
    }
    _hoverClearTimer?.cancel();
    if (identical(item, _hoveredDanmaku)) return;
    _resumeHoveredDanmaku();
    widget.session.suspendDanmaku(item);
    setState(() => _hoveredDanmaku = item);
    final comment = item.content.extra;
    if (comment != null) unawaited(widget.session.ensureLikeStats([comment]));
  }

  void _enterHoverCard() {
    _hoverClearTimer?.cancel();
    setState(() => _hoverCard = true);
  }

  void _leaveHoverCard() {
    setState(() => _hoverCard = false);
    _scheduleHoverClear();
  }

  Future<void> _likeHovered(DanmakuComment comment) async {
    try {
      await widget.session.toggleDanmakuLike(comment);
    } catch (error) {
      if (!mounted) return;
      _showOsd(
        error is StateError ? error.message : '弹幕点赞失败',
        Icons.error_outline_rounded,
      );
    }
  }

  void _blockHovered(DanmakuComment comment) {
    widget.session.blockUser(comment.uidHash);
    _clearHoveredDanmaku();
    _showOsd('已屏蔽该用户', Icons.block_rounded);
  }

  void _showOsd(String message, IconData icon) {
    if (!mounted) return;
    final volume = RegExp(r'音量\s*(\d+)%').firstMatch(message);
    if (volume != null) {
      _osd.showVolume(double.parse(volume.group(1)!));
      return;
    }
    if (message == '静音' || message == '恢复音量') {
      final value = widget.session.volume;
      _osd.showVolume(value, muted: message == '静音' || value <= 0);
      return;
    }
    _osd.showMessage(message, icon);
  }

  void _adjustVolume(double delta) {
    final session = widget.session;
    final target = (session.volume + delta).clamp(0, 100).toDouble();
    unawaited(session.adjustVolume(delta));
    _osd.showVolume(target, muted: target <= 0);
  }

  void _toggleMute() {
    final session = widget.session;
    unawaited(session.toggleMute());
    final target = session.volume;
    _osd.showVolume(target, muted: target <= 0);
  }

  void _toggleStats() {
    if (!mounted) return;
    setState(() => _statsVisible = !_statsVisible);
  }

  String _shaderLabel(PlayerSession session) {
    if (session.rtxVsr) return 'RTX VSR';
    final selected = session.shaderProfile;
    if (selected == UpscaleProfile.off) return '原画关闭';
    final profile = ShaderService.resolveProfile(
      selected,
      session.video?.tid ?? 0,
    );
    return '${profile.label} · ${session.shaderTier.label}'
        '${session.forceUpscale ? ' · 强制超分' : ''}';
  }

  String _streamInfoText(PlayerSession session) {
    final stream = session.activeVideoStream;
    final bvid = session.video?.bvid ?? '';
    return <String>[
      if (bvid.isNotEmpty) 'BV=$bvid',
      if (session.currentCid != null) 'CID=${session.currentCid}',
      if (session.selectedQuality != null) 'qn=${session.selectedQuality}',
      if (stream != null)
        '${stream.width}x${stream.height}@${stream.frameRate}',
      if (stream != null) stream.codecs,
      if (session.currentStreamUrl.isNotEmpty) session.currentStreamUrl,
      _shaderLabel(session),
    ].join(' · ');
  }

  PiliStatsMetadata _statsMetadata() {
    final session = widget.session;
    final bvid = session.video?.bvid ?? '';
    return PiliStatsMetadata(
      pipelineLabel: 'B 站官源',
      mediaLabel: bvid.isEmpty
          ? '--'
          : 'BV $bvid · CID ${session.currentCid ?? '--'}',
      viewportWidth: session.viewportPhysicalSize.width.round(),
      viewportHeight: session.viewportPhysicalSize.height.round(),
      copyLink: bvid.isEmpty ? '' : 'https://www.bilibili.com/video/$bvid',
      streamUrl: session.currentStreamUrl,
      streamInfo: _streamInfoText(session),
      shaderLabel: _shaderLabel(session),
      activeDanmaku: session.activeDanmaku.length,
      totalDanmaku: session.danmakuCount,
      danmakuVisible: session.danmakuVisible,
    );
  }

  Future<void> _showCanvasMenu(TapDownDetails details) async {
    final session = widget.session;
    final bvid = session.video?.bvid ?? '';
    final streamInfo = _streamInfoText(session);
    final selected = await showPiliContextMenu<String>(
      context: context,
      globalPosition: details.globalPosition,
      items: [
        PiliPopoverMenuItem(
          value: 'link',
          label: '复制视频链接',
          icon: Icons.link_rounded,
          enabled: bvid.isNotEmpty,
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
    if (selected == 'link' && bvid.isNotEmpty) {
      await Clipboard.setData(
        ClipboardData(text: 'https://www.bilibili.com/video/$bvid'),
      );
      if (mounted) PiliToast.show(context, '视频链接已复制');
    } else if (selected == 'stream' && streamInfo.isNotEmpty) {
      await Clipboard.setData(ClipboardData(text: streamInfo));
      if (mounted) PiliToast.show(context, '流信息已复制');
    } else if (selected == 'stats') {
      _toggleStats();
    }
  }

  void _stepPage(int direction) {
    final session = widget.session;
    if (session.switchingQuality) return;
    final pages = session.video?.pages ?? const [];
    final current = session.currentPage;
    if (pages.length < 2) {
      _showOsd(
        direction < 0 ? '已是第一集' : '已是最后一集',
        direction < 0 ? Icons.skip_previous_rounded : Icons.skip_next_rounded,
      );
      return;
    }
    final index = current == null
        ? 0
        : pages.indexWhere((page) => page.cid == current.cid);
    final next = index + direction;
    if (next < 0) {
      _showOsd('已是第一集', Icons.skip_previous_rounded);
      return;
    }
    if (next >= pages.length) {
      _showOsd('已是最后一集', Icons.skip_next_rounded);
      return;
    }
    unawaited(session.selectPage(pages[next]));
    _showOsd(
      direction < 0 ? '上一集' : '下一集',
      direction < 0 ? Icons.skip_previous_rounded : Icons.skip_next_rounded,
    );
  }

  KeyEventResult _handleEarlyKey(KeyEvent event) =>
      _handleGlobalKey(event) ? KeyEventResult.handled : KeyEventResult.ignored;

  bool _handleHardwareKey(KeyEvent event) {
    if (FocusManager.instance.primaryFocus != null) return false;
    return _handleGlobalKey(event);
  }

  bool _handleGlobalKey(KeyEvent event) {
    if (!mounted) return false;
    void cancelBoostIfActive() {
      if (_holdBoost.isRightKeyDown || _holdBoost.isBoosting) {
        _holdBoost.cancelAndRestore();
      }
    }

    // Leave every key to dialogs, sheets and other routes stacked above the
    // player. Without this guard those pages scrolled or changed volume behind
    // the dialog while the player handler still owned the event.
    if (!isPlayerRouteCurrent(context)) {
      cancelBoostIfActive();
      return false;
    }
    // A cursor context menu lives in the root overlay, outside this route.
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

    // Player dock popovers own their keys while open (settings, quality...).
    if (_interaction.popoverOpen) {
      cancelBoostIfActive();
      return false;
    }

    if (ref.read(shortcutRecordingActiveProvider)) {
      cancelBoostIfActive();
      return false;
    }

    final shortcuts = ref.read(appSettingsProvider).shortcuts;
    final hardware = HardwareKeyboard.instance;
    final hasOtherModifiers =
        hardware.isControlPressed ||
        hardware.isAltPressed ||
        hardware.isMetaPressed;

    // Esc leaves fullscreen first, then exits through the page's single exit
    // path (which keeps the frozen-frame, zero-black transition).
    if (key == LogicalKeyboardKey.escape) {
      if (down) widget.onExit();
      return true;
    }
    if (shortcuts.matches(ShortcutAction.toggleStats, event, hardware)) {
      if (down) _toggleStats();
      return true;
    }
    // Primary custom bindings run before hardcoded secondary fallbacks so user
    // rebinds always take precedence.
    if (shortcuts.matches(ShortcutAction.volumeUp, event, hardware)) {
      if (down || repeat) _adjustVolume(5);
      return true;
    }
    if (shortcuts.matches(ShortcutAction.volumeDown, event, hardware)) {
      if (down || repeat) _adjustVolume(-5);
      return true;
    }
    if (shortcuts.matches(ShortcutAction.seekBackward, event, hardware)) {
      if (down || repeat) _seekBy(-5);
      return true;
    }
    if (shortcuts.matches(ShortcutAction.previousItem, event, hardware)) {
      if (down) _stepPage(-1);
      return true;
    }
    if (shortcuts.matches(ShortcutAction.nextItem, event, hardware)) {
      cancelBoostIfActive();
      if (down) _stepPage(1);
      return true;
    }
    final isHoldBoostTarget = shortcuts.isHoldBoostKey(
      key,
      allowNumpad6Fallback:
          !widget.session.isInteractiveAtDecision &&
          !(key == LogicalKeyboardKey.numpad6 &&
              shortcuts.isKeyBound(key, hardware)),
    );
    if (isHoldBoostTarget) {
      final modifiersOk = shortcuts.holdBoostModifiersMatch(key, hardware);
      return _holdBoost.handleKeyEvent(
        event,
        inputFocused: false,
        blocked: false,
        hasModifiers: !modifiersOk && !_holdBoost.isRightKeyDown,
      );
    }
    if (shortcuts.matches(ShortcutAction.togglePlay, event, hardware)) {
      if (down) _togglePlayback();
      return true;
    }
    if (shortcuts.matches(ShortcutAction.toggleMute, event, hardware)) {
      if (down) _toggleMute();
      return true;
    }
    if (shortcuts.matches(ShortcutAction.toggleFullscreen, event, hardware)) {
      if (down) widget.onToggleFullscreen();
      return true;
    }
    if (shortcuts.matches(ShortcutAction.toggleMonitor, event, hardware)) {
      if (down) _toggleMonitor();
      return true;
    }
    if (shortcuts.matches(ShortcutAction.stepFrameBack, event, hardware)) {
      if (down) unawaited(_stepFrame(-1));
      return true;
    }
    if (shortcuts.matches(ShortcutAction.stepFrameForward, event, hardware)) {
      if (down) unawaited(_stepFrame(1));
      return true;
    }
    // Conflict-free secondary / hardware fallbacks.
    if (key == LogicalKeyboardKey.mediaPlayPause) {
      if (down) _togglePlayback();
      return true;
    }
    if (key == LogicalKeyboardKey.arrowLeft &&
        hardware.isShiftPressed &&
        !hasOtherModifiers) {
      if (down) _stepPage(-1);
      return true;
    }
    if (key == LogicalKeyboardKey.arrowRight &&
        hardware.isShiftPressed &&
        !hasOtherModifiers) {
      cancelBoostIfActive();
      if (down) _stepPage(1);
      return true;
    }
    if (key == LogicalKeyboardKey.pageUp) {
      if (down) _stepPage(-1);
      return true;
    }
    if (key == LogicalKeyboardKey.pageDown) {
      if (down) _stepPage(1);
      return true;
    }
    final interactiveIdx = _interactiveDigitIndex(key);
    if (interactiveIdx != null && widget.session.isInteractiveAtDecision) {
      final choices = widget.session.activeInteractiveChoices;
      if (interactiveIdx < choices.length) {
        if (down) {
          unawaited(
            widget.session.selectInteractiveChoice(choices[interactiveIdx]),
          );
        }
        return true;
      }
    }
    return false;
  }

  static int? _interactiveDigitIndex(LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.digit1 || key == LogicalKeyboardKey.numpad1) {
      return 0;
    }
    if (key == LogicalKeyboardKey.digit2 || key == LogicalKeyboardKey.numpad2) {
      return 1;
    }
    if (key == LogicalKeyboardKey.digit3 || key == LogicalKeyboardKey.numpad3) {
      return 2;
    }
    if (key == LogicalKeyboardKey.digit4 || key == LogicalKeyboardKey.numpad4) {
      return 3;
    }
    if (key == LogicalKeyboardKey.digit5 || key == LogicalKeyboardKey.numpad5) {
      return 4;
    }
    if (key == LogicalKeyboardKey.digit6 || key == LogicalKeyboardKey.numpad6) {
      return 5;
    }
    if (key == LogicalKeyboardKey.digit7 || key == LogicalKeyboardKey.numpad7) {
      return 6;
    }
    if (key == LogicalKeyboardKey.digit8 || key == LogicalKeyboardKey.numpad8) {
      return 7;
    }
    if (key == LogicalKeyboardKey.digit9 || key == LogicalKeyboardKey.numpad9) {
      return 8;
    }
    return null;
  }

  void _seekBy(int seconds) {
    final session = widget.session;
    if (!session.ready) return;
    final target = session.position + Duration(seconds: seconds);
    final total = session.duration;
    final clamped = target < Duration.zero
        ? Duration.zero
        : (total > Duration.zero && target > total ? total : target);
    unawaited(session.seek(clamped));
    showSeekNotice(clamped);
  }

  void showSeekNotice(Duration target) {
    _showOsd(
      '已跳转至 ${formatSeconds(target.inSeconds)}',
      Icons.play_arrow_rounded,
    );
  }

  void _triggerCenterFeedback(bool isNowPlaying) {
    _centerFeedbackKey.currentState?.trigger(isNowPlaying);
  }

  void _togglePlayback() {
    final session = widget.session;
    if (!session.ready) return;
    // The centre glyph is a one-shot response to this explicit user action,
    // never a mirror of `session.playing`, so pausing cannot cover the frame.
    _triggerCenterFeedback(!session.playing);
    unawaited(session.togglePlay());
  }

  void _handleStageTap() {
    if (_interaction.popoverOpen) {
      _interaction.closePopover();
      return;
    }
    _togglePlayback();
  }

  Future<void> _stepFrame(int direction) async {
    if (!widget.session.ready) return;
    await widget.session.stepFrame(direction);
    if (!mounted) return;
    _showOsd(
      direction < 0 ? '上一帧' : '下一帧',
      direction < 0 ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
    );
  }

  void _toggleMonitor() {
    if (isEditableTextFocused()) return;
    ref.read(monitorModeProvider.notifier).toggle();
  }

  Widget _buildDanmakuHoverCard() {
    final item = _hoveredDanmaku!;
    final comment = item.content.extra;
    if (comment == null) return const SizedBox.shrink();
    final info = widget.session.likeInfoFor(comment.dmid);
    const cardWidth = 240.0;
    const maxCardWidth = 340.0;
    const cardHeight = 36.0;
    const gap = 6.0;
    const margin = 8.0;
    final canvas =
        (_playerBoxKey.currentContext?.findRenderObject() as RenderBox?)
            ?.size ??
        MediaQuery.sizeOf(context);
    final isBottom = item.content.type == DanmakuItemType.bottom;
    final visualTop = isBottom
        ? canvas.height - item.yPosition - item.height
        : item.yPosition;
    final centerX = item.xPosition + item.width / 2;
    final maxLeft = (canvas.width - maxCardWidth - margin).clamp(
      margin,
      double.infinity,
    );
    final left = (centerX - cardWidth / 2).clamp(margin, maxLeft);
    final below = visualTop + item.height + gap;
    final above = visualTop - cardHeight - gap;
    final top = below + cardHeight <= canvas.height - margin
        ? below
        : above >= margin
        ? above
        : (canvas.height - cardHeight - margin).clamp(margin, double.infinity);
    return Positioned(
      left: left,
      top: top,
      child: MouseRegion(
        onEnter: (_) => _enterHoverCard(),
        onExit: (_) => _leaveHoverCard(),
        child: DanmakuHoverCard(
          comment: comment,
          likes: info?.likes ?? comment.likes,
          liked: info?.liked ?? comment.liked,
          onLike: () => unawaited(_likeHovered(comment)),
          onBlock: comment.uidHash.isEmpty
              ? null
              : () => _blockHovered(comment),
          onBackgroundTap: () {
            _clearHoveredDanmaku();
            _togglePlayback();
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final controller = session.videoController;
    final ready = session.ready && controller != null;
    final theme = Theme.of(context);
    return MouseRegion(
      onHover: ready ? _onDanmakuHover : null,
      onExit: ready ? (_) => _scheduleHoverClear() : null,
      child: IdleControls(
        enabled: ready,
        playing: session.playing,
        interaction: _interaction,
        builder: (context, controlsVisible) => ClipRRect(
          key: _playerBoxKey,
          borderRadius: BorderRadius.circular(widget.borderRadius),
          child: AspectRatio(
            aspectRatio: 16 / 9,
            child: ColoredBox(
              color: kBiliPlayerCanvasColor,
              child: Stack(
                fit: StackFit.expand,
                clipBehavior: Clip.hardEdge,
                children: [
                  if (controller != null)
                    RepaintBoundary(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          session.setRenderViewport(
                            Size(constraints.maxWidth, constraints.maxHeight),
                            MediaQuery.devicePixelRatioOf(context),
                          );
                          session.setDisplayPhysicalSize(
                            View.of(context).display.size,
                          );
                          return Video(
                            key: const Key('player-video'),
                            controller: controller,
                            controls: NoVideoControls,
                          );
                        },
                      ),
                    ),
                  if (ready)
                    Positioned.fill(
                      child: DanmakuMaskClipLayer(
                        enabled: session.danmakuSmartMask,
                        feather: session.danmakuSmartMaskFeather,
                        frameListenable: session.danmakuMask.currentFrame,
                        sourceWidth: session.sourceWidth,
                        sourceHeight: session.sourceHeight,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ResizeThrottleBoundary(
                              throttleInterval: null,
                              child: RepaintBoundary(
                                child: LayoutBuilder(
                                  builder: (context, constraints) {
                                    final videoRect = computeContainedVideoRect(
                                      Size(
                                        constraints.maxWidth,
                                        constraints.maxHeight,
                                      ),
                                      session.sourceWidth,
                                      session.sourceHeight,
                                    );
                                    return DanmakuScreen<DanmakuComment>(
                                      key: ValueKey(session),
                                      option: session.danmakuOption,
                                      videoRect: videoRect,
                                      createdController:
                                          session.attachDanmakuController,
                                    );
                                  },
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (ready)
                    Positioned.fill(
                      child: ListenableBuilder(
                        listenable: widget.localAsr,
                        builder: (context, _) => BiliSubtitleOverlay(
                          controller: widget.localAsr.isOwnerSelected(session)
                              ? widget.localAsr
                              : session.subtitles,
                          controlsVisible: controlsVisible,
                        ),
                      ),
                    ),
                  if (ready)
                    Positioned.fill(
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: GestureDetector(
                              key: const Key('player-tap-toggle'),
                              behavior: HitTestBehavior.opaque,
                              // Clicking the canvas must release the comment
                              // or danmaku editor, otherwise its editable
                              // priority keeps swallowing shortcuts.
                              onTapDown: (_) =>
                                  FocusManager.instance.primaryFocus?.unfocus(),
                              onTap: _handleStageTap,
                              onSecondaryTapDown: _showCanvasMenu,
                            ),
                          ),
                          if (_hoveredDanmaku != null) _buildDanmakuHoverCard(),
                        ],
                      ),
                    ),
                  PlayerStageLoadingOverlay(
                    active: !session.firstFrameReady && session.error == null,
                    firstFrameReady: session.firstFrameReady,
                    player: session.mpvPlayer,
                    phaseText: session.video == null || session.stream == null
                        ? '\u6b63\u5728\u89e3\u6790\u64ad\u653e\u5730\u5740...'
                        : '\u6b63\u5728\u7f13\u51b2\u9996\u5e27...',
                  ),
                  if (ready)
                    BiliBufferingGate(
                      buffering: session.buffering,
                      player: session.mpvPlayer,
                      enabled:
                          ready &&
                          session.firstFrameReady &&
                          !session.switchingQuality,
                    ),
                  Positioned(
                    left: 16,
                    bottom: 84,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 180),
                      child:
                          session.switchingQuality &&
                              session.switchLabel != null
                          ? BiliStatusPill(text: session.switchLabel!)
                          : const SizedBox.shrink(),
                    ),
                  ),
                  Center(
                    child: PlayerCenterPlaybackIndicator(
                      key: _centerFeedbackKey,
                      accent: theme.colorScheme.primary,
                    ),
                  ),
                  if (ready)
                    InteractivePlayerOverlay(
                      session: session,
                      controlsVisible: controlsVisible,
                      isFullscreen: widget.isFullscreen,
                    ),
                  if (ready)
                    Positioned.fill(
                      child: IgnorePointer(
                        ignoring: !controlsVisible,
                        child: AnimatedSlide(
                          offset: controlsVisible
                              ? Offset.zero
                              : const Offset(0, 0.35),
                          duration: controlsVisible ? kDockWake : kDockHide,
                          curve: kCurveM3,
                          child: AnimatedOpacity(
                            key: const Key('player-controls-opacity'),
                            opacity: controlsVisible ? 1 : 0,
                            duration: controlsVisible ? kDockWake : kDockHide,
                            curve: kCurveM3,
                            child: FloatingGlassPlayerDock(
                              session: session,
                              playerBoxKey: _playerBoxKey,
                              interaction: _interaction,
                              isFullscreen: widget.isFullscreen,
                              controlsVisible: controlsVisible,
                              onToggleFullscreen: widget.onToggleFullscreen,
                              onTogglePlayback: _togglePlayback,
                              onStepFrame: _stepFrame,
                              onStartPip: widget.onStartPip,
                              onFeedback: _showOsd,
                              localAsrController: widget.localAsr,
                              localAsrPluginManager: widget.localAsr.manager,
                              localAsrThreads: widget.localAsrThreads,
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (widget.isFullscreen)
                    Positioned(
                      left: 0,
                      top: 0,
                      right: 0,
                      child: IgnorePointer(
                        ignoring: !controlsVisible,
                        child: AnimatedOpacity(
                          opacity: controlsVisible ? 1 : 0,
                          duration: const Duration(milliseconds: 160),
                          curve: Curves.easeOutCubic,
                          child: DecoratedBox(
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [Color(0xC9000000), Colors.transparent],
                              ),
                            ),
                            child: PiliPlayerTopBar(
                              title: session.video?.title ?? '',
                              subtitle: session.video?.ownerName,
                              dark: true,
                              onBack: widget.onExit,
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (_statsVisible && ready)
                    Positioned.fill(
                      child: PiliStatsOverlay(
                        metadata: _statsMetadata,
                        reader: MediaKitMpvStatsReader(
                          playerProvider: () => widget.session.mpvPlayer,
                        ),
                        onClose: _toggleStats,
                      ),
                    ),
                  PlayerSpeedBoostBadge(
                    controller: _holdBoost,
                    topOffset: widget.isFullscreen && controlsVisible ? 68 : 22,
                  ),
                  PlayerOsdOverlay(controller: _osd),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Displays video title, metadata, action bar, description, and cloud link
/// cards beneath the player stage.
class PlayerVideoInfoCard extends ConsumerStatefulWidget {
  const PlayerVideoInfoCard({super.key, required this.session, this.preview});

  final PlayerSession session;
  final PlayerRoutePreview? preview;

  @override
  ConsumerState<PlayerVideoInfoCard> createState() =>
      _PlayerVideoInfoCardState();
}

class _PlayerVideoInfoCardState extends ConsumerState<PlayerVideoInfoCard> {
  bool _descriptionExpanded = false;
  String? _descRichSource;
  Color? _descRichColor;
  TextSpan? _descRichSpan;
  final List<TapGestureRecognizer> _descLinkRecognizers = [];
  ExternalLinkPopconfirmSession? _descLinkPopconfirm;

  void _disposeDescLinkRecognizers() {
    for (final recognizer in _descLinkRecognizers) {
      recognizer.dispose();
    }
    _descLinkRecognizers.clear();
  }

  TextSpan? _descriptionRichSpan(String description, Color primary) {
    if (_descRichSource == description && _descRichColor == primary) {
      return _descRichSpan;
    }
    _disposeDescLinkRecognizers();
    _descRichSource = description;
    _descRichColor = primary;
    if (!BiliEmoteParser.hasLink(description)) {
      _descRichSpan = null;
      return null;
    }
    _descRichSpan = BiliEmoteParser.buildRichSpan(
      message: description,
      emotes: const [],
      primaryColor: primary,
      onTapLink: (url, anchorPosition) {
        if (!mounted) return;
        _descLinkPopconfirm = showExternalLinkPopconfirm(
          context,
          rawUrl: url,
          anchorPosition: anchorPosition,
        );
      },
      recognizers: _descLinkRecognizers,
    );
    return _descRichSpan;
  }

  @override
  void dispose() {
    _descLinkPopconfirm?.dismiss();
    _descLinkPopconfirm = null;
    _disposeDescLinkRecognizers();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant PlayerVideoInfoCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session.video?.bvid != widget.session.video?.bvid ||
        oldWidget.session.video?.description !=
            widget.session.video?.description) {
      _descriptionExpanded = false;
    }
  }

  bool _exceedsDescriptionLines(
    BuildContext context, {
    required String text,
    required TextStyle style,
    required double maxWidth,
  }) {
    if (text.isEmpty || maxWidth <= 0) return false;
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      maxLines: 2,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: maxWidth);
    final exceeded = painter.didExceedMaxLines;
    painter.dispose();
    return exceeded;
  }

  void _copyBvid(BuildContext context, String bvid) {
    if (bvid.isEmpty) return;
    Clipboard.setData(ClipboardData(text: bvid));
    PiliToast.show(context, 'BV 号已复制');
  }

  Future<void> _cacheVideo() async {
    final session = widget.session;
    final video = session.video;
    final stream = session.stream;
    if (video == null || stream == null) {
      _toast('播放流尚未就绪，暂时无法缓存');
      return;
    }
    try {
      final qn = session.selectedQuality ?? stream.quality;
      await ref.read(downloadProvider.notifier).enqueue(video, stream, qn);
      if (!mounted) return;
      await showDownloadManager(context);
    } catch (error) {
      if (!mounted) return;
      _toast('加入下载队列失败：$error');
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    PiliToast.show(context, message);
  }

  Widget _buildPreview(BuildContext context) {
    final preview = widget.preview;
    if (preview == null || !preview.hasHeader) {
      return DelayedSkeletonSwitcher(
        loading: true,
        skeleton: BiliSkeletonScope(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: const [
              BiliMatteBone(height: 20, width: 320),
              SizedBox(height: 10),
              BiliMatteBone(height: 12, width: 180),
              SizedBox(height: 14),
              BiliMatteBone(height: 12, width: 240),
            ],
          ),
        ),
        child: const SizedBox.shrink(),
      );
    }
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Column(
      key: const Key('video-detail'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          preview.title,
          key: const Key('video-detail-title'),
          style: theme.textTheme.titleMedium?.copyWith(
            fontSize: 18,
            fontWeight: FontWeight.w500,
            height: 1.35,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            SizedBox(
              width: 26,
              height: 26,
              child: BiliNetworkImage(
                url: preview.upAvatar,
                memCacheWidth: 64,
                preset: BiliImagePreset.avatar,
                borderRadius: BorderRadius.circular(13),
                fallback: CircleAvatar(
                  backgroundColor: cs.surfaceContainerHigh,
                  child: Text(
                    preview.upName.isEmpty
                        ? 'UP'
                        : preview.upName.characters.first,
                    style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                preview.upName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        BiliSkeletonScope(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: const [
              BiliMatteBone(height: 14, width: 260),
              SizedBox(height: 8),
              BiliMatteBone(height: 12, width: 200),
              SizedBox(height: 12),
              BiliMatteBone(height: 12, width: 320),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final video = widget.session.video;
    if (video == null) return _buildPreview(context);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tags = extractTopicTags(video.description);
    final description = video.description.trimRight();
    return Column(
      key: const Key('video-detail'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SelectionArea(
          contextMenuBuilder: buildPiliSelectableContextMenu,
          child: Text(
            video.title,
            key: const Key('video-detail-title'),
            style: theme.textTheme.titleMedium?.copyWith(
              fontSize: 18,
              fontWeight: FontWeight.w500,
              height: 1.35,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          key: const Key('video-detail-meta'),
          spacing: 16,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _MetaItem(
              icon: Icons.play_circle_outline_rounded,
              text: '${formatCount(video.viewCount)} 播放',
            ),
            _MetaItem(
              icon: Icons.subtitles_outlined,
              text: '${formatCount(video.danmakuCount)} 弹幕',
            ),
            if (video.publishedAt != null)
              _MetaItem(
                icon: Icons.schedule_rounded,
                text: formatDateTime(video.publishedAt),
              ),
            if (video.categoryName.isNotEmpty)
              _TagChip(text: video.categoryName),
            if (video.bvid.isNotEmpty)
              _BvCopyChip(
                bvid: video.bvid,
                onTap: () => _copyBvid(context, video.bvid),
              ),
          ],
        ),
        const SizedBox(height: 14),
        VideoDetailActions(
          key: ValueKey(video.bvid),
          video: video,
          position: widget.session.position,
          onCache: _cacheVideo,
        ),
        if (description.isNotEmpty) ...[
          const SizedBox(height: 12),
          Builder(
            builder: (context) {
              final descStyle = DefaultTextStyle.of(context).style.merge(
                theme.textTheme.bodyMedium?.copyWith(
                  color: cs.onSurfaceVariant,
                  height: 1.6,
                  fontSize: 12.5,
                ),
              );
              return LayoutBuilder(
                builder: (context, constraints) {
                  final exceeds = _exceedsDescriptionLines(
                    context,
                    text: description,
                    style: descStyle,
                    maxWidth: constraints.maxWidth,
                  );
                  final showToggle = _descriptionExpanded || exceeds;
                  final richDescription = _descriptionRichSpan(
                    description,
                    cs.primary,
                  );
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SelectionArea(
                        contextMenuBuilder: buildPiliSelectableContextMenu,
                        child: richDescription == null
                            ? Text(
                                description,
                                maxLines: _descriptionExpanded ? null : 2,
                                overflow: _descriptionExpanded
                                    ? TextOverflow.visible
                                    : TextOverflow.ellipsis,
                                style: descStyle,
                              )
                            : Text.rich(
                                richDescription,
                                maxLines: _descriptionExpanded ? null : 2,
                                overflow: _descriptionExpanded
                                    ? TextOverflow.visible
                                    : TextOverflow.ellipsis,
                                style: descStyle,
                              ),
                      ),
                      if (showToggle)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            key: const Key('video-detail-description-toggle'),
                            onPressed: () => setState(
                              () =>
                                  _descriptionExpanded = !_descriptionExpanded,
                            ),
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              minimumSize: const Size(0, 26),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              visualDensity: VisualDensity.compact,
                            ),
                            icon: Icon(
                              _descriptionExpanded
                                  ? Icons.keyboard_arrow_up_rounded
                                  : Icons.keyboard_arrow_down_rounded,
                              size: 15,
                            ),
                            label: Text(
                              _descriptionExpanded ? '收起' : '展开',
                              style: const TextStyle(fontSize: 11),
                            ),
                          ),
                        ),
                      AutoCloudLinkCards(
                        key: const Key('video-detail-cloud-links'),
                        text: description,
                        padding: EdgeInsets.only(
                          top: showToggle ? 4 : 8,
                          bottom: tags.isNotEmpty ? 4 : 0,
                        ),
                      ),
                    ],
                  );
                },
              );
            },
          ),
        ],
        if (tags.isNotEmpty) ...[
          const SizedBox(height: 2),
          Wrap(
            key: const Key('video-detail-tags'),
            spacing: 6,
            runSpacing: 6,
            children: [for (final tag in tags) _TagChip(text: '#$tag')],
          ),
        ],
        if (widget.session.playbackError != null) ...[
          const SizedBox(height: 10),
          _InlineError(
            message: widget.session.playbackError!,
            onRetry: widget.session.retry,
          ),
        ],
        if (widget.session.shaderError != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              widget.session.shaderError!,
              style: TextStyle(fontSize: 11, color: cs.error),
            ),
          ),
        if (widget.session.pipelineError != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              widget.session.pipelineError!,
              style: TextStyle(fontSize: 11, color: cs.error),
            ),
          ),
      ],
    );
  }
}

bool _sameList(List<String>? left, List<String> right) {
  if (left == null) return right.isEmpty;
  if (left.length != right.length) return false;
  for (var i = 0; i < left.length; i++) {
    if (left[i] != right[i]) return false;
  }
  return true;
}

class _MetaItem extends StatelessWidget {
  const _MetaItem({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: cs.onSurfaceVariant),
        const SizedBox(width: 4),
        Text(
          text,
          style: TextStyle(
            color: cs.onSurfaceVariant,
            fontSize: 11,
            height: 1.1,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _TagChip extends StatelessWidget {
  const _TagChip({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      height: 20,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Center(
        widthFactor: 1,
        heightFactor: 1,
        child: Text(
          text,
          style: TextStyle(
            color: cs.onSurfaceVariant,
            fontSize: 10.5,
            height: 1,
          ),
        ),
      ),
    );
  }
}

class _BvCopyChip extends StatelessWidget {
  const _BvCopyChip({required this.bvid, required this.onTap});

  final String bvid;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: '复制 BV 号',
      child: InkWell(
        key: const Key('video-detail-bvid'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          height: 20,
          padding: const EdgeInsets.symmetric(horizontal: 7),
          decoration: BoxDecoration(
            color: cs.primary.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                bvid,
                style: TextStyle(
                  color: cs.primary,
                  fontSize: 10,
                  height: 1,
                  fontFamily: 'Consolas',
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 3),
              Icon(Icons.copy_rounded, size: 10, color: cs.primary),
            ],
          ),
        ),
      ),
    );
  }
}

class _InlineError extends StatelessWidget {
  const _InlineError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(
            Icons.error_outline_rounded,
            size: 16,
            color: scheme.onErrorContainer,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 11, color: scheme.onErrorContainer),
            ),
          ),
          TextButton(onPressed: onRetry, child: const Text('重试')),
        ],
      ),
    );
  }
}
