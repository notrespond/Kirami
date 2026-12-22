import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../core/widgets/matte_popover.dart';

typedef DockVolumeChanged = void Function(double value, bool immediate);

/// Shared vertical volume control for the VOD and live bottom docks.
///
/// Hovering the icon opens a compact matte popover above it (percentage + a
/// vertical slider) without changing any dock layout width. A continuous,
/// transparent hover bridge connects the icon and the popover; no timers or
/// delayed teardown are involved. The overlay uses the same fade-only
/// [MattePopoverFade] and [snapPopoverCoordinate] tokens as the other dock
/// popovers.
class DockVolumeControl extends StatefulWidget {
  const DockVolumeControl({
    super.key,
    required this.listenable,
    required this.readVolume,
    required this.onVolumeChanged,
    required this.onToggleMute,
    required this.buttonKey,
    this.dockSurfaceKey,
    this.onExpandedChanged,
    this.hoverKey = const Key('player-volume-hover'),
    this.iconSize = 18,
  });

  final Listenable listenable;
  final double Function() readVolume;
  final DockVolumeChanged onVolumeChanged;
  final VoidCallback onToggleMute;
  final Key buttonKey;

  /// Optional key on the enclosing dock surface. When provided the visible
  /// popover card is anchored 7px above this surface's top edge (above both
  /// the progress bar and the controls row) instead of hugging the icon.
  final GlobalKey? dockSurfaceKey;
  final ValueChanged<bool>? onExpandedChanged;
  final Key hoverKey;
  final double iconSize;

  @override
  State<DockVolumeControl> createState() => _DockVolumeControlState();
}

class _DockVolumeControlState extends State<DockVolumeControl>
    with SingleTickerProviderStateMixin {
  static const double _panelWidth = 46;
  static const double _panelHorizontalPadding = 5;
  static const double _panelTopPadding = 8;
  static const double _panelBottomPadding = 10;
  static const double _percentHeight = 18;
  static const double _percentGap = 6;
  static const double _sliderLength = 96;
  static const double _sliderWidth = 36;
  static const double _dockTopGap = 7;
  static const double _fallbackIconGap = 8;
  // The transparent bridge extends 4px into the icon top edge so the pointer
  // can travel vertically between icon and panel without an empty hit gap.
  static const double _bridgeOverlap = 4;

  final OverlayPortalController _portal = OverlayPortalController();
  final LayerLink _link = LayerLink();
  final GlobalKey _targetKey = GlobalKey();

  late final AnimationController _fadeController;
  late final CurvedAnimation _fadeCurve;
  bool _open = false;
  bool _hoverIcon = false;
  bool _hoverButton = false;
  bool _hoverPopup = false;
  bool _dragging = false;
  bool _pressed = false;
  double _volume = 0;
  double _bridgeHeight = 12;
  Offset _followerOffset = Offset.zero;

  @override
  void initState() {
    super.initState();
    _volume = _clampVolume(widget.readVolume());
    widget.listenable.addListener(_onListenableChanged);
    _fadeController = AnimationController(
      vsync: this,
      duration: kMattePopoverEnterDuration,
      reverseDuration: kMattePopoverExitDuration,
    )..addStatusListener(_onFadeStatus);
    _fadeCurve = CurvedAnimation(
      parent: _fadeController,
      curve: kMattePopoverEnterCurve,
      reverseCurve: kMattePopoverExitCurve,
    );
  }

  @override
  void didUpdateWidget(covariant DockVolumeControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.listenable != widget.listenable) {
      oldWidget.listenable.removeListener(_onListenableChanged);
      widget.listenable.addListener(_onListenableChanged);
      _volume = _clampVolume(widget.readVolume());
      if (_open) {
        _open = false;
        _hoverIcon = false;
        _hoverButton = false;
        _hoverPopup = false;
        _dragging = false;
        _pressed = false;
        _fadeController.value = 0;
        if (_portal.isShowing) _portal.hide();
        widget.onExpandedChanged?.call(false);
      }
    }
  }

  @override
  void dispose() {
    if (_open) {
      _open = false;
      widget.onExpandedChanged?.call(false);
    }
    widget.listenable.removeListener(_onListenableChanged);
    _fadeController.removeStatusListener(_onFadeStatus);
    _fadeCurve.dispose();
    _fadeController.dispose();
    super.dispose();
  }

  static double _clampVolume(double value) {
    if (!value.isFinite) return 0;
    return value.clamp(0.0, 100.0).toDouble();
  }

  void _onListenableChanged() {
    final next = _clampVolume(widget.readVolume());
    if ((next - _volume).abs() <= 0.001 || !mounted) return;
    setState(() => _volume = next);
  }

  void _onFadeStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && !_open && _portal.isShowing) {
      _portal.hide();
    }
  }

  bool get _shouldShow => _hoverButton || _hoverPopup || _dragging;

  void _syncVisibility() {
    final show = _shouldShow;
    if (show == _open) return;
    if (show) {
      _openPopup();
    } else {
      _closePopup();
    }
  }

  void _openPopup() {
    if (_open) return;
    _updateFollowerOffset();
    setState(() => _open = true);
    if (!_portal.isShowing) _portal.show();
    widget.onExpandedChanged?.call(true);
    if (MediaQuery.disableAnimationsOf(context)) {
      _fadeController.value = 1;
    } else {
      _fadeController.forward();
    }
  }

  void _closePopup() {
    if (!_open && !_portal.isShowing) return;
    setState(() => _open = false);
    widget.onExpandedChanged?.call(false);
    if (MediaQuery.disableAnimationsOf(context)) {
      _fadeController.value = 0;
      if (_portal.isShowing) _portal.hide();
      return;
    }
    if (_fadeController.isDismissed) {
      if (_portal.isShowing) _portal.hide();
      return;
    }
    _fadeController.reverse();
  }

  void _updateFollowerOffset() {
    final target = _targetKey.currentContext?.findRenderObject() as RenderBox?;
    if (target == null || !target.hasSize) return;
    final origin = target.localToGlobal(Offset.zero);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final screen = MediaQuery.sizeOf(context);
    final rawLeft = origin.dx + target.size.width / 2 - _panelWidth / 2;
    final minLeft = 8.0;
    final maxLeft = math.max(minLeft, screen.width - _panelWidth - minLeft);
    final snappedLeft = snapPopoverCoordinate(
      rawLeft.clamp(minLeft, maxLeft).toDouble(),
      dpr,
    );
    final dockBox =
        widget.dockSurfaceKey?.currentContext?.findRenderObject() as RenderBox?;
    final rawPanelBottom = dockBox != null && dockBox.hasSize
        ? dockBox.localToGlobal(Offset.zero).dy - _dockTopGap
        : origin.dy - _fallbackIconGap;
    final snappedBottom = snapPopoverCoordinate(rawPanelBottom, dpr);
    final bridgeBottom = origin.dy + _bridgeOverlap;
    _bridgeHeight = math.max(4.0, bridgeBottom - snappedBottom);
    _followerOffset = Offset(
      snappedLeft - rawLeft,
      snappedBottom + _bridgeHeight - origin.dy,
    );
  }

  void _setVolume(double value, {required bool immediate}) {
    final next = _clampVolume(value);
    setState(() => _volume = next);
    widget.onVolumeChanged(next, immediate);
  }

  void _setDragging(bool dragging) {
    if (_dragging == dragging) return;
    setState(() => _dragging = dragging);
    _syncVisibility();
  }

  IconData _volumeIcon(double value) => value <= 0
      ? Icons.volume_off_rounded
      : (value < 50 ? Icons.volume_down_rounded : Icons.volume_up_rounded);

  @override
  Widget build(BuildContext context) {
    final icon = _volumeIcon(_volume);
    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: _buildOverlay,
      child: CompositedTransformTarget(
        key: _targetKey,
        link: _link,
        child: MouseRegion(
          key: widget.hoverKey,
          cursor: SystemMouseCursors.click,
          onEnter: (_) {
            _hoverButton = true;
            setState(() => _hoverIcon = true);
            _syncVisibility();
          },
          onExit: (_) {
            _hoverButton = false;
            if (mounted) {
              setState(() {
                _hoverIcon = false;
                _pressed = false;
              });
            }
            _syncVisibility();
          },
          child: Listener(
            onPointerSignal: (event) {
              if (event is! PointerScrollEvent) return;
              final delta = event.scrollDelta.dy > 0 ? -5.0 : 5.0;
              _setVolume(_volume + delta, immediate: true);
            },
            child: Semantics(
              button: true,
              label: _volume > 0 ? '静音' : '恢复音量',
              child: GestureDetector(
                key: widget.buttonKey,
                behavior: HitTestBehavior.opaque,
                onTapDown: (_) => setState(() => _pressed = true),
                onTapUp: (_) {
                  setState(() => _pressed = false);
                  widget.onToggleMute();
                },
                onTapCancel: () => setState(() => _pressed = false),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  curve: Curves.easeOutCubic,
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(
                      alpha: _pressed
                          ? 0.18
                          : (_hoverIcon ? 0.10 : 0.0),
                    ),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  alignment: Alignment.center,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 120),
                    transitionBuilder: (child, animation) =>
                        FadeTransition(opacity: animation, child: child),
                    child: Icon(
                      icon,
                      key: ValueKey(icon),
                      size: widget.iconSize,
                      color: Colors.white.withValues(
                        alpha: _hoverIcon ? 1.0 : 0.90,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildOverlay(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final cs = Theme.of(context).colorScheme;
    final panel = Container(
      key: const Key('player-volume-popup'),
      width: _panelWidth,
      padding: const EdgeInsets.fromLTRB(
        _panelHorizontalPadding,
        _panelTopPadding,
        _panelHorizontalPadding,
        _panelBottomPadding,
      ),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: dark
              ? Colors.white.withValues(alpha: 0.14)
              : Colors.black.withValues(alpha: 0.12),
          width: 1.5,
          strokeAlign: BorderSide.strokeAlignInside,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.32),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: _percentHeight,
            child: Center(
              child: Text(
                '${_volume.round()}%',
                key: const Key('player-volume-percent'),
                maxLines: 1,
                softWrap: false,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: cs.onSurface,
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
          const SizedBox(height: _percentGap),
          SizedBox(
            width: _sliderWidth,
            height: _sliderLength,
            child: RotatedBox(
              quarterTurns: 3,
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 4,
                  activeTrackColor: cs.primary,
                  inactiveTrackColor: cs.onSurface.withValues(alpha: 0.22),
                  thumbColor: cs.onSurface,
                  overlayColor: Colors.transparent,
                  thumbShape: _DockVolumeThumbShape(
                    glow: _dragging || _hoverPopup,
                    glowColor: cs.primary,
                    thumbColor: cs.onSurface,
                  ),
                  overlayShape: SliderComponentShape.noOverlay,
                ),
                child: Slider(
                  key: const Key('player-volume-slider'),
                  value: _volume,
                  min: 0,
                  max: 100,
                  onChanged: (value) => _setVolume(value, immediate: false),
                  onChangeStart: (_) => _setDragging(true),
                  onChangeEnd: (value) {
                    _setDragging(false);
                    _setVolume(value, immediate: true);
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
    return SizedBox.expand(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          CompositedTransformFollower(
            link: _link,
            showWhenUnlinked: false,
            targetAnchor: Alignment.topCenter,
            followerAnchor: Alignment.bottomCenter,
            offset: _followerOffset,
            child: RepaintBoundary(
              child: MattePopoverFade(
                animation: _fadeCurve,
                child: MouseRegion(
                  onEnter: (_) {
                    _hoverPopup = true;
                    _syncVisibility();
                  },
                  onExit: (_) {
                    _hoverPopup = false;
                    _syncVisibility();
                  },
                  child: SizedBox(
                    width: _panelWidth,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        panel,
                        // Transparent hit-only bridge: spans the visual gap
                        // between the lifted panel and the icon top overlap.
                        SizedBox(
                          key: const Key('player-volume-bridge'),
                          width: _panelWidth,
                          height: _bridgeHeight,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DockVolumeThumbShape extends SliderComponentShape {
  const _DockVolumeThumbShape({
    required this.glow,
    required this.glowColor,
    required this.thumbColor,
  });

  final bool glow;
  final Color glowColor;
  final Color thumbColor;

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
    canvas.drawCircle(center, 6, Paint()..color = thumbColor);
  }
}
