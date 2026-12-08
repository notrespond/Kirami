import 'package:flutter/material.dart';

/// Applies a pure 120ms opacity fade-in (`0.0 -> 1.0`, zero translation,
/// zero height clipping) the first time [rpid] is shown in the active list.
/// Already-revealed items render statically at `opacity: 1.0` when recycled
/// during scrolling.
class CommentFadeOnce extends StatefulWidget {
  const CommentFadeOnce({
    super.key,
    required this.rpid,
    required this.revealedRpids,
    required this.child,
  });

  final int rpid;
  final Set<int> revealedRpids;
  final Widget child;

  @override
  State<CommentFadeOnce> createState() => _CommentFadeOnceState();
}

class _CommentFadeOnceState extends State<CommentFadeOnce>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  Animation<double>? _opacity;

  @override
  void initState() {
    super.initState();
    final firstReveal = widget.rpid == 0 || widget.revealedRpids.add(widget.rpid);
    if (firstReveal && widget.rpid != 0) {
      final ctrl = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 120),
      );
      _controller = ctrl;
      _opacity = CurvedAnimation(parent: ctrl, curve: Curves.easeOut);
      ctrl.forward();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null && MediaQuery.disableAnimationsOf(context)) {
      _controller!.value = 1.0;
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final opacity = _opacity;
    if (opacity == null) return widget.child;
    return FadeTransition(opacity: opacity, child: widget.child);
  }
}
