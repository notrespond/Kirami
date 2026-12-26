import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'matte_popover.dart';

class PiliPopoverMenuItem<T> {
  const PiliPopoverMenuItem({
    required this.value,
    required this.label,
    this.key,
    this.icon,
    this.selected = false,
    this.enabled = true,
    this.trailing,
    this.dividerAfter = false,
    this.isHeader = false,
    this.tooltip,
    this.opacity = 1,
  });

  final T value;
  final String label;
  final Key? key;
  final IconData? icon;
  final bool selected;
  final bool enabled;
  final Widget? trailing;
  final bool dividerAfter;

  /// A non-interactive section label (for example 「较慢 / 备用源」).
  final bool isHeader;
  final String? tooltip;

  /// Dims a row without disabling it (used for slow/standby sources).
  final double opacity;
}

/// Global matte popover used by the settings page and the anime menus.
///
/// The menu follows the trigger with a [CompositedTransformFollower], flips
/// above when there is not enough room below, clamps horizontally to the
/// viewport, and closes on an outside tap through a transparent full-screen
/// barrier. It never uses [BackdropFilter].
class PiliPopoverMenu<T> extends StatefulWidget {
  const PiliPopoverMenu({
    super.key,
    this.trigger,
    this.triggerBuilder,
    required this.items,
    this.onSelected,
    this.width = 200,
    this.offset = const Offset(0, 6),
    this.tooltip,
  }) : assert(
         trigger != null || triggerBuilder != null,
         'Either trigger or triggerBuilder must be provided.',
       );

  final Widget? trigger;
  final Widget Function(BuildContext context, bool open)? triggerBuilder;
  final List<PiliPopoverMenuItem<T>> items;
  final ValueChanged<T>? onSelected;
  final double width;
  final Offset offset;
  final String? tooltip;

  @override
  State<PiliPopoverMenu<T>> createState() => _PiliPopoverMenuState<T>();
}

class _PiliPopoverMenuState<T> extends State<PiliPopoverMenu<T>>
    with SingleTickerProviderStateMixin {
  final OverlayPortalController _portal = OverlayPortalController();
  final LayerLink _link = LayerLink();
  final GlobalKey _targetKey = GlobalKey();
  late final AnimationController _controller;
  late final CurvedAnimation _curve;
  bool _open = false;
  bool _above = false;
  Offset _followerOffset = Offset.zero;
  double _maxHeight = _maxMenuHeight;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: kMattePopoverEnterDuration,
      reverseDuration: kMattePopoverExitDuration,
    )..addStatusListener(_handleAnimationStatus);
    _curve = CurvedAnimation(
      parent: _controller,
      curve: kMattePopoverEnterCurve,
      reverseCurve: kMattePopoverExitCurve,
    );
  }

  void _handleAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && !_open && _portal.isShowing) {
      if (mounted) {
        _portal.hide();
      }
    }
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_handleAnimationStatus);
    _curve.dispose();
    _controller.dispose();
    super.dispose();
  }

  double get _estimatedHeight {
    final rows = widget.items.where((item) => !item.isHeader).length * 36;
    final headers = widget.items.where((item) => item.isHeader).length * 24;
    final dividers = widget.items.where((item) => item.dividerAfter).length * 9;
    return (rows + headers + dividers + 12)
        .clamp(0.0, _maxMenuHeight)
        .toDouble();
  }

  static const _maxMenuHeight = 340.0;

  void _toggle() {
    if (_open) {
      _close();
    } else {
      _openMenu();
    }
  }

  void _openMenu() {
    final target = _targetKey.currentContext?.findRenderObject() as RenderBox?;
    if (target == null) return;
    final origin = target.localToGlobal(Offset.zero);
    final screen = MediaQuery.sizeOf(context);
    final menuHeight = _estimatedHeight;
    final spaceBelow =
        screen.height - origin.dy - target.size.height - widget.offset.dy - 8;
    final spaceAbove = origin.dy - widget.offset.dy - 8;
    // Flip only when the upper side genuinely has more usable room. In a short
    // bottom sheet neither side fits a 340px menu, so stay below and let the
    // constrained menu scroll instead of running off the top edge.
    _above = spaceBelow < menuHeight && spaceAbove > spaceBelow;
    final available = _above ? spaceAbove : spaceBelow;
    _maxHeight = available.clamp(120.0, _maxMenuHeight).toDouble();
    final maxLeft = screen.width - widget.width - 8;
    final left = origin.dx.clamp(8.0, maxLeft < 8 ? 8.0 : maxLeft);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final snappedLeft = snapPopoverCoordinate(left, dpr);
    final verticalAnchor = _above
        ? origin.dy - widget.offset.dy
        : origin.dy + target.size.height + widget.offset.dy;
    final snappedAnchor = snapPopoverCoordinate(verticalAnchor, dpr);
    _followerOffset = Offset(
      snappedLeft - origin.dx,
      snappedAnchor -
          (_above ? origin.dy : origin.dy + target.size.height),
    );
    setState(() => _open = true);
    if (!_portal.isShowing) {
      _portal.show();
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
    } else {
      _controller.forward();
    }
  }

  void _close() {
    if (!_open && !_portal.isShowing) return;
    setState(() => _open = false);
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 0;
      if (_portal.isShowing) {
        _portal.hide();
      }
      return;
    }
    if (_controller.isDismissed) {
      if (_portal.isShowing) {
        _portal.hide();
      }
      return;
    }
    _controller.reverse();
  }

  @override
  Widget build(BuildContext context) {
    final triggerChild =
        widget.triggerBuilder?.call(context, _open) ?? widget.trigger!;
    Widget trigger = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _toggle,
      child: triggerChild,
    );
    if (widget.tooltip != null) {
      trigger = Tooltip(message: widget.tooltip!, child: trigger);
    }
    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: _buildOverlay,
      child: CompositedTransformTarget(
        key: _targetKey,
        link: _link,
        child: trigger,
      ),
    );
  }

  Widget _buildOverlay(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final cs = Theme.of(context).colorScheme;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final frameInset = snapPopoverCoordinate(7.0, dpr);
    final shellPadding = (frameInset - 1.0).clamp(0.0, double.infinity);
    final shellColor = dark ? cs.surfaceContainer : Colors.white;
    final borderColor = dark
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.black.withValues(alpha: 0.08);
    final hoverColor = dark
        ? cs.surfaceContainerHighest
        : cs.surfaceContainerHigh;
    final selectedColor = cs.primary.withValues(alpha: 0.14);
    final menu = Container(
      key: const Key('pili-popover-menu'),
      width: widget.width,
      decoration: BoxDecoration(
        color: shellColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.38 : 0.18),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      padding: EdgeInsets.all(shellPadding),
      child: Material(
        color: Colors.transparent,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: (_maxHeight - frameInset * 2)
                .clamp(0.0, double.infinity)
                .toDouble(),
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final item in widget.items) ...[
                  if (item.isHeader)
                    Container(
                      key: item.key,
                      height: 24,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      alignment: Alignment.centerLeft,
                      child: Text(
                        item.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w500,
                          color: cs.onSurfaceVariant.withValues(alpha: 0.55),
                        ),
                      ),
                    )
                  else
                    Tooltip(
                      message: item.tooltip ?? item.label,
                      waitDuration: const Duration(milliseconds: 600),
                      child: InkWell(
                        key: item.key,
                        onTap: item.enabled
                            ? () {
                                _close();
                                widget.onSelected?.call(item.value);
                              }
                            : null,
                        borderRadius: BorderRadius.circular(8),
                        hoverColor: hoverColor,
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 36),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: item.selected
                                ? selectedColor
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: _maybeDimRow(
                            item.opacity,
                            Row(
                              children: [
                                if (item.icon != null) ...[
                                  Icon(
                                    item.icon,
                                    size: 16,
                                    color: item.selected
                                        ? cs.primary
                                        : item.enabled
                                        ? (dark
                                              ? const Color(0xFFD4D4D8)
                                              : cs.onSurfaceVariant)
                                        : cs.onSurfaceVariant.withValues(
                                            alpha: 0.4,
                                          ),
                                  ),
                                  const SizedBox(width: 8),
                                ],
                                Expanded(
                                  child: Text(
                                    item.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w500,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                      color: item.selected
                                          ? cs.primary
                                          : item.enabled
                                          ? (dark
                                                ? const Color(0xFFD4D4D8)
                                                : cs.onSurfaceVariant)
                                          : cs.onSurfaceVariant.withValues(
                                              alpha: 0.4,
                                            ),
                                    ),
                                  ),
                                ),
                                if (item.trailing != null) ...[
                                  const SizedBox(width: 8),
                                  item.trailing!,
                                ],
                                if (item.selected) ...[
                                  const SizedBox(width: 8),
                                  Icon(
                                    Icons.check_rounded,
                                    size: 16,
                                    color: cs.primary,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (item.dividerAfter)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Divider(
                        height: 1,
                        thickness: 1,
                        color: borderColor,
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    return SizedBox.expand(
      child: Stack(
        fit: StackFit.loose,
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _close,
              child: const SizedBox.expand(),
            ),
          ),
          CompositedTransformFollower(
            link: _link,
            showWhenUnlinked: false,
            targetAnchor: _above ? Alignment.topLeft : Alignment.bottomLeft,
            followerAnchor: _above ? Alignment.bottomLeft : Alignment.topLeft,
            offset: _followerOffset,
            child: MattePopoverFade(
              animation: _curve,
              child: RepaintBoundary(
                child: _above
                    ? _PixelSnappedHeight(devicePixelRatio: dpr, child: menu)
                    : menu,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Widget _maybeDimRow(double opacity, Widget child) {
  if (opacity >= 1.0) return child;
  return Opacity(opacity: opacity, child: child);
}

/// Rounds the laid-out height up to whole physical pixels so an upward-flipped
/// popover anchored at its bottom edge still starts its top edge and text rows
/// on integer physical pixels at fractional Windows DPI scales (e.g. 125%).
class _PixelSnappedHeight extends SingleChildRenderObjectWidget {
  const _PixelSnappedHeight({
    required this.devicePixelRatio,
    required super.child,
  });

  final double devicePixelRatio;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPixelSnappedHeight(devicePixelRatio);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderPixelSnappedHeight renderObject,
  ) {
    renderObject.devicePixelRatio = devicePixelRatio;
  }
}

class _RenderPixelSnappedHeight extends RenderShiftedBox {
  _RenderPixelSnappedHeight(this._devicePixelRatio) : super(null);

  double _devicePixelRatio;

  set devicePixelRatio(double value) {
    if (_devicePixelRatio == value) return;
    _devicePixelRatio = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(constraints, parentUsesSize: true);
    var height = child.size.height;
    if (_devicePixelRatio.isFinite && _devicePixelRatio > 0) {
      height = (height * _devicePixelRatio).ceilToDouble() / _devicePixelRatio;
    }
    size = constraints.constrain(Size(child.size.width, height));
    (child.parentData! as BoxParentData).offset = Offset.zero;
  }
}
