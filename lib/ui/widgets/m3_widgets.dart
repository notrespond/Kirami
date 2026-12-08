import 'package:flutter/material.dart';

class M3Surface extends StatelessWidget {
  const M3Surface({
    super.key,
    required this.child,
    this.padding,
    this.color,
    this.radius = 20,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final Color? color;
  final double radius;

  @override
  Widget build(BuildContext context) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: color ?? Theme.of(context).colorScheme.surfaceContainer,
      borderRadius: BorderRadius.circular(radius),
    ),
    child: child,
  );
}
