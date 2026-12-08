import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'kirami_page_transitions.dart';

/// Shared transition for the three full-player routes (video, live, anime).
///
/// Desktop uses a zero-displacement opaque fade (`150ms` in / `110ms` out)
/// with no scaling or vertical drop, while mobile platforms preserve the native
/// horizontal parallax transition and swipe-back gesture behavior.
abstract final class PiliPlayerTransition {
  static const Duration enterDuration =
      KiramiDesktopFadeTransitionBuilder.enterDuration;
  static const Duration exitDuration =
      KiramiDesktopFadeTransitionBuilder.exitDuration;
  static const Duration mobileEnterDuration = Duration(milliseconds: 220);
  static const Duration mobileExitDuration = Duration(milliseconds: 200);

  static Duration enterDurationFor(TargetPlatform platform) =>
      KiramiDesktopFadeTransitionBuilder.isDesktopPlatform(platform)
      ? enterDuration
      : mobileEnterDuration;

  static Duration exitDurationFor(TargetPlatform platform) =>
      KiramiDesktopFadeTransitionBuilder.isDesktopPlatform(platform)
      ? exitDuration
      : mobileExitDuration;

  static Widget build(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final canvas = dark ? const Color(0xFF0B0B0F) : const Color(0xFFF6F6F9);
    final opaqueChild = ColoredBox(color: canvas, child: child);
    final platform = Theme.of(context).platform;
    if (!KiramiDesktopFadeTransitionBuilder.isDesktopPlatform(platform)) {
      return CupertinoPageTransition(
        primaryRouteAnimation: animation,
        secondaryRouteAnimation: secondaryAnimation,
        linearTransition: false,
        child: opaqueChild,
      );
    }
    return KiramiDesktopFadeTransitionBuilder.buildFade(
      context,
      animation,
      opaqueChild,
    );
  }
}

/// [PageRouteBuilder] variant for any direct `Navigator.push` into a player.
/// GoRouter-based routes reuse [PiliPlayerTransition] through `CustomTransitionPage`.
class PiliPlayerPageRoute<T> extends PageRouteBuilder<T> {
  PiliPlayerPageRoute({required WidgetBuilder builder, super.settings})
    : super(
        opaque: true,
        barrierDismissible: false,
        transitionDuration: PiliPlayerTransition.enterDurationFor(
          defaultTargetPlatform,
        ),
        reverseTransitionDuration: PiliPlayerTransition.exitDurationFor(
          defaultTargetPlatform,
        ),
        pageBuilder: (context, animation, secondaryAnimation) =>
            builder(context),
        transitionsBuilder: PiliPlayerTransition.build,
      );
}
