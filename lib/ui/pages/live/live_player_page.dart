import 'dart:async';

import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../../../core/widgets/pili_context_menu.dart';
import '../../../core/widgets/pili_loader.dart';
import '../../../core/widgets/pili_player_top_bar.dart';
import '../../../core/widgets/pili_popover_menu.dart';
import '../../../core/widgets/pili_stats_overlay.dart';
import '../../../core/widgets/pili_text_context_menu.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../../core/live/live_session.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/player/player_volume_persistence.dart';
import '../../../core/player/quality_policy.dart';
import '../../../core/player/shader_service.dart';
import '../../../core/storage/player_volume_store.dart';
import '../../../core/window/desktop_window.dart';
import '../../../core/window/player_fullscreen_controller.dart';
import '../../../models/live_room.dart';
import '../../../providers/account_provider.dart';
import '../../../providers/app_providers.dart';
import '../../../providers/app_settings_provider.dart';
import '../../../providers/cover_theme_provider.dart';
import '../../../providers/live_providers.dart';
import '../../../providers/player_providers.dart';
import '../../../providers/player_volume_provider.dart';
import '../../../utils/keyboard_focus.dart';
import '../../../widgets/resize_throttle_boundary.dart';
import '../../widgets/bili_network_image.dart';
import '../../widgets/bili_segmented_control.dart';
import '../../widgets/kirami_chrome_fade.dart';
import '../../widgets/bili_text_field.dart';
import '../../widgets/kirami_danmaku_slider.dart';
import '../../widgets/morphing_play_pause_icon.dart';
import '../../widgets/bili_motion.dart'
    show kCurveM3, kDockHide, kDockWake, kMicroMotion;

import 'package:bilipure/core/widgets/pili_toast.dart';

import '../../widgets/floating_glass_player_dock.dart';
import '../../widgets/idle_controls.dart';
import '../../widgets/player_dock_interaction.dart';
import '../../widgets/player_osd_overlay.dart';
import '../../widgets/player_exit_scope.dart';
import '../../widgets/player_stage_overlays.dart';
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

  @override
  void initState() {
    super.initState();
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

  /// Single exit path for back button, Esc, PopScope and mouse side buttons.
  /// Audio pauses immediately; the route transition runs over the frozen frame.
  Future<void> _exitPlayer() async {
    if (_isExiting || !mounted) return;
    _isExiting = true;
    final session = _session;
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
    _session?.dispose();
    if (!wasExiting) {
      // Unexpected teardown (no `_exitPlayer`): defer notifier writes until
      // after the frame that is disposing this widget.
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
    }
    super.dispose();
  }

  void _toggleFullscreen() {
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

  KeyEventResult _handleEarlyKey(KeyEvent event) => _handleGlobalKey(event)
      ? KeyEventResult.handled
      : KeyEventResult.ignored;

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

    if (HardwareKeyboard.instance.isControlPressed &&
        HardwareKeyboard.instance.isShiftPressed &&
        key == LogicalKeyboardKey.keyD) {
      if (down) _toggleStats();
      return true;
    }
    // Volume: consume repeats as well, otherwise the arrow key reaches the
    // chat list / focus traversal and scrolls or selects a control.
    if (key == LogicalKeyboardKey.arrowUp) {
      if (down || repeat) _adjustVolume(5);
      return true;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      if (down || repeat) _adjustVolume(-5);
      return true;
    }
    if (key == LogicalKeyboardKey.space) {
      if (down) unawaited(session.togglePlay());
      return true;
    }
    if (key == LogicalKeyboardKey.keyM) {
      if (down) _toggleVolume();
      return true;
    }
    if (key == LogicalKeyboardKey.keyF) {
      if (down) _toggleFullscreen();
      return true;
    }
    if (key == LogicalKeyboardKey.escape) {
      // Fullscreen Esc exits fullscreen first; otherwise leave the page.
      if (down) {
        if (_fullscreen) {
          unawaited(_fullscreenController.exit());
        } else {
          unawaited(_exitPlayer());
        }
      }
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
        if (_session == null || _loadedRoomId != widget.roomId) {
          if (_session != null) {
            unawaited(_volumePersistence.flush());
          }
          _session?.dispose();
          final account =
              ref.read(accountProvider).asData?.value ??
              ref.read(accountProvider.notifier).lastAccount;
          final tierQn = PlayerQualityPolicy.liveTierQn(
            vip: account?.vip.isActive ?? false,
          );
          final rememberedQuality = settings.lastLiveQualityQn;
          final volumeKey = PlayerVolumeKeys.live(widget.roomId);
          _activeVolumeKey = volumeKey;
          final volumeEntry = ref.read(playerVolumesProvider.notifier).resolve(
            volumeKey,
            fallbackVolume: settings.playerVolume,
            fallbackMuted: settings.playerMuted,
          );
          final session = LiveSession(service: value);
          session
            ..shaderProfile = UpscaleProfile.off
            ..shaderTier = settings.shaderTier
            ..rtxVsr = false
            ..outputDriver = settings.outputDriver
            ..hardwareDecoding = settings.hardwareDecoding
            ..volume = volumeEntry.muted ? 0 : volumeEntry.volume
            ..lastNonZeroVolume = volumeEntry.volume > 0 ? volumeEntry.volume : 80
            ..muted = volumeEntry.muted
            ..fallbackQn = tierQn
            ..rememberedQualityQn = rememberedQuality
            ..danmakuFontSize = settings.danmakuFontSize
            ..danmakuArea = settings.danmakuArea
            ..danmakuOpacity = settings.danmakuOpacity
            ..danmakuSafeArea = settings.danmakuSafeArea
            ..onDanmakuOptionChanged = _scheduleDanmakuSave
            ..onQualityChanged = (qn) {
              unawaited(
                ref.read(appSettingsProvider.notifier).setLastLiveQualityQn(qn),
              );
            }
            ..onShaderProfileChanged = (profile) {
              unawaited(
                ref
                    .read(appSettingsProvider.notifier)
                    .setShaderProfile(profile),
              );
            }
            ..onShaderTierChanged = (tier) {
              unawaited(
                ref.read(appSettingsProvider.notifier).setShaderTier(tier),
              );
            }
            ..onVolumeUserChanged = (volume, muted, immediate) {
              _volumePersistence.schedule(
                volume: volume,
                muted: muted,
                immediate: immediate,
              );
            };
          _session = session;
          _loadedRoomId = widget.roomId;
          session.load(
            widget.roomId,
            room: widget.room,
            qn: PlayerQualityPolicy.liveInitialQn(
              remembered: rememberedQuality,
              vip: account?.vip.isActive ?? false,
            ),
          );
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
        final info = _LiveRoomInfo(session: session);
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
                          child: _LivePageHead(session: session, onBack: onBack),
                        ),
                        stage,
                        const SizedBox(height: 14),
                        KiramiChromeFade(
                          animate: animateChrome,
                          child: info,
                        ),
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
    return PiliPlayerTopBar(
      title: session.room?.title ?? '直播间 ${session.info?.roomId ?? ''}',
      onBack: onBack,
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
                            onVolumeChanged: widget.onVolumeChanged,
                            theater: widget.theater,
                            isFullscreen: widget.isFullscreen,
                            onToggleVolume: widget.onToggleVolume,
                            onToggleFullscreen: widget.onToggleFullscreen,
                            onToggleTheater: widget.onToggleTheater,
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

class _LiveDock extends StatefulWidget {
  const _LiveDock({
    required this.session,
    required this.interaction,
    required this.onVolumeChanged,
    required this.theater,
    required this.isFullscreen,
    required this.onToggleVolume,
    required this.onToggleFullscreen,
    required this.onToggleTheater,
  });

  final LiveSession session;
  final PlayerDockInteraction interaction;
  final ValueChanged<double> onVolumeChanged;
  final bool theater;
  final bool isFullscreen;
  final VoidCallback onToggleVolume;
  final VoidCallback onToggleFullscreen;
  final VoidCallback onToggleTheater;

  @override
  State<_LiveDock> createState() => _LiveDockState();
}

class _LiveDockState extends State<_LiveDock>
    with SingleTickerProviderStateMixin {
  late final AnimationController _refreshCtrl;
  bool _lineOpen = false;
  bool _qualityOpen = false;
  bool _danmakuOpen = false;
  bool _ignoreDock = false;
  Timer? _closeGuard;

  @override
  void initState() {
    super.initState();
    _refreshCtrl = AnimationController(vsync: this, duration: kMicroMotion);
  }

  @override
  void dispose() {
    _closeGuard?.cancel();
    _refreshCtrl.dispose();
    super.dispose();
  }

  void _closePopovers() {
    if (!_lineOpen && !_qualityOpen && !_danmakuOpen) return;
    setState(() {
      _lineOpen = false;
      _qualityOpen = false;
      _danmakuOpen = false;
      _ignoreDock = true;
    });
    widget.interaction.setPopoverOpen(false);
    _closeGuard?.cancel();
    _closeGuard = Timer(const Duration(milliseconds: 320), () {
      if (mounted) setState(() => _ignoreDock = false);
    });
  }

  void _open({
    bool line = false,
    bool quality = false,
    bool danmaku = false,
  }) {
    _closePopovers();
    setState(() {
      _lineOpen = line;
      _qualityOpen = quality;
      _danmakuOpen = danmaku;
    });
    widget.interaction.setPopoverOpen(line || quality || danmaku);
  }

  void _notReady(String label) {
    PiliToast.show(context, '$label尚未接入');
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    return LayoutBuilder(
      builder: (context, constraints) {
        final playerW = constraints.maxWidth;
        final margin = playerW <= 580 ? 8.0 : 12.0;
        final compact = playerW <= 640;
        final hideQuality = playerW <= 580;
        final active = session.activeSource;
        final popoverBottom = margin + 54;
        final popoverMaxHeight = (constraints.maxHeight - popoverBottom - 8)
            .clamp(140.0, 560.0);
        return Stack(
          alignment: Alignment.bottomCenter,
          clipBehavior: Clip.none,
          children: [
            IgnorePointer(
              ignoring: _ignoreDock,
              child: MouseRegion(
                onEnter: (_) => widget.interaction.setHovering(true),
                onExit: (_) => widget.interaction.setHovering(false),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(margin, 0, margin, margin),
                  child: Container(
                    key: const Key('live-controls'),
                    height: 42,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF12151A).withValues(alpha: 0.78),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.10),
                      ),
                    ),
                    child: Row(
                      children: [
                        _LivePlayPauseButton(
                          playing: session.playing,
                          onTap: session.togglePlay,
                        ),
                        const SizedBox(width: 2),
                        RotationTransition(
                          turns: _refreshCtrl,
                          child: DockIconButton(
                            icon: Icons.refresh_rounded,
                            iconSize: 18,
                            tooltip: '重新拉流 / 同步最新直播画面',
                            onTap: () async {
                              _refreshCtrl.forward(from: 0);
                              await session.retry();
                            },
                          ),
                        ),
                        _LiveVolumeControl(
                          session: session,
                          sliderWidth: playerW >= 1000 ? 120 : 88,
                          onToggleMute: widget.onToggleVolume,
                          onVolumeChanged: widget.onVolumeChanged,
                        ),
                        const SizedBox(width: 4),
                        const LivePulseDot(),
                        if (!compact) ...[
                          const SizedBox(width: 6),
                          const Text(
                            'LIVE',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w500,
                              fontFamily: 'Consolas',
                            ),
                          ),
                        ],
                        const SizedBox(width: 10),
                        Expanded(
                          child: SizedBox(
                            height: 32,
                            child: LayoutBuilder(
                              builder: (context, center) => Align(
                                alignment: Alignment.centerLeft,
                                heightFactor: 1,
                                child: AnchoredLiveDanmakuBar(
                                  session: session,
                                  playerWidth: playerW,
                                  maxWidth: center.maxWidth,
                                  onSettings: () => _open(danmaku: true),
                                  onFocusChanged:
                                      widget.interaction.setDanmakuFocused,
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (!compact) ...[
                          const SizedBox(width: 4),
                          _DockTextButton(
                            key: const Key('live-line'),
                            label: active?.lineLabel ?? '主线',
                            tooltip:
                                '${active?.lineLabel ?? '主线'} · ${active?.protocolLabel ?? ''} · ${active?.codecLabel ?? ''}',
                            onTap: () => _open(line: true),
                          ),
                        ],
                        if (!hideQuality) ...[
                          const SizedBox(width: 4),
                          _DockTextButton(
                            key: const Key('live-quality'),
                            label: active?.quality ?? '原画',
                            tooltip: '切换清晰度',
                            onTap: () => _open(quality: true),
                          ),
                        ],
                        if (!compact)
                          DockIconButton(
                            icon: Icons.picture_in_picture_alt_rounded,
                            iconSize: 18,
                            tooltip: '画中画',
                            onTap: () => _notReady('画中画'),
                          ),
                        DockIconButton(
                          icon: widget.isFullscreen
                              ? Icons.fullscreen_exit_rounded
                              : Icons.fullscreen_rounded,
                          iconSize: 19,
                          tooltip: widget.isFullscreen ? '退出全屏' : '全屏观看',
                          onTap: widget.onToggleFullscreen,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (_lineOpen || _qualityOpen || _danmakuOpen)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _closePopovers,
                  child: const SizedBox.expand(),
                ),
              ),
            Positioned(
              right: margin,
              bottom: popoverBottom,
              child: DockSpringPopover(
                isOpen: _lineOpen,
                alignment: Alignment.bottomRight,
                child: _LiveLinePanel(
                  session: session,
                  onClose: _closePopovers,
                ),
              ),
            ),
            Positioned(
              right: margin,
              bottom: popoverBottom,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: popoverMaxHeight),
                child: DockSpringPopover(
                  isOpen: _qualityOpen,
                  alignment: Alignment.bottomRight,
                  child: _LiveQualityPanel(
                    session: session,
                    maxHeight: popoverMaxHeight,
                    onClose: _closePopovers,
                  ),
                ),
              ),
            ),
            Positioned(
              left: margin + 40,
              bottom: popoverBottom,
              child: DockSpringPopover(
                isOpen: _danmakuOpen,
                alignment: Alignment.bottomLeft,
                child: _LiveDanmakuSettingsPanel(
                  session: session,
                  onClose: _closePopovers,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

const SpringDescription _liveDockSpring = SpringDescription(
  mass: 1.0,
  stiffness: 360.0,
  damping: 38.0,
);

class _LivePlayPauseButton extends StatefulWidget {
  const _LivePlayPauseButton({
    required this.playing,
    required this.onTap,
  });

  final bool playing;
  final VoidCallback onTap;

  @override
  State<_LivePlayPauseButton> createState() => _LivePlayPauseButtonState();
}

class _LivePlayPauseButtonState extends State<_LivePlayPauseButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _morphCtrl;
  late final CurvedAnimation _morphCurved;
  bool _hover = false;
  bool _pressed = false;

  @override
  void initState() {
    super.initState();
    _morphCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      value: widget.playing ? 1.0 : 0.0,
    );
    _morphCurved = CurvedAnimation(parent: _morphCtrl, curve: kCurveM3);
  }

  @override
  void didUpdateWidget(covariant _LivePlayPauseButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playing != widget.playing) {
      _morphCtrl.animateTo(widget.playing ? 1.0 : 0.0);
    }
  }

  @override
  void dispose() {
    _morphCurved.dispose();
    _morphCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final radius = widget.playing ? 11.0 : 18.0;
    final bgAlpha = _pressed ? 0.18 : (_hover ? 0.13 : 0.06);
    return Tooltip(
      message: widget.playing ? '暂停直播' : '播放直播',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() {
          _hover = false;
          _pressed = false;
        }),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onTapDown: (_) => setState(() => _pressed = true),
          onTapUp: (_) => setState(() => _pressed = false),
          onTapCancel: () => setState(() => _pressed = false),
          child: AnimatedScale(
            scale: _pressed ? 0.92 : 1.0,
            duration: kMicroMotion,
            curve: kCurveM3,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: kCurveM3,
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: bgAlpha),
                borderRadius: BorderRadius.circular(radius),
              ),
              child: AnimatedBuilder(
                animation: _morphCurved,
                builder: (context, _) => MorphingPlayPauseIcon(
                  progress: _morphCurved.value,
                  size: 20,
                  color: Colors.white.withValues(alpha: 0.94),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LiveGlowSliderThumbShape extends SliderComponentShape {
  const _LiveGlowSliderThumbShape({
    required this.glowColor,
    required this.active,
  });

  final Color glowColor;
  final bool active;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => const Size(14, 14);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final canvas = context.canvas;
    final haloPaint = Paint()
      ..color = glowColor.withValues(alpha: active ? 0.34 : 0.18)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
    canvas.drawCircle(center, active ? 7.5 : 5.5, haloPaint);
    canvas.drawCircle(
      center,
      active ? 5.5 : 4.5,
      Paint()..color = Colors.white,
    );
  }
}

class _LiveVolumeControl extends StatefulWidget {
  const _LiveVolumeControl({
    required this.session,
    required this.sliderWidth,
    required this.onToggleMute,
    required this.onVolumeChanged,
  });

  final LiveSession session;
  final double sliderWidth;
  final VoidCallback onToggleMute;
  final ValueChanged<double>? onVolumeChanged;

  @override
  State<_LiveVolumeControl> createState() => _LiveVolumeControlState();
}

class _LiveVolumeControlState extends State<_LiveVolumeControl>
    with TickerProviderStateMixin {
  bool _hover = false;
  bool _dragging = false;
  late final AnimationController _expandCtrl;
  late final AnimationController _displayController;
  Tween<double>? _displayTween;
  double _display = 0;
  double _target = 0;

  @override
  void initState() {
    super.initState();
    _target = widget.session.volume;
    _display = _target;
    _expandCtrl = AnimationController.unbounded(vsync: this, value: 0.0);
    _displayController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
    )..addListener(_onDisplayTick);
    widget.session.addListener(_onSessionVolume);
  }

  @override
  void didUpdateWidget(covariant _LiveVolumeControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session == widget.session) return;
    oldWidget.session.removeListener(_onSessionVolume);
    widget.session.addListener(_onSessionVolume);
    _target = widget.session.volume;
    _display = _target;
    _displayTween = null;
    _displayController.stop();
  }

  @override
  void dispose() {
    widget.session.removeListener(_onSessionVolume);
    _expandCtrl.dispose();
    _displayController.dispose();
    super.dispose();
  }

  void _syncExpanded() {
    final target = (_hover || _dragging) ? 1.0 : 0.0;
    if ((_expandCtrl.value - target).abs() < 0.001 && !_expandCtrl.isAnimating) {
      return;
    }
    _expandCtrl.animateWith(
      SpringSimulation(
        _liveDockSpring,
        _expandCtrl.value,
        target,
        _expandCtrl.velocity,
      ),
    );
  }

  double get _animatedValue {
    final tween = _displayTween;
    if (tween == null || !_displayController.isAnimating) return _display;
    return tween.transform(
      Curves.easeOutCubic.transform(_displayController.value),
    );
  }

  void _onDisplayTick() {
    final value = _animatedValue;
    if (!mounted) return;
    setState(() => _display = value);
  }

  void _onSessionVolume() {
    final target = widget.session.volume;
    if ((target - _target).abs() < 0.01) return;
    final from = _animatedValue;
    _displayTween = Tween(begin: from, end: target);
    _target = target;
    _displayController.forward(from: 0);
  }

  void _setVolume(double value, {bool immediate = false}) {
    final next = value.clamp(0, 100).toDouble();
    _displayController.stop();
    _displayTween = null;
    _target = next;
    _display = next;
    if (mounted) setState(() {});
    widget.session.setVolume(next, immediate: immediate);
    widget.onVolumeChanged?.call(next);
  }

  IconData _volumeIcon(double value) => value <= 0
      ? Icons.volume_off_rounded
      : (value < 50 ? Icons.volume_down_rounded : Icons.volume_up_rounded);

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final cs = Theme.of(context).colorScheme;
    final icon = _volumeIcon(session.volume);
    final display = _animatedValue.clamp(0, 100).toDouble();
    final expandedWidth = widget.sliderWidth + 34;
    return Listener(
      onPointerSignal: (event) {
        if (event is PointerScrollEvent) {
          final delta = event.scrollDelta.dy > 0 ? -5.0 : 5.0;
          _setVolume(widget.session.volume + delta, immediate: true);
        }
      },
      child: MouseRegion(
        onEnter: (_) {
          setState(() => _hover = true);
          _syncExpanded();
        },
        onExit: (_) {
          setState(() => _hover = false);
          _syncExpanded();
        },
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            DockIconButton(
              icon: icon,
              iconWidget: AnimatedSwitcher(
                duration: const Duration(milliseconds: 120),
                transitionBuilder: (child, animation) =>
                    FadeTransition(opacity: animation, child: child),
                child: Icon(
                  icon,
                  key: ValueKey(icon),
                  size: 18,
                  color: Colors.white.withValues(alpha: 0.90),
                ),
              ),
              iconSize: 18,
              tooltip: session.volume > 0 ? '静音' : '恢复音量',
              onTap: widget.onToggleMute,
            ),
            AnimatedBuilder(
              animation: _expandCtrl,
              builder: (context, child) {
                final expand = _expandCtrl.value.clamp(0.0, 1.0);
                if (expand <= 0.001) return const SizedBox.shrink();
                return ClipRect(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    widthFactor: expand,
                    child: Opacity(opacity: expand, child: child),
                  ),
                );
              },
              child: SizedBox(
                width: expandedWidth,
                child: Row(
                  children: [
                    Expanded(
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3,
                          activeTrackColor: cs.primary,
                          inactiveTrackColor: Colors.white.withValues(
                            alpha: 0.22,
                          ),
                          thumbShape: _LiveGlowSliderThumbShape(
                            glowColor: cs.primary,
                            active: _dragging || _hover,
                          ),
                          overlayShape: const RoundSliderOverlayShape(
                            overlayRadius: 11,
                          ),
                        ),
                        child: Slider(
                          value: display,
                          min: 0,
                          max: 100,
                          onChangeStart: (_) {
                            setState(() => _dragging = true);
                            _syncExpanded();
                          },
                          onChangeEnd: (value) {
                            setState(() => _dragging = false);
                            _syncExpanded();
                            _setVolume(value, immediate: true);
                          },
                          onChanged: _setVolume,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 34,
                      child: Text(
                        '${display.round()}%',
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.white.withValues(alpha: 0.85),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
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

class AnchoredLiveDanmakuBar extends StatefulWidget {
  const AnchoredLiveDanmakuBar({
    super.key,
    required this.session,
    required this.playerWidth,
    required this.maxWidth,
    required this.onSettings,
    this.onFocusChanged,
  });

  final LiveSession session;
  final double playerWidth;
  final double maxWidth;
  final VoidCallback onSettings;
  final ValueChanged<bool>? onFocusChanged;

  @override
  State<AnchoredLiveDanmakuBar> createState() => _AnchoredLiveDanmakuBarState();
}

class _AnchoredLiveDanmakuBarState extends State<AnchoredLiveDanmakuBar> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  bool _toggleHover = false;
  bool _settingsHover = false;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocusChanged);
    _input.addListener(_refresh);
  }

  void _onFocusChanged() {
    _refresh();
    widget.onFocusChanged?.call(_focus.hasFocus);
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocusChanged);
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await widget.session.sendDanmaku(text);
      if (!mounted) return;
      _input.clear();
      _focus.unfocus();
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
    final cs = Theme.of(context).colorScheme;
    final allowInput = widget.playerWidth > 440 && widget.maxWidth > 126;
    final ideal = _focus.hasFocus
        ? (widget.playerWidth * 0.32).clamp(90.0, 280.0)
        : (widget.playerWidth * 0.20).clamp(64.0, 200.0);
    final inputWidth = allowInput
        ? ideal.clamp(0.0, (widget.maxWidth - 78).clamp(0, 280)).toDouble()
        : 0.0;
    final showSend = _focus.hasFocus || _input.text.trim().isNotEmpty;
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (_) => setState(() => _toggleHover = true),
            onExit: (_) => setState(() => _toggleHover = false),
            child: GestureDetector(
              onTap: widget.session.toggleDanmaku,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 240),
                curve: kCurveM3,
                width: 42,
                height: 22,
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: widget.session.danmakuVisible
                      ? cs.primary.withValues(alpha: _toggleHover ? 0.34 : 0.22)
                      : Colors.white.withValues(
                          alpha: _toggleHover ? 0.20 : 0.12,
                        ),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: AnimatedAlign(
                  duration: const Duration(milliseconds: 320),
                  curve: kCurveSpring,
                  alignment: widget.session.danmakuVisible
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: Container(
                    width: 18,
                    height: 18,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: widget.session.danmakuVisible
                          ? cs.primary
                          : Colors.white.withValues(alpha: 0.45),
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      widget.session.danmakuVisible ? '弹' : '关',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w500,
                        color: widget.session.danmakuVisible
                            ? cs.onPrimary
                            : const Color(0xFF0F172A),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 3),
          MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (_) => setState(() => _settingsHover = true),
            onExit: (_) => setState(() => _settingsHover = false),
            child: GestureDetector(
              key: const Key('live-settings'),
              behavior: HitTestBehavior.opaque,
              onTap: widget.onSettings,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                curve: kCurveM3,
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(
                    alpha: _settingsHover ? 0.14 : 0,
                  ),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Icon(
                  Icons.tune_rounded,
                  size: 15,
                  color: _settingsHover ? Colors.white : Colors.white70,
                ),
              ),
            ),
          ),
          ClipRect(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              curve: kCurveSpring,
              width: inputWidth,
              child: inputWidth > 0.5
                  ? Row(
                      children: [
                        Container(
                          width: 1,
                          height: 14,
                          margin: const EdgeInsets.symmetric(horizontal: 6),
                          color: Colors.white.withValues(alpha: 0.15),
                        ),
                        Expanded(
                          child: BiliTextField(
                            fieldKey: const Key('live-danmaku-input'),
                            controller: _input,
                            focusNode: _focus,
                            hintText: '发送直播间弹幕...',
                            height: 30,
                            fontSize: 12,
                            fillColor: Colors.transparent,
                            showBorder: false,
                            hintColor: Colors.white.withValues(alpha: 0.42),
                            textColor: Colors.white,
                            cursorColor: Colors.white,
                            padding: EdgeInsets.zero,
                            onSubmitted: (_) => unawaited(_send()),
                          ),
                        ),
                        if (showSend && inputWidth >= 90)
                          TextButton(
                            onPressed: _sending
                                ? null
                                : () => unawaited(_send()),
                            style: TextButton.styleFrom(
                              minimumSize: const Size(0, 24),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              foregroundColor: cs.onPrimary,
                              backgroundColor: cs.primary,
                              disabledBackgroundColor: cs.primary.withValues(
                                alpha: 0.45,
                              ),
                              disabledForegroundColor: cs.onPrimary.withValues(
                                alpha: 0.8,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(999),
                              ),
                            ),
                            child: _sending
                                ? SizedBox(
                                    width: 12,
                                    height: 12,
                                    child: PiliLoader.micro(),
                                  )
                                : const Text(
                                    '发送',
                                    style: TextStyle(fontSize: 10.5),
                                  ),
                          ),
                      ],
                    )
                  : const SizedBox.shrink(),
            ),
          ),
        ],
      ),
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
    _scroll.removeListener(_onScrollPosition);
    _scroll.dispose();
    _input.dispose();
    super.dispose();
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
                    padding: const EdgeInsets.symmetric(horizontal: 10),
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
            TextSpan(
              text: message.text,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w400,
                color: bodyColor,
              ),
            ),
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

class _LiveRoomInfo extends StatelessWidget {
  const _LiveRoomInfo({required this.session});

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
    final room = session.room;
    final cs = Theme.of(context).colorScheme;
    final area = room == null
        ? ''
        : [
            if (liveRoomParentName(room).isNotEmpty) liveRoomParentName(room),
            if (room.areaName.isNotEmpty) room.areaName,
          ].join(' · ');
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
                border: Border.all(color: const Color(0x99E11D48), width: 2),
              ),
              clipBehavior: Clip.antiAlias,
              child: room == null || room.ownerFace.isEmpty
                  ? Center(
                      child: Text(
                        room?.ownerName.isNotEmpty == true
                            ? room!.ownerName.substring(0, 1)
                            : '直',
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
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    if (room?.ownerName.isNotEmpty == true)
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: room!.uid > 0
                            ? () => _openOwner(context, room)
                            : null,
                        child: Text(
                          room.ownerName,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                      ),
                    if (area.isNotEmpty)
                      Text(
                        area,
                        style: TextStyle(
                          fontSize: 11,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    if (room != null && room.hasOnline)
                      Text(
                        '${room.onlineText} 人在看',
                        style: TextStyle(
                          fontSize: 11,
                          color: cs.onSurfaceVariant,
                          fontFamily: 'Consolas',
                        ),
                      ),
                  ],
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
  }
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
        width: 260,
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
                  values: const [14, 18, 22],
                  selected: option.fontSize,
                  label: (value) => value == 14
                      ? '小'
                      : value == 18
                      ? '标准'
                      : '大',
                  onSelected: (value) => session.updateDanmakuOption(
                    option.copyWith(fontSize: value),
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
        : (_hover
              ? cs.onSurface.withValues(alpha: 0.08)
              : Colors.transparent);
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
              ? Color.alphaBlend(Colors.white.withValues(alpha: 0.12), cs.primary)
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
  });

  final LiveSession session;
  final bool isFullscreen;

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
            onVolumeChanged: (_) {},
            theater: false,
            isFullscreen: widget.isFullscreen,
            onToggleVolume: () => widget.session.toggleMute(),
            onToggleFullscreen: () {},
            onToggleTheater: () {},
          ),
        ),
      ],
    ),
  );
}
