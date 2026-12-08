import 'dart:async';

import 'package:flutter/material.dart';

import '../services/window_resize_controller.dart';

/// Default layout commit interval while the native window is resizing.
///
/// Set [ResizeThrottleBoundary.throttleInterval] to `null` for a complete
/// freeze (the most responsive drag, one full relayout on release).
const Duration kResizeThrottleInterval = Duration(milliseconds: 110);

/// Freezes or throttles a heavy subtree during the native sizing loop while
/// the window frame keeps following the pointer.
///
/// The child receives the last committed layout size through an [OverflowBox]
/// and a matching [MediaQuery.size], so widgets that read the window size do
/// not rebuild on every resize tick.
class ResizeThrottleBoundary extends StatefulWidget {
  const ResizeThrottleBoundary({
    super.key,
    required this.child,
    this.throttleInterval = kResizeThrottleInterval,
  });

  final Widget child;

  /// `null` freezes the child until the native resize ends.
  final Duration? throttleInterval;

  @override
  State<ResizeThrottleBoundary> createState() => _ResizeThrottleBoundaryState();
}

class _ResizeThrottleBoundaryState extends State<ResizeThrottleBoundary> {
  final _controller = WindowResizeController.instance;
  Size? _liveSize;
  Size? _committedSize;
  Size? _liveWindowSize;
  Size? _committedWindowSize;
  Widget? _frozenChild;
  Timer? _throttleTimer;

  @override
  void initState() {
    super.initState();
    _controller.isResizing.addListener(_onResizeChanged);
  }

  @override
  void dispose() {
    _controller.isResizing.removeListener(_onResizeChanged);
    _throttleTimer?.cancel();
    super.dispose();
  }

  void _onResizeChanged() {
    if (!mounted) return;
    _throttleTimer?.cancel();
    _throttleTimer = null;
    _committedSize = _liveSize;
    _committedWindowSize = _liveWindowSize;
    _frozenChild = _controller.isResizing.value ? widget.child : null;
    setState(() {});
  }

  void _scheduleThrottle() {
    final interval = widget.throttleInterval;
    if (interval == null || _throttleTimer != null) return;
    _throttleTimer = Timer(interval, () {
      _throttleTimer = null;
      if (!mounted || !_controller.isResizing.value) return;
      setState(() {
        _committedSize = _liveSize;
        _committedWindowSize = _liveWindowSize;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final view = View.of(context);
    final windowSize = view.physicalSize.isEmpty
        ? media.size
        : view.physicalSize / view.devicePixelRatio;
    final displayChild = _frozenChild ?? widget.child;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.hasBoundedWidth || !constraints.hasBoundedHeight) {
          return widget.child;
        }
        final live = constraints.biggest;
        _liveSize = live;
        _liveWindowSize = windowSize;
        if (!_controller.isResizing.value) {
          _committedSize = live;
          _committedWindowSize = windowSize;
          return widget.child;
        }
        _committedSize ??= live;
        _committedWindowSize ??= windowSize;
        final committed = _committedSize!;
        if (committed == live) return displayChild;
        _scheduleThrottle();
        return ClipRect(
          child: OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: committed.width,
            maxWidth: committed.width,
            minHeight: committed.height,
            maxHeight: committed.height,
            child: MediaQuery(
              data: media.copyWith(
                size: _committedWindowSize ?? media.size,
              ),
              child: RepaintBoundary(child: displayChild),
            ),
          ),
        );
      },
    );
  }
}
