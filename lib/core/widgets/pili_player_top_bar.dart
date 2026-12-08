import 'package:flutter/material.dart';

/// Shared, borderless player header: a light back arrow immediately followed by
/// the video title. Used by the main video player, live rooms and the unified
/// anime/PGC player so the three surfaces cannot drift apart.
///
/// The bar deliberately has no card background, outline or pill. The only hover
/// affordance is a faint circular tint behind the arrow.
class PiliPlayerTopBar extends StatelessWidget {
  const PiliPlayerTopBar({
    super.key,
    required this.title,
    required this.onBack,
    this.subtitle,
    this.backTooltip = '返回',
    this.dark,
    this.padding = const EdgeInsets.fromLTRB(10, 0, 12, 0),
  });

  final String title;
  final String? subtitle;
  final VoidCallback onBack;
  final String backTooltip;

  /// Anime/PGC pages keep a fixed dark canvas even in light app themes, so they
  /// pass `true`; the main and live players follow the ambient theme.
  final bool? dark;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = dark ?? theme.brightness == Brightness.dark;
    final iconColor = isDark
        ? Colors.white70
        : theme.colorScheme.onSurfaceVariant;
    final titleColor = isDark ? Colors.white : theme.colorScheme.onSurface;
    final subtitleColor = isDark
        ? Colors.white54
        : theme.colorScheme.onSurfaceVariant;
    final resolvedTitle = title.trim().isEmpty ? '视频播放' : title.trim();
    final resolvedSubtitle = subtitle?.trim() ?? '';

    return ConstrainedBox(
      key: const Key('pili-player-top-bar'),
      constraints: const BoxConstraints(minHeight: 52),
      child: Padding(
        // The two text lines need breathing room: the fixed 42px bar clipped
        // the UP name's descender on Windows display scaling.
        padding: padding.add(const EdgeInsets.symmetric(vertical: 6)),
        child: Row(
          children: [
            _PiliPlayerBackButton(
              tooltip: backTooltip,
              iconColor: iconColor,
              hoverColor: iconColor.withValues(alpha: isDark ? 0.08 : 0.06),
              onTap: onBack,
            ),
            const SizedBox(width: 2),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    resolvedTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: titleColor,
                    ),
                  ),
                  if (resolvedSubtitle.isNotEmpty) ...[
                    const SizedBox(height: 1),
                    Text(
                      resolvedSubtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10, color: subtitleColor),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PiliPlayerBackButton extends StatefulWidget {
  const _PiliPlayerBackButton({
    required this.tooltip,
    required this.iconColor,
    required this.hoverColor,
    required this.onTap,
  });

  final String tooltip;
  final Color iconColor;
  final Color hoverColor;
  final VoidCallback onTap;

  @override
  State<_PiliPlayerBackButton> createState() => _PiliPlayerBackButtonState();
}

class _PiliPlayerBackButtonState extends State<_PiliPlayerBackButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 400),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          key: const Key('player-back-button'),
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: SizedBox(
            // 40x40 hit target with the same 34px visual circle.
            width: 40,
            height: 40,
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                curve: Curves.easeOutCubic,
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: _hover ? widget.hoverColor : Colors.transparent,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.arrow_back_rounded,
                  size: 19,
                  color: widget.iconColor,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
