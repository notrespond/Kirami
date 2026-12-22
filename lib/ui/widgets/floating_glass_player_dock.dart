import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../../../core/asr/local_asr_plugin_manager.dart';
import '../../../core/asr/local_asr_subtitle_controller.dart';
import '../../../core/player/audio_loudness_normalizer.dart';
import '../../../core/player/player_engine.dart';
import '../../../core/player/player_session.dart';
import '../../../core/player/shader_service.dart';
import '../../../core/network/api_exception.dart';
import 'bili_motion.dart';
import 'bili_segmented_control.dart';
import 'bili_switch.dart';
import 'danmaku_input_bar.dart';

import 'package:bilipure/core/widgets/matte_popover.dart';
import 'package:bilipure/core/widgets/pili_toast.dart';

import 'bili_vip_badge.dart';
import 'danmaku_settings_panel.dart';
import 'danmaku_waveform.dart';
import 'dock_volume_control.dart';
import 'filmstrip_preview.dart';
import 'player_dock_interaction.dart';
import 'play_pause_dock_button.dart';
import 'player_feedback.dart';
import 'popup_scroll_barrier.dart';
import 'subtitle_menu_panel.dart';

export 'bili_motion.dart' show kCurveM3, kCurveSpring;

enum DockPopoverType { danmaku, speed, quality, subtitle, shader, playbackSettings }

const _popoverGroup = 'player_dock_popover';

/// Critically damped dock spring (zeta ~= 1.00): no bounce, immediate pickup,
/// and a real velocity hand-off when a target reverses mid-flight.
const _dockSpring = SpringDescription(
  mass: 1.0,
  stiffness: 360.0,
  damping: 38.0,
);

void _springTo(AnimationController controller, double target) {
  if ((controller.value - target).abs() < 0.001 &&
      controller.velocity.abs() < 0.001) {
    controller.value = target;
    return;
  }
  controller.animateWith(
    SpringSimulation(
      _dockSpring,
      controller.value,
      target,
      controller.velocity,
    ),
  );
}

/// Shared matte dock surface used by both the VOD and live player docks.
///
/// Keeps the same deep rounded shell (shadow, 1px inner border, vertical
/// gradient and top highlight) so progress rows and control rows always live
/// inside one physical surface instead of floating as separate bars.
class PlayerDockSurface extends StatelessWidget {
  const PlayerDockSurface({
    super.key,
    this.surfaceKey,
    required this.child,
    this.horizontalPadding = 12,
    this.topPadding = 6,
    this.bottomPadding = 8,
    this.borderRadius = 16,
  });

  final Key? surfaceKey;
  final Widget child;
  final double horizontalPadding;
  final double topPadding;
  final double bottomPadding;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(borderRadius);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.45),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Container(
        key: surfaceKey,
        foregroundDecoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.11),
            width: 1,
            strokeAlign: BorderSide.strokeAlignInside,
          ),
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: Stack(
            children: [
              const Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0xD81D1D24), Color(0xE8141419)],
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  child: Container(
                    height: 1,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          Colors.white.withValues(alpha: 0),
                          Colors.white.withValues(alpha: 0.20),
                          Colors.white.withValues(alpha: 0),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  horizontalPadding,
                  topPadding,
                  horizontalPadding,
                  bottomPadding,
                ),
                child: child,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class StealthProgressBar extends StatefulWidget {
  /// Height reserved above the pointer target when a danmaku waveform is
  /// actually rendered.
  static const double waveHeight = 36;

  /// Compact height with no waveform data: the height is only the pointer
  /// target, with zero waveform placeholder.
  static const double compactHeight = 16;

  static const double waveHitHeight = 20;
  static const double compactHitHeight = 16;

  static double heightFor({required bool hasWave}) =>
      hasWave ? waveHeight : compactHeight;

  final double progress;
  final ValueChanged<double> onSeek;
  final ValueChanged<bool>? onDragStateChanged;
  final List<Duration> danmakuTimes;
  final Duration duration;
  final ValueChanged<double>? onHoverFraction;
  final ValueChanged<bool>? onHoverStateChanged;

  const StealthProgressBar({
    super.key,
    required this.progress,
    required this.onSeek,
    this.onDragStateChanged,
    this.danmakuTimes = const [],
    this.duration = Duration.zero,
    this.onHoverFraction,
    this.onHoverStateChanged,
  });

  @override
  State<StealthProgressBar> createState() => _StealthProgressBarState();
}

class _StealthProgressBarState extends State<StealthProgressBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _hoverCtrl;

  @override
  void initState() {
    super.initState();
    _hoverCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
      reverseDuration: const Duration(milliseconds: 180),
    );
  }

  @override
  void dispose() {
    _hoverCtrl.dispose();
    super.dispose();
  }

  void _handleInteract(Offset localPosition, double width) {
    if (width <= 0) return;
    widget.onSeek((localPosition.dx / width).clamp(0.0, 1.0));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final double maxW = constraints.maxWidth;
        final double pct = widget.progress.clamp(0.0, 1.0);
        final bool hasWave =
            widget.danmakuTimes.isNotEmpty && widget.duration > Duration.zero;
        final double hitHeight = hasWave
            ? StealthProgressBar.waveHitHeight
            : StealthProgressBar.compactHitHeight;
        return SizedBox(
          height: StealthProgressBar.heightFor(hasWave: hasWave),
          width: double.infinity,
          child: AnimatedBuilder(
            animation: _hoverCtrl,
            builder: (context, _) {
              final double tM3 = kCurveM3.transform(_hoverCtrl.value);
              final double tSpring = kCurveSpring.transform(_hoverCtrl.value);
              final double trackH =
                  lerpDouble(3.0, hasWave ? 5.0 : 4.2, tM3)!;
              final double thumbScale = lerpDouble(
                0.0,
                1.0,
                tSpring,
              )!.clamp(0.0, 1.0);
              final double waveH = lerpDouble(14.0, 20.0, tM3)!;
              final double waveOpacity = lerpDouble(0.35, 0.82, tM3)!;
              return Stack(
                clipBehavior: Clip.none,
                children: [
                  // The waveform only exists when data is available; without
                  // it the compact bar is just the pointer target and reserves
                  // zero waveform placeholder.
                  if (hasWave)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: StealthProgressBar.waveHitHeight,
                      height: waveH,
                      child: IgnorePointer(
                        child: Opacity(
                          opacity: waveOpacity,
                          child: DanmakuWaveform(
                            times: widget.danmakuTimes,
                            duration: widget.duration,
                            progress: pct,
                            color: cs.primary,
                          ),
                        ),
                      ),
                    ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: hitHeight,
                    child: MouseRegion(
                      key: const Key('player-progress-hit-area'),
                      cursor: SystemMouseCursors.click,
                      onEnter: (_) {
                        _hoverCtrl.forward();
                        widget.onHoverStateChanged?.call(true);
                      },
                      onExit: (_) {
                        _hoverCtrl.reverse();
                        widget.onHoverStateChanged?.call(false);
                      },
                      onHover: (event) {
                        if (maxW > 0) {
                          widget.onHoverFraction?.call(
                            (event.localPosition.dx / maxW).clamp(0.0, 1.0),
                          );
                        }
                      },
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapDown: (d) =>
                            _handleInteract(d.localPosition, maxW),
                        onHorizontalDragStart: (_) =>
                            widget.onDragStateChanged?.call(true),
                        onHorizontalDragUpdate: (d) =>
                            _handleInteract(d.localPosition, maxW),
                        onHorizontalDragEnd: (_) =>
                            widget.onDragStateChanged?.call(false),
                        onHorizontalDragCancel: () =>
                            widget.onDragStateChanged?.call(false),
                        child: SizedBox(
                          height: hitHeight,
                          width: double.infinity,
                          child: Stack(
                            alignment: Alignment.centerLeft,
                            clipBehavior: Clip.none,
                            children: [
                              Positioned(
                                left: 0,
                                right: 0,
                                top: (hitHeight - trackH) / 2,
                                height: trackH,
                                child: Container(
                                  key: const Key('player-progress-track'),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(
                                      alpha: lerpDouble(0.22, 0.32, tM3)!,
                                    ),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                ),
                              ),
                              Positioned(
                                left: 0,
                                width: maxW * pct,
                                top: (hitHeight - trackH) / 2,
                                height: trackH,
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: cs.primary,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                ),
                              ),
                              if (_hoverCtrl.value > 0.01)
                                Positioned(
                                  left: (maxW * pct - 6.0).clamp(
                                    0.0,
                                    math.max(0.0, maxW - 12.0),
                                  ),
                                  top: (hitHeight - 12) / 2,
                                  child: Transform.scale(
                                    scale: thumbScale,
                                    child: Container(
                                      width: 12,
                                      height: 12,
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        shape: BoxShape.circle,
                                        boxShadow: [
                                          BoxShadow(
                                            color: cs.primary,
                                            spreadRadius: 3.0,
                                          ),
                                          BoxShadow(
                                            color: Colors.black.withValues(
                                              alpha: 0.5,
                                            ),
                                            blurRadius: 6.0,
                                            offset: const Offset(0, 2),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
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
}

class DockCollapseSlot extends StatelessWidget {
  const DockCollapseSlot({
    super.key,
    required this.layout,
    required this.child,
  });

  final Animation<double> layout;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: layout,
      builder: (context, child) {
        final t = (1 - layout.value).clamp(0.0, 1.0);
        return ClipRect(
          child: Align(
            alignment: Alignment.centerRight,
            widthFactor: t,
            child: Opacity(
              opacity: (1.0 - layout.value * 1.4).clamp(0.0, 1.0),
              child: IgnorePointer(ignoring: t < 0.5, child: child),
            ),
          ),
        );
      },
      child: child,
    );
  }
}

class _DockPlayPauseButton extends StatefulWidget {
  const _DockPlayPauseButton({
    super.key,
    required this.session,
    required this.onTap,
  });

  final PlayerSession session;
  final VoidCallback onTap;

  @override
  State<_DockPlayPauseButton> createState() => _DockPlayPauseButtonState();
}

class _DockPlayPauseButtonState extends State<_DockPlayPauseButton> {
  StreamSubscription<bool>? _playingSub;
  bool _playing = false;

  @override
  void initState() {
    super.initState();
    _playing = widget.session.mpvPlayer?.state.playing ?? widget.session.playing;
    _bindStream();
  }

  void _bindStream() {
    _playingSub?.cancel();
    _playingSub = widget.session.mpvPlayer?.stream.playing.listen((playing) {
      if (!mounted) return;
      _syncPlaying(playing);
    });
  }

  void _syncPlaying(bool playing) {
    if (_playing == playing) return;
    setState(() => _playing = playing);
  }

  @override
  void didUpdateWidget(covariant _DockPlayPauseButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session ||
        oldWidget.session.mpvPlayer != widget.session.mpvPlayer) {
      _bindStream();
    }
    final next = widget.session.mpvPlayer?.state.playing ?? widget.session.playing;
    _syncPlaying(next);
  }

  @override
  void dispose() {
    _playingSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PlayPauseDockButton(
      playing: _playing,
      onTap: widget.onTap,
      glyphKey: const Key('player-play-glyph'),
    );
  }
}

class DockIconButton extends StatefulWidget {
  final IconData icon;
  final Widget? iconWidget;
  final double iconSize;
  final Color? iconColor;
  final String? tooltip;
  final VoidCallback onTap;

  const DockIconButton({
    super.key,
    required this.icon,
    this.iconWidget,
    this.iconSize = 20.0,
    this.iconColor,
    this.tooltip,
    required this.onTap,
  });

  @override
  State<DockIconButton> createState() => _DockIconButtonState();
}

class _DockIconButtonState extends State<DockIconButton> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    // Press and hover fade the state layer without scaling so dock buttons
    // never shift their hit edges or jitter during icon transitions.
    final double bgAlpha = _pressed ? 0.18 : (_hovered ? 0.10 : 0.0);
    final button = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() {
        _hovered = false;
        _pressed = false;
      }),
      child: GestureDetector(
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) {
          setState(() => _pressed = false);
          widget.onTap();
        },
        onTapCancel: () => setState(() => _pressed = false),
        child: AnimatedContainer(
          duration: kMicroMotion,
          curve: kCurveM3,
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: bgAlpha),
            borderRadius: BorderRadius.circular(9.0),
          ),
          alignment: Alignment.center,
          child:
              widget.iconWidget ??
              Icon(
                widget.icon,
                size: widget.iconSize,
                color:
                    widget.iconColor ??
                    Colors.white.withValues(alpha: _hovered ? 1.0 : 0.90),
              ),
        ),
      ),
    );
    final tooltip = widget.tooltip;
    if (tooltip == null) return button;
    return Tooltip(
      message: tooltip,
      preferBelow: false,
      verticalOffset: 20,
      child: button,
    );
  }
}

class FloatingGlassPlayerDock extends StatefulWidget {
  final PlayerSession session;
  final GlobalKey? playerBoxKey;
  final bool isFullscreen;
  final bool controlsVisible;
  final VoidCallback? onToggleFullscreen;
  final VoidCallback? onTogglePlayback;
  final ValueChanged<int>? onStepFrame;
  final VoidCallback? onStartPip;
  final PlayerFeedbackCallback? onFeedback;
  final PlayerDockInteraction? interaction;
  final LocalAsrController? localAsrController;
  final LocalAsrPluginManager? localAsrPluginManager;
  final int localAsrThreads;

  const FloatingGlassPlayerDock({
    super.key,
    required this.session,
    this.playerBoxKey,
    this.isFullscreen = false,
    this.controlsVisible = true,
    this.onToggleFullscreen,
    this.onTogglePlayback,
    this.onStepFrame,
    this.onStartPip,
    this.onFeedback,
    this.interaction,
    this.localAsrController,
    this.localAsrPluginManager,
    this.localAsrThreads = 2,
  });

  @override
  State<FloatingGlassPlayerDock> createState() =>
      _FloatingGlassPlayerDockState();
}

class _DockPopoverHost extends StatelessWidget {
  const _DockPopoverHost({
    required this.type,
    required this.active,
    required this.controller,
    required this.playerBoxKey,
    required this.dockKey,
    required this.triggerKey,
    required this.width,
    required this.onClose,
    required this.bodyBuilder,
  });

  final DockPopoverType? type;
  final bool active;
  final AnimationController controller;
  final GlobalKey playerBoxKey;
  final GlobalKey dockKey;
  final GlobalKey? triggerKey;
  final double width;
  final VoidCallback onClose;
  final Widget Function(DockPopoverType type) bodyBuilder;

  @override
  Widget build(BuildContext context) {
    final rendered = type;
    if (rendered == null) return const SizedBox.shrink();
    final child = KeyedSubtree(
      key: ValueKey(rendered),
      child: PopupScrollBarrier(child: bodyBuilder(rendered)),
    );
    final playerBox =
        playerBoxKey.currentContext?.findRenderObject() as RenderBox?;
    final dockBox = dockKey.currentContext?.findRenderObject() as RenderBox?;
    if (playerBox == null ||
        dockBox == null ||
        !playerBox.hasSize ||
        !dockBox.hasSize) {
      return const SizedBox.shrink();
    }
    final playerSize = playerBox.size;
    final dockOffset = dockBox.localToGlobal(Offset.zero, ancestor: playerBox);
    final dockTop = dockOffset.dy;
    final dockLeft = dockOffset.dx;
    final dockRight = dockLeft + dockBox.size.width;
    final triggerBox =
        triggerKey?.currentContext?.findRenderObject() as RenderBox?;
    final double buttonLeft;
    final double buttonCenterX;
    if (triggerBox != null && triggerBox.hasSize) {
      final buttonOffset = triggerBox.localToGlobal(
        Offset.zero,
        ancestor: playerBox,
      );
      buttonLeft = buttonOffset.dx;
      buttonCenterX = buttonOffset.dx + triggerBox.size.width / 2;
    } else {
      buttonLeft = dockLeft;
      buttonCenterX = dockLeft + dockBox.size.width / 2;
    }
    final viewportMax = math.max(12.0, playerSize.width - width - 12.0);
    final dockMaxLeft = math.max(dockLeft, dockRight - width);
    final double left;
    if (rendered == DockPopoverType.shader ||
        rendered == DockPopoverType.playbackSettings) {
      left = dockMaxLeft.clamp(12.0, viewportMax);
    } else if (rendered == DockPopoverType.danmaku) {
      left = buttonLeft.clamp(
        math.max(12.0, dockLeft),
        math.min(viewportMax, dockMaxLeft),
      );
    } else {
      left = (buttonCenterX - width / 2).clamp(
        math.max(12.0, dockLeft),
        math.min(viewportMax, dockMaxLeft),
      );
    }
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final snappedLeft = snapPopoverCoordinate(left, dpr);
    final snappedBottom = snapPopoverCoordinate(
      (playerSize.height - dockTop) + 6.0,
      dpr,
    );
    final opacity = controller.drive(
      CurveTween(curve: kMattePopoverEnterCurve),
    );
    return Positioned(
      left: snappedLeft,
      width: width,
      bottom: snappedBottom,
      child: TapRegion(
        groupId: _popoverGroup,
        onTapOutside: (_) => onClose(),
        child: IgnorePointer(
          ignoring: !active,
          child: MattePopoverFade(
            animation: opacity,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: math.max(120.0, dockTop - 20.0),
              ),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

class _FloatingGlassPlayerDockState extends State<FloatingGlassPlayerDock>
    with TickerProviderStateMixin {
  DockPopoverType? _activePopover;
  DockPopoverType? _renderedPopover;
  bool _danmakuFocused = false;
  final ValueNotifier<double?> _hoverProgress = ValueNotifier<double?>(null);
  final ValueNotifier<bool> _showProgressPreview = ValueNotifier<bool>(false);
  double? _lastPlayerWidth;
  double? _lastPlayerHeight;
  bool? _lastNarrow;

  final _fallbackPlayerBoxKey = GlobalKey();
  final _dockKey = GlobalKey();
  final _danmakuBtnKey = GlobalKey();
  final _speedBtnKey = GlobalKey();
  final _qualityBtnKey = GlobalKey();
  final _subtitleBtnKey = GlobalKey();
  final _shaderBtnKey = GlobalKey();
  final _settingsBtnKey = GlobalKey();

  late final AnimationController _secondarySpring;
  late final AnimationController _popoverCtrl;

  @override
  void initState() {
    super.initState();
    _secondarySpring = AnimationController.unbounded(vsync: this, value: 1.0);
    _popoverCtrl = AnimationController(
      vsync: this,
      duration: kMattePopoverEnterDuration,
      reverseDuration: kMattePopoverExitDuration,
    )..addStatusListener(_onPopoverStatus);
    widget.interaction?.closePopoverCallback = closePopover;
  }

  @override
  void didUpdateWidget(covariant FloatingGlassPlayerDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.interaction != widget.interaction) {
      oldWidget.interaction?.closePopoverCallback = null;
      widget.interaction?.closePopoverCallback = closePopover;
    }
    if (oldWidget.isFullscreen != widget.isFullscreen &&
        _activePopover != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) closePopover();
      });
    }
  }

  @override
  void dispose() {
    widget.interaction?.closePopoverCallback = null;
    _hoverProgress.dispose();
    _showProgressPreview.dispose();
    _popoverCtrl.dispose();
    _secondarySpring.dispose();
    super.dispose();
  }

  void _onPopoverStatus(AnimationStatus status) {
    if (status != AnimationStatus.dismissed || _activePopover != null) return;
    if (_renderedPopover == null) return;
    setState(() => _renderedPopover = null);
    widget.interaction?.setPopoverOpen(false);
  }

  GlobalKey _keyFor(DockPopoverType type) => switch (type) {
    DockPopoverType.danmaku => _danmakuBtnKey,
    DockPopoverType.speed => _speedBtnKey,
    DockPopoverType.quality => _qualityBtnKey,
    DockPopoverType.subtitle => _subtitleBtnKey,
    DockPopoverType.shader => _shaderBtnKey,
    DockPopoverType.playbackSettings => _settingsBtnKey,
  };

  double _widthFor(DockPopoverType type) => switch (type) {
    DockPopoverType.danmaku => 340,
    DockPopoverType.speed => 116,
    DockPopoverType.quality => 196,
    DockPopoverType.subtitle => 288,
    DockPopoverType.shader => _ShaderMenuPanel.menuWidth,
    DockPopoverType.playbackSettings => 256,
  };

  void openPopover(DockPopoverType type) {
    if (_activePopover == type) {
      closePopover();
      return;
    }
    setState(() {
      _activePopover = type;
      _renderedPopover = type;
    });
    widget.interaction?.setPopoverOpen(true);
    _popoverCtrl.forward(from: 0);
  }

  void closePopover() {
    if (_activePopover == null) return;
    setState(() => _activePopover = null);
    _popoverCtrl.reverse();
  }

  void _setDanmakuFocused(bool focused) {
    if (_danmakuFocused == focused) return;
    if (focused) closePopover();
    setState(() => _danmakuFocused = focused);
    widget.interaction?.setDanmakuFocused(focused);
    _syncDockSprings(isNarrow: _lastNarrow ?? false);
  }

  /// Keeps the secondary rail stable on narrow docks while the danmaku editor
  /// is focused; volume no longer changes any horizontal dock width.
  void _syncDockSprings({required bool isNarrow}) {
    final showSecondary = !isNarrow || !_danmakuFocused;
    _springTo(_secondarySpring, showSecondary ? 1.0 : 0.0);
  }

  Future<void> _toggleVolume() async {
    await widget.session.toggleMute();
  }

  void _playNext() {
    final session = widget.session;
    final pages = session.video?.pages ?? const [];
    if (pages.length < 2) return;
    final current = session.currentPage;
    var index = current == null
        ? 0
        : pages.indexWhere((page) => page.cid == current.cid);
    if (index < 0 || index >= pages.length - 1) return;
    session.selectPage(pages[index + 1]);
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final effective = ShaderService.resolveProfile(
      session.shaderProfile,
      session.video?.tid ?? 0,
    );
    final shaderActive = effective != UpscaleProfile.off;
    final shaderLabel = effective.label;

    return LayoutBuilder(
      builder: (context, constraints) {
        final playerW = constraints.maxWidth;
        final playerH = constraints.maxHeight;
        if ((_lastPlayerWidth != null && _lastPlayerWidth != playerW ||
                _lastPlayerHeight != null && _lastPlayerHeight != playerH) &&
            _activePopover != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) closePopover();
          });
        }
        _lastPlayerWidth = playerW;
        _lastPlayerHeight = playerH;
        final isNarrow = playerW <= 1080;
        if (_lastNarrow != isNarrow) {
          _lastNarrow = isNarrow;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _syncDockSprings(isNarrow: isNarrow);
          });
        }
        final hideMd = playerW <= 720;
        final hideSm = playerW <= 580;
        final hideXs = playerW <= 440;
        final dockMargin = hideSm ? 8.0 : 12.0;
        final dockPadH = hideSm ? 8.0 : 12.0;
        final danmakuTimes = session.visibleDanmakuTimes;
        final progressHeight = StealthProgressBar.heightFor(
          hasWave:
              danmakuTimes.isNotEmpty && session.duration > Duration.zero,
        );
        final previewBottom =
            dockMargin +
            86.0 -
            (StealthProgressBar.waveHeight - progressHeight);
        final listenPosition =
            widget.controlsVisible ||
            _showProgressPreview.value ||
            _activePopover != null;

        return Stack(
          key: _fallbackPlayerBoxKey,
          alignment: Alignment.bottomCenter,
          clipBehavior: Clip.none,
          children: [
            MouseRegion(
              onEnter: (_) => widget.interaction?.setHovering(true),
              onExit: (_) => widget.interaction?.setHovering(false),
              child: RepaintBoundary(
                child: KeyedSubtree(
                  key: const Key('player-dock'),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      dockMargin,
                      0,
                      dockMargin,
                      dockMargin,
                    ),
                    child: PlayerDockSurface(
                      surfaceKey: _dockKey,
                      horizontalPadding: dockPadH,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          RepaintBoundary(
                            child: listenPosition
                                ? ValueListenableBuilder<Duration>(
                                    valueListenable:
                                        session.positionNotifier,
                                    builder: (context, position, _) =>
                                        _buildProgressBar(
                                          session,
                                          position,
                                          danmakuTimes,
                                        ),
                                  )
                                : _buildProgressBar(
                                    session,
                                    session.position,
                                    danmakuTimes,
                                  ),
                          ),
                          const SizedBox(height: 4),
                          _DockControls(
                            session: session,
                            shaderLabel: shaderLabel,
                            shaderActive: shaderActive,
                            playerWidth: playerW,
                            hideMd: hideMd,
                            hideSm: hideSm,
                            hideXs: hideXs,
                            activePopover: _activePopover,
                            isFullscreen: widget.isFullscreen,
                            onToggleFullscreen: widget.onToggleFullscreen,
                            onOpenPopover: openPopover,
                            danmakuBtnKey: _danmakuBtnKey,
                            speedBtnKey: _speedBtnKey,
                            qualityBtnKey: _qualityBtnKey,
                            subtitleBtnKey: _subtitleBtnKey,
                            shaderBtnKey: _shaderBtnKey,
                            settingsBtnKey: _settingsBtnKey,
                            onToggleVolume: _toggleVolume,
                            onNext: _playNext,
                            onTogglePlayback:
                                widget.onTogglePlayback ?? session.togglePlay,
                            onStepFrame: widget.onStepFrame,
                            onStartPip: widget.onStartPip,
                            onFeedback: widget.onFeedback,
                            secondarySpring: _secondarySpring,
                            dockSurfaceKey: _dockKey,
                            interaction: widget.interaction,
                            localAsrController: widget.localAsrController,
                            onInputFocusChanged: _setDanmakuFocused,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            ValueListenableBuilder<bool>(
              valueListenable: _showProgressPreview,
              builder: (context, showPreview, _) {
                if (!showPreview) return const SizedBox.shrink();
                return ValueListenableBuilder<double?>(
                  valueListenable: _hoverProgress,
                  builder: (context, hoverFraction, _) {
                    if (hoverFraction == null || playerW < 336) {
                      return const SizedBox.shrink();
                    }
                    final hoverTime = Duration(
                      milliseconds:
                          (session.duration.inMilliseconds * hoverFraction)
                              .round(),
                    );
                    final highEnergy =
                        danmakuDensityAt(
                          danmakuTimes,
                          session.duration,
                          hoverTime,
                        ) >=
                        12;
                    return Positioned(
                      left: (hoverFraction * playerW - 82).clamp(
                        86.0,
                        math.max(86.0, playerW - 250.0),
                      ),
                      bottom: previewBottom,
                      child: FilmstripPreview(
                        frame: session.videoShot?.frameAt(hoverTime),
                        timeText: _formatTime(hoverTime),
                        title:
                            session.currentPage?.part.trim().isNotEmpty == true
                            ? session.currentPage!.part
                            : session.video?.title ?? '',
                        highEnergy: highEnergy,
                      ),
                    );
                  },
                );
              },
            ),
            _DockPopoverHost(
              type: _renderedPopover,
              active: _activePopover == _renderedPopover,
              controller: _popoverCtrl,
              playerBoxKey: widget.playerBoxKey ?? _fallbackPlayerBoxKey,
              dockKey: _dockKey,
              triggerKey: _renderedPopover == null
                  ? null
                  : _keyFor(_renderedPopover!),
              width: _renderedPopover == null
                  ? 0
                  : _widthFor(_renderedPopover!),
              onClose: closePopover,
              bodyBuilder: (type) => switch (type) {
                DockPopoverType.danmaku => DanmakuSettingsPanel(
                  session: session,
                  maxWidth: 340,
                  onClose: closePopover,
                ),
                DockPopoverType.speed => _SpeedMenuPanel(
                  session: session,
                  onClose: closePopover,
                  onFeedback: widget.onFeedback,
                ),
                DockPopoverType.quality => _QualityMenuPanel(
                  session: session,
                  onClose: closePopover,
                  onFeedback: widget.onFeedback,
                ),
                DockPopoverType.subtitle => SubtitleMenuPanel(
                  videoSession: session,
                  localAsr: widget.localAsrController,
                  pluginManager: widget.localAsrPluginManager,
                  owner: session,
                  threads: widget.localAsrThreads,
                  playbackPaused: () => !session.playing,
                  playbackSilenced: () =>
                      session.muted || session.volume <= 0,
                  onClose: closePopover,
                  onFeedback: widget.onFeedback,
                ),
                DockPopoverType.shader => _ShaderMenuPanel(
                  session: session,
                  onFeedback: widget.onFeedback,
                ),
                DockPopoverType.playbackSettings => _PlaybackSettingsPanel(
                  session: session,
                  onClose: closePopover,
                ),
              },
            ),
          ],
        );
      },
    );
  }

  Widget _buildProgressBar(
    PlayerSession session,
    Duration position,
    List<Duration> danmakuTimes,
  ) {
    final total = session.duration.inMilliseconds;
    return StealthProgressBar(
      progress: total <= 0
          ? 0
          : (position.inMilliseconds / total).clamp(0.0, 1.0),
      danmakuTimes: danmakuTimes,
      duration: session.duration,
      onHoverFraction: (value) => _hoverProgress.value = value,
      onHoverStateChanged: (value) {
        _showProgressPreview.value = value;
        if (!value) _hoverProgress.value = null;
      },
      onSeek: (value) => session.seek(
        Duration(
          milliseconds: (session.duration.inMilliseconds * value).round(),
        ),
      ),
      onDragStateChanged: widget.interaction?.setDragging,
    );
  }
}

class _DockControls extends StatelessWidget {
  const _DockControls({
    required this.session,
    required this.shaderLabel,
    required this.shaderActive,
    required this.playerWidth,
    required this.hideMd,
    required this.hideSm,
    required this.hideXs,
    required this.activePopover,
    required this.isFullscreen,
    required this.onToggleFullscreen,
    required this.onOpenPopover,
    required this.danmakuBtnKey,
    required this.speedBtnKey,
    required this.qualityBtnKey,
    required this.subtitleBtnKey,
    required this.shaderBtnKey,
    required this.settingsBtnKey,
    required this.onToggleVolume,
    required this.onNext,
    required this.onTogglePlayback,
    required this.onStepFrame,
    required this.onStartPip,
    required this.onFeedback,
    required this.secondarySpring,
    required this.dockSurfaceKey,
    required this.onInputFocusChanged,
    this.interaction,
    this.localAsrController,
  });

  final PlayerSession session;
  final String shaderLabel;
  final bool shaderActive;
  final double playerWidth;
  final bool hideMd;
  final bool hideSm;
  final bool hideXs;
  final DockPopoverType? activePopover;
  final bool isFullscreen;
  final VoidCallback? onToggleFullscreen;
  final ValueChanged<DockPopoverType> onOpenPopover;
  final GlobalKey danmakuBtnKey;
  final GlobalKey speedBtnKey;
  final GlobalKey qualityBtnKey;
  final GlobalKey subtitleBtnKey;
  final GlobalKey shaderBtnKey;
  final GlobalKey settingsBtnKey;
  final VoidCallback onToggleVolume;
  final VoidCallback onNext;
  final VoidCallback onTogglePlayback;
  final ValueChanged<int>? onStepFrame;
  final VoidCallback? onStartPip;
  final PlayerFeedbackCallback? onFeedback;
  final Animation<double> secondarySpring;
  final GlobalKey dockSurfaceKey;
  final ValueChanged<bool> onInputFocusChanged;
  final PlayerDockInteraction? interaction;
  final LocalAsrController? localAsrController;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    final left = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _DockPlayPauseButton(
          key: const Key('player-play-toggle'),
          session: session,
          onTap: onTogglePlayback,
        ),
        if (!hideSm)
          DockIconButton(
            key: const Key('player-next'),
            icon: Icons.skip_next_rounded,
            iconSize: 19,
            tooltip: '下一个视频',
            onTap: onNext,
          ),
        DockVolumeControl(
          key: const Key('player-volume-control'),
          buttonKey: const Key('player-volume'),
          dockSurfaceKey: dockSurfaceKey,
          listenable: session,
          readVolume: () => session.volume,
          onVolumeChanged: (value, immediate) =>
              session.setVolume(value, immediate: immediate),
          onToggleMute: onToggleVolume,
          onExpandedChanged: (expanded) =>
              interaction?.setVolumeExpanded(expanded),
        ),
        const SizedBox(width: 10),
        if (!hideXs) ...[
          const SizedBox(width: 10),
          _DockTimeText(session: session, playerWidth: playerWidth),
        ],
      ],
    );

    final secondaryCount =
        (onStepFrame != null ? 2 : 0) +
        (onStartPip != null && !isFullscreen ? 1 : 0);
    final right = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if ((playerWidth >= 780 || isFullscreen) && secondaryCount > 0)
          _DockSpringSlot(
            spring: secondarySpring,
            maxWidth: 32.0 * secondaryCount,
            height: 32,
            alignment: Alignment.centerRight,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (onStepFrame != null) ...[
                  DockIconButton(
                    key: const Key('player-prev-frame'),
                    icon: Icons.skip_previous_rounded,
                    iconWidget: const FrameStepGlyph(direction: -1, size: 20),
                    tooltip: '上一帧 (,)',
                    onTap: () => onStepFrame!(-1),
                  ),
                  DockIconButton(
                    key: const Key('player-next-frame'),
                    icon: Icons.skip_next_rounded,
                    iconWidget: const FrameStepGlyph(direction: 1, size: 20),
                    tooltip: '下一帧 (.)',
                    onTap: () => onStepFrame!(1),
                  ),
                ],
                if (onStartPip != null && !isFullscreen)
                  DockIconButton(
                    key: const Key('player-pip'),
                    icon: Icons.picture_in_picture_alt_rounded,
                    iconSize: 18,
                    tooltip: '小窗画中画',
                    onTap: onStartPip!,
                  ),
              ],
            ),
          ),
        if (!hideSm)
          _PopoverTrigger(
            anchorKey: speedBtnKey,
            child: ValueListenableBuilder<double>(
              valueListenable: session.rateNotifier,
              builder: (context, rate, _) => _DockMenuTextButton(
                key: const Key('player-speed'),
                label: _formatRate(rate),
                tooltip: '\u64ad\u653e\u901f\u5ea6',
                onTap: () => onOpenPopover(DockPopoverType.speed),
              ),
            ),
          ),
        if (!hideSm)
          _PopoverTrigger(
            anchorKey: qualityBtnKey,
            child: _DockMenuTextButton(
              key: const Key('player-quality'),
              label: session.qualityLabel,
              tooltip: '\u5207\u6362\u6e05\u6670\u5ea6',
              // The control bar shows pure quality text; membership badges are
              // reserved for the quality popover rows below.
              onTap: () => onOpenPopover(DockPopoverType.quality),
            ),
          ),
        // Keep the subtitle button in the same medium-width tier as the
        // playback settings button; showing it at >580px squeezed the danmaku
        // input below its 90px visibility threshold at 657px dock widths.
        if (!hideMd)
          ListenableBuilder(
            listenable: Listenable.merge([
              session.subtitles,
              ?localAsrController,
            ]),
            builder: (context, _) {
              final localActive =
                  localAsrController?.isOwnerSelected(session) ?? false;
              final subActive =
                  session.subtitles.hasActiveTrack || localActive;
              return _PopoverTrigger(
                anchorKey: subtitleBtnKey,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    DockIconButton(
                      key: const Key('player-subtitle'),
                      icon: subActive
                          ? Icons.closed_caption_rounded
                          : Icons.closed_caption_off_rounded,
                      iconSize: 18,
                      iconColor: subActive ? cs.primary : Colors.white70,
                      tooltip: '字幕',
                      onTap: () => onOpenPopover(DockPopoverType.subtitle),
                    ),
                    if (subActive)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: IgnorePointer(
                          child: Container(
                            width: 5,
                            height: 5,
                            decoration: BoxDecoration(
                              color: cs.primary,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        _PopoverTrigger(
          anchorKey: shaderBtnKey,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              DockIconButton(
                key: const Key('player-shader'),
                icon: Icons.hd_rounded,
                iconSize: 18,
                iconColor: shaderActive ? cs.primary : Colors.white70,
                tooltip: shaderActive
                    ? '\u753b\u8d28\u589e\u5f3a:  \u5df2\u5f00\u542f'
                    : '\u753b\u8d28\u589e\u5f3a: \u5df2\u5173\u95ed',
                onTap: () => onOpenPopover(DockPopoverType.shader),
              ),
              if (shaderActive)
                Positioned(
                  top: 6,
                  right: 6,
                  child: IgnorePointer(
                    child: Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: cs.primary,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (!hideMd)
          _PopoverTrigger(
            anchorKey: settingsBtnKey,
            child: DockIconButton(
              key: const Key('player-settings'),
              icon: Icons.settings_outlined,
              iconSize: 18,
              tooltip: '播放设置',
              onTap: () => onOpenPopover(DockPopoverType.playbackSettings),
            ),
          ),
        if (onToggleFullscreen != null)
          DockIconButton(
            key: const Key('player-fullscreen'),
            icon: isFullscreen
                ? Icons.fullscreen_exit_rounded
                : Icons.fullscreen_rounded,
            iconSize: 19,
            tooltip: isFullscreen ? '退出全屏' : '全屏',
            onTap: onToggleFullscreen!,
          ),
      ],
    );
    return Row(
      children: [
        KeyedSubtree(key: const Key('dock-left'), child: left),
        const SizedBox(width: 8),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final capsuleMax = isFullscreen ? 560.0 : 460.0;
              // 5px border-inclusive horizontal padding on both sides, the
              // 42px toggle, the 4px gap and the 26px tune button. The inline
              // style button sits inside this input area and is absorbed by
              // its Expanded text field.
              final maxInputWidth = math.max(
                0.0,
                math.min(constraints.maxWidth, capsuleMax) - 82.0,
              );
              return Align(
                alignment: Alignment.centerLeft,
                child: AnchoredDanmakuBar(
                  key: const ValueKey('danmaku_bar_shell'),
                  session: session,
                  maxInputWidth: maxInputWidth,
                  allowInput: !hideXs && session.danmakuVisible,
                  settingsOpen: activePopover == DockPopoverType.danmaku,
                  settingsKey: danmakuBtnKey,
                  onToggle: session.toggleDanmaku,
                  onOpenSettings: () => onOpenPopover(DockPopoverType.danmaku),
                  onInputFocusChanged: onInputFocusChanged,
                ),
              );
            },
          ),
        ),
        const SizedBox(width: 8),
        KeyedSubtree(key: const Key('dock-right'), child: right),
      ],
    );
  }
}

class _PopoverTrigger extends StatelessWidget {
  const _PopoverTrigger({required this.anchorKey, required this.child});

  final GlobalKey anchorKey;
  final Widget child;

  @override
  Widget build(BuildContext context) => TapRegion(
    groupId: _popoverGroup,
    child: KeyedSubtree(key: anchorKey, child: child),
  );
}

class _DockTimeText extends StatelessWidget {
  const _DockTimeText({required this.session, required this.playerWidth});

  final PlayerSession session;
  final double playerWidth;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Duration>(
      valueListenable: session.positionNotifier,
      builder: (context, position, _) {
        final current = _formatTime(position);
        final text = playerWidth >= 600
            ? '$current / ${_formatTime(session.duration)}'
            : current;
        return Text(
          text,
          key: const Key('player-position'),
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.85),
            fontSize: 11,
            fontFamily: 'Consolas',
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        );
      },
    );
  }
}

class _DockMenuTextButton extends StatefulWidget {
  const _DockMenuTextButton({
    super.key,
    required this.label,
    required this.tooltip,
    required this.onTap,
  });

  final String label;
  final String tooltip;
  final VoidCallback onTap;

  @override
  State<_DockMenuTextButton> createState() => _DockMenuTextButtonState();
}

class _DockMenuTextButtonState extends State<_DockMenuTextButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: widget.tooltip,
    preferBelow: false,
    verticalOffset: 20,
    child: MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          curve: kCurveM3,
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: _hover ? 0.10 : 0),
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

String _formatRate(double rate) => switch (rate) {
  2 => '2.0x',
  1.5 => '1.5x',
  1.25 => '1.25x',
  1 => '1.0x',
  0.75 => '0.75x',
  0.5 => '0.5x',
  _ => 'x',
};

String _formatTime(Duration value) {
  final hours = value.inHours;
  final minutes = value.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
}

class AnchoredDanmakuBar extends StatelessWidget {
  final PlayerSession session;
  final double maxInputWidth;
  final bool allowInput;
  final bool settingsOpen;
  final GlobalKey settingsKey;
  final VoidCallback onToggle;
  final VoidCallback onOpenSettings;
  final ValueChanged<bool> onInputFocusChanged;

  const AnchoredDanmakuBar({
    super.key,
    required this.session,
    required this.maxInputWidth,
    required this.allowInput,
    required this.settingsOpen,
    required this.settingsKey,
    required this.onToggle,
    required this.onOpenSettings,
    required this.onInputFocusChanged,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = session.danmakuVisible;
    return DanmakuInputBar(
      danmakuVisible: enabled,
      allowInput: allowInput,
      inputWidth: maxInputWidth,
      inputEnabled: enabled,
      inputFieldKey: const Key('danmaku-input'),
      hintText: enabled ? '发个友善的弹幕...' : '已关闭弹幕',
      settingsKey: settingsKey,
      settingsOpen: settingsOpen,
      toggleKey: const Key('player-danmaku-toggle'),
      tuneKey: const Key('player-danmaku-settings'),
      revealKey: const Key('danmaku-input-reveal'),
      tapRegionGroupId: _popoverGroup,
      onToggle: onToggle,
      onOpenSettings: onOpenSettings,
      onFocusChanged: onInputFocusChanged,
      onSend: (text) async {
        try {
          await session.sendDanmaku(text);
          if (context.mounted) PiliToast.show(context, '弹幕已发送');
          return true;
        } catch (error) {
          if (context.mounted) {
            final message = error is StateError
                ? error.message
                : error is BiliApiException
                ? error.message
                : '弹幕发送失败，请稍后重试';
            PiliToast.show(context, message);
          }
          return false;
        }
      },
    );
  }
}

class _PopoverCard extends StatelessWidget {
  const _PopoverCard({
    required this.width,
    required this.child,
    this.bordered = true,
    this.backgroundColor,
  });

  final double width;
  final Widget child;
  final bool bordered;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final borderColor = Theme.of(context).brightness == Brightness.dark
        ? Colors.white.withValues(alpha: 0.14)
        : Colors.black.withValues(alpha: 0.12);
    return Container(
      width: width,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: backgroundColor ?? cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.32),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      foregroundDecoration: bordered
          ? BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: borderColor,
                width: 1.5,
                strokeAlign: BorderSide.strokeAlignInside,
              ),
            )
          : null,
      child: Material(
        type: MaterialType.transparency,
        child: Padding(padding: const EdgeInsets.all(6), child: child),
      ),
    );
  }
}

class _DockSpringSlot extends StatelessWidget {
  const _DockSpringSlot({
    required this.spring,
    required this.maxWidth,
    required this.height,
    required this.child,
    this.alignment = Alignment.center,
  });

  final Animation<double> spring;
  final double maxWidth;
  final double height;
  final Alignment alignment;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: spring,
      child: child,
      builder: (context, child) {
        final t = spring.value.clamp(0.0, 1.0);
        final fade = ((t - 0.18) / 0.82).clamp(0.0, 1.0);
        return SizedBox(
          width: maxWidth * t,
          height: height,
          child: ClipRect(
            child: OverflowBox(
              minWidth: maxWidth,
              maxWidth: maxWidth,
              minHeight: height,
              maxHeight: height,
              alignment: alignment,
              child: Opacity(
                opacity: fade,
                child: Transform.scale(
                  scale: 0.94 + 0.06 * t,
                  alignment: alignment,
                  child: IgnorePointer(ignoring: t < 0.5, child: child),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({
    required this.selected,
    required this.onTap,
    required this.child,
  });

  final bool selected;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(8),
    hoverColor: Colors.white.withValues(alpha: 0.10),
    child: Container(
      constraints: const BoxConstraints(minHeight: 34),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: selected
            ? Theme.of(context).colorScheme.secondaryContainer
            : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
      ),
      child: child,
    ),
  );
}

class _SpeedMenuPanel extends StatelessWidget {
  const _SpeedMenuPanel({
    required this.session,
    required this.onClose,
    this.onFeedback,
  });

  final PlayerSession session;
  final VoidCallback onClose;
  final PlayerFeedbackCallback? onFeedback;

  static const _rates = [2.0, 1.5, 1.25, 1.0, 0.75, 0.5];

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return _PopoverCard(
      width: 116,
      child: ValueListenableBuilder<double>(
        valueListenable: session.rateNotifier,
        builder: (context, currentRate, _) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final rate in _rates)
              _MenuRow(
                selected: (currentRate - rate).abs() < 0.001,
                onTap: () {
                  // Close the popover first, then optimistically update the
                  // rate immediately; feedback is deferred so the close
                  // animation starts without competing UI work in the same
                  // pointer event.
                  onClose();
                  unawaited(session.setRate(rate));
                  scheduleMicrotask(() {
                    onFeedback?.call(
                      '${_formatRate(rate)} 倍速',
                      Icons.speed_rounded,
                    );
                  });
                },
                child: Row(
                  children: [
                    Text(
                      _formatRate(rate),
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurface,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const Spacer(),
                    if ((currentRate - rate).abs() < 0.001)
                      Icon(Icons.check_rounded, size: 16, color: cs.primary),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _QualityMenuPanel extends StatelessWidget {
  const _QualityMenuPanel({
    required this.session,
    required this.onClose,
    this.onFeedback,
  });

  final PlayerSession session;
  final VoidCallback onClose;
  final PlayerFeedbackCallback? onFeedback;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final options = session.qualityOptions;
    return _PopoverCard(
      width: 196,
      child: options.isEmpty
          ? Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                '暂无可用清晰度',
                style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
              ),
            )
          : ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final option in options)
                      _MenuRow(
                        selected: option.qn == session.selectedQuality,
                        onTap: () {
                          onClose();
                          session.setQuality(option.qn);
                          onFeedback?.call(
                            '已切换到 ${session.qualityDisplayLabel(option.qn)}',
                            Icons.high_quality_rounded,
                          );
                          PiliToast.show(
                            context,
                            '已切换到 ${session.qualityDisplayLabel(option.qn)}',
                          );
                        },
                        child: Row(
                          children: [
                            Expanded(
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(
                                    child: Text(
                                      session.qualityDisplayLabel(option.qn),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: cs.onSurface,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ),
                                  if (option.qn == 126) ...[
                                    const SizedBox(width: 5),
                                    const BiliVipBadge(
                                      kind: BiliVipBadgeKind.dolby,
                                    ),
                                  ] else if (_vipQuality(option.qn)) ...[
                                    const SizedBox(width: 5),
                                    const BiliVipBadge(),
                                  ],
                                ],
                              ),
                            ),
                            if (option.qn == session.selectedQuality)
                              Padding(
                                padding: const EdgeInsets.only(left: 8),
                                child: Icon(
                                  Icons.check_rounded,
                                  size: 15,
                                  color: cs.primary,
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
    );
  }

  static bool _vipQuality(int qn) =>
      qn >= 112 || const {125, 126, 127}.contains(qn);
}

class _PlaybackSettingsPanel extends StatelessWidget {
  const _PlaybackSettingsPanel({
    required this.session,
    required this.onClose,
  });

  final PlayerSession session;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final dividerColor = dark
        ? Colors.white.withValues(alpha: 0.06)
        : Colors.black.withValues(alpha: 0.06);
    return ValueListenableBuilder<bool>(
      valueListenable: PlayerEngine.audioDynamicsSupportedListenable,
      builder: (context, dynamicsSupported, _) => ListenableBuilder(
        listenable: session,
        builder: (context, _) {
          final gain = session.currentLoudnessGain;
          final normEnabled = session.audioNormalizationEnabled;
          return _PopoverCard(
          width: 256,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 2, 2, 6),
                child: Row(
                  children: [
                    Text(
                      '播放设置',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                    ),
                    const Spacer(),
                    SizedBox(
                      width: 26,
                      height: 26,
                      child: IconButton(
                        tooltip: '关闭',
                        padding: EdgeInsets.zero,
                        iconSize: 15,
                        onPressed: onClose,
                        icon: Icon(
                          Icons.close_rounded,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Container(height: 1, color: dividerColor),
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                child: Row(
                  children: [
                    Icon(
                      Icons.memory_rounded,
                      size: 15,
                      color: cs.onSurfaceVariant,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '硬件解码',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: cs.onSurface,
                            ),
                          ),
                          Text(
                            session.hardwareDecoding ? '优先 GPU 加速' : '仅软件解码',
                            style: TextStyle(
                              fontSize: 10,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    BiliSwitch(
                      key: const Key('dock-hwdec-switch'),
                      width: 36,
                      height: 20,
                      value: session.hardwareDecoding,
                      onChanged: (value) =>
                          unawaited(session.setHardwareDecoding(value)),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                child: Row(
                  children: [
                    Icon(
                      Icons.graphic_eq_rounded,
                      size: 15,
                      color: cs.onSurfaceVariant,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '自动音量均衡',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: cs.onSurface,
                            ),
                          ),
                          Text(
                            gain.statusLabel(
                              enabled: normEnabled,
                              dynamicsSupported: dynamicsSupported,
                              dynamicFilterActive:
                                  session.audioDynamicsFilterActive,
                            ),
                            style: TextStyle(
                              fontSize: 10,
                              color: normEnabled &&
                                      (gain.applied ||
                                          session.audioDynamicsFilterActive)
                                  ? cs.primary
                                  : cs.onSurfaceVariant,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    BiliSwitch(
                      key: const Key('dock-audio-norm-switch'),
                      width: 36,
                      height: 20,
                      value: normEnabled,
                      onChanged: (value) => unawaited(
                        session.updateAudioNormalization(
                          enabled: value,
                          notifyCallback: true,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (normEnabled)
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
                  child: Row(
                    children: [
                      Text(
                        '均衡目标',
                        style: TextStyle(
                          fontSize: 11,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      const Spacer(),
                      BiliSegmentedControl<AudioNormalizationTarget>(
                        values: AudioNormalizationTarget.values,
                        selected: session.audioNormalizationTarget,
                        label: (target) => target.shortLabel,
                        scrollable: false,
                        onSelected: (target) => unawaited(
                          session.updateAudioNormalization(
                            target: target,
                            notifyCallback: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
        },
      ),
    );
  }
}

class _ShaderMenuPanel extends StatelessWidget {
  const _ShaderMenuPanel({required this.session, this.onFeedback});

  final PlayerSession session;
  final PlayerFeedbackCallback? onFeedback;

  static const double menuWidth = 248;

  static const _options = <(UpscaleProfile, String, String?, bool)>[
    (UpscaleProfile.auto, '自动', null, true),
    (UpscaleProfile.anime4k, 'Anime4K', '动漫', false),
    (UpscaleProfile.videoFsr, 'FSR + CAS', '锐化', false),
    (UpscaleProfile.videoCnn, 'FSRCNNX', '通用', false),
    (UpscaleProfile.off, '关闭', null, false),
  ];

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return _PopoverCard(
      width: menuWidth,
      bordered: false,
      backgroundColor: cs.surfaceContainer,
      child: ListenableBuilder(
        listenable: session,
        builder: (context, _) {
          final profile = session.shaderProfile;
          final isOff = profile == UpscaleProfile.off;
          final preferred = session.preferredShaderProfile;
          final showExtension =
              !isOff ||
              session.shaderNotice != null ||
              session.shaderError != null;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < _options.length; i++) ...[
                if (i > 0) const SizedBox(height: 2),
                _ShaderOptionRow(
                  key: ValueKey('shader-option-${_options[i].$1.name}'),
                  name: _options[i].$2,
                  hint: _options[i].$3,
                  recommended: _options[i].$4,
                  showLast:
                      isOff &&
                      preferred != UpscaleProfile.off &&
                      preferred == _options[i].$1,
                  selected: profile == _options[i].$1,
                  onTap: () {
                    unawaited(session.setShaderProfile(_options[i].$1));
                    onFeedback?.call(
                      '画质增强: ${_options[i].$2}',
                      Icons.hd_rounded,
                    );
                  },
                ),
              ],
              AnimatedSize(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                clipBehavior: Clip.hardEdge,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOut,
                  opacity: showExtension ? 1 : 0,
                  child: showExtension
                      ? Column(
                          key: const ValueKey('shader-extension'),
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (!isOff) ...[
                              Padding(
                                padding: const EdgeInsets.fromLTRB(6, 5, 6, 5),
                                child: Container(
                                  height: 1,
                                  color: cs.onSurface.withValues(alpha: 0.06),
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                child: Row(
                                  children: [
                                    Text(
                                      '档位',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                    const Spacer(),
                                    _ShaderTierControl(
                                      selected: session.shaderTier,
                                      onSelected: (tier) {
                                        unawaited(session.setShaderTier(tier));
                                        onFeedback?.call(
                                          '增强挡位: ${tier.label}',
                                          Icons.hd_rounded,
                                        );
                                      },
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 6),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                child: Row(
                                  children: [
                                    Text(
                                      '强制超分',
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w500,
                                        color: cs.onSurface,
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Tooltip(
                                      message: '高分辨率或高帧率下仍强制超分',
                                      triggerMode: TooltipTriggerMode.tap,
                                      waitDuration: const Duration(
                                        milliseconds: 250,
                                      ),
                                      child: SizedBox(
                                        width: 20,
                                        height: 20,
                                        child: Icon(
                                          Icons.info_outline_rounded,
                                          size: 14,
                                          color: cs.onSurfaceVariant
                                              .withValues(alpha: 0.75),
                                        ),
                                      ),
                                    ),
                                    const Spacer(),
                                    BiliSwitch(
                                      key: const Key('force-upscale-switch'),
                                      value: session.forceUpscale,
                                      width: 38,
                                      height: 21,
                                      onChanged: (value) {
                                        unawaited(
                                          session.setForceUpscale(value),
                                        );
                                        onFeedback?.call(
                                          value ? '强制超分已开启' : '强制超分已关闭',
                                          Icons.hd_rounded,
                                        );
                                      },
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 4),
                            ],
                            if (session.shaderNotice != null)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Icon(
                                      Icons.info_outline_rounded,
                                      size: 13,
                                      color: cs.onSurfaceVariant,
                                    ),
                                    const SizedBox(width: 5),
                                    Expanded(
                                      child: Text(
                                        session.shaderNotice!,
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          height: 1.35,
                                          color: cs.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            if (session.shaderError != null)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
                                child: Text(
                                  session.shaderError!,
                                  style: TextStyle(fontSize: 11, color: cs.error),
                                ),
                              ),
                          ],
                        )
                      : const SizedBox(width: double.infinity, height: 0),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ShaderOptionRow extends StatefulWidget {
  const _ShaderOptionRow({
    super.key,
    required this.name,
    required this.hint,
    required this.recommended,
    required this.showLast,
    required this.selected,
    required this.onTap,
  });

  final String name;
  final String? hint;
  final bool recommended;
  final bool showLast;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_ShaderOptionRow> createState() => _ShaderOptionRowState();
}

class _ShaderOptionRowState extends State<_ShaderOptionRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final background = widget.selected
        ? cs.secondaryContainer
        : _hover
        ? cs.onSurface.withValues(alpha: 0.06)
        : Colors.transparent;
    return Semantics(
      button: true,
      selected: widget.selected,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            height: 37,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: AnimatedDefaultTextStyle(
                          duration: const Duration(milliseconds: 160),
                          curve: Curves.easeOutCubic,
                          style: DefaultTextStyle.of(context).style.copyWith(
                            color: widget.selected
                                ? cs.onSecondaryContainer
                                : cs.onSurface,
                          ),
                          child: Text(
                            widget.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w500,
                              height: 1.1,
                            ),
                          ),
                        ),
                      ),
                      if (widget.hint != null) ...[
                        const SizedBox(width: 6),
                        Text(
                          widget.hint!,
                          style: TextStyle(
                            fontSize: 11.5,
                            height: 1.1,
                            color: cs.onSurfaceVariant.withValues(alpha: 0.65),
                          ),
                        ),
                      ],
                      if (widget.recommended) ...[
                        const SizedBox(width: 6),
                        _ShaderBadge(
                          label: '推荐',
                          background: cs.surfaceContainerHighest,
                          foreground: cs.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ],
                      const SizedBox(width: 4),
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 140),
                        switchInCurve: Curves.easeOut,
                        switchOutCurve: Curves.easeOut,
                        transitionBuilder: (child, animation) =>
                            FadeTransition(opacity: animation, child: child),
                        child: widget.showLast
                            ? _ShaderBadge(
                                key: const ValueKey('shader-last-badge'),
                                label: '上次',
                                background: cs.surfaceContainerHighest,
                                foreground: cs.onSurfaceVariant,
                                fontWeight: FontWeight.w500,
                              )
                            : const SizedBox.shrink(
                                key: ValueKey('shader-last-badge-empty'),
                              ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 16,
                  height: 16,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 140),
                    switchInCurve: Curves.easeOut,
                    switchOutCurve: Curves.easeOut,
                    transitionBuilder: (child, animation) =>
                        FadeTransition(opacity: animation, child: child),
                    child: widget.selected
                        ? Icon(
                            Icons.check_rounded,
                            key: const ValueKey('shader-check'),
                            size: 16,
                            color: cs.primary,
                          )
                        : const SizedBox.shrink(
                            key: ValueKey('shader-check-empty'),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ShaderBadge extends StatelessWidget {
  const _ShaderBadge({
    super.key,
    required this.label,
    required this.background,
    required this.foreground,
    required this.fontWeight,
  });

  final String label;
  final Color background;
  final Color foreground;
  final FontWeight fontWeight;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1.5),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: fontWeight,
          height: 1.15,
          color: foreground,
        ),
      ),
    );
  }
}

class _ShaderTierControl extends StatelessWidget {
  const _ShaderTierControl({required this.selected, required this.onSelected});

  final ShaderTier selected;
  final ValueChanged<ShaderTier> onSelected;

  static const double _segmentWidth = 40;
  static const double _height = 22;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final values = ShaderTier.values;
    final selectedIndex = values.indexOf(selected);
    final index = selectedIndex < 0 ? 0 : selectedIndex;
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(8),
      ),
      child: SizedBox(
        width: _segmentWidth * values.length,
        height: _height,
        child: Stack(
          children: [
            AnimatedPositioned(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              left: index * _segmentWidth,
              top: 0,
              bottom: 0,
              width: _segmentWidth,
              child: DecoratedBox(
                key: const Key('shader-tier-indicator'),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
            ),
            Row(
              children: [
                for (final tier in values)
                  SizedBox(
                    width: _segmentWidth,
                    height: _height,
                    child: _ShaderTierSegment(
                      key: ValueKey('shader-tier-${tier.name}'),
                      label: tier.label,
                      selected: tier == selected,
                      onTap: () => onSelected(tier),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ShaderTierSegment extends StatelessWidget {
  const _ShaderTierSegment({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Center(
          child: AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            style: DefaultTextStyle.of(context).style.copyWith(
              color: selected ? cs.onSurface : cs.onSurfaceVariant,
            ),
            child: Text(
              label,
              maxLines: 1,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
