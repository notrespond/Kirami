import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:go_router/go_router.dart';

import '../../../core/player/player_session.dart';
import '../../../core/player/shader_service.dart';
import '../../../core/network/api_exception.dart';
import 'bili_motion.dart';
import 'bili_segmented_control.dart';
import 'bili_switch.dart';
import 'bili_text_field.dart';

import 'package:bilipure/core/widgets/pili_toast.dart';

import 'bili_vip_badge.dart';
import 'danmaku_settings_panel.dart';
import 'danmaku_waveform.dart';
import 'filmstrip_preview.dart';
import 'player_dock_interaction.dart';
import 'morphing_play_pause_icon.dart';
import 'player_feedback.dart';

export 'bili_motion.dart' show kCurveM3, kCurveSpring;

enum DockPopoverType { danmaku, speed, quality, shader, playbackSettings }

const _popoverGroup = 'player_dock_popover';
const _popoverIn = Duration(milliseconds: 200);
const _popoverOut = Duration(milliseconds: 150);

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

class StealthProgressBar extends StatefulWidget {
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
        return SizedBox(
          height: 36,
          width: double.infinity,
          child: AnimatedBuilder(
            animation: _hoverCtrl,
            builder: (context, _) {
              final double tM3 = kCurveM3.transform(_hoverCtrl.value);
              final double tSpring = kCurveSpring.transform(_hoverCtrl.value);
              final double trackH = lerpDouble(3.0, 5.0, tM3)!;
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
                  // The waveform lives above the fixed 20px pointer target so
                  // hover/seek is never triggered from the decoration.
                  if (hasWave)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 20,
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
                    height: 20,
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
                          height: 20,
                          width: double.infinity,
                          child: Stack(
                            alignment: Alignment.centerLeft,
                            clipBehavior: Clip.none,
                            children: [
                              Positioned(
                                left: 0,
                                right: 0,
                                top: (20 - trackH) / 2,
                                height: trackH,
                                child: Container(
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
                                top: (20 - trackH) / 2,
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
                                  top: 4,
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

class _DockPlayPauseButtonState extends State<_DockPlayPauseButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _curved;
  StreamSubscription<bool>? _playingSub;
  bool _playing = false;
  bool _hovered = false;

  @override
  void initState() {
    super.initState();
    _playing = widget.session.mpvPlayer?.state.playing ?? widget.session.playing;
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      value: _playing ? 1.0 : 0.0,
    );
    _curved = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    );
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
    if (playing) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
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
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final borderRadius = BorderRadius.circular(_playing ? 11.0 : 18.0);
    return RepaintBoundary(
      child: Tooltip(
        message: _playing ? '暂停' : '播放',
        preferBelow: false,
        verticalOffset: 20,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: _hovered ? 0.14 : 0.06),
            borderRadius: borderRadius,
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: borderRadius,
              hoverColor: Colors.transparent,
              highlightColor: Colors.transparent,
              splashColor: Colors.transparent,
              focusColor: Colors.transparent,
              onHover: (hovered) => setState(() => _hovered = hovered),
              onTap: widget.onTap,
              child: Center(
                child: AnimatedBuilder(
                  animation: _curved,
                  builder: (context, _) => MorphingPlayPauseIcon(
                    key: const Key('player-play-glyph'),
                    progress: _curved.value,
                    size: 20,
                    color: Colors.white.withValues(alpha: _hovered ? 1.0 : 0.92),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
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
      child: bodyBuilder(rendered),
    );
    return AnimatedBuilder(
      animation: controller,
      child: child,
      builder: (context, child) {
        final playerBox =
            playerBoxKey.currentContext?.findRenderObject() as RenderBox?;
        final dockBox =
            dockKey.currentContext?.findRenderObject() as RenderBox?;
        if (playerBox == null ||
            dockBox == null ||
            !playerBox.hasSize ||
            !dockBox.hasSize) {
          return const SizedBox.shrink();
        }
        final playerSize = playerBox.size;
        final dockOffset = dockBox.localToGlobal(
          Offset.zero,
          ancestor: playerBox,
        );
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
        final double alignmentX;
        if (rendered == DockPopoverType.shader ||
            rendered == DockPopoverType.playbackSettings) {
          left = dockMaxLeft.clamp(12.0, viewportMax);
          alignmentX = 1;
        } else if (rendered == DockPopoverType.danmaku) {
          left = buttonLeft.clamp(
            math.max(12.0, dockLeft),
            math.min(viewportMax, dockMaxLeft),
          );
          alignmentX = 0;
        } else {
          left = (buttonCenterX - width / 2).clamp(
            math.max(12.0, dockLeft),
            math.min(viewportMax, dockMaxLeft),
          );
          alignmentX = (((buttonCenterX - left) / width * 2) - 1).clamp(
            -0.9,
            0.9,
          );
        }
        final progress = controller.value.clamp(0.0, 1.0);
        final tSpring = kCurveSpring.transform(progress);
        final dy = lerpDouble(10.0, 0.0, tSpring)!;
        final scale = lerpDouble(0.92, 1, tSpring)!;
        final opacity = kCurveM3.transform(progress).clamp(0.0, 1.0);
        return Positioned(
          left: left,
          width: width,
          bottom: (playerSize.height - dockTop) + 6.0,
          child: TapRegion(
            groupId: _popoverGroup,
            onTapOutside: (_) => onClose(),
            child: IgnorePointer(
              ignoring: !active,
              child: Opacity(
                opacity: opacity,
                child: Transform.translate(
                  offset: Offset(0, dy),
                  child: Transform.scale(
                    scale: scale,
                    alignment: Alignment(alignmentX, 1),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: math.max(120.0, dockTop - 20.0),
                      ),
                      child: child,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class DockSpringPopover extends StatefulWidget {
  const DockSpringPopover({
    super.key,
    required this.isOpen,
    this.alignment = Alignment.bottomLeft,
    required this.child,
  });

  final bool isOpen;
  final Alignment alignment;
  final Widget child;

  @override
  State<DockSpringPopover> createState() => _DockSpringPopoverState();
}

class _DockSpringPopoverState extends State<DockSpringPopover>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: kPopoverIn,
      reverseDuration: kPopoverOut,
      value: widget.isOpen ? 1.0 : 0.0,
    );
  }

  @override
  void didUpdateWidget(covariant DockSpringPopover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isOpen == oldWidget.isOpen) return;
    if (widget.isOpen) {
      _ctrl.forward();
    } else {
      _ctrl.reverse();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, child) {
        if (_ctrl.value <= 0.001) return const SizedBox.shrink();
        final double tSpring = kCurveSpring.transform(_ctrl.value);
        final double pM3 = kCurveM3.transform(_ctrl.value).clamp(0.0, 1.0);
        final double dy = lerpDouble(10.0, 0.0, tSpring)!;
        final double scale = lerpDouble(0.92, 1.0, tSpring)!.clamp(0.5, 1.15);
        return IgnorePointer(
          ignoring: !widget.isOpen,
          child: Opacity(
            opacity: pM3,
            child: Transform.translate(
              offset: Offset(0, dy),
              child: Transform.scale(
                scale: scale,
                alignment: widget.alignment,
                child: child,
              ),
            ),
          ),
        );
      },
      child: widget.child,
    );
  }
}

class _FloatingGlassPlayerDockState extends State<FloatingGlassPlayerDock>
    with TickerProviderStateMixin {
  DockPopoverType? _activePopover;
  DockPopoverType? _renderedPopover;
  bool _volumeHover = false;
  bool _volumeDragging = false;
  bool _volumeExitPending = false;
  bool _danmakuFocused = false;
  final ValueNotifier<double?> _hoverProgress = ValueNotifier<double?>(null);
  final ValueNotifier<bool> _showProgressPreview = ValueNotifier<bool>(false);
  double? _lastPlayerWidth;
  double? _lastPlayerHeight;
  bool? _lastNarrow;
  Timer? _volumeHideTimer;

  final _fallbackPlayerBoxKey = GlobalKey();
  final _dockKey = GlobalKey();
  final _danmakuBtnKey = GlobalKey();
  final _speedBtnKey = GlobalKey();
  final _qualityBtnKey = GlobalKey();
  final _shaderBtnKey = GlobalKey();
  final _settingsBtnKey = GlobalKey();

  late final AnimationController _volumeSpring;
  late final AnimationController _secondarySpring;
  late final AnimationController _popoverCtrl;

  @override
  void initState() {
    super.initState();
    _volumeSpring = AnimationController.unbounded(vsync: this, value: 0.0);
    _secondarySpring = AnimationController.unbounded(vsync: this, value: 1.0);
    _popoverCtrl = AnimationController(
      vsync: this,
      duration: _popoverIn,
      reverseDuration: _popoverOut,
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
    _volumeHideTimer?.cancel();
    _hoverProgress.dispose();
    _showProgressPreview.dispose();
    _popoverCtrl.dispose();
    _volumeSpring.dispose();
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
    DockPopoverType.shader => _shaderBtnKey,
    DockPopoverType.playbackSettings => _settingsBtnKey,
  };

  double _widthFor(DockPopoverType type) => switch (type) {
    DockPopoverType.danmaku => 340,
    DockPopoverType.speed => 116,
    DockPopoverType.quality => 196,
    DockPopoverType.shader => 240,
    DockPopoverType.playbackSettings => 240,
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

  void _setVolumeHover(bool hover) {
    if (hover) {
      _volumeHideTimer?.cancel();
      _volumeExitPending = false;
      if (!_volumeHover) setState(() => _volumeHover = true);
      _syncDockSprings(isNarrow: _lastNarrow ?? false);
      return;
    }
    _scheduleVolumeClose();
  }

  void _scheduleVolumeClose() {
    // Keep the dock expanded for a short grace period so crossing the gap
    // between the icon and the slider does not flicker.
    _volumeHideTimer?.cancel();
    _volumeExitPending = true;
    _volumeHideTimer = Timer(const Duration(milliseconds: 140), () {
      if (!mounted || !_volumeExitPending) return;
      _volumeExitPending = false;
      if (_volumeDragging) return;
      if (_volumeHover) setState(() => _volumeHover = false);
      _syncDockSprings(isNarrow: _lastNarrow ?? false);
    });
  }

  void _setVolumeDragging(bool dragging) {
    if (_volumeDragging == dragging) return;
    _volumeDragging = dragging;
    if (dragging) {
      _volumeHideTimer?.cancel();
      _volumeExitPending = false;
    }
    _syncDockSprings(isNarrow: _lastNarrow ?? false);
    if (!dragging && !_volumeHover) _scheduleVolumeClose();
  }

  void _setDanmakuFocused(bool focused) {
    if (_danmakuFocused == focused) return;
    if (focused) {
      _volumeHideTimer?.cancel();
      if (_volumeExitPending) {
        // The pointer already left the volume control; resolve the pending
        // exit now so the secondary rail stays still while typing.
        _volumeExitPending = false;
        _volumeHover = false;
      }
      closePopover();
    }
    setState(() => _danmakuFocused = focused);
    widget.interaction?.setDanmakuFocused(focused);
    _syncDockSprings(isNarrow: _lastNarrow ?? false);
  }

  /// Drives every dock expansion slot from the same critically damped spring
  /// so both sides move in phase.
  void _syncDockSprings({required bool isNarrow}) {
    final volumeOpen = _volumeHover || _volumeDragging;
    final showSecondary = !isNarrow || (!volumeOpen && !_danmakuFocused);
    _springTo(_volumeSpring, volumeOpen ? 1.0 : 0.0);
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
        final previewBottom = dockMargin + 86.0;
        final danmakuTimes = session.visibleDanmakuTimes;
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
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.45),
                            blurRadius: 24,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Container(
                        key: _dockKey,
                        foregroundDecoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.11),
                            width: 1,
                            strokeAlign: BorderSide.strokeAlignInside,
                          ),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: Stack(
                            children: [
                              const Positioned.fill(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        Color(0xD81D1D24),
                                        Color(0xE8141419),
                                      ],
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
                                  dockPadH,
                                  6,
                                  dockPadH,
                                  8,
                                ),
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
                                      onToggleFullscreen:
                                          widget.onToggleFullscreen,
                                      onOpenPopover: openPopover,
                                      danmakuBtnKey: _danmakuBtnKey,
                                      speedBtnKey: _speedBtnKey,
                                      qualityBtnKey: _qualityBtnKey,
                                      shaderBtnKey: _shaderBtnKey,
                                      settingsBtnKey: _settingsBtnKey,
                                      onToggleVolume: _toggleVolume,
                                      onNext: _playNext,
                                      onTogglePlayback:
                                          widget.onTogglePlayback ??
                                          session.togglePlay,
                                      onStepFrame: widget.onStepFrame,
                                      onStartPip: widget.onStartPip,
                                      onFeedback: widget.onFeedback,
                                      volumeSpring: _volumeSpring,
                                      secondarySpring: _secondarySpring,
                                      onVolumeHoverChanged: _setVolumeHover,
                                      onVolumeDragChanged: _setVolumeDragging,
                                      interaction: widget.interaction,
                                      onInputFocusChanged: _setDanmakuFocused,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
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
                DockPopoverType.shader => _ShaderMenuPanel(
                  session: session,
                  onClose: closePopover,
                  onFeedback: widget.onFeedback,
                ),
                DockPopoverType.playbackSettings => _PlaybackSettingsPanel(
                  session: session,
                  shaderLabel: shaderLabel,
                  onClose: closePopover,
                  onMore: () {
                    closePopover();
                    context.go('/settings');
                  },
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
    required this.shaderBtnKey,
    required this.settingsBtnKey,
    required this.onToggleVolume,
    required this.onNext,
    required this.onTogglePlayback,
    required this.onStepFrame,
    required this.onStartPip,
    required this.onFeedback,
    required this.volumeSpring,
    required this.secondarySpring,
    required this.onVolumeHoverChanged,
    required this.onVolumeDragChanged,
    required this.onInputFocusChanged,
    this.interaction,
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
  final GlobalKey shaderBtnKey;
  final GlobalKey settingsBtnKey;
  final VoidCallback onToggleVolume;
  final VoidCallback onNext;
  final VoidCallback onTogglePlayback;
  final ValueChanged<int>? onStepFrame;
  final VoidCallback? onStartPip;
  final PlayerFeedbackCallback? onFeedback;
  final Animation<double> volumeSpring;
  final Animation<double> secondarySpring;
  final ValueChanged<bool> onVolumeHoverChanged;
  final ValueChanged<bool> onVolumeDragChanged;
  final ValueChanged<bool> onInputFocusChanged;
  final PlayerDockInteraction? interaction;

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
        _PlayerVolumeControl(
          key: const Key('player-volume-control'),
          session: session,
          allowSlider: playerWidth > 520,
          layout: volumeSpring,
          onToggleMute: onToggleVolume,
          onHoverChanged: onVolumeHoverChanged,
          onDragChanged: onVolumeDragChanged,
          onFeedback: onFeedback,
        ),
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
            child: _DockMenuTextButton(
              key: const Key('player-speed'),
              label: _formatRate(session.rate),
              tooltip: '\u64ad\u653e\u901f\u5ea6',
              onTap: () => onOpenPopover(DockPopoverType.speed),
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

class _PlayerVolumeControl extends StatefulWidget {
  const _PlayerVolumeControl({
    super.key,
    required this.session,
    required this.allowSlider,
    required this.layout,
    required this.onToggleMute,
    required this.onHoverChanged,
    required this.onDragChanged,
    required this.onFeedback,
  });

  final PlayerSession session;
  final bool allowSlider;
  final Animation<double> layout;
  final VoidCallback onToggleMute;
  final ValueChanged<bool> onHoverChanged;
  final ValueChanged<bool> onDragChanged;
  final PlayerFeedbackCallback? onFeedback;

  @override
  State<_PlayerVolumeControl> createState() => _PlayerVolumeControlState();
}

class _PlayerVolumeControlState extends State<_PlayerVolumeControl>
    with SingleTickerProviderStateMixin {
  bool _hover = false;
  late final AnimationController _displayController;
  Tween<double>? _displayTween;
  double _display = 0;
  double _target = 0;

  @override
  void initState() {
    super.initState();
    _target = widget.session.volume;
    _display = _target;
    _displayController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
    )..addListener(_onDisplayTick);
    widget.session.addListener(_onSessionVolume);
  }

  @override
  void didUpdateWidget(covariant _PlayerVolumeControl oldWidget) {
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
    _displayController.dispose();
    super.dispose();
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

  void _setHover(bool value) {
    if (_hover == value) return;
    setState(() => _hover = value);
    widget.onHoverChanged(value);
  }

  void _setVolume(double value, {bool immediate = false}) {
    final next = value.clamp(0, 100).toDouble();
    _displayController.stop();
    _displayTween = null;
    _target = next;
    _display = next;
    if (mounted) setState(() {});
    widget.session.setVolume(next, immediate: immediate);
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
    return MouseRegion(
      key: const Key('player-volume-hover'),
      onEnter: (_) => _setHover(true),
      onExit: (_) => _setHover(false),
      child: Listener(
        onPointerSignal: (event) {
          if (!widget.allowSlider || event is! PointerScrollEvent) return;
          final delta = event.scrollDelta.dy > 0 ? -5.0 : 5.0;
          _setVolume(session.volume + delta, immediate: true);
        },
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            DockIconButton(
              key: const Key('player-volume'),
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
              onTap: widget.onToggleMute,
            ),
            _DockSpringSlot(
              key: const Key('player-volume-slider'),
              spring: widget.layout,
              maxWidth: 126,
              height: 32,
              alignment: Alignment.centerLeft,
              enabled: widget.allowSlider,
              child: SizedBox(
                width: 126,
                height: 32,
                child: Row(
                  children: [
                    Expanded(
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 4,
                          activeTrackColor: cs.primary,
                          inactiveTrackColor: Colors.white.withValues(
                            alpha: 0.24,
                          ),
                          thumbColor: Colors.white,
                          overlayColor: Colors.transparent,
                          thumbShape: _GlowSliderThumbShape(
                            glow: _hover,
                            glowColor: cs.primary,
                          ),
                          overlayShape: SliderComponentShape.noOverlay,
                        ),
                        child: Slider(
                          value: display,
                          min: 0,
                          max: 100,
                          onChanged: _setVolume,
                          onChangeStart: (_) => widget.onDragChanged(true),
                          onChangeEnd: (value) {
                            widget.onDragChanged(false);
                            _setVolume(value, immediate: true);
                          },
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    SizedBox(
                      width: 34,
                      child: Text(
                        '${display.round()}%',
                        key: const Key('player-volume-percent'),
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.90),
                          fontSize: 11,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
          ],
        ),
      ),
    );
  }
}

class _GlowSliderThumbShape extends SliderComponentShape {
  const _GlowSliderThumbShape({required this.glow, required this.glowColor});

  final bool glow;
  final Color glowColor;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => const Size(12, 12);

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
    if (glow) {
      canvas.drawCircle(
        center,
        9,
        Paint()
          ..color = glowColor.withValues(alpha: 0.30)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
      );
    }
    canvas.drawCircle(
      center + const Offset(0, 1),
      6,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.24)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
    );
    canvas.drawCircle(center, 6, Paint()..color = Colors.white);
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

class _DanmakuTuneButton extends StatefulWidget {
  const _DanmakuTuneButton({required this.open, required this.onTap});

  final bool open;
  final VoidCallback onTap;

  @override
  State<_DanmakuTuneButton> createState() => _DanmakuTuneButtonState();
}

class _DanmakuTuneButtonState extends State<_DanmakuTuneButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        key: const Key('player-danmaku-settings'),
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          curve: kCurveM3,
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: widget.open
                ? Colors.white.withValues(alpha: 0.16)
                : Colors.white.withValues(alpha: _hover ? 0.10 : 0),
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: Icon(
            Icons.tune_rounded,
            size: 15,
            color: widget.open
                ? cs.primary
                : _hover
                ? Colors.white
                : Colors.white70,
          ),
        ),
      ),
    );
  }
}

class AnchoredDanmakuBar extends StatefulWidget {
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
  State<AnchoredDanmakuBar> createState() => _AnchoredDanmakuBarState();
}

class _AnchoredDanmakuBarState extends State<AnchoredDanmakuBar>
    with TickerProviderStateMixin {
  final _input = TextEditingController();
  final _focus = FocusNode(debugLabel: 'Danmaku input');
  late final AnimationController _sendSpring;
  late final AnimationController _inputRevealCtrl;
  Widget? _inputRowCache;
  bool? _inputRowEnabled;
  ColorScheme? _inputRowScheme;

  bool get _inputVisible => widget.allowInput && widget.maxInputWidth >= 90;

  @override
  void initState() {
    super.initState();
    _sendSpring = AnimationController.unbounded(vsync: this, value: 0.0);
    _inputRevealCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
      reverseDuration: const Duration(milliseconds: 200),
      value: _inputVisible ? 1.0 : 0.0,
    );
    _focus.addListener(() {
      if (!mounted) return;
      setState(() {});
      widget.onInputFocusChanged(_focus.hasFocus);
      _syncSendVisibility();
    });
    _input.addListener(() {
      if (!mounted) return;
      setState(() {});
      _syncSendVisibility();
    });
  }

  @override
  void didUpdateWidget(covariant AnchoredDanmakuBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.allowInput && _focus.hasFocus) _focus.unfocus();
    // `allowInput` is the parent's immutable snapshot, so a danmaku toggle is
    // visible here even though both widgets share the same mutable session.
    final wasVisible = oldWidget.allowInput && oldWidget.maxInputWidth >= 90;
    final nowVisible = _inputVisible;
    if (wasVisible != nowVisible) {
      if (nowVisible) {
        _inputRevealCtrl.forward();
      } else {
        _focus.unfocus();
        _inputRevealCtrl.reverse();
      }
      // The send slot lives inside the reveal row; resolve its target after
      // the frame so no animation starts inside a build pass.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncSendVisibility();
      });
    }
  }

  @override
  void dispose() {
    _inputRevealCtrl.dispose();
    _sendSpring.dispose();
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _syncSendVisibility() {
    final show =
        widget.allowInput &&
        widget.session.danmakuVisible &&
        (_focus.hasFocus || _input.text.trim().isNotEmpty) &&
        widget.maxInputWidth >= 90;
    _springTo(_sendSpring, show ? 1.0 : 0.0);
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    try {
      await widget.session.sendDanmaku(text);
      if (!mounted) return;
      _input.clear();
      _focus.unfocus();
      PiliToast.show(context, '弹幕已发送');
    } catch (error) {
      if (!mounted) return;
      final message = error is StateError
          ? error.message
          : error is BiliApiException
          ? error.message
          : '弹幕发送失败，请稍后重试';
      PiliToast.show(context, message);
    }
  }

  Widget _buildInput(bool enabled) {
    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: BiliTextField(
        fieldKey: const Key('danmaku-input'),
        enabled: enabled,
        controller: _input,
        focusNode: _focus,
        hintText: enabled ? '发个友善的弹幕...' : '已关闭弹幕',
        height: 30,
        fontSize: 12,
        fillColor: Colors.transparent,
        showBorder: false,
        hintColor: Colors.white.withValues(alpha: 0.45),
        textColor: Colors.white,
        cursorColor: Colors.white,
        padding: EdgeInsets.zero,
        onSubmitted: (_) => unawaited(_send()),
        onTapOutside: _handleTapOutside,
      ),
    );
  }

  /// The reveal row is cached so parent-layout rebuilds (for example while a
  /// volume spring changes the available width) never rebuild the TextField.
  Widget _inputRow(bool enabled, ColorScheme cs) {
    if (_inputRowCache != null &&
        _inputRowEnabled == enabled &&
        _inputRowScheme == cs) {
      return _inputRowCache!;
    }
    _inputRowEnabled = enabled;
    _inputRowScheme = cs;
    return _inputRowCache = Row(
      children: [
        Container(
          width: 1,
          height: 14,
          // Compact, symmetric gap between the tune icon and the input.
          margin: const EdgeInsets.symmetric(horizontal: 4),
          color: Colors.white.withValues(alpha: 0.15),
        ),
        Expanded(child: RepaintBoundary(child: _buildInput(enabled))),
        _DockSpringSlot(
          spring: _sendSpring,
          maxWidth: 56,
          height: 22,
          alignment: Alignment.centerRight,
          child: GestureDetector(
            onTap: () => unawaited(_send()),
            child: Container(
              height: 22,
              margin: const EdgeInsets.only(left: 4),
              padding: const EdgeInsets.symmetric(horizontal: 9),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: cs.primary,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '发送',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  color: cs.onPrimary,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  void _handleTapOutside(PointerDownEvent event) {
    final render = widget.settingsKey.currentContext?.findRenderObject();
    if (render is RenderBox && render.hasSize) {
      final local = render.globalToLocal(event.position);
      if ((Offset.zero & render.size).contains(local)) return;
    }
    _focus.unfocus();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final enabled = widget.session.danmakuVisible;
    final focused = enabled && _focus.hasFocus;
    final fullInputWidth = widget.maxInputWidth.clamp(0.0, double.infinity);
    final inputRow = _inputRow(enabled, cs);

    return TapRegion(
      groupId: _popoverGroup,
      child: Container(
        key: widget.settingsKey,
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
          color: !enabled
              ? Colors.white.withValues(alpha: 0.035)
              : Colors.white.withValues(alpha: focused ? 0.12 : 0.06),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: focused ? cs.primary : Colors.white.withValues(alpha: 0.09),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                key: const Key('player-danmaku-toggle'),
                onTap: widget.onToggle,
                child: AnimatedContainer(
                  duration: kMicroMotion,
                  curve: kCurveM3,
                  width: 42,
                  height: 22,
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: enabled
                        ? cs.primary.withValues(alpha: 0.22)
                        : Colors.white.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: AnimatedAlign(
                    duration: kMicroMotion,
                    curve: kCurveM3,
                    alignment: enabled
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    child: Container(
                      width: 18,
                      height: 18,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: enabled
                            ? cs.primary
                            : Colors.white.withValues(alpha: 0.45),
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        enabled ? '弹' : '关',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w500,
                          color: enabled
                              ? cs.onPrimary
                              : const Color(0xFF0F172A),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            _DanmakuTuneButton(
              open: widget.settingsOpen,
              onTap: widget.onOpenSettings,
            ),
            AnimatedBuilder(
              key: const Key('danmaku-input-reveal'),
              animation: _inputRevealCtrl,
              child: inputRow,
              builder: (context, child) {
                final t = Curves.easeOutCubic.transform(
                  _inputRevealCtrl.value.clamp(0.0, 1.0),
                );
                if (t <= 0.001 || fullInputWidth < 90) {
                  return const SizedBox.shrink();
                }
                final opacity = ((t - 0.15) / 0.85).clamp(0.0, 1.0);
                return IgnorePointer(
                  ignoring: t < 0.6,
                  child: ClipRect(
                    child: SizedBox(
                      width: fullInputWidth * t,
                      child: OverflowBox(
                        alignment: Alignment.centerLeft,
                        minWidth: fullInputWidth,
                        maxWidth: fullInputWidth,
                        child: Opacity(opacity: opacity, child: child),
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _PopoverCard extends StatelessWidget {
  const _PopoverCard({required this.width, required this.child});

  final double width;
  final Widget child;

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
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.32),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: borderColor,
          width: 1.5,
          strokeAlign: BorderSide.strokeAlignInside,
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Padding(padding: const EdgeInsets.all(6), child: child),
      ),
    );
  }
}

class _DockSpringSlot extends StatelessWidget {
  const _DockSpringSlot({
    super.key,
    required this.spring,
    required this.maxWidth,
    required this.height,
    required this.child,
    this.alignment = Alignment.center,
    this.enabled = true,
  });

  final Animation<double> spring;
  final double maxWidth;
  final double height;
  final Alignment alignment;
  final bool enabled;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: spring,
      child: child,
      builder: (context, child) {
        final t = enabled ? spring.value.clamp(0.0, 1.0) : 0.0;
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
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final rate in _rates)
            _MenuRow(
              selected: (session.rate - rate).abs() < 0.001,
              onTap: () {
                session.setRate(rate);
                onFeedback?.call(
                  '${_formatRate(rate)} 倍速',
                  Icons.speed_rounded,
                );
                onClose();
              },
              child: Row(
                children: [
                  Text(
                    _formatRate(rate),
                    style: TextStyle(fontSize: 12, color: cs.onSurface),
                  ),
                  const Spacer(),
                  if ((session.rate - rate).abs() < 0.001)
                    Icon(Icons.check_rounded, size: 16, color: cs.primary),
                ],
              ),
            ),
        ],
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
    required this.shaderLabel,
    required this.onClose,
    required this.onMore,
  });

  final PlayerSession session;
  final String shaderLabel;
  final VoidCallback onClose;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return _PopoverCard(
      width: 240,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '播放设置',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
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
                  icon: const Icon(Icons.close_rounded),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          _PlaybackSettingLine(
            icon: Icons.hd_rounded,
            label: '画质增强',
            value: shaderLabel,
          ),
          _PlaybackSettingLine(
            icon: Icons.memory_rounded,
            label: '硬件解码',
            value: session.hardwareDecoding ? '已开启' : '已关闭',
          ),
          _PlaybackSettingLine(
            icon: Icons.speed_rounded,
            label: '播放速度',
            value: _formatRate(session.rate),
          ),
          _PlaybackSettingLine(
            icon: Icons.subtitles_rounded,
            label: '弹幕',
            value: session.danmakuVisible ? '显示' : '已关闭',
          ),
          const Divider(height: 18),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              key: const Key('player-settings-more'),
              onPressed: onMore,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              icon: const Icon(Icons.tune_rounded, size: 15),
              label: const Text('更多设置', style: TextStyle(fontSize: 11.5)),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlaybackSettingLine extends StatelessWidget {
  const _PlaybackSettingLine({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 5),
      child: Row(
        children: [
          Icon(icon, size: 15, color: cs.onSurfaceVariant),
          const SizedBox(width: 8),
          Text(label, style: TextStyle(fontSize: 11.5, color: cs.onSurface)),
          const Spacer(),
          Text(
            value,
            style: TextStyle(fontSize: 11, color: cs.primary),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

class _ShaderMenuPanel extends StatelessWidget {
  const _ShaderMenuPanel({
    required this.session,
    required this.onClose,
    this.onFeedback,
  });

  final PlayerSession session;
  final VoidCallback onClose;
  final PlayerFeedbackCallback? onFeedback;

  static const _options = <(UpscaleProfile, String, String?)>[
    (UpscaleProfile.auto, '自动匹配 (推荐)', '按视频分区自动选择'),
    (UpscaleProfile.anime4k, 'Anime4K', '动画线稿重建'),
    (UpscaleProfile.videoFsr, 'FSR + CAS', 'AMD 空间自适应锐化'),
    (UpscaleProfile.videoCnn, 'FSRCNNX', '神经网络超分'),
    (UpscaleProfile.off, '关闭 (原画直出)', null),
  ];

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return _PopoverCard(
      width: 240,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final option in _options)
            _MenuRow(
              selected: option.$1 == session.shaderProfile,
              onTap: () {
                session.setShaderProfile(option.$1);
                onFeedback?.call('画质增强: ${option.$2}', Icons.hd_rounded);
                onClose();
              },
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          option.$2,
                          style: TextStyle(fontSize: 12, color: cs.onSurface),
                        ),
                        if (option.$3 != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            option.$3!,
                            style: TextStyle(
                              fontSize: 10,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (option.$1 == session.shaderProfile)
                    Icon(Icons.check_rounded, size: 16, color: cs.primary),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
            child: Row(
              children: [
                Text(
                  '增强挡位',
                  style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
                ),
                const Spacer(),
                Opacity(
                  opacity: session.shaderProfile == UpscaleProfile.off
                      ? 0.45
                      : 1,
                  child: IgnorePointer(
                    ignoring: session.shaderProfile == UpscaleProfile.off,
                    child: BiliSegmentedControl<ShaderTier>(
                      values: ShaderTier.values,
                      selected: session.shaderTier,
                      label: (tier) => tier.label,
                      scrollable: false,
                      onSelected: (tier) {
                        unawaited(session.setShaderTier(tier));
                        onFeedback?.call(
                          '增强挡位: ${tier.label}',
                          Icons.hd_rounded,
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '强制超分',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: cs.onSurface,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '忽略视口分辨率与高帧率限制，强制运行放大超采样',
                        style: TextStyle(
                          fontSize: 10,
                          height: 1.3,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                BiliSwitch(
                  key: const Key('force-upscale-switch'),
                  value: session.forceUpscale,
                  width: 38,
                  height: 21,
                  onChanged: (value) {
                    unawaited(session.setForceUpscale(value));
                    onFeedback?.call(
                      value ? '强制超分已开启' : '强制超分已关闭',
                      Icons.hd_rounded,
                    );
                  },
                ),
              ],
            ),
          ),
          if (session.shaderProfile == UpscaleProfile.off &&
              session.forceUpscale)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
              child: Text(
                '主超分开启后生效',
                style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant),
              ),
            ),
          if (session.shaderProfile == UpscaleProfile.off ||
              session.shaderNotice != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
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
                      session.shaderNotice ??
                          '本次会话默认关闭；上次偏好：'
                              '${session.preferredShaderProfile.label}',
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
              padding: const EdgeInsets.all(8),
              child: Text(
                session.shaderError!,
                style: TextStyle(fontSize: 11, color: cs.error),
              ),
            ),
        ],
      ),
    );
  }
}
