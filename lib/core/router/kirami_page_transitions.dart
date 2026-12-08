import 'package:flutter/material.dart';

/// Shared zero-displacement desktop fade transition (`150ms` in `easeOutCubic`,
/// `110ms` out `easeOut`), replacing Flutter's default `ZoomPageTransitions`
/// and `FadeUpwardsPageTransitions` fallbacks as well as custom vertical slides
/// or scales that jitter small text/SVGs on Windows.
class KiramiDesktopFadeTransitionBuilder extends PageTransitionsBuilder {
  const KiramiDesktopFadeTransitionBuilder();

  static const Duration enterDuration = Duration(milliseconds: 150);
  static const Duration exitDuration = Duration(milliseconds: 110);

  static final Animatable<double> _enterFade = Tween<double>(
    begin: 0.0,
    end: 1.0,
  ).chain(CurveTween(curve: Curves.easeOutCubic));

  static final Animatable<double> _exitFade = Tween<double>(
    begin: 1.0,
    end: 0.0,
  ).chain(CurveTween(curve: Curves.easeOut));

  /// Returns whether [platform] should use desktop pure-fade transitions.
  static bool isDesktopPlatform(TargetPlatform platform) =>
      platform == TargetPlatform.windows ||
      platform == TargetPlatform.linux ||
      platform == TargetPlatform.macOS;

  @override
  Duration get transitionDuration => enterDuration;

  @override
  Duration get reverseTransitionDuration => exitDuration;

  /// Pure opacity fade for desktop routes, dialogs, and overlays with zero
  /// horizontal/vertical translation and zero scaling.
  static Widget buildFade(
    BuildContext context,
    Animation<double> animation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return DualTransitionBuilder(
      animation: animation,
      forwardBuilder: (context, anim, builtChild) => FadeTransition(
        opacity: _enterFade.animate(anim),
        child: builtChild,
      ),
      reverseBuilder: (context, anim, builtChild) => FadeTransition(
        opacity: _exitFade.animate(anim),
        child: builtChild,
      ),
      child: child,
    );
  }

  /// Adapter matching [RouteTransitionsBuilder] for `CustomTransitionPage` and
  /// `showGeneralDialog`.
  static Widget buildRouteTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => buildFade(context, animation, child);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => buildFade(context, animation, child);
}
