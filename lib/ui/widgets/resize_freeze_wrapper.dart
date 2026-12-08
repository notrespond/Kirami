import 'dart:async';
import 'dart:ui' show FlutterView;

import 'package:flutter/material.dart';

/// Keeps the last stable layout during native window resizing. The window and
/// its themed background still resize immediately; its child reflows once the
/// latest dimensions have been stable for 75 ms. No subtree is replaced by an
/// image, so routes, input, scroll state and asynchronous work remain alive.
class ResizeFreezeWrapper extends StatefulWidget {
  const ResizeFreezeWrapper({
    super.key,
    required this.child,
    this.backgroundColor,
  });

  final Widget child;
  final Color? backgroundColor;

  @override
  State<ResizeFreezeWrapper> createState() => _ResizeFreezeWrapperState();
}

class _ResizeFreezeWrapperState extends State<ResizeFreezeWrapper>
    with WidgetsBindingObserver {
  FlutterView? _view;
  Size? _windowSize;
  Size? _stableWindowSize;
  Size? _stableSize;
  Size? _pendingSize;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _view = View.of(context);
    _windowSize ??= _logicalWindowSize;
  }

  Size? get _logicalWindowSize {
    final view = _view;
    if (view == null || view.physicalSize.isEmpty) return null;
    return view.physicalSize / view.devicePixelRatio;
  }

  @override
  void didChangeMetrics() {
    final size = _logicalWindowSize;
    // Keyboard/view-inset notifications with unchanged window dimensions must
    // not restart a resize or delay text input.
    if (size == null || size == _windowSize) return;
    _windowSize = size;
    _scheduleCommit();
  }

  void _scheduleCommit() {
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 75), () {
      _timer = null;
      if (!mounted || _pendingSize == null) return;
      setState(() {
        _stableSize = _pendingSize;
        _stableWindowSize = _windowSize;
        _pendingSize = null;
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final background =
        widget.backgroundColor ??
        Theme.of(context).colorScheme.surfaceContainerLow;
    return LayoutBuilder(
      builder: (context, constraints) {
        // This wrapper is intended for the bounded AppShell viewport.
        if (!constraints.hasBoundedWidth || !constraints.hasBoundedHeight) {
          return widget.child;
        }
        final available = constraints.biggest;
        if (_stableSize == null) {
          _stableSize = available;
          _stableWindowSize = _windowSize;
        } else if (available != (_pendingSize ?? _stableSize)) {
          if (_windowSize == _stableWindowSize && _timer == null) {
            // Parent/keyboard constraints changed without a native window resize.
            _stableSize = available;
          } else {
            _pendingSize = available;
            if (_timer == null) _scheduleCommit();
          }
        }
        final stable = _stableSize!;
        return ColoredBox(
          color: background,
          child: ClipRect(
            child: OverflowBox(
              alignment: Alignment.topLeft,
              minWidth: stable.width,
              maxWidth: stable.width,
              minHeight: stable.height,
              maxHeight: stable.height,
              child: MediaQuery(
                data: media.copyWith(size: _stableWindowSize ?? media.size),
                child: RepaintBoundary(child: widget.child),
              ),
            ),
          ),
        );
      },
    );
  }
}
