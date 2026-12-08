import 'package:flutter/material.dart';

import '../../../../models/message_models.dart';
import '../../../widgets/bili_motion.dart';

/// Fluent Design NavigationView-inspired left rail with Material 3 tonal pills
/// and WinUI 3 vertical accent indicator bars.
class MessageNavSidebar extends StatelessWidget {
  const MessageNavSidebar({
    super.key,
    required this.selected,
    required this.unread,
    required this.onSelect,
    this.compact = false,
  });

  final MessageCategory selected;
  final MessageUnreadSummary unread;
  final ValueChanged<MessageCategory> onSelect;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hairline = cs.onSurface.withValues(alpha: isDark ? 0.06 : 0.08);
    if (compact) {
      return Container(
        decoration: BoxDecoration(
          color: cs.surfaceContainerLow,
          border: Border(bottom: BorderSide(color: hairline)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final cat in MessageCategory.values) ...[
                _CompactNavChip(
                  category: cat,
                  selected: cat == selected,
                  count: unread.countFor(cat),
                  onTap: () => onSelect(cat),
                ),
                const SizedBox(width: 6),
              ],
            ],
          ),
        ),
      );
    }

    return Container(
      width: 208,
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        border: Border(right: BorderSide(color: hairline)),
      ),
      padding: const EdgeInsets.fromLTRB(10, 14, 10, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 2, 10, 12),
            child: Row(
              children: [
                Text(
                  '消息中心',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                  ),
                ),
                const Spacer(),
                if (unread.total > 0)
                  _UnreadPill(
                    count: unread.total,
                    background: cs.primaryContainer,
                    foreground: cs.onPrimaryContainer,
                  ),
              ],
            ),
          ),
          for (final cat in MessageCategory.values) ...[
            _FluentNavItem(
              category: cat,
              selected: cat == selected,
              count: unread.countFor(cat),
              onTap: () => onSelect(cat),
            ),
            const SizedBox(height: 3),
          ],
        ],
      ),
    );
  }
}

class _FluentNavItem extends StatefulWidget {
  const _FluentNavItem({
    required this.category,
    required this.selected,
    required this.count,
    required this.onTap,
  });

  final MessageCategory category;
  final bool selected;
  final int count;
  final VoidCallback onTap;

  @override
  State<_FluentNavItem> createState() => _FluentNavItemState();
}

class _FluentNavItemState extends State<_FluentNavItem> {
  bool _hover = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final selected = widget.selected;
    final bg = selected
        ? Color.alphaBlend(
            cs.primary.withValues(alpha: _hover ? 0.16 : 0.12),
            cs.surfaceContainer,
          )
        : _pressed
        ? cs.onSurface.withValues(alpha: 0.08)
        : _hover
        ? cs.onSurface.withValues(alpha: 0.05)
        : Colors.transparent;

    return Semantics(
      button: true,
      selected: selected,
      label: widget.category.label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _pressed = true),
          onTapUp: (_) => setState(() => _pressed = false),
          onTapCancel: () => setState(() => _pressed = false),
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: kMicroMotion,
            curve: kCurveM3,
            height: 40,
            padding: const EdgeInsets.only(right: 10),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(_pressed ? 10 : 8),
            ),
            child: Row(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: kCurveSpring,
                  width: 3,
                  height: selected ? 18 : 0,
                  decoration: BoxDecoration(
                    color: selected ? cs.primary : Colors.transparent,
                    borderRadius: BorderRadius.circular(1.5),
                  ),
                ),
                const SizedBox(width: 9),
                Icon(
                  selected ? widget.category.activeIcon : widget.category.icon,
                  size: 18,
                  color: selected ? cs.primary : cs.onSurfaceVariant,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    widget.category.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: selected ? cs.onSurface : cs.onSurfaceVariant,
                    ),
                  ),
                ),
                if (widget.count > 0)
                  _UnreadPill(
                    count: widget.count,
                    background: selected
                        ? cs.primary
                        : cs.secondaryContainer,
                    foreground: selected
                        ? cs.onPrimary
                        : cs.onSecondaryContainer,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CompactNavChip extends StatelessWidget {
  const _CompactNavChip({
    required this.category,
    required this.selected,
    required this.count,
    required this.onTap,
  });

  final MessageCategory category;
  final bool selected;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: kMicroMotion,
        curve: kCurveM3,
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: selected ? cs.secondaryContainer : cs.surfaceContainer,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected
                ? cs.primary.withValues(alpha: 0.25)
                : cs.onSurface.withValues(alpha: isDark ? 0.06 : 0.08),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              selected ? category.activeIcon : category.icon,
              size: 15,
              color: selected ? cs.onSecondaryContainer : cs.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Text(
              category.label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected ? cs.onSecondaryContainer : cs.onSurfaceVariant,
              ),
            ),
            if (count > 0) ...[
              const SizedBox(width: 6),
              _UnreadPill(
                count: count,
                background: cs.primary,
                foreground: cs.onPrimary,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _UnreadPill extends StatelessWidget {
  const _UnreadPill({
    required this.count,
    required this.background,
    required this.foreground,
  });

  final int count;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    final label = count > 99 ? '99+' : '$count';
    return Container(
      constraints: const BoxConstraints(minWidth: 18),
      height: 18,
      padding: const EdgeInsets.symmetric(horizontal: 5),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          height: 1,
          fontWeight: FontWeight.w600,
          color: foreground,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}
