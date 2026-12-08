import 'package:flutter/material.dart';

/// One shared shimmer clock for every [PiliShimmerBox] below it.
///
/// Unlike a plain repeating controller, this scope only runs while at least
/// one placeholder is mounted. Cover grids therefore animate together with one
/// controller per page and stop requesting frames as soon as the covers are
/// loaded or failed.
class PiliShimmerScope extends StatefulWidget {
  const PiliShimmerScope({
    super.key,
    required this.child,
    this.duration = const Duration(milliseconds: 1300),
  });

  final Widget child;
  final Duration duration;

  @override
  State<PiliShimmerScope> createState() => _PiliShimmerScopeState();
}

class _PiliShimmerScopeState extends State<PiliShimmerScope>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final PiliShimmerClock _clock;
  int _users = 0;
  bool _disabled = false;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration);
    _clock = PiliShimmerClock(
      animation: _controller,
      acquire: _acquire,
      release: _release,
    );
  }

  void _acquire() {
    _users++;
    _sync();
  }

  void _release() {
    if (_users > 0) _users--;
    _sync();
  }

  void _sync() {
    if (_disposed) return;
    final shouldRun = _users > 0 && !_disabled;
    if (shouldRun) {
      if (!_controller.isAnimating) _controller.repeat();
      return;
    }
    if (_controller.isAnimating) _controller.stop();
    if (_users == 0) _controller.value = 0;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disabled = MediaQuery.disableAnimationsOf(context);
    if (disabled == _disabled) return;
    _disabled = disabled;
    _sync();
  }

  @override
  void dispose() {
    _disposed = true;
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _PiliShimmerInherited(clock: _clock, child: widget.child);
}

class PiliShimmerClock {
  const PiliShimmerClock({
    required this.animation,
    required this.acquire,
    required this.release,
  });

  final Animation<double> animation;
  final VoidCallback acquire;
  final VoidCallback release;
}

class _PiliShimmerInherited extends InheritedWidget {
  const _PiliShimmerInherited({required this.clock, required super.child});

  final PiliShimmerClock clock;

  @override
  bool updateShouldNotify(_PiliShimmerInherited oldWidget) =>
      !identical(clock, oldWidget.clock);
}

abstract final class PiliShimmerScopeAccess {
  static PiliShimmerClock? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_PiliShimmerInherited>()
      ?.clock;
}
