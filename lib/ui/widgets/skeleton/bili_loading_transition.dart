import 'dart:async';

import 'package:flutter/material.dart';

import 'bili_motion.dart';

class BiliLoadingTransition extends StatefulWidget {
  const BiliLoadingTransition({
    super.key,
    required this.loading,
    required this.skeleton,
    required this.child,
    this.minimumDuration = const Duration(milliseconds: 150),
    this.fadeDuration = const Duration(milliseconds: 140),
    this.fadeOutDuration = const Duration(milliseconds: 180),
  });

  final bool loading;
  final Widget skeleton;
  final Widget child;
  final Duration minimumDuration;
  final Duration fadeDuration;
  final Duration fadeOutDuration;

  @override
  State<BiliLoadingTransition> createState() => _BiliLoadingTransitionState();
}

class _BiliLoadingTransitionState extends State<BiliLoadingTransition> {
  late bool _showSkeleton;
  DateTime? _loadingStarted;
  Timer? _minimumTimer;

  @override
  void initState() {
    super.initState();
    _showSkeleton = widget.loading;
    if (widget.loading) _loadingStarted = DateTime.now();
  }

  @override
  void didUpdateWidget(covariant BiliLoadingTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.loading == oldWidget.loading) return;
    _minimumTimer?.cancel();
    if (widget.loading) {
      _loadingStarted = DateTime.now();
      _showSkeleton = true;
      return;
    }
    final elapsed = DateTime.now().difference(
      _loadingStarted ?? DateTime.now(),
    );
    final remaining = widget.minimumDuration - elapsed;
    if (remaining <= Duration.zero) {
      _showSkeleton = false;
      return;
    }
    _minimumTimer = Timer(remaining, () {
      if (!mounted) return;
      setState(() => _showSkeleton = false);
    });
  }

  @override
  void dispose() {
    _minimumTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final animationsDisabled = MediaQuery.disableAnimationsOf(context);
    return AnimatedSwitcher(
      duration: animationsDisabled ? Duration.zero : widget.fadeDuration,
      reverseDuration: animationsDisabled
          ? Duration.zero
          : widget.fadeOutDuration,
      switchInCurve: kBiliEmphasizedDecelerate,
      switchOutCurve: Curves.easeOutCubic,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        alignment: Alignment.topCenter,
        children: [...previousChildren, ?currentChild],
      ),
      child: _showSkeleton
          ? KeyedSubtree(
              key: const ValueKey('bili-loading-skeleton'),
              child: widget.skeleton,
            )
          : KeyedSubtree(
              key: const ValueKey('bili-loading-content'),
              child: widget.child,
            ),
    );
  }
}
