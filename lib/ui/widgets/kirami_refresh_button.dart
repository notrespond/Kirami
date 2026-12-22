import 'package:flutter/material.dart';

import 'bili_motion.dart';

/// Unified content refresh control ("换一换" / refresh icon).
///
/// While [loading] the refresh glyph makes one continuous clockwise turn every
/// 750ms. When loading ends the controller animates forward to 1.0 from its
/// current angle with [Curves.easeOutCubic], then silently returns to 0 — the
/// visual is a complete forward turn, never a reversed or snapped icon.
class KiramiRefreshButton extends StatefulWidget {
  const KiramiRefreshButton({
    super.key,
    required this.loading,
    required this.onPressed,
    this.label = '换一换',
    this.iconSize = 14,
    this.buttonSize,
    this.borderRadius,
    this.hoverBorderRadius,
    this.backgroundColor,
    this.tooltip,
  });

  final bool loading;

  /// Pass null to render the icon-only header variant.
  final String? label;

  /// Null while the page is not ready; the button stays visually neutral.
  final VoidCallback? onPressed;

  final double iconSize;
  final double? buttonSize;
  final BorderRadius? borderRadius;
  final BorderRadius? hoverBorderRadius;
  final Color? backgroundColor;
  final String? tooltip;

  @override
  State<KiramiRefreshButton> createState() => _KiramiRefreshButtonState();
}

class _KiramiRefreshButtonState extends State<KiramiRefreshButton>
    with SingleTickerProviderStateMixin {
  static const _period = Duration(milliseconds: 750);

  late final AnimationController _rotation;
  bool _hover = false;

  @override
  void initState() {
    super.initState();
    _rotation = AnimationController(vsync: this, duration: _period);
    if (widget.loading) _rotation.repeat();
  }

  @override
  void didUpdateWidget(covariant KiramiRefreshButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.loading == widget.loading) return;
    _syncRotation();
  }

  void _syncRotation() {
    if (widget.loading) {
      _rotation.repeat();
      return;
    }
    final remaining = (1 - _rotation.value) * _period.inMilliseconds;
    final milliseconds = remaining.round().clamp(120, _period.inMilliseconds);
    _rotation
        .animateTo(
          1,
          duration: Duration(milliseconds: milliseconds),
          curve: Curves.easeOutCubic,
        )
        .whenCompleteOrCancel(() {
          if (mounted && !widget.loading) _rotation.value = 0;
        });
  }

  @override
  void dispose() {
    _rotation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final iconOnly = widget.label == null;
    final restBg = widget.backgroundColor ?? cs.onSurface.withValues(alpha: 0.06);
    final hoverBg = widget.backgroundColor == null
        ? cs.onSurface.withValues(alpha: 0.11)
        : Color.alphaBlend(
            cs.onSurface.withValues(
              alpha: Theme.of(context).brightness == Brightness.dark
                  ? 0.08
                  : 0.06,
            ),
            restBg,
          );
    final background = widget.loading
        ? (widget.backgroundColor == null
              ? cs.primary.withValues(alpha: 0.12)
              : Color.alphaBlend(cs.primary.withValues(alpha: 0.12), restBg))
        : _hover
        ? hoverBg
        : restBg;
    final iconColor = widget.loading ? cs.primary : cs.onSurfaceVariant;
    final textColor = widget.loading
        ? cs.onSurface.withValues(alpha: 0.85)
        : cs.onSurfaceVariant;
    final icon = RotationTransition(
      turns: _rotation,
      child: Icon(
        Icons.refresh_rounded,
        size: widget.iconSize,
        color: iconColor,
      ),
    );
    final boxSize = widget.buttonSize ?? (widget.iconSize + 16);
    final resolvedRadius = _hover
        ? (widget.hoverBorderRadius ??
              widget.borderRadius ??
              BorderRadius.circular(8))
        : (widget.borderRadius ?? BorderRadius.circular(8));
    final content = iconOnly
        ? SizedBox(
            width: boxSize,
            height: boxSize,
            child: Center(child: icon),
          )
        : Padding(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                icon,
                const SizedBox(width: 4),
                Text(
                  widget.label!,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w500,
                    color: textColor,
                  ),
                ),
              ],
            ),
          );
    Widget button = Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: widget.onPressed == null
            ? null
            : () {
                if (!widget.loading) widget.onPressed!();
              },
        onHover: (value) {
          if (_hover != value) setState(() => _hover = value);
        },
        borderRadius: resolvedRadius,
        splashFactory: NoSplash.splashFactory,
        hoverColor: Colors.transparent,
        highlightColor: Colors.transparent,
        focusColor: Colors.transparent,
        child: AnimatedContainer(
          key: const Key('kirami-refresh-surface'),
          duration: kMicroMotion,
          curve: kCurveM3,
          decoration: BoxDecoration(
            color: background,
            borderRadius: resolvedRadius,
          ),
          child: content,
        ),
      ),
    );
    final tooltip = widget.tooltip;
    if (tooltip != null) {
      button = Tooltip(message: tooltip, child: button);
    }
    return button;
  }
}
