import 'package:flutter/material.dart';

/// Fades peripheral player chrome back in after leaving fullscreen.
///
/// Only the surrounding bars/cards are wrapped; the video stage itself must
/// stay fully opaque, otherwise the exit would flash a black frame.
class KiramiChromeFade extends StatelessWidget {
  const KiramiChromeFade({
    super.key,
    required this.animate,
    required this.child,
  });

  final bool animate;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: animate ? 0.65 : 1, end: 1),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 140),
      curve: Curves.easeOutCubic,
      child: child,
      builder: (context, value, child) => Opacity(
        opacity: value.clamp(0.0, 1.0),
        child: child,
      ),
    );
  }
}
