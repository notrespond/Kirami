import 'package:flutter/material.dart';

typedef KiramiSegmentRadiusBuilder = BorderRadius Function(
  bool hover,
  bool pressed,
  bool active,
);
typedef KiramiSegmentColorBuilder = Color Function(
  bool hover,
  bool pressed,
  bool active,
);
typedef KiramiSegmentChildBuilder = Widget Function(
  bool hover,
  bool pressed,
  bool active,
);

/// Shared connected-button animation shell used by the title bar and the
/// search action pairs.
///
/// One AnimatedContainer owns the radius/color transition, the InkWell only
/// reports hover/press state and keeps every ink layer transparent. Radii must
/// be supplied by the caller and never exceed the actual half height.
class KiramiConnectedSegment extends StatefulWidget {
  const KiramiConnectedSegment({
    super.key,
    required this.radiusBuilder,
    required this.colorBuilder,
    required this.childBuilder,
    required this.onTap,
    this.buttonKey,
    this.tooltip,
    this.active = false,
    this.duration = const Duration(milliseconds: 160),
    this.curve = Curves.easeOutCubic,
    this.splashColor,
  });

  final KiramiSegmentRadiusBuilder radiusBuilder;
  final KiramiSegmentColorBuilder colorBuilder;
  final KiramiSegmentChildBuilder childBuilder;
  final VoidCallback onTap;
  final Key? buttonKey;
  final String? tooltip;
  final bool active;
  final Duration duration;
  final Curve curve;

  /// Ripple tint. Solid primary buttons should pass `onPrimary@0.12`.
  final Color? splashColor;

  @override
  State<KiramiConnectedSegment> createState() => _KiramiConnectedSegmentState();
}

class _KiramiConnectedSegmentState extends State<KiramiConnectedSegment> {
  bool _hover = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final radius = widget.radiusBuilder(_hover, _pressed, widget.active);
    final color = widget.colorBuilder(_hover, _pressed, widget.active);
    // The animated container owns both the background and the clip. The
    // transparent Material + InkWell live *inside* it, so a ripple can never
    // escape the animated rounded corners as a square shadow.
    Widget surface = AnimatedContainer(
      key: widget.buttonKey,
      duration: widget.duration,
      curve: widget.curve,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: color, borderRadius: radius),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: widget.onTap,
          onHover: (value) {
            if (_hover != value) setState(() => _hover = value);
          },
          onHighlightChanged: (value) {
            if (_pressed != value) setState(() => _pressed = value);
          },
          borderRadius: radius,
          hoverColor: Colors.transparent,
          highlightColor: Colors.transparent,
          focusColor: Colors.transparent,
          splashColor:
              widget.splashColor ??
              cs.onSurface.withValues(alpha: 0.06),
          child: widget.childBuilder(_hover, _pressed, widget.active),
        ),
      ),
    );
    final tooltip = widget.tooltip;
    if (tooltip != null) {
      surface = Tooltip(message: tooltip, child: surface);
    }
    return surface;
  }
}
