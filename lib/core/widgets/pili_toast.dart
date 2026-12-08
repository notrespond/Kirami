import 'dart:async';

import 'package:flutter/material.dart';

enum PiliToastKind { info, success, warning, error }

class PiliToastAction {
  const PiliToastAction({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;
}

/// Desktop-sized floating feedback. One toast exists at a time, centred above
/// the content and never stretched across the window or over the nav rail.
abstract final class PiliToast {
  static OverlayEntry? _currentEntry;

  static void show(
    BuildContext context,
    String message, {
    PiliToastKind kind = PiliToastKind.info,
    IconData? icon,
    PiliToastAction? action,
    Duration? duration,
  }) {
    final overlay = Overlay.of(context, rootOverlay: true);
    final theme = Theme.of(context);
    _removeCurrent();
    late final OverlayEntry entry;
    entry = OverlayEntry(
      maintainState: true,
      builder: (_) => _PiliToastView(
        message: message,
        kind: kind,
        icon: icon,
        action: action,
        theme: theme,
        duration:
            duration ??
            (action == null
                ? const Duration(milliseconds: 2400)
                : const Duration(milliseconds: 4200)),
        onRemove: () {
          if (identical(_currentEntry, entry)) _removeCurrent();
        },
      ),
    );
    _currentEntry = entry;
    overlay.insert(entry);
  }

  static void dismiss() => _removeCurrent();

  static void _removeCurrent() {
    final entry = _currentEntry;
    _currentEntry = null;
    entry?.remove();
    entry?.dispose();
  }
}

class _PiliToastView extends StatefulWidget {
  const _PiliToastView({
    required this.message,
    required this.kind,
    required this.icon,
    required this.action,
    required this.theme,
    required this.duration,
    required this.onRemove,
  });

  final String message;
  final PiliToastKind kind;
  final IconData? icon;
  final PiliToastAction? action;
  final ThemeData theme;
  final Duration duration;
  final VoidCallback onRemove;

  @override
  State<_PiliToastView> createState() => _PiliToastViewState();
}

class _PiliToastViewState extends State<_PiliToastView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _opacity;
  DateTime? _deadline;
  Timer? _timer;
  Duration? _remaining;
  bool _exiting = false;
  bool _hovered = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 160),
      reverseDuration: const Duration(milliseconds: 130),
    )..addStatusListener(_onStatus);
    _opacity = _controller.drive(CurveTween(curve: Curves.easeOutCubic));
    _controller.forward();
    _arm(widget.duration);
  }

  void _arm(Duration duration) {
    _timer?.cancel();
    _deadline = DateTime.now().add(duration);
    _timer = Timer(duration, _exit);
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && _exiting) {
      widget.onRemove();
    }
  }

  void _exit() {
    if (_exiting || !mounted) return;
    _exiting = true;
    _timer?.cancel();
    _controller.reverse();
  }

  void _setHover(bool hovered) {
    if (_hovered == hovered) return;
    _hovered = hovered;
    if (hovered) {
      _timer?.cancel();
      _remaining = _deadline?.difference(DateTime.now()) ?? widget.duration;
      if (_remaining! < Duration.zero) _remaining = Duration.zero;
      return;
    }
    final remaining = _remaining ?? widget.duration;
    if (remaining <= Duration.zero) {
      _exit();
    } else {
      _arm(remaining);
    }
  }

  void _runAction() {
    final action = widget.action;
    if (action == null) return;
    action.onPressed();
    _exit();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Color _accent() => switch (widget.kind) {
    PiliToastKind.info => widget.theme.colorScheme.primary,
    PiliToastKind.success => const Color(0xFF4ADE80),
    PiliToastKind.warning => const Color(0xFFFBBF24),
    PiliToastKind.error => const Color(0xFFF87171),
  };

  IconData _defaultIcon() => switch (widget.kind) {
    PiliToastKind.info => Icons.info_outline_rounded,
    PiliToastKind.success => Icons.check_circle_outline_rounded,
    PiliToastKind.warning => Icons.warning_amber_rounded,
    PiliToastKind.error => Icons.error_outline_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final dark = widget.theme.brightness == Brightness.dark;
    final accent = _accent();
    final textColor = dark ? const Color(0xFFE4E4E7) : const Color(0xFF27272A);
    final background = dark ? const Color(0xFF23232B) : Colors.white;
    final borderColor = dark
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.black.withValues(alpha: 0.08);
    final screenWidth = MediaQuery.sizeOf(context).width;
    final maxWidth = (screenWidth - 24).clamp(120.0, 460.0);
    final minWidth = maxWidth < 220 ? maxWidth : 220.0;
    final action = widget.action;
    return Positioned(
      left: 0,
      right: 0,
      bottom: 28 + MediaQuery.paddingOf(context).bottom,
      child: Center(
        child: MouseRegion(
          onEnter: (_) => _setHover(true),
          onExit: (_) => _setHover(false),
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: minWidth, maxWidth: maxWidth),
            child: FadeTransition(
              opacity: _opacity,
              child: AnimatedBuilder(
                animation: _opacity,
                builder: (context, child) {
                  // Enter gently from 10px below; lock offset to zero on close
                  // so dismissing the toast fades in place without sinking.
                  final offsetY =
                      (_exiting ||
                          _controller.status == AnimationStatus.reverse)
                      ? 0.0
                      : 10 * (1 - _opacity.value);
                  return Transform.translate(
                    offset: Offset(0, offsetY),
                    child: child,
                  );
                },
                child: Semantics(
                  liveRegion: true,
                  child: Material(
                    color: Colors.transparent,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: background,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: borderColor, width: 1),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: dark ? 0.38 : 0.16,
                            ),
                            blurRadius: 24,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              widget.icon ?? _defaultIcon(),
                              size: 15,
                              color: accent,
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                widget.message,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  inherit: false,
                                  fontSize: 13,
                                  height: 1.35,
                                  fontWeight: FontWeight.w400,
                                  color: textColor,
                                ),
                              ),
                            ),
                            if (action != null) ...[
                              const SizedBox(width: 10),
                              MouseRegion(
                                cursor: SystemMouseCursors.click,
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: _runAction,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 9,
                                      vertical: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: widget.theme.colorScheme.primary
                                          .withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(7),
                                      border: Border.all(
                                        color: widget.theme.colorScheme.primary
                                            .withValues(alpha: 0.32),
                                      ),
                                    ),
                                    child: Text(
                                      action.label,
                                      style: TextStyle(
                                        inherit: false,
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w500,
                                        color: widget.theme.colorScheme.primary,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
