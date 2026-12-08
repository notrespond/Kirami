import 'package:flutter/material.dart';

/// Compact primary version capsule used by the What's New and changelog
/// headers. No border; only a soft primary wash.
class VersionPill extends StatelessWidget {
  const VersionPill({super.key, required this.version});

  final String version;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: cs.primary.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        'v$version',
        style: TextStyle(
          color: cs.primary,
          fontSize: 12,
          height: 1,
          fontWeight: FontWeight.w500,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// Compact inline status capsule. Always sizes to its content; never expands
/// to fill the row.
class StatusTag extends StatelessWidget {
  const StatusTag({
    super.key,
    required this.label,
    required this.background,
    required this.foreground,
  });

  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 22,
      padding: const EdgeInsets.symmetric(horizontal: 9),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      // `widthFactor: 1` keeps the capsule at its content width; a Container
      // `alignment` would expand to the bounded width it receives.
      child: Center(
        widthFactor: 1,
        child: Text(
          label,
          maxLines: 1,
          style: TextStyle(
            color: foreground,
            fontSize: 11.5,
            height: 1,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class UpdateCloseButton extends StatefulWidget {
  const UpdateCloseButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  State<UpdateCloseButton> createState() => _UpdateCloseButtonState();
}

class _UpdateCloseButtonState extends State<UpdateCloseButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: '关闭',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _hover
                  ? cs.onSurface.withValues(alpha: 0.07)
                  : Colors.transparent,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.close_rounded,
              size: 18,
              color: cs.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

class QuietTextButton extends StatefulWidget {
  const QuietTextButton({
    super.key,
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback? onPressed;

  @override
  State<QuietTextButton> createState() => _QuietTextButtonState();
}

class _QuietTextButtonState extends State<QuietTextButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final enabled = widget.onPressed != null;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) {
        if (enabled) setState(() => _hover = true);
      },
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onPressed,
        child: AnimatedDefaultTextStyle(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          style: TextStyle(
            color: !enabled
                ? cs.onSurfaceVariant.withValues(alpha: 0.4)
                : _hover
                ? cs.onSurface
                : cs.onSurfaceVariant,
            fontSize: 13.5,
            fontWeight: FontWeight.w400,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
            child: Text(widget.label),
          ),
        ),
      ),
    );
  }
}
