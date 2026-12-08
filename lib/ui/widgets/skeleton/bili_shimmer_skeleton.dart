import 'package:flutter/material.dart';

import 'bili_matte_skeleton.dart';

/// Backwards-compatible name for the shared matte skeleton clock.
///
/// The old ShaderMask sweep has been removed; bones now breathe together with
/// one 1600ms controller per skeleton page.
class BiliShimmerScope extends StatelessWidget {
  const BiliShimmerScope({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => BiliSkeletonScope(child: child);
}

/// Backwards-compatible bone used by the existing skeleton templates.
///
/// It delegates to [BiliMatteBone], so all existing pages automatically lose
/// the diagonal light sweep and gain the low-contrast breathing tint.
class BiliSkeletonBone extends StatelessWidget {
  const BiliSkeletonBone({
    super.key,
    this.width,
    this.height = 12,
    this.borderRadius = 8,
  });

  final double? width;
  final double height;
  final double borderRadius;

  @override
  Widget build(BuildContext context) =>
      BiliMatteBone(width: width, height: height, borderRadius: borderRadius);
}
