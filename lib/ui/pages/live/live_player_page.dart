import 'dart:async';
import 'dart:math' as math;

import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/widgets/matte_popover.dart';
import '../../../core/widgets/pili_context_menu.dart';
import '../../../core/widgets/pili_loader.dart';
import '../../../core/widgets/pili_player_top_bar.dart';
import '../../../core/widgets/pili_popover_menu.dart';
import '../../../core/widgets/pili_stats_overlay.dart';
import '../../../core/widgets/pili_text_context_menu.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../../core/asr/local_asr_subtitle_controller.dart';
import '../../../core/live/live_session.dart';
import '../../../core/live/live_timeshift.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/player/playback_session_controller.dart';
import '../../../core/player/player_volume_persistence.dart';
import '../../../core/player/quality_policy.dart';
import '../../../core/player/shader_service.dart';
import '../../../core/storage/player_volume_store.dart';
import '../../../core/window/desktop_window.dart';
import '../../../core/window/player_fullscreen_controller.dart';
import '../../../models/danmaku_style.dart';
import '../../../models/live_room.dart';
import '../../../models/shortcut_bindings.dart';
import '../../../providers/account_provider.dart';
import '../../../providers/app_providers.dart';
import '../../../providers/app_settings_provider.dart';
import '../../../providers/cover_theme_provider.dart';
import '../../../providers/live_providers.dart';
import '../../../providers/local_asr_provider.dart';
import '../../../providers/player_providers.dart';
import '../../../providers/player_volume_provider.dart';
import '../../../utils/keyboard_focus.dart';
import '../../../widgets/resize_throttle_boundary.dart';
import '../../widgets/bili_network_image.dart';
import '../../widgets/bili_subtitle_overlay.dart';
import '../../widgets/subtitle_menu_panel.dart';
import '../../widgets/bili_segmented_control.dart';
import '../../widgets/kirami_chrome_fade.dart';
import '../../widgets/bili_text_field.dart';
import '../../widgets/danmaku_input_bar.dart';
import '../../widgets/kirami_danmaku_slider.dart';
import '../../widgets/play_pause_dock_button.dart';
import '../../widgets/bili_motion.dart'
    show kCurveM3, kDockHide, kDockWake, kMicroMotion;

import 'package:bilipure/core/widgets/pili_toast.dart';

import '../../widgets/dock_volume_control.dart';
import '../../widgets/floating_glass_player_dock.dart';
import '../../widgets/idle_controls.dart';
import '../../widgets/player_dock_interaction.dart';
import '../../widgets/player_osd_overlay.dart';
import '../../widgets/player_exit_scope.dart';
import '../../widgets/player_stage_overlays.dart';
import '../../widgets/live_danmaku_message_text.dart';
import '../../widgets/live_emote_panel.dart';
import '../../widgets/live_pulse_dot.dart';
import '../../widgets/live_room_card.dart';
import '../../widgets/skeleton/bili_matte_skeleton.dart';
import '../../widgets/skeleton/delayed_skeleton_switcher.dart';

class LivePlayerPage extends ConsumerStatefulWidget {
  const LivePlayerPage({super.key, required this.roomId, this.room});

  final int roomId;
  final LiveRoom? room;

  @override
  ConsumerState<LivePlayerPage> createState() => _LivePlayerPageState();
}

class _LivePlayerPageState extends ConsumerState<LivePlayerPage> {
  LiveSession? _session;
  int? _loadedRoomId;
  final _osd = PlayerOsdController();
  bool _theater = false;
  bool _fullscreen = false;
  bool _animateChrome = false;
  bool _statsVisible = false;
  late final ImmersivePlayerController _immersive;
  late final DesktopWindow _window;
  late final PlayerFullscreenController _fullscreenController;
  final _stageKey = GlobalKey<_LiveStageState>();
  late final CoverThemeController _coverTheme;
  late final String _coverOwner;
  late final AppSettingsController _settingsController;
  late final PlayerVolumePersistence _volumePersistence;
  String _activeVolumeKey = '';
  Timer? _danmakuSaveTimer;
  DanmakuOption? _pendingDanmakuOption;
  bool _enteringPip = false;
  final Object _pipToken = Object();
  late final PlaybackSessionController _playback;
  late final LocalAsrController _localAsr;

  @override
  void initState() {
    super.initState();
    _playback = ref.read(playbackSessionProvider);
    _localAsr = ref.read(localAsrControllerProvider);
    unawaited(_localAsr.manager.refreshLocalState());
    _volumePersistence = PlayerVolumePersistence(
      (volume, muted) => ref
          .read(playerVolumesProvider.notifier)
          .setVolumeState(_activeVolumeKey, volume: volume, muted: muted),
    );
    _coverOwner = 'live-${identityHashCode(this)}';
    _coverTheme = ref.read(coverThemeProvider.notifier);
    _immersive = ref.read(immersivePlayerProvider.notifier);
    _window = ref.read(desktopWindowProvider);
    _fullscreenController = PlayerFullscreenController(
      window: _window,
      onUiFullscreen: (value) {
        if (!mounted) return;
        _stageKey.currentState?.closeDockPopovers();
        _animateChrome = !value && _fullscreen;
        _fullscreen = value;
        _immersive.setValue(value);
      },
      themeBackground: () => mounted
          ? Theme.of(context).scaffoldBackgroundColor
          : const Color(0xFF0B0B0E),
    )..attach();
    _settingsController = ref.read(appSettingsProvider.notifier);
    // HardwareKeyboard's return value does not stop the focus tree; only the
    // early focus handler runs before Shortcuts/FocusTraversal.
    FocusManager.instance.addEarlyKeyEventHandler(_handleEarlyKey);
    HardwareKeyboard.instance.addHandler(_handleHardwareKey);
    // Do not let the shell search field keep keyboard focus: its editable
    // guard would swallow Esc and leave the live page stuck.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) FocusManager.instance.primaryFocus?.unfocus();
    });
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
          fontSize: value.fontSize,
        ),
      );
    });
  }

  bool _isExiting = false;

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
        fontSize: pending.fontSize,
      ),
    );
  }

  void _bindLiveSessionCallbacks(LiveSession session) {
    session
      ..onDanmakuOptionChanged = _scheduleDanmakuSave
      ..onQualityChanged = (qn) {
        unawaited(
          ref.read(appSettingsProvider.notifier).setLastLiveQualityQn(qn),
        );
      }
      ..onShaderProfileChanged = (profile) {
        unawaited(
          ref.read(appSettingsProvider.notifier).setShaderProfile(profile),
        );
      }
      ..onShaderTierChanged = (tier) {
        unawaited(ref.read(appSettingsProvider.notifier).setShaderTier(tier));
      }
      ..onVolumeUserChanged = (volume, muted, immediate) {
        _volumePersistence.schedule(
          volume: volume,
          muted: muted,
          immediate: immediate,
        );
      }
      ..onAudioNormalizationChanged = (value) {
        unawaited(
          ref
              .read(appSettingsProvider.notifier)
              .setAudioNormalizationEnabled(value),
        );
      }
      ..onAudioNormalizationTargetChanged = (target) {
        unawaited(
          ref
              .read(appSettingsProvider.notifier)
              .setAudioNormalizationTarget(target),
        );
      }
      ..onLocalCaptionReset = (reason) {
        _localAsr.resetForMediaChange(owner: session, reason: reason);
      };
  }

  void _syncLocalAsr(LiveSession session) {
    _localAsr.setMediaTitle(session.room?.title);
    _localAsr.syncSession(
      owner: session,
      playing: session.playing,
      muted: session.muted,
      volume: session.volume,
      pipActive: session.pipActive || _enteringPip,
    );
  }

  void _onLiveSessionChanged() {
    final session = _session;
    if (session != null) _syncLocalAsr(session);
  }

  void _watchLiveSessionForLocalAsr(LiveSession session) {
    session.addListener(_onLiveSessionChanged);
    _syncLocalAsr(session);
  }

  void _unwatchLiveSessionForLocalAsr(LiveSession? session) {
    if (session == null) return;
    session.removeListener(_onLiveSessionChanged);
    session.onLocalCaptionReset = null;
    _localAsr.resetForMediaChange(owner: session, reason: 'room');
    unawaited(_localAsr.disable(owner: session));
  }

  void _adoptExistingLiveSession(LiveSession session) {
    final previous = _session;
    if (previous != null && !identical(previous, session)) {
      _unwatchLiveSessionForLocalAsr(previous);
    }
    _session = session;
    _loadedRoomId = widget.roomId;
    _activeVolumeKey = PlayerVolumeKeys.live(widget.roomId);
    unawaited(session.exitPipMode());
    _bindLiveSessionCallbacks(session);
    _watchLiveSessionForLocalAsr(session);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(_session, session)) return;
      _playback.restoreLiveToPage(session);
      _playback.registerPagePipStarter(_pipToken, _startPip);
    });
  }

  Future<void> _startPip() async {
    if (_enteringPip || _isExiting || !mounted) return;
    final session = _session;
    if (session == null || session.isClosed) return;
    _stageKey.currentState?.closeDockPopovers();
    _enteringPip = true;
    _localAsr.onPipEntered(owner: session);
    try {
      _flushPendingDanmaku();
      unawaited(_volumePersistence.flush());
      if (_fullscreen) {
        await _fullscreenController.exit();
        if (!mounted) return;
      }
      _coverTheme.clear(_coverOwner);
      await _playback.enterLivePip(room: session.room ?? widget.room);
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

  /// Single exit path for back button, Esc, PopScope and mouse side buttons.
  /// Audio pauses immediately; the route transition runs over the frozen frame.
  Future<void> _exitPlayer() async {
    if (_isExiting || !mounted) return;
    _isExiting = true;
    _stageKey.currentState?.closeDockPopovers();
    final session = _session;
    unawaited(_localAsr.disable(owner: session));
    // Flush a debounced volume change before teardown, then start the fade and
    // pause before any fullscreen bookkeeping. A hung mpv acknowledgement must
    // not block the route exit; dispose() tears the player down afterwards.
    unawaited(_volumePersistence.flush());
    _flushPendingDanmaku();
    _coverTheme.clear(_coverOwner);
    session?.requestExit();
    if (_fullscreen) {
      await _fullscreenController.exit();
    }
    if (!mounted) return;
    popPlayerRoute(context);
  }

  @override
  void dispose() {
    _fullscreenController.dispose();
    FocusManager.instance.removeEarlyKeyEventHandler(_handleEarlyKey);
    HardwareKeyboard.instance.removeHandler(_handleHardwareKey);
    _volumePersistence.dispose();
    _osd.dispose();
    _danmakuSaveTimer?.cancel();
    final pending = _pendingDanmakuOption;
    _pendingDanmakuOption = null;
    final wasFullscreen = _fullscreen;
    final immersive = _immersive;
    final coverTheme = _coverTheme;
    final settingsController = _settingsController;
    final wasExiting = _isExiting;
    final session = _session;
    final keptForPip = _playback.isPipSession(session);
    if (session != null) {
      session.removeListener(_onLiveSessionChanged);
      session.onLocalCaptionReset = null;
      unawaited(_localAsr.disable(owner: session));
    }
    _session = null;
    if (keptForPip) {
      // Only the lightweight live session stays alive for the mini window.
      _playback.clearPagePipStarter(_pipToken);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (pending != null) {
          unawaited(
            settingsController.setDanmakuPreferences(
              opacity: pending.opacity,
              area: pending.area,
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
    session?.dispose();
    if (!wasExiting) {
      // Unexpected teardown (no `_exitPlayer`): defer notifier writes until
      // after the frame that is disposing this widget.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _playback.clearPagePipStarter(_pipToken);
        if (session != null) _playback.detachLiveSession(session);
        if (pending != null) {
          unawaited(
            settingsController.setDanmakuPreferences(
              opacity: pending.opacity,
              area: pending.area,
              fontSize: pending.fontSize,
            ),
          );
        }
        if (wasFullscreen) immersive.setValue(false);
        coverTheme.clear(_coverOwner);
      });
    } else {
      _playback.clearPagePipStarter(_pipToken);
      if (session != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _playback.detachLiveSession(session);
        });
      }
    }
    super.dispose();
  }

  void _toggleFullscreen() {
    _stageKey.currentState?.closeDockPopovers();
    unawaited(_fullscreenController.toggle());
  }

  void _toggleVolume() {
    final session = _session;
    if (session == null) return;
    unawaited(session.toggleMute());
    _osd.showVolume(session.volume, muted: session.volume <= 0);
  }

  void _adjustVolume(double delta) {
    final session = _session;
    if (session == null) return;
    final target = (session.volume + delta).clamp(0, 100).toDouble();
    unawaited(session.adjustVolume(delta));
    _osd.showVolume(target, muted: target <= 0);
  }

  void _toggleStats() {
    if (!mounted) return;
    setState(() => _statsVisible = !_statsVisible);
  }

  KeyEventResult _handleEarlyKey(KeyEvent event) =>
      _handleGlobalKey(event) ? KeyEventResult.handled : KeyEventResult.ignored;

  bool _handleHardwareKey(KeyEvent event) {
    if (FocusManager.instance.primaryFocus != null) return false;
    return _handleGlobalKey(event);
  }

  bool _handleGlobalKey(KeyEvent event) {
    if (!mounted || _isExiting) return false;
    // Dialogs and other routes above the player own their keys.
    if (!isPlayerRouteCurrent(context)) return false;
    // Context menus are root-overlay entries without their own route.
    if (isKeyboardFocusOutsideRoute(context)) return false;
    if (isEditableTextFocused()) return releaseTextInputOnEscape(event);
    final session = _session;
    if (session == null) return false;
    final down = event is KeyDownEvent;
    final repeat = event is KeyRepeatEvent;
    final key = event.logicalKey;

    if (ref.read(shortcutRecordingActiveProvider)) return false;
    final shortcuts = ref.read(appSettingsProvider).shortcuts;
    final hardware = HardwareKeyboard.instance;

    if (key == LogicalKeyboardKey.escape) {
      // An open dock popover consumes Esc first, then fullscreen exits, then
      // the route itself leaves.
      if (down) {
        if (_stageKey.currentState?.closeDockPopovers() ?? false) {
          return true;
        }
        if (_fullscreen) {
          unawaited(_fullscreenController.exit());
        } else {
          unawaited(_exitPlayer());
        }
      }
      return true;
    }
    if (shortcuts.matches(ShortcutAction.toggleStats, event, hardware)) {
      if (down) _toggleStats();
      return true;
    }
    // Volume: consume repeats as well, otherwise the arrow key reaches the
    // chat list / focus traversal and scrolls or selects a control.
    if (shortcuts.matches(ShortcutAction.volumeUp, event, hardware)) {
      if (down || repeat) _adjustVolume(5);
      return true;
    }
    if (shortcuts.matches(ShortcutAction.volumeDown, event, hardware)) {
      if (down || repeat) _adjustVolume(-5);
      return true;
    }
    if (session.timeshiftTier != LiveTimeshiftCacheTier.off &&
        shortcuts.matches(ShortcutAction.seekBackward, event, hardware)) {
      if (down || repeat) {
        final step = hardware.isShiftPressed
            ? kLiveSeekLargeStepSeconds
            : kLiveSeekSmallStepSeconds;
        unawaited(session.seekBySeconds(-step));
      }
      return true;
    }
    if (session.timeshiftTier != LiveTimeshiftCacheTier.off &&
        shortcuts.matches(ShortcutAction.seekForwardOrBoost, event, hardware)) {
      if (down || repeat) {
        final step = hardware.isShiftPressed
            ? kLiveSeekLargeStepSeconds
            : kLiveSeekSmallStepSeconds;
        unawaited(session.seekBySeconds(step));
      }
      return true;
    }
    if (shortcuts.matches(ShortcutAction.togglePlay, event, hardware)) {
      if (down) unawaited(session.togglePlay());
      return true;
    }
    if (shortcuts.matches(ShortcutAction.toggleMute, event, hardware)) {
      if (down) _toggleVolume();
      return true;
    }
    if (shortcuts.matches(ShortcutAction.toggleFullscreen, event, hardware)) {
      if (down) _toggleFullscreen();
      return true;
    }
    if (key == LogicalKeyboardKey.mediaPlayPause) {
      if (down) unawaited(session.togglePlay());
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final service = ref.watch(liveServiceProvider);
    final immersive = ref.watch(immersivePlayerProvider);
    final settings = ref.watch(appSettingsProvider);
    _fullscreen = immersive;
    ref.listen(appSettingsProvider, (previous, next) {
      final session = _session;
      if (session == null || identical(previous, next)) return;
      if (previous?.followCoverColor == true && !next.followCoverColor) {
        ref.read(coverThemeProvider.notifier).clear(_coverOwner);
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
      if (previous?.liveTimeshiftCacheTier != next.liveTimeshiftCacheTier) {
        unawaited(session.setTimeshiftCacheTier(next.liveTimeshiftCacheTier));
      }
      final changed =
          previous?.outputDriver != next.outputDriver ||
          previous?.hardwareDecoding != next.hardwareDecoding;
      if (!changed) return;
      unawaited(
        session.applyPipeline(
          profile: UpscaleProfile.off,
          tier: next.shaderTier,
          vsr: false,
          driver: next.outputDriver,
          hardwareDecode: next.hardwareDecoding,
        ),
      );
    });
    return service.when(
      data: (value) {
        final existing = _playback.liveSessionFor(widget.roomId);
        if (existing != null && !identical(existing, _session)) {
          _adoptExistingLiveSession(existing);
        } else if (_session == null || _loadedRoomId != widget.roomId) {
          final previousSession = _session;
          if (previousSession != null) {
            _unwatchLiveSessionForLocalAsr(previousSession);
            unawaited(_volumePersistence.flush());
            previousSession.dispose();
          }
          final account =
              ref.read(accountProvider).asData?.value ??
              ref.read(accountProvider.notifier).lastAccount;
          final tierQn = PlayerQualityPolicy.liveTierQn(
            vip: account?.vip.isActive ?? false,
          );
          final rememberedQuality = settings.lastLiveQualityQn;
          final volumeKey = PlayerVolumeKeys.live(widget.roomId);
          _activeVolumeKey = volumeKey;
          final volumeEntry = ref
              .read(playerVolumesProvider.notifier)
              .resolve(
                volumeKey,
                fallbackVolume: settings.playerVolume,
                fallbackMuted: settings.playerMuted,
              );
          final session = LiveSession(
            service: value,
            liveTimeshiftCacheTier: settings.liveTimeshiftCacheTier,
          );
          session
            ..selfName = account?.name ?? ''
            ..shaderProfile = UpscaleProfile.off
            ..shaderTier = settings.shaderTier
            ..rtxVsr = false
            ..outputDriver = settings.outputDriver
            ..hardwareDecoding = settings.hardwareDecoding
            ..audioNormalizationEnabled = settings.audioNormalizationEnabled
            ..audioNormalizationTarget = settings.audioNormalizationTarget
            ..volume = volumeEntry.muted ? 0 : volumeEntry.volume
            ..lastNonZeroVolume = volumeEntry.volume > 0
                ? volumeEntry.volume
                : 80
            ..muted = volumeEntry.muted
            ..fallbackQn = tierQn
            ..rememberedQualityQn = rememberedQuality
            ..danmakuFontSize = settings.danmakuFontSize
            ..danmakuArea = settings.danmakuArea
            ..danmakuOpacity = settings.danmakuOpacity
            ..danmakuSafeArea = settings.danmakuSafeArea;
          _bindLiveSessionCallbacks(session);
          _session = session;
          _loadedRoomId = widget.roomId;
          _watchLiveSessionForLocalAsr(session);
          final initialLiveQn = PlayerQualityPolicy.liveInitialQn(
            remembered: rememberedQuality,
            vip: account?.vip.isActive ?? false,
          );
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || !identical(_session, session) || session.isClosed) {
              return;
            }
            if (previousSession != null) {
              _playback.detachLiveSession(previousSession);
            }
            // Serialize old-session teardown before this session may create
            // its libmpv player. Network metadata starts in parallel while
            // _ensurePlayer awaits the transition gate.
            final transition = _playback.prepareForNewLive(widget.roomId);
            final epoch = _playback.transitionEpoch;
            session.bindPlaybackTransition(
              gate: transition,
              isCurrent: () => _playback.isTransitionCurrent(epoch),
            );
            unawaited(
              session.load(widget.roomId, room: widget.room, qn: initialLiveQn),
            );
            unawaited(
              transition.then((ready) {
                if (!ready ||
                    !mounted ||
                    !identical(_session, session) ||
                    session.isClosed ||
                    !_playback.isTransitionCurrent(epoch)) {
                  return;
                }
                _playback.registerLiveSession(
                  session,
                  roomId: widget.roomId,
                  room: widget.room,
                );
                _playback.registerPagePipStarter(_pipToken, _startPip);
              }),
            );
          });
        }
        final session = _session!;
        final cover = session.room?.coverUrl ?? widget.room?.coverUrl;
        if (settings.followCoverColor && cover != null && cover.isNotEmpty) {
          _scheduleCover(cover);
        }
        return PlayerExitMouseListener(
          onExit: _exitPlayer,
          child: PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, result) {
              if (didPop) return;
              unawaited(_exitPlayer());
            },
            child: ListenableBuilder(
              listenable: session,
              builder: (context, _) => _LiveContent(
                session: session,
                osd: _osd,
                stageKey: _stageKey,
                animateChrome: _animateChrome,
                onVolumeChanged: (_) {},
                immersive: immersive,
                theater: _theater,
                statsVisible: _statsVisible,
                onToggleStats: _toggleStats,
                onToggleVolume: () => unawaited(session.toggleMute()),
                onToggleFullscreen: _toggleFullscreen,
                onToggleTheater: () => setState(() => _theater = !_theater),
                onBack: () => unawaited(_exitPlayer()),
                onStartPip: () => unawaited(_startPip()),
                localAsr: _localAsr,
                localAsrThreads: settings.offlineAsrThreads,
                onLocalFontSizeChanged: (value) => unawaited(
                  _settingsController.setBiliSubtitlePreferences(
                    fontSize: value,
                  ),
                ),
                onLocalBgOpacityChanged: (value) => unawaited(
                  _settingsController.setBiliSubtitlePreferences(
                    bgOpacity: value,
                  ),
                ),
              ),
            ),
          ),
        );
      },
      loading: () => const Center(child: PiliLoader.video()),
      error: (error, _) => Center(child: Text('直播服务尚未就绪：$error')),
    );
  }

  void _scheduleCover(String url) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!ref.read(appSettingsProvider).followCoverColor) return;
      ref
          .read(coverThemeProvider.notifier)
          .applyCover(owner: _coverOwner, url: url);
    });
  }
}

class _LiveContent extends StatelessWidget {
  const _LiveContent({
    required this.session,
    required this.osd,
    required this.stageKey,
    required this.animateChrome,
    required this.onVolumeChanged,
    required this.immersive,
    required this.theater,
    required this.statsVisible,
    required this.onToggleStats,
    required this.onToggleVolume,
    required this.onToggleFullscreen,
    required this.onToggleTheater,
    required this.onBack,
    required this.onStartPip,
    this.localAsr,
    this.localAsrThreads = 2,
    this.onLocalFontSizeChanged,
    this.onLocalBgOpacityChanged,
  });

  final LiveSession session;
  final PlayerOsdController osd;
  final GlobalKey<_LiveStageState> stageKey;
  final bool animateChrome;
  final ValueChanged<double> onVolumeChanged;
  final bool immersive;
  final bool theater;
  final bool statsVisible;
  final VoidCallback onToggleStats;
  final VoidCallback onToggleVolume;
  final VoidCallback onToggleFullscreen;
  final VoidCallback onToggleTheater;
  final VoidCallback onBack;
  final VoidCallback onStartPip;
  final LocalAsrController? localAsr;
  final int localAsrThreads;
  final ValueChanged<double>? onLocalFontSizeChanged;
  final ValueChanged<double>? onLocalBgOpacityChanged;

  @override
  Widget build(BuildContext context) {
    // One stage instance shared by both layouts; the stable key keeps the
    // mounted Video subtree alive while the window toggles fullscreen.
    final stage = _LiveStage(
      key: stageKey,
      session: session,
      osd: osd,
      onVolumeChanged: onVolumeChanged,
      borderRadius: immersive ? 0 : 16,
      isFullscreen: immersive,
      onToggleVolume: onToggleVolume,
      onToggleFullscreen: onToggleFullscreen,
      onToggleTheater: onToggleTheater,
      theater: theater,
      statsVisible: statsVisible,
      onToggleStats: onToggleStats,
      onStartPip: onStartPip,
      localAsr: localAsr,
      localAsrThreads: localAsrThreads,
      onLocalFontSizeChanged: onLocalFontSizeChanged,
      onLocalBgOpacityChanged: onLocalBgOpacityChanged,
    );
    if (immersive) {
      return ColoredBox(
        color: Colors.black,
        child: Center(child: stage),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 760;
        final info = LiveRoomInfoCard(session: session);
        final chat = RepaintBoundary(child: _LiveChatPanel(session: session));
        if (wide) {
          return Padding(
            padding: const EdgeInsets.all(20),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 68,
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        KiramiChromeFade(
                          animate: animateChrome,
                          child: _LivePageHead(
                            session: session,
                            onBack: onBack,
                          ),
                        ),
                        stage,
                        const SizedBox(height: 14),
                        KiramiChromeFade(animate: animateChrome, child: info),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 20),
                Expanded(
                  flex: 32,
                  child: SizedBox(
                    height: constraints.maxHeight - 40,
                    child: KiramiChromeFade(
                      animate: animateChrome,
                      child: ResizeThrottleBoundary(child: chat),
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
            children: [
              KiramiChromeFade(
                animate: animateChrome,
                child: _LivePageHead(session: session, onBack: onBack),
              ),
              stage,
              const SizedBox(height: 14),
              KiramiChromeFade(animate: animateChrome, child: info),
              const SizedBox(height: 14),
              KiramiChromeFade(
                animate: animateChrome,
                child: SizedBox(
                  height: 430,
                  child: ResizeThrottleBoundary(child: chat),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _LivePageHead extends StatelessWidget {
  const _LivePageHead({required this.session, required this.onBack});

  final LiveSession session;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<LiveRoom?>(
      valueListenable: session.roomNotifier,
      builder: (context, room, _) => PiliPlayerTopBar(
        title: room?.title ?? '直播间 ${session.info?.roomId ?? ''}',
        onBack: onBack,
      ),
    );
  }
}

class _LiveStage extends StatefulWidget {
  const _LiveStage({
    super.key,
    required this.session,
    required this.osd,
    required this.onVolumeChanged,
    this.borderRadius = 16,
    required this.isFullscreen,
    required this.onToggleVolume,
    required this.onToggleFullscreen,
    required this.onToggleTheater,
    required this.theater,
    required this.statsVisible,
    required this.onToggleStats,
    required this.onStartPip,
    this.localAsr,
    this.localAsrThreads = 2,
    this.onLocalFontSizeChanged,
    this.onLocalBgOpacityChanged,
  });

  final LiveSession session;
  final PlayerOsdController osd;
  final ValueChanged<double> onVolumeChanged;
  final double borderRadius;
  final bool isFullscreen;
  final VoidCallback onToggleVolume;
  final VoidCallback onToggleFullscreen;
  final VoidCallback onToggleTheater;
  final bool theater;
  final bool statsVisible;
  final VoidCallback onToggleStats;
  final VoidCallback onStartPip;
  final LocalAsrController? localAsr;
  final int localAsrThreads;
  final ValueChanged<double>? onLocalFontSizeChanged;
  final ValueChanged<double>? onLocalBgOpacityChanged;

  @override
  State<_LiveStage> createState() => _LiveStageState();
}

class _LiveStageState extends State<_LiveStage> {
  final _interaction = PlayerDockInteraction();

  @override
  void dispose() {
    _interaction.dispose();
    super.dispose();
  }

  /// Closes any open dock popover synchronously. Returns whether one was open.
  bool closeDockPopovers() {
    if (!_interaction.popoverOpen) return false;
    _interaction.closePopover();
    return true;
  }

  Widget _statusPill(LiveSession session) {
    if (session.reconnecting && session.reconnectLabel != null) {
      return BiliStatusPill(
        key: const ValueKey('live-reconnect'),
        text: session.reconnectLabel!,
      );
    }
    if (session.switching && session.switchLabel != null) {
      return BiliStatusPill(
        key: const ValueKey('live-switch'),
        text: session.switchLabel!,
      );
    }
    if (!session.reconnecting && session.recoveryNotice != null) {
      return BiliStatusPill(
        key: const ValueKey('live-recovery'),
        text: session.recoveryNotice!,
        showSpinner: false,
      );
    }
    return const SizedBox.shrink();
  }

  String _streamInfoText(LiveSession session) {
    final room = session.room;
    return <String>[
      if (room != null) '房间=${room.roomId}',
      if (session.streamQuality != null) 'quality=${session.streamQuality}',
      if (session.streamFormat != null) 'format=${session.streamFormat}',
      if (session.activeSource != null) session.activeSource!.codecLabel,
      if (session.currentStreamUrl.isNotEmpty) session.currentStreamUrl,
    ].join(' · ');
  }

  PiliStatsMetadata _statsMetadata() {
    final session = widget.session;
    final roomId = session.room?.roomId;
    return PiliStatsMetadata(
      pipelineLabel: '直播流',
      mediaLabel: roomId == null ? '--' : '房间 $roomId',
      viewportWidth: session.viewportPhysicalSize.width.round(),
      viewportHeight: session.viewportPhysicalSize.height.round(),
      copyLink: roomId == null ? '' : 'https://live.bilibili.com/$roomId',
      streamUrl: session.currentStreamUrl,
      streamInfo: _streamInfoText(session),
      shaderLabel: '',
      activeDanmaku: session.activeDanmakuCount,
      totalDanmaku: session.receivedDanmakuCount,
      danmakuVisible: session.danmakuVisible,
    );
  }

  Future<void> _showCanvasMenu(TapDownDetails details) async {
    final session = widget.session;
    final roomId = session.room?.roomId;
    final streamInfo = _streamInfoText(session);
    final selected = await showPiliContextMenu<String>(
      context: context,
      globalPosition: details.globalPosition,
      items: [
        PiliPopoverMenuItem(
          value: 'link',
          label: '复制直播间链接',
          icon: Icons.link_rounded,
          enabled: roomId != null,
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
          selected: widget.statsVisible,
        ),
      ],
    );
    if (!mounted || selected == null) return;
    if (selected == 'link' && roomId != null) {
      await Clipboard.setData(
        ClipboardData(text: 'https://live.bilibili.com/$roomId'),
      );
      if (mounted) PiliToast.show(context, '直播间链接已复制');
    } else if (selected == 'stream' && streamInfo.isNotEmpty) {
      await Clipboard.setData(ClipboardData(text: streamInfo));
      if (mounted) PiliToast.show(context, '流信息已复制');
    } else if (selected == 'stats') {
      widget.onToggleStats();
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    return IdleControls(
      playing: session.playing,
      interaction: _interaction,
      builder: (context, controlsVisible) => ClipRRect(
        borderRadius: BorderRadius.circular(widget.borderRadius),
        child: AspectRatio(
          aspectRatio: 16 / 9,
          child: ColoredBox(
            color: kBiliPlayerCanvasColor,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (session.videoController != null)
                  RepaintBoundary(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        session.setRenderViewport(
                          Size(constraints.maxWidth, constraints.maxHeight),
                          MediaQuery.devicePixelRatioOf(context),
                        );
                        return Video(
                          key: const Key('live-video'),
                          controller: session.videoController!,
                          controls: NoVideoControls,
                        );
                      },
                    ),
                  ),
                if (session.ready)
                  Opacity(
                    opacity: session.danmakuVisible ? 1 : 0,
                    child: ResizeThrottleBoundary(
                      throttleInterval: null,
                      child: RepaintBoundary(
                        child: DanmakuScreen<String>(
                          key: ValueKey(session),
                          option: session.danmakuOption,
                          createdController: session.attachDanmakuController,
                        ),
                      ),
                    ),
                  ),
                if (widget.localAsr != null)
                  Positioned.fill(
                    child: BiliSubtitleOverlay(
                      controller: widget.localAsr!,
                      controlsVisible: controlsVisible,
                    ),
                  ),
                PlayerStageLoadingOverlay(
                  active:
                      session.loading &&
                      !session.ready &&
                      session.error == null &&
                      !session.streamEnded,
                  firstFrameReady: session.ready,
                  phaseText: session.info == null ? '正在连接直播流...' : '正在缓冲首帧...',
                ),
                if (!session.streamEnded &&
                    !session.reconnectFailed &&
                    session.error != null)
                  Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.wifi_off_rounded,
                            size: 30,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                          const SizedBox(height: 10),
                          const Text(
                            '直播加载失败',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            session.error!,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          ),
                          const SizedBox(height: 12),
                          FilledButton.tonalIcon(
                            onPressed: session.retry,
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: const Text('重试'),
                          ),
                        ],
                      ),
                    ),
                  ),
                BiliBufferingGate(
                  buffering: session.buffering,
                  player: session.mpvPlayer,
                  speedReader: () async => session.cacheSpeedBytesPerSecond,
                  enabled:
                      session.ready &&
                      !session.switching &&
                      !session.reconnecting &&
                      !session.reconnectFailed &&
                      !session.streamEnded,
                ),
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    // A click on the canvas releases the danmaku editor so its
                    // editable priority cannot keep swallowing shortcuts.
                    onTapDown: (_) =>
                        FocusManager.instance.primaryFocus?.unfocus(),
                    onSecondaryTapDown: _showCanvasMenu,
                  ),
                ),
                Positioned(
                  left: 16,
                  bottom: 84,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 180),
                    child: _statusPill(session),
                  ),
                ),
                if (session.ready)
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
                          key: const Key('live-controls-opacity'),
                          opacity: controlsVisible ? 1 : 0,
                          duration: controlsVisible ? kDockWake : kDockHide,
                          curve: kCurveM3,
                          child: _LiveDock(
                            session: session,
                            interaction: _interaction,
                            controlsVisible: controlsVisible,
                            onVolumeChanged: widget.onVolumeChanged,
                            theater: widget.theater,
                            isFullscreen: widget.isFullscreen,
                            onToggleVolume: widget.onToggleVolume,
                            onToggleFullscreen: widget.onToggleFullscreen,
                            onToggleTheater: widget.onToggleTheater,
                            onStartPip: widget.onStartPip,
                            localAsr: widget.localAsr,
                            localAsrThreads: widget.localAsrThreads,
                            onLocalFontSizeChanged:
                                widget.onLocalFontSizeChanged,
                            onLocalBgOpacityChanged:
                                widget.onLocalBgOpacityChanged,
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
                            title:
                                session.room?.title ??
                                '直播间 ${session.info?.roomId ?? ''}',
                            dark: true,
                            onBack: widget.onToggleFullscreen,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (widget.statsVisible && session.ready)
                  Positioned.fill(
                    child: PiliStatsOverlay(
                      metadata: _statsMetadata,
                      reader: MediaKitMpvStatsReader(
                        playerProvider: () => widget.session.mpvPlayer,
                      ),
                      onClose: widget.onToggleStats,
                    ),
                  ),
                PlayerOsdOverlay(controller: widget.osd),
                if (session.reconnectFailed)
                  Positioned.fill(
                    child: Center(
                      child: _LiveReconnectFallback(session: session),
                    ),
                  ),
                if (session.streamEnded && !session.reconnecting)
                  const Positioned.fill(
                    child: Center(child: _LiveStreamEndedCard()),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

enum _LivePopover { line, quality, danmaku, subtitle }

class _LiveDock extends StatefulWidget {
  const _LiveDock({
    required this.session,
    required this.interaction,
    required this.controlsVisible,
    required this.onVolumeChanged,
    required this.theater,
    required this.isFullscreen,
    required this.onToggleVolume,
    required this.onToggleFullscreen,
    required this.onToggleTheater,
    required this.onStartPip,
    this.localAsr,
    this.localAsrThreads = 2,
    this.onLocalFontSizeChanged,
    this.onLocalBgOpacityChanged,
  });

  final LiveSession session;
  final PlayerDockInteraction interaction;
  final bool controlsVisible;
  final ValueChanged<double> onVolumeChanged;
  final bool theater;
  final bool isFullscreen;
  final VoidCallback onToggleVolume;
  final VoidCallback onToggleFullscreen;
  final VoidCallback onToggleTheater;
  final VoidCallback onStartPip;
  final LocalAsrController? localAsr;
  final int localAsrThreads;
  final ValueChanged<double>? onLocalFontSizeChanged;
  final ValueChanged<double>? onLocalBgOpacityChanged;

  @override
  State<_LiveDock> createState() => _LiveDockState();
}

class _LiveDockState extends State<_LiveDock>
    with SingleTickerProviderStateMixin {
  late final AnimationController _refreshCtrl;
  _LivePopover? _openPopover;
  late bool _timeshiftVisible;
  final ValueNotifier<double?> _timeshiftPreviewFraction = ValueNotifier(null);
  final GlobalKey _danmakuButtonAnchorKey = GlobalKey();
  final GlobalKey _subtitleButtonAnchorKey = GlobalKey();
  final GlobalKey _dockSurfaceKey = GlobalKey();

  bool get _danmakuSettingsVisible => _openPopover == _LivePopover.danmaku;

  @override
  void initState() {
    super.initState();
    _refreshCtrl = AnimationController(vsync: this, duration: kMicroMotion);
    _timeshiftVisible = widget.session.timeshift.showProgressBar;
    widget.session.timeshiftListenable.addListener(_onTimeshiftChanged);
    widget.interaction.closePopoverCallback = _closePopoverFromInteraction;
  }

  @override
  void didUpdateWidget(covariant _LiveDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sessionChanged = !identical(oldWidget.session, widget.session);
    if (sessionChanged) {
      oldWidget.session.timeshiftListenable.removeListener(_onTimeshiftChanged);
      _timeshiftPreviewFraction.value = null;
      _timeshiftVisible = widget.session.timeshift.showProgressBar;
      widget.session.timeshiftListenable.addListener(_onTimeshiftChanged);
    }
    if (oldWidget.interaction != widget.interaction) {
      oldWidget.interaction.closePopoverCallback = null;
      widget.interaction.closePopoverCallback = _closePopoverFromInteraction;
    }
    final lifecycleReset =
        oldWidget.isFullscreen != widget.isFullscreen ||
        sessionChanged ||
        (oldWidget.controlsVisible && !widget.controlsVisible);
    if (lifecycleReset) {
      final hadPopover =
          _openPopover != null || widget.interaction.popoverOpen;
      _openPopover = null;
      _timeshiftPreviewFraction.value = null;
      if (hadPopover) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.interaction.setPopoverOpen(false);
        });
      }
    }
  }

  void _onTimeshiftChanged() {
    final next = widget.session.timeshift.showProgressBar;
    if (!next) _timeshiftPreviewFraction.value = null;
    if (next != _timeshiftVisible && mounted) {
      setState(() => _timeshiftVisible = next);
    }
  }

  @override
  void dispose() {
    if (widget.interaction.closePopoverCallback == _closePopoverFromInteraction) {
      widget.interaction.closePopoverCallback = null;
    }
    widget.session.timeshiftListenable.removeListener(_onTimeshiftChanged);
    _timeshiftPreviewFraction.dispose();
    _refreshCtrl.dispose();
    super.dispose();
  }

  void _closePopoverFromInteraction() {
    if (!mounted) return;
    _dismissPopover();
  }

  void _dismissPopover() {
    if (_openPopover == null) {
      if (widget.interaction.popoverOpen) {
        widget.interaction.setPopoverOpen(false);
      }
      return;
    }
    setState(() => _openPopover = null);
    widget.interaction.setPopoverOpen(false);
  }

  void _togglePopover(_LivePopover type) {
    if (_openPopover == type) {
      _dismissPopover();
      return;
    }
    setState(() => _openPopover = type);
    widget.interaction.setPopoverOpen(true);
  }

  void _closePopovers() {
    _dismissPopover();
  }

  double _centeredPopoverLeft(
    BuildContext dockContext,
    double playerW,
    GlobalKey anchorKey, {
    required double panelWidth,
    double fallbackCenterX = 0,
    bool usePlayerCenterFallback = true,
  }) {
    const safe = _kLiveDockPopoverSafeInset;
    final triggerBox =
        anchorKey.currentContext?.findRenderObject() as RenderBox?;
    final dockBox = dockContext.findRenderObject() as RenderBox?;
    final double anchorCenterX;
    if (triggerBox != null &&
        triggerBox.hasSize &&
        dockBox != null &&
        dockBox.hasSize) {
      anchorCenterX = triggerBox
          .localToGlobal(
            Offset(triggerBox.size.width / 2, triggerBox.size.height / 2),
            ancestor: dockBox,
          )
          .dx;
    } else {
      anchorCenterX = usePlayerCenterFallback ? playerW / 2 : fallbackCenterX;
    }
    final minLeft = math.min(
      safe,
      math.max(0.0, (playerW - panelWidth) / 2),
    );
    final maxLeft = math.max(minLeft, playerW - panelWidth - minLeft);
    final left = (anchorCenterX - panelWidth / 2)
        .clamp(minLeft, maxLeft)
        .toDouble();
    return snapPopoverCoordinate(
      left,
      MediaQuery.devicePixelRatioOf(dockContext),
    );
  }

  double _danmakuPopoverLeft(BuildContext dockContext, double playerW) =>
      _centeredPopoverLeft(
        dockContext,
        playerW,
        _danmakuButtonAnchorKey,
        panelWidth: _kLiveDanmakuPanelWidth,
      );

  double _subtitlePopoverLeft(BuildContext dockContext, double playerW) =>
      _centeredPopoverLeft(
        dockContext,
        playerW,
        _subtitleButtonAnchorKey,
        panelWidth: _kLiveSubtitlePanelWidth,
      );

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    return LayoutBuilder(
      builder: (context, constraints) {
        final playerW = constraints.maxWidth;
        final margin = playerW <= 580 ? 8.0 : 12.0;
        final dockPadH = playerW <= 580 ? 8.0 : 12.0;
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final compact = playerW <= 640;
        final hideQuality = playerW <= 580;
        final hideRefresh = playerW <= 480;
        final hideVolume = playerW <= 400;
        final active = session.activeSource;
        final showLocalSubtitle =
            widget.localAsr != null && playerW > 720;
        final dockHeight =
            _kLiveDockSurfaceTopPadding +
            (_timeshiftVisible
                ? StealthProgressBar.compactHeight + _kLiveDockProgressGap
                : 0) +
            _kLiveDockControlHeight +
            _kLiveDockSurfaceBottomPadding;
        final popoverBottom = snapPopoverCoordinate(
          margin + dockHeight + _kLiveDockPopoverGap,
          dpr,
        );
        final popoverRight = snapPopoverCoordinate(margin, dpr);
        final danmakuPopoverLeft = _danmakuPopoverLeft(context, playerW);
        final subtitlePopoverLeft = _subtitlePopoverLeft(context, playerW);
        if (!showLocalSubtitle && _openPopover == _LivePopover.subtitle) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _openPopover == _LivePopover.subtitle) {
              _dismissPopover();
            }
          });
        }
        final popoverMaxHeight = (constraints.maxHeight - popoverBottom - 8)
            .clamp(140.0, 560.0);
        return Stack(
          alignment: Alignment.bottomCenter,
          clipBehavior: Clip.none,
          children: [
            MouseRegion(
              onEnter: (_) => widget.interaction.setHovering(true),
              onExit: (_) => widget.interaction.setHovering(false),
              child: Padding(
                padding: EdgeInsets.fromLTRB(margin, 0, margin, margin),
                child: PlayerDockSurface(
                    key: const Key('live-dock-surface'),
                    surfaceKey: _dockSurfaceKey,
                    horizontalPadding: dockPadH,
                    topPadding: _kLiveDockSurfaceTopPadding,
                    bottomPadding: _kLiveDockSurfaceBottomPadding,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_timeshiftVisible)
                          ValueListenableBuilder<LiveTimeshiftSnapshot>(
                            valueListenable: session.timeshiftListenable,
                            builder: (context, snapshot, _) {
                              if (!snapshot.showProgressBar) {
                                return const SizedBox.shrink();
                              }
                              return Padding(
                                padding: const EdgeInsets.only(
                                  bottom: _kLiveDockProgressGap,
                                ),
                                child: _LiveTimeshiftProgress(
                                  snapshot: snapshot,
                                  onPreviewFractionChanged: (value) =>
                                      _timeshiftPreviewFraction.value = value,
                                  onDragStateChanged:
                                      widget.interaction.setDragging,
                                  onSeek: (value) => unawaited(
                                    session.seekToTimelineFraction(value),
                                  ),
                                ),
                              );
                            },
                          ),
                        SizedBox(
                          key: const Key('live-controls'),
                          height: _kLiveDockControlHeight,
                          child: CustomMultiChildLayout(
                            delegate: _LiveDockControlsLayoutDelegate(),
                            children: [
                              LayoutId(
                                id: _LiveDockControlSlot.left,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    PlayPauseDockButton(
                                      key: const Key('live-play-toggle'),
                                      playing: session.playing,
                                      onTap: session.togglePlay,
                                      playingTooltip: '暂停直播',
                                      pausedTooltip: '播放直播',
                                      glyphKey: const Key('live-play-glyph'),
                                    ),
                                    if (!hideRefresh) ...[
                                      const SizedBox(width: 2),
                                      RotationTransition(
                                        turns: _refreshCtrl,
                                        child: DockIconButton(
                                          key: const Key('live-refresh-button'),
                                          icon: Icons.refresh_rounded,
                                          iconSize: 18,
                                          tooltip: '重新拉流 / 同步最新直播画面',
                                          onTap: () async {
                                            _refreshCtrl.forward(from: 0);
                                            await session.retry();
                                          },
                                        ),
                                      ),
                                    ],
                                    if (!hideVolume) ...[
                                      if (hideRefresh)
                                        const SizedBox(width: 2),
                                      DockVolumeControl(
                                        key: const Key('live-volume-control'),
                                        buttonKey: const Key(
                                          'live-volume-button',
                                        ),
                                        dockSurfaceKey: _dockSurfaceKey,
                                        listenable: session,
                                        readVolume: () => session.volume,
                                        onVolumeChanged: (value, immediate) {
                                          session.setVolume(
                                            value,
                                            immediate: immediate,
                                          );
                                          widget.onVolumeChanged(value);
                                        },
                                        onToggleMute: widget.onToggleVolume,
                                        onExpandedChanged: widget
                                            .interaction
                                            .setVolumeExpanded,
                                      ),
                                    ],
                                    const SizedBox(width: 4),
                                    ValueListenableBuilder<
                                      LiveTimeshiftSnapshot
                                    >(
                                      valueListenable:
                                          session.timeshiftListenable,
                                      builder: (context, snapshot, _) {
                                        final badgeWidth = _liveBadgeSlotWidth(
                                          context,
                                          snapshot,
                                        );
                                        return SizedBox(
                                          width: badgeWidth,
                                          height: 22,
                                          child: Align(
                                            alignment: Alignment.centerLeft,
                                            child: snapshot.isTimeshifted
                                                ? _LiveTimeshiftBadge(
                                                    snapshot: snapshot,
                                                    onTap: () => unawaited(
                                                      session.returnToLiveEdge(),
                                                    ),
                                                  )
                                                : const _LiveEdgeBadge(),
                                          ),
                                        );
                                      },
                                    ),
                                  ],
                                ),
                              ),
                              LayoutId(
                                id: _LiveDockControlSlot.center,
                                child: AnchoredLiveDanmakuBar(
                                  session: session,
                                  playerWidth: playerW,
                                  settingsOpen: _danmakuSettingsVisible,
                                  tuneAnchorKey: _danmakuButtonAnchorKey,
                                  onSettings: () => _togglePopover(
                                    _LivePopover.danmaku,
                                  ),
                                  onFocusChanged:
                                      widget.interaction.setDanmakuFocused,
                                ),
                              ),
                              LayoutId(
                                id: _LiveDockControlSlot.right,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (!compact) ...[
                                      const SizedBox(width: 4),
                                      _DockTextButton(
                                        key: const Key('live-line'),
                                        label: active?.lineLabel ?? '主线',
                                        tooltip:
                                            '${active?.lineLabel ?? '主线'} · ${active?.protocolLabel ?? ''} · ${active?.codecLabel ?? ''}',
                                        onTap: () => _togglePopover(
                                          _LivePopover.line,
                                        ),
                                      ),
                                    ],
                                    if (!hideQuality) ...[
                                      const SizedBox(width: 4),
                                      _DockTextButton(
                                        key: const Key('live-quality'),
                                        label: active?.quality ?? '原画',
                                        tooltip: '切换清晰度',
                                        onTap: () => _togglePopover(
                                          _LivePopover.quality,
                                        ),
                                      ),
                                    ],
                                    if (showLocalSubtitle)
                                      ListenableBuilder(
                                        listenable: widget.localAsr!,
                                        builder: (context, _) {
                                          final cs = Theme.of(
                                            context,
                                          ).colorScheme;
                                          final subtitleActive = widget
                                              .localAsr!
                                              .isOwnerSelected(session);
                                          return SizedBox(
                                            key: _subtitleButtonAnchorKey,
                                            child: Stack(
                                              clipBehavior: Clip.none,
                                              children: [
                                                DockIconButton(
                                                  key: const Key(
                                                    'live-subtitle',
                                                  ),
                                                  icon: subtitleActive
                                                      ? Icons
                                                            .closed_caption_rounded
                                                      : Icons
                                                            .closed_caption_off_rounded,
                                                  iconSize: 18,
                                                  iconColor: subtitleActive
                                                      ? cs.primary
                                                      : Colors.white70,
                                                  tooltip: '字幕',
                                                  onTap: () => _togglePopover(
                                                    _LivePopover.subtitle,
                                                  ),
                                                ),
                                                if (subtitleActive)
                                                  Positioned(
                                                    top: 6,
                                                    right: 6,
                                                    child: IgnorePointer(
                                                      child: Container(
                                                        width: 5,
                                                        height: 5,
                                                        decoration: BoxDecoration(
                                                          color: cs.primary,
                                                          shape:
                                                              BoxShape.circle,
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          );
                                        },
                                      ),
                                    if (!compact)
                                      DockIconButton(
                                        icon: Icons
                                            .picture_in_picture_alt_rounded,
                                        iconSize: 18,
                                        tooltip: '画中画',
                                        onTap: widget.onStartPip,
                                      ),
                                    DockIconButton(
                                      icon: widget.isFullscreen
                                          ? Icons.fullscreen_exit_rounded
                                          : Icons.fullscreen_rounded,
                                      iconSize: 19,
                                      tooltip: widget.isFullscreen
                                          ? '退出全屏'
                                          : '全屏观看',
                                      onTap: widget.onToggleFullscreen,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                  ),
                ),
              ),
            ),
            ValueListenableBuilder<double?>(
              valueListenable: _timeshiftPreviewFraction,
              builder: (context, fraction, _) {
                if (fraction == null) return const SizedBox.shrink();
                return ValueListenableBuilder<LiveTimeshiftSnapshot>(
                  valueListenable: session.timeshiftListenable,
                  builder: (context, snapshot, _) {
                    if (!snapshot.showProgressBar) {
                      return const SizedBox.shrink();
                    }
                    final resolved = fraction.clamp(0.0, 1.0).toDouble();
                    final progressWidth = math.max(
                      0.0,
                      playerW - margin * 2 - dockPadH * 2,
                    );
                    final bubbleLeft =
                        margin +
                        dockPadH +
                        (progressWidth * resolved - 30).clamp(
                          0.0,
                          math.max(0.0, progressWidth - 64),
                        );
                    return Positioned(
                      left: bubbleLeft.toDouble(),
                      bottom: margin + dockHeight + _kLiveDockPreviewGap,
                      child: IgnorePointer(
                        child: _LiveTimeshiftPreviewBubble(
                          label: formatLiveTimeshiftOffset(
                            snapshot.behindForFraction(resolved),
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
            if (_openPopover != null)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _dismissPopover,
                  child: const SizedBox.expand(),
                ),
              ),
            Positioned(
              right: popoverRight,
              bottom: popoverBottom,
              child: MattePopoverReveal(
                isOpen: _openPopover == _LivePopover.line,
                child: _LiveLinePanel(
                  session: session,
                  onClose: _closePopovers,
                ),
              ),
            ),
            Positioned(
              right: popoverRight,
              bottom: popoverBottom,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: popoverMaxHeight),
                child: MattePopoverReveal(
                  isOpen: _openPopover == _LivePopover.quality,
                  child: _LiveQualityPanel(
                    session: session,
                    maxHeight: popoverMaxHeight,
                    onClose: _closePopovers,
                  ),
                ),
              ),
            ),
            Positioned(
              left: danmakuPopoverLeft,
              bottom: popoverBottom,
              child: MattePopoverReveal(
                isOpen: _danmakuSettingsVisible,
                child: _LiveDanmakuSettingsPanel(
                  session: session,
                  onClose: _closePopovers,
                ),
              ),
            ),
            if (showLocalSubtitle)
              Positioned(
                left: subtitlePopoverLeft,
                bottom: popoverBottom,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: popoverMaxHeight),
                  child: MattePopoverReveal(
                    isOpen: _openPopover == _LivePopover.subtitle,
                    child: SubtitleMenuPanel(
                      videoSession: null,
                      localAsr: widget.localAsr,
                      pluginManager: widget.localAsr!.manager,
                      owner: session,
                      threads: widget.localAsrThreads,
                      playbackPaused: () => !session.playing,
                      playbackSilenced: () =>
                          session.muted || session.volume <= 0,
                      onClose: _closePopovers,
                      onLiveFontSizeChanged: widget.onLocalFontSizeChanged,
                      onLiveBgOpacityChanged: widget.onLocalBgOpacityChanged,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

enum _LiveDockControlSlot { left, center, right }

class _LiveDockControlsLayoutDelegate extends MultiChildLayoutDelegate {
  @override
  void performLayout(Size size) {
    final height = size.height;
    final leftSize = layoutChild(
      _LiveDockControlSlot.left,
      BoxConstraints(maxWidth: size.width, maxHeight: height),
    );
    final rightSize = layoutChild(
      _LiveDockControlSlot.right,
      BoxConstraints(maxWidth: size.width, maxHeight: height),
    );
    final contentSpan = size.width - leftSize.width - rightSize.width;
    var gap = _kLiveDockCenterGap;
    if (contentSpan - 2 * gap < _kLiveDanmakuBarMinWidth) {
      gap = ((contentSpan - _kLiveDanmakuBarMinWidth) / 2)
          .clamp(_kLiveDockPackedGap, _kLiveDockCenterGap)
          .toDouble();
    }
    final availableSpan = math.max(0.0, contentSpan - 2 * gap);
    final centerSize = layoutChild(
      _LiveDockControlSlot.center,
      BoxConstraints(maxWidth: availableSpan, maxHeight: height),
    );
    positionChild(
      _LiveDockControlSlot.left,
      Offset(0, (height - leftSize.height) / 2),
    );
    positionChild(
      _LiveDockControlSlot.right,
      Offset(size.width - rightSize.width, (height - rightSize.height) / 2),
    );
    // Prefer true visual centering; only shift right/left when the actual
    // content boundary would enter the safe breathing gap. Never mirror the
    // wider side and double-shrink the center capsule.
    final minCenterLeft = leftSize.width + gap;
    final maxCenterLeft = math.max(
      minCenterLeft,
      size.width - rightSize.width - gap - centerSize.width,
    );
    final centerLeft = ((size.width - centerSize.width) / 2)
        .clamp(minCenterLeft, maxCenterLeft)
        .toDouble();
    positionChild(
      _LiveDockControlSlot.center,
      Offset(centerLeft, (height - centerSize.height) / 2),
    );
  }

  @override
  bool shouldRelayout(_LiveDockControlsLayoutDelegate oldDelegate) => false;
}

const double _kLiveDockSurfaceTopPadding = 8;
const double _kLiveDockSurfaceBottomPadding = 8;
const double _kLiveDockControlHeight = 36;
const double _kLiveDockProgressGap = 4;
const double _kLiveDockPreviewGap = 6;
const double _kLiveDockPopoverGap = 12;
const double _kLiveDockPopoverSafeInset = 12;
const double _kLiveDockCenterGap = 10;
const double _kLiveDockPackedGap = 4;
const double _kLiveDanmakuPanelWidth = 260;
const double _kLiveSubtitlePanelWidth = 288;
const double _kLiveDanmakuBarMinWidth = 82;
const double _kLiveBadgeHorizontalPadding = 16;
const double _kLiveBadgeBreathingRoom = 8;

const TextStyle _kLiveBadgeTextStyle = TextStyle(
  fontSize: 10.5,
  fontWeight: FontWeight.w500,
  height: 1.15,
  fontFeatures: [FontFeature.tabularFigures()],
);

double _measureLiveBadgeLabel(BuildContext context, String label) {
  final defaultStyle = DefaultTextStyle.of(context);
  final painter = TextPainter(
    text: TextSpan(
      text: label,
      style: defaultStyle.style.merge(_kLiveBadgeTextStyle),
    ),
    maxLines: 1,
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    locale: Localizations.maybeLocaleOf(context),
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

/// Reserves space for the full return-to-live label using the real merged
/// theme style and current text scale, and grows further for longer formats
/// (for example hours). No fixed pixel width or max clamp is used.
double _liveBadgeSlotWidth(
  BuildContext context,
  LiveTimeshiftSnapshot snapshot,
) {
  final reserved =
      _measureLiveBadgeLabel(context, '-00:00 · 回到直播') +
      _kLiveBadgeHorizontalPadding +
      _kLiveBadgeBreathingRoom;
  if (!snapshot.isTimeshifted) return reserved;
  final current =
      _measureLiveBadgeLabel(context, snapshot.badgeLabel) +
      _kLiveBadgeHorizontalPadding +
      _kLiveBadgeBreathingRoom;
  return math.max(reserved, current);
}

class _LiveEdgeBadge extends StatelessWidget {
  const _LiveEdgeBadge();

  @override
  Widget build(BuildContext context) {
    return Row(
      key: const Key('live-badge-live'),
      mainAxisSize: MainAxisSize.min,
      children: [
        const LivePulseDot(),
        const SizedBox(width: 6),
        Text(
          'LIVE',
          style: _kLiveBadgeTextStyle.copyWith(
            color: Colors.white,
            fontFamily: 'Consolas',
          ),
        ),
      ],
    );
  }
}

class _LiveTimeshiftBadge extends StatefulWidget {
  const _LiveTimeshiftBadge({required this.snapshot, required this.onTap});

  final LiveTimeshiftSnapshot snapshot;
  final VoidCallback onTap;

  @override
  State<_LiveTimeshiftBadge> createState() => _LiveTimeshiftBadgeState();
}

class _LiveTimeshiftBadgeState extends State<_LiveTimeshiftBadge> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        key: const Key('live-timeshift-badge'),
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Semantics(
          button: true,
          label: '回到直播',
          child: AnimatedContainer(
            duration: kMicroMotion,
            curve: kCurveM3,
            height: 22,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _hover
                  ? Colors.white.withValues(alpha: 0.10)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              widget.snapshot.badgeLabel,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.visible,
              style: _kLiveBadgeTextStyle.copyWith(color: Colors.white),
            ),
          ),
        ),
      ),
    );
  }
}

class _LiveTimeshiftProgress extends StatefulWidget {
  const _LiveTimeshiftProgress({
    required this.snapshot,
    required this.onPreviewFractionChanged,
    required this.onDragStateChanged,
    required this.onSeek,
  });

  final LiveTimeshiftSnapshot snapshot;
  final ValueChanged<double?> onPreviewFractionChanged;
  final ValueChanged<bool> onDragStateChanged;
  final ValueChanged<double> onSeek;

  @override
  State<_LiveTimeshiftProgress> createState() => _LiveTimeshiftProgressState();
}

class _LiveTimeshiftProgressState extends State<_LiveTimeshiftProgress> {
  double? _fraction;
  bool _hovering = false;
  bool _dragging = false;

  @override
  void dispose() {
    if (_dragging) widget.onDragStateChanged(false);
    super.dispose();
  }

  double _resolvedFraction() => (_fraction ?? widget.snapshot.progress)
      .clamp(0.0, 1.0)
      .toDouble();

  void _reportPreview() {
    final active = _hovering || _dragging;
    widget.onPreviewFractionChanged(active ? _resolvedFraction() : null);
  }

  @override
  void didUpdateWidget(covariant _LiveTimeshiftProgress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.snapshot, widget.snapshot) &&
        (_hovering || _dragging)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reportPreview();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.snapshot;
    final previewFraction = _resolvedFraction();
    return StealthProgressBar(
      progress: _dragging ? previewFraction : snapshot.progress,
      seekOnDragEnd: true,
      onSeek: (value) {
        _fraction = value;
        if (_dragging && mounted) setState(() {});
        _reportPreview();
        widget.onSeek(value);
      },
      onHoverFraction: (value) {
        if (!mounted) return;
        setState(() => _fraction = value);
        _reportPreview();
      },
      onHoverStateChanged: (value) {
        if (!mounted) return;
        setState(() {
          _hovering = value;
          if (!value && !_dragging) _fraction = null;
        });
        _reportPreview();
      },
      onDragStateChanged: (value) {
        widget.onDragStateChanged(value);
        if (!mounted) return;
        setState(() {
          _dragging = value;
          if (!value && !_hovering) _fraction = null;
        });
        _reportPreview();
      },
    );
  }
}

class _LiveTimeshiftPreviewBubble extends StatelessWidget {
  const _LiveTimeshiftPreviewBubble({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('live-timeshift-preview-bubble'),
      height: 18,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: const Color(0xFF12151A).withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      child: Text(
        label,
        key: const Key('live-timeshift-preview'),
        maxLines: 1,
        softWrap: false,
        style: _kLiveBadgeTextStyle.copyWith(color: Colors.white, fontSize: 10),
      ),
    );
  }
}

class _DockTextButton extends StatefulWidget {
  const _DockTextButton({
    super.key,
    required this.label,
    required this.tooltip,
    required this.onTap,
  });

  final String label;
  final String tooltip;
  final VoidCallback onTap;

  @override
  State<_DockTextButton> createState() => _DockTextButtonState();
}

class _DockTextButtonState extends State<_DockTextButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: widget.tooltip,
    child: MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: kMicroMotion,
          curve: kCurveM3,
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _hover
                ? Colors.white.withValues(alpha: 0.10)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            widget.label,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.90),
              fontSize: 11.5,
              fontWeight: FontWeight.w400,
            ),
          ),
        ),
      ),
    ),
  );
}

String _liveSendErrorText(Object error) => switch (error) {
  StateError() => error.message,
  BiliApiException() => error.message,
  FormatException() => error.message,
  _ => '直播弹幕发送失败，请稍后重试',
};

class AnchoredLiveDanmakuBar extends StatelessWidget {
  const AnchoredLiveDanmakuBar({
    super.key,
    required this.session,
    required this.playerWidth,
    this.maxWidth,
    required this.onSettings,
    this.onFocusChanged,
    this.settingsOpen = false,
    this.tuneAnchorKey,
  });

  final LiveSession session;
  final double playerWidth;
  final double? maxWidth;
  final VoidCallback onSettings;
  final ValueChanged<bool>? onFocusChanged;
  final bool settingsOpen;
  final GlobalKey? tuneAnchorKey;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final budget = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : (maxWidth ?? double.infinity);
        if (!budget.isFinite || budget < _kLiveDanmakuBarMinWidth) {
          return const SizedBox.shrink();
        }
        final allowInput = playerWidth > 440 && budget > 126;
        // Keep a single stable input width across focus/draft changes so the
        // send capsule only animates inside its reserved tail slot.
        final desired = (playerWidth * 0.32).clamp(90.0, 280.0).toDouble();
        final available = budget - 82.0;
        final inputWidth = desired <= available
            ? desired
            : (available > 0 ? available : 0.0);
        return DanmakuInputBar(
          danmakuVisible: session.danmakuVisible,
          allowInput: allowInput,
          inputWidth: inputWidth,
          inputEnabled: true,
          inputFieldKey: const Key('live-danmaku-input'),
          hintText: '发送直播间弹幕...',
          settingsOpen: settingsOpen,
          toggleKey: const Key('live-danmaku-toggle'),
          tuneKey: const Key('live-settings'),
          tuneAnchorKey: tuneAnchorKey,
          onToggle: session.toggleDanmaku,
          onOpenSettings: onSettings,
          onFocusChanged: onFocusChanged,
          onSend: (text) async {
            try {
              await session.sendDanmaku(text);
              if (context.mounted) PiliToast.show(context, '弹幕已发送');
              return true;
            } catch (error) {
              if (context.mounted) {
                PiliToast.show(context, _liveSendErrorText(error));
              }
              return false;
            }
          },
        );
      },
    );
  }
}

class _LiveChatPanel extends StatefulWidget {
  const _LiveChatPanel({required this.session});

  final LiveSession session;

  @override
  State<_LiveChatPanel> createState() => _LiveChatPanelState();
}

class _LiveChatPanelState extends State<_LiveChatPanel> {
  final _scroll = ScrollController();
  final _input = TextEditingController();
  final _emoteButtonKey = GlobalKey();
  OverlayEntry? _emoteOverlay;
  int _lastRevision = -1;
  bool _autoScroll = true;
  bool _programmaticScroll = false;
  bool _jumpPending = false;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScrollPosition);
  }

  @override
  void dispose() {
    _closeEmotePicker(setStateAfter: false);
    _scroll.removeListener(_onScrollPosition);
    _scroll.dispose();
    _input.dispose();
    super.dispose();
  }

  void _toggleEmotePicker() {
    if (_emoteOverlay != null) {
      _closeEmotePicker();
      return;
    }
    final anchorContext = _emoteButtonKey.currentContext;
    if (anchorContext == null) return;
    final box = anchorContext.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final anchorRect = box.localToGlobal(Offset.zero) & box.size;
    unawaited(widget.session.ensureLiveEmotesLoaded());
    final overlay = Overlay.of(context, rootOverlay: true);
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => LiveEmotePanel(
        catalogListenable: widget.session.emoteCatalogNotifier,
        anchorRect: anchorRect,
        onInlineEmoji: (item) => _insertEmojiToken(item.token),
        onSticker: (item) => unawaited(_sendEmote(item)),
        onClose: _closeEmotePicker,
        onRetry: widget.session.reloadLiveEmotes,
      ),
    );
    _emoteOverlay = entry;
    overlay.insert(entry);
    setState(() {});
  }

  void _closeEmotePicker({bool setStateAfter = true}) {
    final entry = _emoteOverlay;
    if (entry == null) return;
    _emoteOverlay = null;
    if (entry.mounted) entry.remove();
    entry.dispose();
    if (setStateAfter && mounted) setState(() {});
  }

  void _insertEmojiToken(String token) {
    if (token.isEmpty) return;
    final value = _input.value;
    final text = value.text;
    final selection = value.selection;
    var start = selection.isValid ? selection.start : text.length;
    var end = selection.isValid ? selection.end : text.length;
    start = start.clamp(0, text.length);
    end = end.clamp(start, text.length);
    final next = text.replaceRange(start, end, token);
    _input.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + token.length),
    );
  }

  Future<void> _sendEmote(LiveEmoteItem item) async {
    if (_sending) return;
    setState(() => _sending = true);
    try {
      await widget.session.sendLiveEmote(item);
      if (!mounted) return;
      PiliToast.show(context, '表情已发送');
    } catch (error) {
      if (!mounted) return;
      PiliToast.show(context, _liveSendErrorText(error));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// Distance-based, so mouse-wheel scrolling stops auto-follow too (wheel
  /// updates do not carry drag details).
  void _onScrollPosition() {
    if (_programmaticScroll || !_scroll.hasClients) return;
    final atBottom = _scroll.position.extentAfter < 24;
    if (atBottom != _autoScroll) setState(() => _autoScroll = atBottom);
  }

  void _jumpToBottom() {
    if (!_scroll.hasClients) return;
    _programmaticScroll = true;
    _scroll.jumpTo(_scroll.position.maxScrollExtent);
    _programmaticScroll = false;
  }

  void _scheduleJumpToBottom() {
    if (_jumpPending) return;
    _jumpPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _jumpPending = false;
      if (!mounted) return;
      _jumpToBottom();
    });
  }

  void _animateToBottom() {
    if (!_scroll.hasClients) return;
    _programmaticScroll = true;
    setState(() => _autoScroll = true);
    _scroll
        .animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
        )
        .whenComplete(() {
          _programmaticScroll = false;
          if (mounted) setState(() => _autoScroll = true);
        });
  }

  Future<void> _copyMessage(LiveDanmakuMessage message) async {
    await Clipboard.setData(ClipboardData(text: message.text));
    if (!mounted) return;
    PiliToast.show(context, '已复制弹幕');
  }

  void _blockMessage(LiveDanmakuMessage message) {
    widget.session.blockChatUser(message.uid);
    PiliToast.show(
      context,
      message.userName.isEmpty ? '已屏蔽该用户' : '已屏蔽 ${message.userName}',
    );
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    _closeEmotePicker(setStateAfter: false);
    setState(() => _sending = true);
    try {
      await widget.session.sendDanmaku(text);
      if (!mounted) return;
      _input.clear();
      PiliToast.show(context, '弹幕已发送');
    } catch (error) {
      if (!mounted) return;
      PiliToast.show(context, _liveSendErrorText(error));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final divider = dark
        ? Colors.white.withValues(alpha: 0.06)
        : cs.outlineVariant.withValues(alpha: 0.6);
    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(14, 9, 8, 9),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: divider)),
            ),
            child: Row(
              children: [
                Text(
                  '弹幕互动',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const Spacer(),
                Tooltip(
                  message: '清屏',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: session.clearChat,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Icon(
                          Icons.layers_clear_rounded,
                          size: 14,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (session.danmakuError != null ||
              (!session.danmakuConnected && session.chatMessages.isNotEmpty))
            Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () => unawaited(session.retryDanmaku()),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  color: cs.error.withValues(alpha: 0.10),
                  child: Row(
                    children: [
                      Icon(
                        session.danmakuError != null
                            ? Icons.error_outline_rounded
                            : Icons.sync_problem_rounded,
                        size: 13,
                        color: cs.error,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          session.danmakuError ?? '弹幕连接已断开，点击重连',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 10.5, color: cs.error),
                        ),
                      ),
                      Text(
                        '重连',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w500,
                          color: cs.primary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          Expanded(
            child: ValueListenableBuilder<int>(
              valueListenable: session.chatRevisionNotifier,
              builder: (context, _, _) {
                if (session.chatRevision != _lastRevision) {
                  _lastRevision = session.chatRevision;
                  if (_autoScroll) _scheduleJumpToBottom();
                }
                return Stack(
                  children: [
                    if (session.chatMessages.isEmpty)
                      Positioned.fill(
                        child: session.danmakuError != null
                            ? Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      session.danmakuError!,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    TextButton.icon(
                                      onPressed: () =>
                                          unawaited(session.retryDanmaku()),
                                      icon: const Icon(
                                        Icons.refresh_rounded,
                                        size: 14,
                                      ),
                                      label: const Text(
                                        '重连弹幕',
                                        style: TextStyle(fontSize: 11),
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            : DelayedSkeletonSwitcher(
                                loading: !session.danmakuConnected,
                                skeleton: Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: BiliSkeletonScope(
                                    child: BiliMatteSkeletonLines(
                                      lines: 8,
                                      lineHeight: 10,
                                      spacing: 10,
                                    ),
                                  ),
                                ),
                                child: Center(
                                  child: Text(
                                    session.danmakuConnected
                                        ? '暂无弹幕，来说点什么吧'
                                        : '正在连接直播弹幕…',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ),
                      )
                    else
                      ListView.builder(
                        controller: _scroll,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 6,
                        ),
                        itemCount: session.chatMessages.length,
                        itemBuilder: (context, index) {
                          final message = session.chatMessages[index];
                          return _LiveChatRow(
                            key: ObjectKey(message),
                            message: message,
                            onCopy: () => unawaited(_copyMessage(message)),
                            onBlock: message.uid > 0
                                ? () => _blockMessage(message)
                                : null,
                          );
                        },
                      ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 8,
                      child: IgnorePointer(
                        ignoring: _autoScroll || session.chatMessages.isEmpty,
                        child: AnimatedOpacity(
                          duration: const Duration(milliseconds: 160),
                          curve: Curves.easeOutCubic,
                          opacity: _autoScroll || session.chatMessages.isEmpty
                              ? 0
                              : 1,
                          child: Center(
                            child: GestureDetector(
                              onTap: _animateToBottom,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: dark
                                      ? Colors.white.withValues(alpha: 0.10)
                                      : cs.surfaceContainerHigh,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: dark
                                        ? Colors.white.withValues(alpha: 0.08)
                                        : cs.outlineVariant.withValues(
                                            alpha: 0.5,
                                          ),
                                  ),
                                ),
                                child: Text(
                                  '↓ 查看最新弹幕',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: cs.surfaceContainerLow,
              border: Border(top: BorderSide(color: divider)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: BiliTextField(
                    fieldKey: const Key('live-chat-input'),
                    controller: _input,
                    hintText: '发送实时弹幕或互动...',
                    height: 34,
                    fontSize: 11.5,
                    borderRadius: BorderRadius.circular(8),
                    fillColor: cs.surfaceContainerHigh,
                    showBorder: false,
                    padding: const EdgeInsets.only(left: 10, right: 2),
                    suffix: LiveEmoteButton(
                      key: _emoteButtonKey,
                      active: _emoteOverlay != null,
                      onTap: _toggleEmotePicker,
                    ),
                    onSubmitted: (_) => unawaited(_send()),
                  ),
                ),
                const SizedBox(width: 7),
                SizedBox(
                  height: 34,
                  child: FilledButton(
                    onPressed: _sending ? null : () => unawaited(_send()),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      minimumSize: const Size(0, 34),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    child: _sending
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: PiliLoader.micro(),
                          )
                        : const Text(
                            '发送',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LiveChatRow extends StatefulWidget {
  const _LiveChatRow({
    super.key,
    required this.message,
    required this.onCopy,
    this.onBlock,
  });

  final LiveDanmakuMessage message;
  final VoidCallback onCopy;
  final VoidCallback? onBlock;

  @override
  State<_LiveChatRow> createState() => _LiveChatRowState();
}

class _LiveChatRowState extends State<_LiveChatRow> {
  bool _hover = false;
  Widget? _cachedTextChild;
  LiveDanmakuMessage? _cachedMessage;
  bool? _cachedDark;
  ColorScheme? _cachedColorScheme;

  Widget _buildSelectableText(BuildContext context, ColorScheme cs, bool dark) {
    final message = widget.message;
    if (_cachedTextChild != null &&
        identical(_cachedMessage, message) &&
        _cachedDark == dark &&
        _cachedColorScheme == cs) {
      return _cachedTextChild!;
    }
    final nameColor = message.isRoomAdmin
        ? (dark ? const Color(0xFF7FD1A8) : const Color(0xFF1F7A55))
        : message.guardLevel > 0
        ? (dark ? const Color(0xFFE0A96D) : const Color(0xFF9A5B16))
        : (dark ? const Color(0xFF9DB2CE) : cs.primary);
    final bodyColor = dark
        ? Colors.white.withValues(alpha: 0.92)
        : cs.onSurface.withValues(alpha: 0.92);
    final name = message.userName.isEmpty ? '观众' : message.userName;
    final bodyStyle = TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w400,
      color: bodyColor,
    );
    final built = SelectionArea(
      contextMenuBuilder: buildPiliSelectableContextMenu,
      child: Text.rich(
        TextSpan(
          children: [
            if (message.fanName.isNotEmpty)
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: SelectionContainer.disabled(
                  child: _medalBadge(message, cs, dark),
                ),
              ),
            WidgetSpan(
              alignment: PlaceholderAlignment.baseline,
              baseline: TextBaseline.alphabetic,
              child: SelectionContainer.disabled(
                child: Text(
                  '$name：',
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.45,
                    fontWeight: FontWeight.w500,
                    color: nameColor,
                  ),
                ),
              ),
            ),
            ...buildLiveDanmakuMessageSpans(message, bodyStyle),
          ],
        ),
        style: const TextStyle(height: 1.45),
      ),
    );
    _cachedMessage = message;
    _cachedDark = dark;
    _cachedColorScheme = cs;
    _cachedTextChild = built;
    return built;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final hoverColor = dark
        ? Colors.white.withValues(alpha: 0.085)
        : cs.surfaceContainerHighest.withValues(alpha: 0.72);
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOutCubic,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
        decoration: BoxDecoration(
          color: _hover ? hoverColor : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Stack(
          children: [
            _buildSelectableText(context, cs, dark),
            if (_hover)
              Positioned(
                top: -1,
                right: 0,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _rowAction(
                      context,
                      icon: Icons.copy_rounded,
                      tooltip: '复制弹幕',
                      onTap: widget.onCopy,
                    ),
                    if (widget.onBlock != null)
                      _rowAction(
                        context,
                        icon: Icons.block_rounded,
                        tooltip: '屏蔽该用户',
                        onTap: widget.onBlock!,
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _rowAction(
    BuildContext context, {
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            width: 20,
            height: 20,
            margin: const EdgeInsets.only(left: 2),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withValues(alpha: 0.85),
              borderRadius: BorderRadius.circular(5),
            ),
            child: Icon(icon, size: 12, color: cs.onSurfaceVariant),
          ),
        ),
      ),
    );
  }

  Widget _medalBadge(LiveDanmakuMessage message, ColorScheme cs, bool dark) {
    final base = message.medalColor != 0
        ? Color(message.medalColor)
        : const Color(0xFF9B7BAE);
    final background = dark
        ? Color.alphaBlend(
            base.withValues(alpha: 0.30),
            cs.surfaceContainerHigh,
          )
        : Color.alphaBlend(base.withValues(alpha: 0.16), Colors.white);
    final levelBackground = dark
        ? Colors.black.withValues(alpha: 0.22)
        : Colors.black.withValues(alpha: 0.08);
    final foreground = dark
        ? Colors.white.withValues(alpha: 0.92)
        : Color.alphaBlend(Colors.black.withValues(alpha: 0.68), base);
    return Container(
      height: 17,
      margin: const EdgeInsets.only(right: 6),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              message.fanName,
              style: TextStyle(
                fontSize: 10.5,
                height: 1,
                fontWeight: FontWeight.w500,
                color: foreground,
              ),
            ),
          ),
          if (message.fanLevel > 0)
            Container(
              height: 17,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              decoration: BoxDecoration(
                color: levelBackground,
                borderRadius: const BorderRadius.horizontal(
                  right: Radius.circular(4),
                ),
              ),
              child: Text(
                '${message.fanLevel}',
                style: TextStyle(
                  fontSize: 10,
                  height: 1,
                  fontWeight: FontWeight.w500,
                  color: foreground,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class LiveRoomInfoCard extends StatelessWidget {
  const LiveRoomInfoCard({super.key, required this.session});

  final LiveSession session;

  void _openOwner(BuildContext context, LiveRoom room) {
    context.go(
      Uri(
        path: '/profile',
        queryParameters: {
          'mid': '${room.uid}',
          if (room.ownerName.isNotEmpty) 'name': room.ownerName,
          if (room.ownerFace.isNotEmpty) 'face': room.ownerFace,
        },
      ).toString(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ValueListenableBuilder<LiveRoom?>(
      valueListenable: session.roomNotifier,
      builder: (context, room, _) {
        final area = room == null
            ? ''
            : [
                if (liveRoomParentName(room).isNotEmpty)
                  liveRoomParentName(room),
                if (room.areaName.isNotEmpty) room.areaName,
              ].join(' · ');
        final hasOwner = room?.ownerName.isNotEmpty == true;
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: cs.surfaceContainer,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: cs.outlineVariant),
          ),
          child: Row(
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: room != null && room.uid > 0
                    ? () => _openOwner(context, room)
                    : null,
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHigh,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: const Color(0x99E11D48),
                      width: 2,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: room == null || room.ownerFace.isEmpty
                      ? Center(
                          child: Text(
                            hasOwner ? room!.ownerName.characters.first : '直',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        )
                      : BiliNetworkImage(
                          url: room.ownerFace,
                          width: 40,
                          height: 40,
                          memCacheWidth: 120,
                          preset: BiliImagePreset.avatar,
                          fallbackText: room.ownerName,
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      room?.title ?? '直播间',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        height: 1.25,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 4),
                    SizedBox(
                      height: 20,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.start,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          if (hasOwner)
                            Flexible(
                              fit: FlexFit.loose,
                              child: MouseRegion(
                                cursor: room!.uid > 0
                                    ? SystemMouseCursors.click
                                    : SystemMouseCursors.basic,
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: room.uid > 0
                                      ? () => _openOwner(context, room)
                                      : null,
                                  child: Text(
                                    room.ownerName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    strutStyle: const StrutStyle(
                                      fontSize: 12.5,
                                      height: 1.15,
                                      leading: 0,
                                      forceStrutHeight: true,
                                    ),
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      height: 1.15,
                                      fontWeight: FontWeight.w500,
                                      color: cs.onSurface,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          if (hasOwner && area.isNotEmpty)
                            const SizedBox(width: 8),
                          if (area.isNotEmpty)
                            Flexible(
                              fit: FlexFit.loose,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: cs.surfaceContainerHighest,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  child: Text(
                                    area,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    strutStyle: const StrutStyle(
                                      fontSize: 11.5,
                                      height: 1.15,
                                      leading: 0,
                                      forceStrutHeight: true,
                                    ),
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      height: 1.15,
                                      fontWeight: FontWeight.w500,
                                      color: cs.onSurface.withValues(
                                        alpha: 0.85,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          if (hasOwner || area.isNotEmpty)
                            const SizedBox(width: 10),
                          Flexible(
                            fit: FlexFit.loose,
                            child: _LiveViewerStats(session: session),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '分享直播间链接',
                onPressed: room == null
                    ? null
                    : () async {
                        await Clipboard.setData(
                          ClipboardData(
                            text: 'https://live.bilibili.com/${room.roomId}',
                          ),
                        );
                        if (context.mounted) {
                          PiliToast.show(context, '直播间链接已复制');
                        }
                      },
                icon: const Icon(Icons.share_outlined, size: 18),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _LiveViewerStats extends StatelessWidget {
  const _LiveViewerStats({required this.session});

  final LiveSession session;

  static const _tabular = [FontFeature.tabularFigures()];
  static const _numberStrut = StrutStyle(
    fontSize: 12.5,
    height: 1.15,
    leading: 0,
    forceStrutHeight: true,
  );
  static const _suffixStrut = StrutStyle(
    fontSize: 11.5,
    height: 1.15,
    leading: 0,
    forceStrutHeight: true,
  );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ValueListenableBuilder<LiveRoomStats>(
      valueListenable: session.roomStatsNotifier,
      builder: (context, stats, _) {
        if (!stats.hasOnlineCount && !stats.hasWatched && !stats.hasLikes) {
          return const SizedBox.shrink();
        }
        // Real-time online viewers lead, then cumulative watched, then likes.
        // FittedBox keeps the row compact and overflow-free in narrow windows.
        return FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: SizedBox(
            height: 20,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (stats.hasOnlineCount) ...[
                  if (stats.live) ...[
                    Container(
                      key: const Key('live-room-online-dot'),
                      width: 6,
                      height: 6,
                      decoration: const BoxDecoration(
                        color: kLiveIndicatorCoral,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                  ],
                  Text(
                    stats.onlineCountText,
                    key: const Key('live-room-online-count'),
                    maxLines: 1,
                    strutStyle: _numberStrut,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.15,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurface,
                      fontFeatures: _tabular,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Text(
                    '在线',
                    key: const Key('live-room-online-suffix'),
                    maxLines: 1,
                    strutStyle: _suffixStrut,
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.15,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
                if (stats.hasOnlineCount && stats.hasWatched)
                  _separator(cs, 'live-room-stats-separator-1'),
                if (stats.hasWatched) ...[
                  Text(
                    stats.watchedText,
                    key: const Key('live-room-watched-count'),
                    maxLines: 1,
                    strutStyle: _numberStrut,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.15,
                      fontWeight: FontWeight.w500,
                      color: cs.onSurface.withValues(alpha: 0.86),
                      fontFeatures: _tabular,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Text(
                    '看过',
                    key: const Key('live-room-watched-suffix'),
                    maxLines: 1,
                    strutStyle: _suffixStrut,
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.15,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
                if (stats.hasLikes &&
                    (stats.hasOnlineCount || stats.hasWatched))
                  _separator(cs, 'live-room-stats-separator-2'),
                if (stats.hasLikes) ...[
                  Text(
                    stats.likeText,
                    key: const Key('live-room-like-count'),
                    maxLines: 1,
                    strutStyle: _numberStrut,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.15,
                      fontWeight: FontWeight.w500,
                      color: cs.onSurface.withValues(alpha: 0.86),
                      fontFeatures: _tabular,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Text(
                    '赞',
                    key: const Key('live-room-like-suffix'),
                    maxLines: 1,
                    strutStyle: _suffixStrut,
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.15,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _separator(ColorScheme cs, String key) => Container(
    key: Key(key),
    width: 1,
    height: 10,
    margin: const EdgeInsets.symmetric(horizontal: 6),
    color: cs.outlineVariant.withValues(alpha: 0.45),
  );
}

/// Static fallback shown after three failed reconnect attempts. Deliberately
/// flat: no blur, no backdrop filter.
class _LiveReconnectFallback extends StatelessWidget {
  const _LiveReconnectFallback({required this.session});

  final LiveSession session;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('live-reconnect-fallback'),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(
        color: const Color(0xD814141A),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.wifi_off_rounded, size: 26, color: Colors.white70),
          const SizedBox(height: 8),
          const Text(
            '直播连接已中断',
            style: TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              FilledButton.tonal(
                onPressed: session.retryReconnect,
                child: const Text('重试连接'),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: session.switchReconnectLine,
                child: const Text('切换线路'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LiveStreamEndedCard extends StatelessWidget {
  const _LiveStreamEndedCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('live-stream-ended'),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: BoxDecoration(
        color: const Color(0xD814141A),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.nights_stay_rounded, size: 20, color: Colors.white70),
          SizedBox(width: 8),
          Text(
            '主播已下播',
            style: TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

class _LiveLinePanel extends StatelessWidget {
  const _LiveLinePanel({required this.session, required this.onClose});

  final LiveSession session;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final active = session.activeSource;
    final formats = session.formats
        .where((value) => value == 'fmp4' || value == 'flv')
        .toList();
    final protocols = formats.isEmpty ? session.formats : formats;
    return Container(
      key: const Key('live-line-panel'),
      width: 240,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant),
        boxShadow: const [
          BoxShadow(
            color: Colors.black38,
            blurRadius: 20,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '线路与协议',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
          ),
          const SizedBox(height: 8),
          Text(
            'CDN 节点',
            style: TextStyle(fontSize: 10.5, color: cs.onSurfaceVariant),
          ),
          for (final line in session.lineIndexes)
            _PanelOption(
              label: line == 0 ? '主线 (默认)' : '备线 $line',
              selected: active?.lineIndex == line,
              onTap: () async {
                await session.selectLine(line);
                onClose();
              },
            ),
          const Divider(height: 18),
          Text(
            '流协议',
            style: TextStyle(fontSize: 10.5, color: cs.onSurfaceVariant),
          ),
          Wrap(
            spacing: 4,
            children: [
              for (final format in protocols)
                _PanelChoice(
                  label: format,
                  selected: active?.format == format,
                  onTap: () async {
                    await session.selectFormat(format);
                    onClose();
                  },
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '视频编码',
            style: TextStyle(fontSize: 10.5, color: cs.onSurfaceVariant),
          ),
          Wrap(
            spacing: 4,
            children: [
              for (final codec in session.codecs)
                _PanelChoice(
                  label: codec.toUpperCase(),
                  selected: active?.codec == codec,
                  onTap: () async {
                    await session.selectCodec(codec);
                    onClose();
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LiveQualityPanel extends StatelessWidget {
  const _LiveQualityPanel({
    required this.session,
    required this.maxHeight,
    required this.onClose,
  });

  final LiveSession session;
  final double maxHeight;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final active = session.activeSource;
    final qualities = session.info?.qualities ?? const [];
    return Container(
      key: const Key('live-quality-panel'),
      width: 260,
      constraints: BoxConstraints(maxHeight: maxHeight),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant),
        boxShadow: const [
          BoxShadow(
            color: Colors.black38,
            blurRadius: 20,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 2, 4, 8),
            child: Text(
              '清晰度',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
            ),
          ),
          if (qualities.isEmpty)
            Padding(
              padding: const EdgeInsets.all(6),
              child: Text(
                '接口未返回可用清晰度。',
                style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
              ),
            )
          else
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final quality in qualities)
                      _PanelOption(
                        label: quality.label,
                        selected: active?.qn == quality.qn,
                        onTap: () async {
                          await session.setQuality(quality.qn);
                          onClose();
                        },
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _LiveDanmakuSettingsPanel extends StatelessWidget {
  const _LiveDanmakuSettingsPanel({
    required this.session,
    required this.onClose,
  });

  final LiveSession session;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final option = session.danmakuOption;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: (details) {
        if (details.localPosition.dy <= 36) onClose();
      },
      child: Container(
        key: const Key('live-danmaku-settings-panel'),
        width: _kLiveDanmakuPanelWidth,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: cs.outlineVariant),
          boxShadow: const [
            BoxShadow(
              color: Colors.black38,
              blurRadius: 20,
              offset: Offset(0, 8),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              key: const Key('live-settings-close-area'),
              behavior: HitTestBehavior.opaque,
              onTap: onClose,
              child: Row(
                children: [
                  const Text(
                    '弹幕设置',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                  ),
                  const Spacer(),
                  IconButton(
                    key: const Key('live-settings-close'),
                    onPressed: () => onClose(),
                    tooltip: '关闭弹幕设置',
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints.tightFor(
                      width: 28,
                      height: 28,
                    ),
                    icon: Icon(
                      Icons.close_rounded,
                      size: 16,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Text(
                  '不透明度',
                  style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                ),
                const Spacer(),
                Text(
                  '${(option.opacity * 100).round()}%',
                  style: TextStyle(
                    fontSize: 11,
                    color: cs.onSurface,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            KiramiDanmakuSlider(
              value: option.opacity.clamp(0.05, 1),
              min: 0.05,
              max: 1,
              onChanged: (value) =>
                  session.updateDanmakuOption(option.copyWith(opacity: value)),
            ),
            Row(
              children: [
                Text(
                  '显示区域',
                  style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                ),
                const Spacer(),
                BiliSegmentedControl<double>(
                  values: const [0.25, 0.5, 1],
                  selected: const <double>[0.25, 0.5, 1].reduce(
                    (a, b) => (a - option.area).abs() <= (b - option.area).abs()
                        ? a
                        : b,
                  ),
                  label: (value) => value == 0.25
                      ? '1/4'
                      : value == 0.5
                      ? '半屏'
                      : '全屏',
                  onSelected: (value) =>
                      session.updateDanmakuOption(option.copyWith(area: value)),
                  scrollable: false,
                ),
              ],
            ),
            const SizedBox(height: 7),
            Row(
              children: [
                Text(
                  '字号',
                  style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                ),
                const Spacer(),
                BiliSegmentedControl<double>(
                  values: kDanmakuFontTiers,
                  selected: option.fontSize,
                  label: (value) => value == kDanmakuFontSmall
                      ? '小'
                      : value == kDanmakuFontStandard
                      ? '标准'
                      : '大',
                  onSelected: (value) => session.updateDanmakuOption(
                    option.copyWith(
                      fontSize: value,
                      strokeWidth: danmakuStrokeWidthForFontSize(value),
                    ),
                  ),
                  scrollable: false,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PanelOption extends StatefulWidget {
  const _PanelOption({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_PanelOption> createState() => _PanelOptionState();
}

class _PanelOptionState extends State<_PanelOption> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = widget.selected
        ? (_hover
              ? Color.alphaBlend(
                  cs.onSurface.withValues(alpha: 0.08),
                  cs.primary.withValues(alpha: 0.14),
                )
              : cs.primary.withValues(alpha: 0.10))
        : (_hover ? cs.onSurface.withValues(alpha: 0.08) : Colors.transparent);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: kMicroMotion,
          curve: kCurveM3,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  widget.label,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: widget.selected ? cs.primary : cs.onSurface,
                    fontWeight: widget.selected
                        ? FontWeight.w500
                        : FontWeight.w400,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              if (widget.selected)
                Icon(Icons.check_rounded, size: 15, color: cs.primary),
            ],
          ),
        ),
      ),
    );
  }
}

class _PanelChoice extends StatefulWidget {
  const _PanelChoice({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_PanelChoice> createState() => _PanelChoiceState();
}

class _PanelChoiceState extends State<_PanelChoice> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = widget.selected
        ? (_hover
              ? Color.alphaBlend(
                  Colors.white.withValues(alpha: 0.12),
                  cs.primary,
                )
              : cs.primary)
        : (_hover
              ? Color.alphaBlend(
                  cs.onSurface.withValues(alpha: 0.10),
                  cs.surfaceContainerHigh,
                )
              : cs.surfaceContainerHigh);
    final border = _hover && !widget.selected
        ? cs.outlineVariant.withValues(alpha: 0.75)
        : Colors.transparent;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: kMicroMotion,
          curve: kCurveM3,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: border),
          ),
          child: Text(
            widget.label,
            style: TextStyle(
              fontSize: 10.5,
              color: widget.selected ? cs.onPrimary : cs.onSurface,
              fontWeight: widget.selected ? FontWeight.w500 : FontWeight.w400,
            ),
          ),
        ),
      ),
    );
  }
}

/// Exposes [_LiveDock] and its popovers for focused widget tests without
/// requiring a live mpv instance or network stream.
@visibleForTesting
class LiveDockTestHost extends StatefulWidget {
  const LiveDockTestHost({
    super.key,
    required this.session,
    this.isFullscreen = false,
    this.localAsr,
    this.localAsrThreads = 2,
    this.onLocalFontSizeChanged,
    this.onLocalBgOpacityChanged,
  });

  final LiveSession session;
  final bool isFullscreen;
  final LocalAsrController? localAsr;
  final int localAsrThreads;
  final ValueChanged<double>? onLocalFontSizeChanged;
  final ValueChanged<double>? onLocalBgOpacityChanged;

  @override
  State<LiveDockTestHost> createState() => _LiveDockTestHostState();
}

class _LiveDockTestHostState extends State<LiveDockTestHost> {
  final _interaction = PlayerDockInteraction();

  @override
  void dispose() {
    _interaction.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.session,
    builder: (context, _) => Stack(
      children: [
        const SizedBox.expand(),
        Positioned.fill(
          child: _LiveDock(
            session: widget.session,
            interaction: _interaction,
            controlsVisible: true,
            onVolumeChanged: (_) {},
            theater: false,
            isFullscreen: widget.isFullscreen,
            onToggleVolume: () => widget.session.toggleMute(),
            onToggleFullscreen: () {},
            onToggleTheater: () {},
            onStartPip: () {},
            localAsr: widget.localAsr,
            localAsrThreads: widget.localAsrThreads,
            onLocalFontSizeChanged: widget.onLocalFontSizeChanged,
            onLocalBgOpacityChanged: widget.onLocalBgOpacityChanged,
          ),
        ),
      ],
    ),
  );
}
