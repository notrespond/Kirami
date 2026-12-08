import 'package:flutter/material.dart';

/// Shared clock for matte skeleton bones.
///
/// All bones inside one scope breathe in sync for 1600ms with a very light
/// ease-in-out opacity change. There is no gradient sweep and no highlight.
class BiliSkeletonScope extends StatefulWidget {
  const BiliSkeletonScope({super.key, required this.child});

  final Widget child;

  static _BiliSkeletonInherited? _maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_BiliSkeletonInherited>();

  @override
  State<BiliSkeletonScope> createState() => _BiliSkeletonScopeState();
}

class _BiliSkeletonScopeState extends State<BiliSkeletonScope>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _breath;
  bool _disabled = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    );
    _breath = CurvedAnimation(parent: _controller, curve: Curves.easeInOutSine);
    _controller.repeat(reverse: true);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disabled = MediaQuery.disableAnimationsOf(context);
    if (disabled == _disabled) return;
    _disabled = disabled;
    if (disabled) {
      _controller.stop();
      _controller.value = 0.5;
    } else {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: _BiliSkeletonInherited(
        animation: _breath,
        enabled: !_disabled,
        child: widget.child,
      ),
    );
  }
}

class _BiliSkeletonInherited extends InheritedWidget {
  const _BiliSkeletonInherited({
    required this.animation,
    required this.enabled,
    required super.child,
  });

  final Animation<double> animation;
  final bool enabled;

  @override
  bool updateShouldNotify(_BiliSkeletonInherited oldWidget) =>
      oldWidget.animation != animation || oldWidget.enabled != enabled;
}

/// A single matte bone. Solid tint only: no border, no shadow, no sweep.
class BiliMatteBone extends StatelessWidget {
  const BiliMatteBone({
    super.key,
    this.width,
    this.height = 12,
    this.borderRadius = 6,
  });

  final double? width;
  final double height;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final scope = BiliSkeletonScope._maybeOf(context);
    if (scope == null || !scope.enabled) {
      return _bone(context, 0.5);
    }
    return AnimatedBuilder(
      animation: scope.animation,
      builder: (context, _) => _bone(context, scope.animation.value),
    );
  }

  Widget _bone(BuildContext context, double breath) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final alpha = dark ? 0.035 + 0.03 * breath : 0.04 + 0.03 * breath;
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: (dark ? Colors.white : Colors.black).withValues(alpha: alpha),
        borderRadius: BorderRadius.circular(borderRadius),
      ),
    );
  }
}

/// A few stacked matte lines, useful for comment / danmaku skeleton rows.
class BiliMatteSkeletonLines extends StatelessWidget {
  const BiliMatteSkeletonLines({
    super.key,
    this.lines = 5,
    this.lineHeight = 12,
    this.spacing = 10,
    this.widthFactors = const [1.0, 0.86, 0.94, 0.7, 0.9],
  });

  final int lines;
  final double lineHeight;
  final double spacing;
  final List<double> widthFactors;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var index = 0; index < lines; index++) ...[
          if (index > 0) SizedBox(height: spacing),
          FractionallySizedBox(
            widthFactor: widthFactors[index % widthFactors.length],
            child: BiliMatteBone(height: lineHeight),
          ),
        ],
      ],
    );
  }
}
