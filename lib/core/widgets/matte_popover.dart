import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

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

/// Rounds a card's laid-out height up to whole physical pixels so a
/// bottom-anchored popover keeps both its top and bottom edges on integer
/// physical pixels at fractional Windows DPI scales (e.g. 125%).
class PixelSnappedHeight extends SingleChildRenderObjectWidget {
  const PixelSnappedHeight({
    super.key,
    required this.devicePixelRatio,
    required super.child,
  });

  final double devicePixelRatio;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPixelSnappedHeight(devicePixelRatio);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderObject renderObject,
  ) {
    if (renderObject is _RenderPixelSnappedHeight) {
      renderObject.devicePixelRatio = devicePixelRatio;
    }
  }
}

class _RenderPixelSnappedHeight extends RenderShiftedBox {
  _RenderPixelSnappedHeight(this._devicePixelRatio) : super(null);

  double _devicePixelRatio;

  set devicePixelRatio(double value) {
    if (_devicePixelRatio == value) return;
    _devicePixelRatio = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(constraints, parentUsesSize: true);
    var height = child.size.height;
    if (_devicePixelRatio.isFinite && _devicePixelRatio > 0) {
      height = (height * _devicePixelRatio).ceilToDouble() / _devicePixelRatio;
    }
    size = constraints.constrain(Size(child.size.width, height));
    (child.parentData! as BoxParentData).offset = Offset.zero;
  }
}

/// Centers a row child vertically on the physical pixel grid so glyphs do not
/// shift on Windows fractional DPI scales during fade or hover repaints.
class PixelSnappedVerticalCenter extends SingleChildRenderObjectWidget {
  const PixelSnappedVerticalCenter({
    super.key,
    required this.devicePixelRatio,
    required super.child,
  });

  final double devicePixelRatio;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPixelSnappedVerticalCenter(devicePixelRatio);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderObject renderObject,
  ) {
    if (renderObject is _RenderPixelSnappedVerticalCenter) {
      renderObject.devicePixelRatio = devicePixelRatio;
    }
  }
}

class _RenderPixelSnappedVerticalCenter extends RenderShiftedBox {
  _RenderPixelSnappedVerticalCenter(this._devicePixelRatio) : super(null);

  double _devicePixelRatio;

  set devicePixelRatio(double value) {
    if (_devicePixelRatio == value) return;
    _devicePixelRatio = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(constraints.copyWith(minHeight: 0), parentUsesSize: true);
    size = constraints.constrain(child.size);
    var dy = (size.height - child.size.height) / 2.0;
    if (_devicePixelRatio.isFinite && _devicePixelRatio > 0) {
      dy = (dy * _devicePixelRatio).roundToDouble() / _devicePixelRatio;
    }
    (child.parentData! as BoxParentData).offset = Offset(0, dy);
  }
}
