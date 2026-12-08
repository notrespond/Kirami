import 'package:flutter/material.dart';

import '../../models/danmaku_comment.dart';
import 'bili_motion.dart';

/// Cursor-hover bar for a single danmaku.
///
/// The bar hugs the comment text and only clamps to 340px for genuinely long
/// danmaku, so a short comment never leaves a black slab on the right.
class DanmakuHoverCard extends StatelessWidget {
  const DanmakuHoverCard({
    super.key,
    required this.comment,
    required this.likes,
    required this.liked,
    required this.onLike,
    required this.onBlock,
    required this.onBackgroundTap,
  });

  final DanmakuComment comment;
  final int? likes;
  final bool liked;
  final VoidCallback onLike;
  final VoidCallback? onBlock;
  final VoidCallback onBackgroundTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onBackgroundTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: IntrinsicWidth(
          child: Container(
            key: const Key('danmaku-hover-card'),
            padding: const EdgeInsets.fromLTRB(12, 5, 8, 5),
            decoration: BoxDecoration(
              color: const Color(0xFF181A1E).withValues(alpha: 0.92),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Flexible(
                  child: Text(
                    comment.text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 11),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  width: 1,
                  height: 14,
                  color: Colors.white.withValues(alpha: 0.12),
                ),
                const SizedBox(width: 4),
                _HoverAction(
                  key: const Key('danmaku-hover-like'),
                  icon: liked
                      ? Icons.thumb_up_rounded
                      : Icons.thumb_up_outlined,
                  color: liked ? cs.primary : Colors.white70,
                  label: likes?.toString(),
                  tooltip: '点赞弹幕',
                  onTap: onLike,
                ),
                if (onBlock != null)
                  _HoverAction(
                    key: const Key('danmaku-hover-block'),
                    icon: Icons.block_rounded,
                    color: Colors.white70,
                    tooltip: '屏蔽该用户',
                    onTap: onBlock!,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HoverAction extends StatefulWidget {
  const _HoverAction({
    super.key,
    required this.icon,
    required this.color,
    required this.tooltip,
    required this.onTap,
    this.label,
  });

  final IconData icon;
  final Color color;
  final String tooltip;
  final VoidCallback onTap;
  final String? label;

  @override
  State<_HoverAction> createState() => _HoverActionState();
}

class _HoverActionState extends State<_HoverAction> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          behavior: HitTestBehavior.opaque,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: kCurveM3,
            height: 26,
            constraints: const BoxConstraints(minWidth: 26),
            padding: EdgeInsets.symmetric(
              horizontal: widget.label == null ? 0 : 4,
            ),
            decoration: BoxDecoration(
              color: _hover
                  ? Colors.white.withValues(alpha: 0.08)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(7),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(widget.icon, size: 13, color: widget.color),
                if (widget.label != null) ...[
                  const SizedBox(width: 2),
                  Text(
                    widget.label!,
                    style: TextStyle(
                      color: widget.color,
                      fontSize: 9.5,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
