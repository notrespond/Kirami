import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// Consumes pointer-scroll events that were not handled by a scrollable inside
/// a floating popup, preventing the page behind it from wheel-scrolling.
///
/// Flutter dispatches pointer signals from the innermost hit-test target
/// outward and the first registered resolver callback wins. An inner
/// [Scrollable] registers first when it can consume the event; events landing
/// on popup padding/headers or at scroll bounds fall through to this barrier
/// and are swallowed here before reaching ancestor scrollables.
class PopupScrollBarrier extends StatelessWidget {
  const PopupScrollBarrier({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerSignal: (event) {
        if (event is PointerScrollEvent) {
          GestureBinding.instance.pointerSignalResolver.register(
            event,
            (PointerSignalEvent _) {},
          );
        }
      },
      child: child,
    );
  }
}
