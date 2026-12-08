import 'dart:async';

import 'package:flutter/material.dart';

/// Shows [child] immediately when [loading] resolves inside [delay], and only
/// fades in [skeleton] after the delay has elapsed. This keeps fast requests
/// from flashing a skeleton at all.
class DelayedSkeletonSwitcher extends StatefulWidget {
  const DelayedSkeletonSwitcher({
    super.key,
    required this.loading,
    required this.skeleton,
    required this.child,
    this.delay = const Duration(milliseconds: 150),
    this.fadeIn = const Duration(milliseconds: 140),
    this.fadeOut = const Duration(milliseconds: 180),
  });

  final bool loading;
  final Widget skeleton;
  final Widget child;
  final Duration delay;
  final Duration fadeIn;
  final Duration fadeOut;

  @override
  State<DelayedSkeletonSwitcher> createState() =>
      _DelayedSkeletonSwitcherState();
}

class _DelayedSkeletonSwitcherState extends State<DelayedSkeletonSwitcher> {
  Timer? _delayTimer;
  bool _skeletonShown = false;

  @override
  void initState() {
    super.initState();
    if (widget.loading) _arm();
  }

  @override
  void didUpdateWidget(covariant DelayedSkeletonSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.loading == oldWidget.loading) return;
    if (widget.loading) {
      _skeletonShown = false;
      _arm();
      return;
    }
    _delayTimer?.cancel();
    _delayTimer = null;
  }

  void _arm() {
    _delayTimer?.cancel();
    if (_skeletonShown) return;
    _delayTimer = Timer(widget.delay, () {
      _delayTimer = null;
      if (!mounted || !widget.loading) return;
      setState(() => _skeletonShown = true);
    });
  }

  @override
  void dispose() {
    _delayTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_skeletonShown) {
      // Inside the anti-flash window: never paint a skeleton, and never show
      // stale content while a fresh request is still in flight.
      return widget.loading ? const SizedBox.shrink() : widget.child;
    }
    final animationsDisabled = MediaQuery.disableAnimationsOf(context);
    final duration = animationsDisabled
        ? Duration.zero
        : (widget.loading ? widget.fadeIn : widget.fadeOut);
    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeOutCubic,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        alignment: Alignment.topCenter,
        children: [...previousChildren, ?currentChild],
      ),
      child: widget.loading
          ? KeyedSubtree(
              key: const ValueKey('delayed-skeleton'),
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: animationsDisabled ? Duration.zero : widget.fadeIn,
                curve: Curves.easeOutCubic,
                builder: (context, value, child) =>
                    Opacity(opacity: value, child: child),
                child: widget.skeleton,
              ),
            )
          : KeyedSubtree(
              key: const ValueKey('delayed-content'),
              child: widget.child,
            ),
    );
  }
}
