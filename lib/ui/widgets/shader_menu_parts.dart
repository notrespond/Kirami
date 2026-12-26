import 'package:flutter/material.dart';

import '../../core/player/shader_service.dart';
import '../../core/widgets/matte_popover.dart';
import 'bili_switch.dart';

/// Shared compact single-line shader profile option row used by both the main
/// video player dock and the anime/PGC player.
class ShaderOptionRow extends StatefulWidget {
  const ShaderOptionRow({
    super.key,
    required this.name,
    this.hint,
    this.recommended = false,
    this.showLast = false,
    required this.selected,
    required this.onTap,
  });

  final String name;
  final String? hint;
  final bool recommended;
  final bool showLast;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<ShaderOptionRow> createState() => _ShaderOptionRowState();
}

class _ShaderOptionRowState extends State<ShaderOptionRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    double snap(double v) => snapPopoverCoordinate(v, dpr);
    final background = widget.selected
        ? cs.secondaryContainer
        : _hover
        ? cs.onSurface.withValues(alpha: 0.06)
        : Colors.transparent;
    return Semantics(
      button: true,
      selected: widget.selected,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            height: snap(37),
            padding: EdgeInsets.symmetric(horizontal: snap(12)),
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(8),
            ),
            child: PixelSnappedVerticalCenter(
              devicePixelRatio: dpr,
              child: Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: AnimatedDefaultTextStyle(
                            duration: const Duration(milliseconds: 160),
                            curve: Curves.easeOutCubic,
                            style: DefaultTextStyle.of(context).style.copyWith(
                              color: widget.selected
                                  ? cs.onSecondaryContainer
                                  : cs.onSurface,
                            ),
                            child: Text(
                              widget.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w500,
                                height: 1.1,
                              ),
                            ),
                          ),
                        ),
                        if (widget.hint != null) ...[
                          const SizedBox(width: 6),
                          Text(
                            widget.hint!,
                            style: TextStyle(
                              fontSize: 11.5,
                              height: 1.1,
                              color: cs.onSurfaceVariant.withValues(
                                alpha: 0.65,
                              ),
                            ),
                          ),
                        ],
                        if (widget.recommended) ...[
                          const SizedBox(width: 6),
                          ShaderBadge(
                            label: '推荐',
                            background: cs.surfaceContainerHighest,
                            foreground: cs.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                        ],
                        const SizedBox(width: 4),
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 140),
                          switchInCurve: Curves.easeOut,
                          switchOutCurve: Curves.easeOut,
                          transitionBuilder: (child, animation) =>
                              FadeTransition(opacity: animation, child: child),
                          child: widget.showLast
                              ? ShaderBadge(
                                  key: const ValueKey('shader-last-badge'),
                                  label: '上次',
                                  background: cs.surfaceContainerHighest,
                                  foreground: cs.onSurfaceVariant,
                                  fontWeight: FontWeight.w500,
                                )
                              : const SizedBox.shrink(
                                  key: ValueKey('shader-last-badge-empty'),
                                ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 140),
                      switchInCurve: Curves.easeOut,
                      switchOutCurve: Curves.easeOut,
                      transitionBuilder: (child, animation) =>
                          FadeTransition(opacity: animation, child: child),
                      child: widget.selected
                          ? Icon(
                              Icons.check_rounded,
                              key: const ValueKey('shader-check'),
                              size: 16,
                              color: cs.primary,
                            )
                          : const SizedBox.shrink(
                              key: ValueKey('shader-check-empty'),
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ShaderBadge extends StatelessWidget {
  const ShaderBadge({
    super.key,
    required this.label,
    required this.background,
    required this.foreground,
    required this.fontWeight,
  });

  final String label;
  final Color background;
  final Color foreground;
  final FontWeight fontWeight;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1.5),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: fontWeight,
          height: 1.15,
          color: foreground,
        ),
      ),
    );
  }
}

class ShaderTierControl extends StatelessWidget {
  const ShaderTierControl({
    super.key,
    required this.selected,
    required this.onSelected,
  });

  final ShaderTier selected;
  final ValueChanged<ShaderTier> onSelected;

  static const double _segmentWidth = 40;
  static const double _height = 22;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    double snap(double v) => snapPopoverCoordinate(v, dpr);
    final segW = snap(_segmentWidth);
    final segH = snap(_height);
    final values = ShaderTier.values;
    final selectedIndex = values.indexOf(selected);
    final index = selectedIndex < 0 ? 0 : selectedIndex;
    return Container(
      padding: EdgeInsets.all(snap(2)),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(8),
      ),
      child: SizedBox(
        width: segW * values.length,
        height: segH,
        child: Stack(
          children: [
            AnimatedPositioned(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              left: index * segW,
              top: 0,
              bottom: 0,
              width: segW,
              child: DecoratedBox(
                key: const Key('shader-tier-indicator'),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
            ),
            Row(
              children: [
                for (final tier in values)
                  SizedBox(
                    width: segW,
                    height: segH,
                    child: _ShaderTierSegment(
                      key: ValueKey('shader-tier-${tier.name}'),
                      label: tier.label,
                      selected: tier == selected,
                      onTap: () => onSelected(tier),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ShaderTierSegment extends StatelessWidget {
  const _ShaderTierSegment({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Center(
          child: AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            style: DefaultTextStyle.of(context).style.copyWith(
              color: selected ? cs.onSurface : cs.onSurfaceVariant,
            ),
            child: Text(
              label,
              maxLines: 1,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shared compact `强制超分` toggle row with an inline tap tooltip.
class ShaderForceUpscaleRow extends StatelessWidget {
  const ShaderForceUpscaleRow({
    super.key,
    this.switchKey,
    required this.value,
    required this.onChanged,
  });

  final Key? switchKey;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    double snap(double v) => snapPopoverCoordinate(v, dpr);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: snap(12)),
      child: Row(
        children: [
          Text(
            '强制超分',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: cs.onSurface,
            ),
          ),
          const SizedBox(width: 4),
          Tooltip(
            message: '高分辨率或高帧率下仍强制超分',
            triggerMode: TooltipTriggerMode.tap,
            waitDuration: const Duration(milliseconds: 250),
            child: SizedBox(
              width: 20,
              height: 20,
              child: Icon(
                Icons.info_outline_rounded,
                size: 14,
                color: cs.onSurfaceVariant.withValues(alpha: 0.75),
              ),
            ),
          ),
          const Spacer(),
          BiliSwitch(
            key: switchKey,
            value: value,
            width: 38,
            height: 21,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}
