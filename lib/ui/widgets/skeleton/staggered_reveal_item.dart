import 'dart:async';

import 'package:flutter/material.dart';

import 'bili_motion.dart';

class StaggeredRevealItem extends StatefulWidget {
  const StaggeredRevealItem({
    super.key,
    required this.index,
    required this.child,
  });

  final int index;
  final Widget child;

  @override
  State<StaggeredRevealItem> createState() => _StaggeredRevealItemState();
}

class _StaggeredRevealItemState extends State<StaggeredRevealItem>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  Timer? _delay;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 340),
    );
    final delay = Duration(milliseconds: widget.index.clamp(0, 8) * 35);
    _delay = Timer(delay, () {
      if (mounted) _controller.forward();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _delay?.cancel();
      _controller.value = 1;
    }
  }

  @override
  void dispose() {
    _delay?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final progress = kBiliEmphasizedDecelerate.transform(_controller.value);
        return Opacity(
          opacity: progress,
          child: Transform.translate(
            offset: Offset(0, 10 * (1 - progress)),
            child: Transform.scale(
              scale: 0.985 + 0.015 * progress,
              filterQuality: FilterQuality.medium,
              child: child,
            ),
          ),
        );
      },
    );
  }
}
