import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

/// Exposes the player's single exit callback to any descendant (stage, dock,
/// shortcut handlers) without threading the parameter through every layer.
class PlayerExitScope extends InheritedWidget {
  const PlayerExitScope({
    super.key,
    required this.onExit,
    required super.child,
  });

  final VoidCallback onExit;

  static VoidCallback? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PlayerExitScope>()?.onExit;

  @override
  bool updateShouldNotify(PlayerExitScope oldWidget) =>
      oldWidget.onExit != onExit;
}

/// Routes the Windows mouse back button (XBUTTON1) into the player's single
/// exit path. Flutter's Windows embedder reports it as [kBackMouseButton].
class PlayerExitMouseListener extends StatelessWidget {
  const PlayerExitMouseListener({
    super.key,
    required this.onExit,
    required this.child,
  });

  final VoidCallback onExit;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        if ((event.buttons & kBackMouseButton) != 0) onExit();
      },
      child: child,
    );
  }
}

/// Pops the player route directly instead of [Navigator.maybePop].
///
/// Player pages install `PopScope(canPop: false)` so system back is routed
/// through their async exit path. That also makes `maybePop()` return without
/// popping when the exit path calls it, so the final step must use `pop()`.
/// Keep the `canPop()` guard for deep links that opened the player as the only
/// route.
///
/// The home page and several other entry points open `/player` with
/// `context.go`, which replaces the shell child instead of pushing a route.
/// In that case there is no page to pop, and a bare `pop()` guard would make
/// the back arrow / Esc / mouse back button look dead. Fall back to the home
/// shell so every exit path always leaves the player.
void popPlayerRoute(BuildContext context) {
  final navigator = Navigator.of(context);
  if (navigator.canPop()) {
    navigator.pop();
    return;
  }
  if (GoRouter.maybeOf(context) != null) {
    context.go('/');
  }
}
