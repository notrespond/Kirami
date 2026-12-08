import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../theme/nav_motion.dart';
import '../../widgets/anime_nav_icon.dart';

enum BiliNavType { home, dynamicFeed, live, anime, history, settings }

class NavRailPillItem extends StatefulWidget {
  const NavRailPillItem({
    super.key,
    required this.type,
    required this.label,
    required this.isSelected,
    this.showBadge = false,
    this.showUpdateBadge = false,
    this.width = 60,
    required this.onTap,
  });

  final BiliNavType type;
  final String label;
  final bool isSelected;
  final bool showBadge;
  final bool showUpdateBadge;
  final VoidCallback onTap;
  final double width;

  @override
  State<NavRailPillItem> createState() => _NavRailPillItemState();
}

class _NavRailPillItemState extends State<NavRailPillItem>
    with TickerProviderStateMixin {
  late final AnimationController _stateCtrl;
  late final AnimationController _impulseCtrl;
  late final AnimationController _hoverCtrl;
  late final AnimationController _pressCtrl;
  late final Animation<double> _pressScale;

  double _historyStartAngle = 0;
  double _historyStartMinuteAngle = 0;
  bool _hovered = false;

  @override
  void initState() {
    super.initState();
    _stateCtrl = AnimationController(
      vsync: this,
      duration: navStateMotion,
      value: widget.isSelected ? 1 : 0,
    );
    _impulseCtrl = AnimationController(vsync: this, duration: navImpulseMotion);
    _hoverCtrl = AnimationController(vsync: this, duration: navHoverMotion);
    _pressCtrl = AnimationController(vsync: this, duration: navPressMotion);
    _pressScale = Tween<double>(
      begin: 1.0,
      end: 0.94,
    ).animate(CurvedAnimation(parent: _pressCtrl, curve: Curves.easeOut));
  }

  @override
  void didUpdateWidget(covariant NavRailPillItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isSelected == oldWidget.isSelected) return;
    if (widget.isSelected) {
      // Freeze the hover angle before the state controller consumes it, so
      // the history impulse starts exactly where the pointer left it.
      _historyStartAngle =
          -10 * Curves.easeOutCubic.transform(_hoverCtrl.value.clamp(0, 1));
      _historyStartMinuteAngle = 0;
      _stateCtrl.forward();
      _impulseCtrl.forward(from: 0);
      _hoverCtrl.reverse();
    } else {
      _stateCtrl.reverse();
      // Never reverse a one-shot impulse: reset it so a page switch cannot
      // replay the bounce backwards.
      _impulseCtrl
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _stateCtrl.dispose();
    _impulseCtrl.dispose();
    _hoverCtrl.dispose();
    _pressCtrl.dispose();
    super.dispose();
  }

  void _onEnter(PointerEnterEvent _) {
    if (!_hovered) setState(() => _hovered = true);
    _hoverCtrl.forward();
  }

  void _onExit(PointerExitEvent _) {
    if (_hovered) setState(() => _hovered = false);
    _hoverCtrl.reverse();
    _pressCtrl.reverse();
  }

  void _onPointerDown(PointerDownEvent _) => _pressCtrl.forward(from: 0);

  void _onPointerUp(PointerUpEvent _) => _pressCtrl.reverse();

  void _onPointerCancel(PointerCancelEvent _) => _pressCtrl.reverse();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    // Dark rail follows the dedicated #141418 palette with neutral greys;
    // light keeps the theme's coordinated tokens.
    final baseColor = isDark ? const Color(0xFFA8A8B3) : cs.onSurfaceVariant;
    final hoverColor = cs.onSurface;
    final selectedColor = isDark ? const Color(0xFFF4F4F6) : cs.onSurface;
    final icon = switch (widget.type) {
      BiliNavType.home => BiliHomeNavIcon(
        selection: _stateCtrl,
        impulse: _impulseCtrl,
        hover: _hoverCtrl,
        baseColor: baseColor,
        hoverColor: hoverColor,
        selectedColor: selectedColor,
      ),
      BiliNavType.dynamicFeed => BiliDynamicNavIcon(
        selection: _stateCtrl,
        impulse: _impulseCtrl,
        hover: _hoverCtrl,
        baseColor: baseColor,
        hoverColor: hoverColor,
        selectedColor: selectedColor,
      ),
      BiliNavType.live => BiliLiveNavIcon(
        selection: _stateCtrl,
        impulse: _impulseCtrl,
        hover: _hoverCtrl,
        baseColor: baseColor,
        hoverColor: hoverColor,
        selectedColor: selectedColor,
      ),
      // Always the same StatefulWidget: selection and colour are plain
      // properties so the icon's internal state survives page switches.
      BiliNavType.anime => AnimeNavIcon(
        isSelected: widget.isSelected,
        isHovered: _hovered,
        color: widget.isSelected
            ? selectedColor
            : _hovered
            ? hoverColor
            : baseColor,
        size: 22,
      ),
      BiliNavType.history => BiliHistoryNavIcon(
        selection: _stateCtrl,
        impulse: _impulseCtrl,
        hover: _hoverCtrl,
        selected: widget.isSelected,
        startAngle: _historyStartAngle,
        startMinuteAngle: _historyStartMinuteAngle,
        baseColor: baseColor,
        hoverColor: hoverColor,
        selectedColor: selectedColor,
      ),
      BiliNavType.settings => BiliSettingsNavIcon(
        selection: _stateCtrl,
        impulse: _impulseCtrl,
        hover: _hoverCtrl,
        baseColor: baseColor,
        hoverColor: hoverColor,
        selectedColor: selectedColor,
      ),
    };

    return RepaintBoundary(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: _onEnter,
        onExit: _onExit,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _onPointerDown,
          onPointerUp: _onPointerUp,
          onPointerCancel: _onPointerCancel,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: ScaleTransition(
              scale: _pressScale,
              child: SizedBox(
                width: widget.width,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildPill(context, icon),
                      const SizedBox(height: 4),
                      _buildLabel(cs),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPill(BuildContext context, Widget icon) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      height: 30,
      child: AnimatedBuilder(
        animation: Listenable.merge([_stateCtrl, _hoverCtrl]),
        child: icon,
        builder: (context, child) {
          final stateT = _stateCtrl.value.clamp(0.0, 1.0);
          final stateM3 = curveM3.transform(stateT).clamp(0.0, 1.0);
          final hoverT =
              Curves.easeOutCubic.transform(_hoverCtrl.value.clamp(0.0, 1.0)) *
              (1 - stateM3);
          final width = (42 + 6 * hoverT + 12 * stateM3).clamp(42.0, 54.0);
          return Center(
            child: SizedBox(
              key: ValueKey('nav-pill-${widget.type.name}'),
              width: width,
              height: 30,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: cs.primary.withValues(alpha: 0.22 * stateM3),
                        borderRadius: BorderRadius.circular(15),
                        border: Border.all(
                          color: cs.primary.withValues(alpha: 0.28 * stateM3),
                          width: 1,
                        ),
                      ),
                    ),
                  ),
                  if (hoverT > 0.001)
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: (isDark ? Colors.white : Colors.black)
                              .withValues(alpha: 0.06 * hoverT),
                          borderRadius: BorderRadius.circular(15),
                        ),
                      ),
                    ),
                  Center(child: child),
                  Positioned(
                    top: 5,
                    right: 9,
                    child: IgnorePointer(
                      child: AnimatedScale(
                        scale: widget.showBadge ? 1 : 0,
                        duration: const Duration(milliseconds: 160),
                        curve: Curves.easeOutCubic,
                        child: AnimatedOpacity(
                          opacity: widget.showBadge ? 1 : 0,
                          duration: const Duration(milliseconds: 160),
                          child: Container(
                            width: 6.5,
                            height: 6.5,
                            decoration: BoxDecoration(
                              color: const Color(0xFF2AC869),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: Color.alphaBlend(
                                  cs.primary.withValues(alpha: 0.22 * stateM3),
                                  cs.surfaceContainer,
                                ),
                                width: 1.5,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (widget.showUpdateBadge)
                    Positioned(
                      top: 5,
                      right: 9,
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
          );
        },
      ),
    );
  }

  Widget _buildLabel(ColorScheme cs) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final baseColor = isDark ? const Color(0xFFA8A8B3) : cs.onSurfaceVariant;
    final hoverColor = cs.onSurface;
    final selectedColor = isDark ? const Color(0xFFF4F4F6) : cs.onSurface;
    return AnimatedBuilder(
      animation: Listenable.merge([_stateCtrl, _hoverCtrl]),
      builder: (context, _) {
        final stateT = _stateCtrl.value.clamp(0.0, 1.0);
        final stateM3 = curveM3.transform(stateT).clamp(0.0, 1.0);
        final hoverT =
            Curves.easeOutCubic.transform(_hoverCtrl.value.clamp(0.0, 1.0)) *
            (1 - stateM3);
        final color = Color.lerp(
          Color.lerp(baseColor, hoverColor, hoverT)!,
          selectedColor,
          stateM3,
        )!;
        return Text(
          widget.label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: stateM3 > 0.5 ? FontWeight.w500 : FontWeight.w500,
            color: color,
          ),
        );
      },
    );
  }
}

Widget _navIconCanvas(CustomPainter painter) => RepaintBoundary(
  child: CustomPaint(
    size: const Size.square(20),
    willChange: true,
    painter: painter,
  ),
);

abstract class BiliNavIconPainter extends CustomPainter {
  BiliNavIconPainter({
    required this.selection,
    required this.impulse,
    required this.hover,
    required this.baseColor,
    required this.hoverColor,
    required this.selectedColor,
  }) : super(repaint: Listenable.merge([selection, impulse, hover]));

  final Animation<double> selection;
  final Animation<double> impulse;
  final Animation<double> hover;
  final Color baseColor;
  final Color hoverColor;
  final Color selectedColor;

  double get stateT => selection.value.clamp(0.0, 1.0);
  double get stateM3 => curveM3.transform(stateT).clamp(0.0, 1.0);
  double get impulseT => impulse.value.clamp(0.0, 1.0);
  double get hoverT =>
      Curves.easeOutCubic.transform(hover.value.clamp(0.0, 1.0)) *
      (1 - stateM3);

  Color get color => Color.lerp(
    Color.lerp(baseColor, hoverColor, hoverT),
    selectedColor,
    stateM3,
  )!;

  double stroke(double normal) => lerpDouble(normal, 2.0, stateM3)!;

  void beginStandard(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24.0, size.height / 24.0);
    final scale = 1 + 0.06 * stateM3 + 0.04 * hoverT;
    _scaleAround(canvas, const Offset(12, 12), scale, scale);
  }

  void fillPath(Canvas canvas, Path path) {
    if (stateM3 <= 0.001) return;
    canvas.drawPath(
      path,
      Paint()
        ..color = color.withAlpha((0.18 * stateM3 * 255).round())
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
  }

  Paint strokePaint(double width) => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = stroke(width)
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..isAntiAlias = true;

  Paint solidPaint([double alpha = 1]) => Paint()
    ..color = color.withAlpha((alpha * 255).round())
    ..style = PaintingStyle.fill
    ..isAntiAlias = true;

  @override
  bool shouldRepaint(covariant BiliNavIconPainter oldDelegate) =>
      oldDelegate.selection != selection ||
      oldDelegate.impulse != impulse ||
      oldDelegate.hover != hover ||
      oldDelegate.baseColor != baseColor ||
      oldDelegate.hoverColor != hoverColor ||
      oldDelegate.selectedColor != selectedColor;
}

class BiliHomeNavIcon extends StatelessWidget {
  const BiliHomeNavIcon({
    super.key,
    required this.selection,
    required this.impulse,
    required this.hover,
    required this.baseColor,
    required this.hoverColor,
    required this.selectedColor,
  });

  final Animation<double> selection;
  final Animation<double> impulse;
  final Animation<double> hover;
  final Color baseColor;
  final Color hoverColor;
  final Color selectedColor;

  @override
  Widget build(BuildContext context) => _navIconCanvas(
    _BiliHomePainter(
      selection: selection,
      impulse: impulse,
      hover: hover,
      baseColor: baseColor,
      hoverColor: hoverColor,
      selectedColor: selectedColor,
    ),
  );
}

class BiliDynamicNavIcon extends StatelessWidget {
  const BiliDynamicNavIcon({
    super.key,
    required this.selection,
    required this.impulse,
    required this.hover,
    required this.baseColor,
    required this.hoverColor,
    required this.selectedColor,
  });

  final Animation<double> selection;
  final Animation<double> impulse;
  final Animation<double> hover;
  final Color baseColor;
  final Color hoverColor;
  final Color selectedColor;

  @override
  Widget build(BuildContext context) => _navIconCanvas(
    _BiliDynamicPainter(
      selection: selection,
      impulse: impulse,
      hover: hover,
      baseColor: baseColor,
      hoverColor: hoverColor,
      selectedColor: selectedColor,
    ),
  );
}

class BiliLiveNavIcon extends StatelessWidget {
  const BiliLiveNavIcon({
    super.key,
    required this.selection,
    required this.impulse,
    required this.hover,
    required this.baseColor,
    required this.hoverColor,
    required this.selectedColor,
  });

  final Animation<double> selection;
  final Animation<double> impulse;
  final Animation<double> hover;
  final Color baseColor;
  final Color hoverColor;
  final Color selectedColor;

  @override
  Widget build(BuildContext context) => _navIconCanvas(
    _BiliLivePainter(
      selection: selection,
      impulse: impulse,
      hover: hover,
      baseColor: baseColor,
      hoverColor: hoverColor,
      selectedColor: selectedColor,
    ),
  );
}

class BiliHistoryNavIcon extends StatelessWidget {
  const BiliHistoryNavIcon({
    super.key,
    required this.selection,
    required this.impulse,
    required this.hover,
    required this.selected,
    required this.startAngle,
    required this.startMinuteAngle,
    required this.baseColor,
    required this.hoverColor,
    required this.selectedColor,
  });

  final Animation<double> selection;
  final Animation<double> impulse;
  final Animation<double> hover;
  final bool selected;
  final double startAngle;
  final double startMinuteAngle;
  final Color baseColor;
  final Color hoverColor;
  final Color selectedColor;

  @override
  Widget build(BuildContext context) => _navIconCanvas(
    _BiliHistoryPainter(
      selection: selection,
      impulse: impulse,
      hover: hover,
      selected: selected,
      startAngle: startAngle,
      startMinuteAngle: startMinuteAngle,
      baseColor: baseColor,
      hoverColor: hoverColor,
      selectedColor: selectedColor,
    ),
  );
}

class BiliSettingsNavIcon extends StatelessWidget {
  const BiliSettingsNavIcon({
    super.key,
    required this.selection,
    required this.impulse,
    required this.hover,
    required this.baseColor,
    required this.hoverColor,
    required this.selectedColor,
  });

  final Animation<double> selection;
  final Animation<double> impulse;
  final Animation<double> hover;
  final Color baseColor;
  final Color hoverColor;
  final Color selectedColor;

  @override
  Widget build(BuildContext context) => _navIconCanvas(
    _BiliSettingsPainter(
      selection: selection,
      impulse: impulse,
      hover: hover,
      baseColor: baseColor,
      hoverColor: hoverColor,
      selectedColor: selectedColor,
    ),
  );
}

class _BiliHomePainter extends BiliNavIconPainter {
  _BiliHomePainter({
    required super.selection,
    required super.impulse,
    required super.hover,
    required super.baseColor,
    required super.hoverColor,
    required super.selectedColor,
  });

  static final _house = Path()
    ..moveTo(12, 3.6)
    ..lineTo(20, 10.2)
    ..lineTo(20, 17.6)
    ..quadraticBezierTo(20, 19.2, 18.4, 19.2)
    ..lineTo(5.6, 19.2)
    ..quadraticBezierTo(4, 19.2, 4, 17.6)
    ..lineTo(4, 10.2)
    ..close();

  static final _door = Path()
    ..moveTo(9.8, 19.2)
    ..lineTo(9.8, 13.4)
    ..quadraticBezierTo(9.8, 12.2, 11.0, 12.2)
    ..lineTo(13.0, 12.2)
    ..quadraticBezierTo(14.2, 12.2, 14.2, 13.4)
    ..lineTo(14.2, 19.2);

  @override
  void paint(Canvas canvas, Size size) {
    beginStandard(canvas, size);
    final dy = _impulseSequence(impulseT, 0, const [
      _ImpulseSegment(.42, -2.2, Curves.easeOutCubic),
      _ImpulseSegment(.34, .5, Curves.easeInOutCubic),
      _ImpulseSegment(.24, 0, Curves.easeOutCubic),
    ]);
    canvas.save();
    canvas.translate(0, dy);
    fillPath(canvas, _house);
    canvas.drawPath(_house, strokePaint(1.75));
    canvas.drawPath(_door, strokePaint(1.75));
    if (stateM3 > 0.001) {
      canvas.drawRRect(
        RRect.fromLTRBR(9.8, 12.2, 14.2, 19.2, const Radius.circular(1.2)),
        solidPaint(stateM3),
      );
    }
    canvas.restore();
    canvas.restore();
  }
}

class _BiliDynamicPainter extends BiliNavIconPainter {
  _BiliDynamicPainter({
    required super.selection,
    required super.impulse,
    required super.hover,
    required super.baseColor,
    required super.hoverColor,
    required super.selectedColor,
  });

  static final _petal = Path()
    ..moveTo(12, 9.8)
    ..cubicTo(12.4, 5.2, 15.8, 3.6, 18.2, 5.8)
    ..cubicTo(20.4, 8.2, 18.8, 11.6, 14.6, 12)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    beginStandard(canvas, size);
    _rotateAround(
      canvas,
      const Offset(12, 12),
      12 * hoverT + 45 * curveSpring.transform(stateT),
    );
    for (var i = 0; i < 4; i++) {
      canvas.save();
      _rotateAround(canvas, const Offset(12, 12), i * 90.0);
      fillPath(canvas, _petal);
      canvas.drawPath(_petal, strokePaint(1.75));
      canvas.restore();
    }
    canvas.drawCircle(const Offset(12, 12), 1.5, solidPaint());
    canvas.restore();
  }
}

class _BiliLivePainter extends BiliNavIconPainter {
  _BiliLivePainter({
    required super.selection,
    required super.impulse,
    required super.hover,
    required super.baseColor,
    required super.hoverColor,
    required super.selectedColor,
  });

  static final _play = Path()
    ..moveTo(10.2, 11.3)
    ..lineTo(15.0, 13.9)
    ..lineTo(10.2, 16.5)
    ..close();

  static const _antennaSegments = [
    _ImpulseSegment(.35, -16, Curves.easeOutCubic),
    _ImpulseSegment(.35, 4, Curves.easeInOutCubic),
    _ImpulseSegment(.30, 0, Curves.easeOutCubic),
  ];
  static const _rightAntennaSegments = [
    _ImpulseSegment(.35, 16, Curves.easeOutCubic),
    _ImpulseSegment(.35, -4, Curves.easeInOutCubic),
    _ImpulseSegment(.30, 0, Curves.easeOutCubic),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    beginStandard(canvas, size);
    final left =
        -8 * stateM3 -
        8 * hoverT +
        _impulseSequence(impulseT, 0, _antennaSegments);
    final right =
        8 * stateM3 +
        8 * hoverT +
        _impulseSequence(impulseT, 0, _rightAntennaSegments);
    _drawAntenna(canvas, const Offset(9.0, 7.6), const Offset(5.6, 3.6), left);
    _drawAntenna(
      canvas,
      const Offset(15.0, 7.6),
      const Offset(18.4, 3.6),
      right,
    );

    final body = RRect.fromRectAndRadius(
      const Rect.fromLTWH(3.0, 7.6, 18.0, 12.6),
      const Radius.circular(3.6),
    );
    final bodyPath = Path()..addRRect(body);
    fillPath(canvas, bodyPath);
    canvas.drawRRect(body, strokePaint(1.75));
    canvas.drawPath(_play, strokePaint(1.7));
    if (stateM3 > 0.001) {
      canvas.drawPath(_play, solidPaint(stateM3));
    }
    canvas.restore();
  }

  void _drawAntenna(Canvas canvas, Offset pivot, Offset tip, double degrees) {
    canvas.save();
    _rotateAround(canvas, pivot, degrees);
    canvas.drawLine(pivot, tip, strokePaint(1.75));
    canvas.drawCircle(tip, 1.2, solidPaint());
    canvas.restore();
  }
}

class _BiliHistoryPainter extends BiliNavIconPainter {
  _BiliHistoryPainter({
    required super.selection,
    required super.impulse,
    required super.hover,
    required this.selected,
    required this.startAngle,
    required this.startMinuteAngle,
    required super.baseColor,
    required super.hoverColor,
    required super.selectedColor,
  });

  final bool selected;
  final double startAngle;
  final double startMinuteAngle;

  static const _start = -2.478;
  static const _sweep = 5.445;
  static const _arrowLength = 3.5;

  @override
  bool shouldRepaint(covariant _BiliHistoryPainter oldDelegate) =>
      super.shouldRepaint(oldDelegate) ||
      oldDelegate.selected != selected ||
      oldDelegate.startAngle != startAngle ||
      oldDelegate.startMinuteAngle != startMinuteAngle;

  @override
  void paint(Canvas canvas, Size size) {
    beginStandard(canvas, size);
    if (stateM3 > 0.001) {
      canvas.drawCircle(const Offset(12, 12), 8.0, solidPaint(0.18 * stateM3));
    }

    final outer = selected
        ? _impulseSequence(impulseT, startAngle, const [
            _ImpulseSegment(.42, -44, Curves.easeOutCubic),
            _ImpulseSegment(.34, 5, Curves.easeInOutCubic),
            _ImpulseSegment(.24, 0, Curves.easeOutCubic),
          ])
        : -10 * hoverT;
    final minute = selected
        ? _impulseSequence(impulseT, startMinuteAngle, const [
            _ImpulseSegment(.45, -70, Curves.easeOutCubic),
            _ImpulseSegment(.33, 6, Curves.easeInOutCubic),
            _ImpulseSegment(.22, 0, Curves.easeOutCubic),
          ])
        : 0.0;
    final hour = selected
        ? _impulseSequence(impulseT, 0, const [
            _ImpulseSegment(.46, -26, Curves.easeOutCubic),
            _ImpulseSegment(.32, 3, Curves.easeInOutCubic),
            _ImpulseSegment(.22, 0, Curves.easeOutCubic),
          ])
        : 0.0;

    canvas.save();
    _rotateAround(canvas, const Offset(12, 12), outer);
    canvas.drawArc(
      Rect.fromCircle(center: const Offset(12, 12), radius: 8.0),
      _start,
      _sweep,
      false,
      strokePaint(1.75),
    );
    final tip = Offset(
      12 + 8.0 * math.cos(_start),
      12 + 8.0 * math.sin(_start),
    );
    final tangent = _start - math.pi / 2;
    for (final sign in const [-1.0, 1.0]) {
      final angle = tangent + sign * (42 * math.pi / 180);
      canvas.drawLine(
        tip,
        tip + Offset(math.cos(angle), math.sin(angle)) * _arrowLength,
        strokePaint(1.75),
      );
    }
    canvas.restore();

    canvas.save();
    _rotateAround(canvas, const Offset(12, 12), minute);
    canvas.drawLine(
      const Offset(12, 12),
      const Offset(12, 7.6),
      strokePaint(1.75),
    );
    canvas.restore();

    canvas.save();
    _rotateAround(canvas, const Offset(12, 12), hour);
    canvas.drawLine(
      const Offset(12, 12),
      const Offset(15.1, 13.7),
      strokePaint(1.75),
    );
    canvas.restore();

    if (stateM3 > 0.001) {
      canvas.drawCircle(const Offset(12, 12), 1.5, solidPaint(stateM3));
    }
    canvas.restore();
  }
}

class _BiliSettingsPainter extends BiliNavIconPainter {
  _BiliSettingsPainter({
    required super.selection,
    required super.impulse,
    required super.hover,
    required super.baseColor,
    required super.hoverColor,
    required super.selectedColor,
  });

  static final Path _gear = _buildGearPath();

  @override
  void paint(Canvas canvas, Size size) {
    beginStandard(canvas, size);
    _rotateAround(
      canvas,
      const Offset(12, 12),
      15 * hoverT + 60 * curveSpring.transform(stateT),
    );
    final fill = Path()
      ..fillType = PathFillType.evenOdd
      ..addPath(_gear, Offset.zero)
      ..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 3.1));
    fillPath(canvas, fill);
    canvas.drawPath(_gear, strokePaint(1.75));
    canvas.drawCircle(const Offset(12, 12), 3.1, strokePaint(1.75));
    canvas.restore();
  }
}

class _ImpulseSegment {
  const _ImpulseSegment(this.weight, this.value, this.curve);

  final double weight;
  final double value;
  final Curve curve;
}

double _impulseSequence(
  double t,
  double start,
  List<_ImpulseSegment> segments,
) {
  final value = t.clamp(0.0, 1.0);
  var cursor = 0.0;
  var from = start;
  for (var index = 0; index < segments.length; index++) {
    final segment = segments[index];
    final end = cursor + segment.weight;
    if (value <= end || index == segments.length - 1) {
      final local = ((value - cursor) / segment.weight).clamp(0.0, 1.0);
      return lerpDouble(from, segment.value, segment.curve.transform(local))!;
    }
    cursor = end;
    from = segment.value;
  }
  return segments.last.value;
}

Path _buildGearPath() {
  const center = Offset(12, 12);
  const outer = 8.9;
  const inner = 6.5;
  const rootHalf = 17 * math.pi / 180;
  const tipHalf = 10 * math.pi / 180;
  final points = <Offset>[];
  for (var tooth = 0; tooth < 6; tooth++) {
    final angle = -math.pi / 2 + tooth * math.pi / 3;
    points
      ..add(_polar(center, inner, angle - rootHalf))
      ..add(_polar(center, outer, angle - tipHalf))
      ..add(_polar(center, outer, angle + tipHalf))
      ..add(_polar(center, inner, angle + rootHalf));
  }
  return _roundedPolygon(points, 0.8);
}

Offset _polar(Offset center, double radius, double angle) => Offset(
  center.dx + radius * math.cos(angle),
  center.dy + radius * math.sin(angle),
);

Path _roundedPolygon(List<Offset> points, double radius) {
  final path = Path();
  final count = points.length;
  for (var index = 0; index < count; index++) {
    final previous = points[(index - 1 + count) % count];
    final current = points[index];
    final next = points[(index + 1) % count];
    final toPrevious = previous - current;
    final toNext = next - current;
    final previousLength = toPrevious.distance;
    final nextLength = toNext.distance;
    if (previousLength == 0 || nextLength == 0) continue;
    final start = current + toPrevious / previousLength * radius;
    final end = current + toNext / nextLength * radius;
    if (index == 0) {
      path.moveTo(start.dx, start.dy);
    } else {
      path.lineTo(start.dx, start.dy);
    }
    path.quadraticBezierTo(current.dx, current.dy, end.dx, end.dy);
  }
  path.close();
  return path;
}

void _scaleAround(Canvas canvas, Offset pivot, double sx, double sy) {
  canvas.translate(pivot.dx, pivot.dy);
  canvas.scale(sx, sy);
  canvas.translate(-pivot.dx, -pivot.dy);
}

void _rotateAround(Canvas canvas, Offset pivot, double degrees) {
  final radians = degrees * math.pi / 180;
  canvas.translate(pivot.dx, pivot.dy);
  canvas.rotate(radians);
  canvas.translate(-pivot.dx, -pivot.dy);
}
