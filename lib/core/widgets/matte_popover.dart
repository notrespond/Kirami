import 'package:flutter/material.dart';

/// Shared popover motion tokens.
///
/// Popovers fade only: no scale, fractional slide, overshoot curve, or size
/// transition is allowed on a surface that contains text, because resampling
/// glyphs on Windows ClearType causes visible shimmer during the animation.
const Duration kMattePopoverEnterDuration = Duration(milliseconds: 160);
const Duration kMattePopoverExitDuration = Duration(milliseconds: 160);
const Curve kMattePopoverEnterCurve = Curves.easeOutCubic;
const Curve kMattePopoverExitCurve = Curves.easeInCubic;

/// Snaps a logical coordinate to the nearest physical pixel grid so the whole
/// popover lands on integer device pixels at fractional Windows DPI scales.
double snapPopoverCoordinate(double logical, double devicePixelRatio) {
  if (!logical.isFinite ||
      !devicePixelRatio.isFinite ||
      devicePixelRatio <= 0) {
    return logical;
  }
  return (logical * devicePixelRatio).roundToDouble() / devicePixelRatio;
}

/// Fade-only reveal shared by every player popover and menu surface.
class MattePopoverFade extends StatelessWidget {
  const MattePopoverFade({
    super.key,
    required this.animation,
    required this.child,
  });

  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return FadeTransition(opacity: animation, child: child);
  }
}

/// Owned-controller fade-only popover host.
///
/// While opening, the child is mounted on the first frame at its final size
/// (opacity starts at 0) so the menu never reflows or resizes after opening;
/// once fully closed the child is removed from the tree.
class MattePopoverReveal extends StatefulWidget {
  const MattePopoverReveal({
    super.key,
    required this.isOpen,
    required this.child,
  });

  final bool isOpen;
  final Widget child;

  @override
  State<MattePopoverReveal> createState() => _MattePopoverRevealState();
}

class _MattePopoverRevealState extends State<MattePopoverReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final CurvedAnimation _curve;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: kMattePopoverEnterDuration,
      reverseDuration: kMattePopoverExitDuration,
      value: widget.isOpen ? 1 : 0,
    );
    _curve = CurvedAnimation(
      parent: _controller,
      curve: kMattePopoverEnterCurve,
      reverseCurve: kMattePopoverExitCurve,
    );
  }

  @override
  void didUpdateWidget(covariant MattePopoverReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isOpen == oldWidget.isOpen) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = widget.isOpen ? 1 : 0;
      return;
    }
    if (widget.isOpen) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  @override
  void dispose() {
    _curve.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        if (!widget.isOpen && _controller.isDismissed) {
          return const SizedBox.shrink();
        }
        return IgnorePointer(
          ignoring: !widget.isOpen,
          child: MattePopoverFade(animation: _curve, child: child!),
        );
      },
    );
  }
}
