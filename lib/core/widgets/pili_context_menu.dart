import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'matte_popover.dart';
import 'pili_popover_menu.dart';

/// Shows the shared matte context menu at [globalPosition].
///
/// This is a cursor-anchored sibling of [PiliPopoverMenu]; it reuses the same
/// shell colors, radii and row metrics but never calls the native `showMenu`.
Future<T?> showPiliContextMenu<T>({
  required BuildContext context,
  required Offset globalPosition,
  required List<PiliPopoverMenuItem<T>> items,
  double width = 220,
}) {
  final overlay = Overlay.of(context, rootOverlay: true);
  final completer = Completer<T?>();
  late final OverlayEntry entry;
  var removed = false;
  void close([T? value]) {
    if (removed) return;
    removed = true;
    entry.remove();
    if (!completer.isCompleted) completer.complete(value);
  }

  entry = OverlayEntry(
    builder: (context) => _PiliContextMenuLayer<T>(
      position: globalPosition,
      items: items,
      width: width,
      onDismiss: close,
      onSelected: close,
    ),
  );
  overlay.insert(entry);
  return completer.future;
}

class _PiliContextMenuLayer<T> extends StatefulWidget {
  const _PiliContextMenuLayer({
    required this.position,
    required this.items,
    required this.width,
    required this.onDismiss,
    required this.onSelected,
  });

  final Offset position;
  final List<PiliPopoverMenuItem<T>> items;
  final double width;
  final VoidCallback onDismiss;
  final ValueChanged<T> onSelected;

  @override
  State<_PiliContextMenuLayer<T>> createState() =>
      _PiliContextMenuLayerState<T>();
}

class _PiliContextMenuLayerState<T> extends State<_PiliContextMenuLayer<T>> {
  final _focusNode = FocusNode(debugLabel: 'Pili context menu');

  @override
  void initState() {
    super.initState();
    // `autofocus` alone loses to a focused route scope, which would leave the
    // menu without keyboard ownership and let player shortcuts fire behind it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final estimatedHeight = _estimatedHeight(widget.items);
    final maxLeft = math.max(8.0, screen.width - widget.width - 8);
    final left = snapPopoverCoordinate(
      widget.position.dx.clamp(8.0, maxLeft).toDouble(),
      dpr,
    );
    final maxTop = math.max(8.0, screen.height - estimatedHeight - 8);
    final top = snapPopoverCoordinate(
      widget.position.dy.clamp(8.0, maxTop).toDouble(),
      dpr,
    );
    return Focus(
      focusNode: _focusNode,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape) {
          widget.onDismiss();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onDismiss,
              onSecondaryTap: widget.onDismiss,
              child: const SizedBox.expand(),
            ),
          ),
          Positioned(
            left: left,
            top: top,
            width: widget.width,
            child: _PiliContextMenuCard<T>(
              items: widget.items,
              maxHeight: math.max(120, screen.height - top - 8),
              onSelected: widget.onSelected,
            ),
          ),
        ],
      ),
    );
  }
}

class _PiliContextMenuCard<T> extends StatelessWidget {
  const _PiliContextMenuCard({
    required this.items,
    required this.maxHeight,
    required this.onSelected,
  });

  final List<PiliPopoverMenuItem<T>> items;
  final double maxHeight;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final cs = Theme.of(context).colorScheme;
    final shellColor = dark ? const Color(0xFF1B1B1F) : Colors.white;
    final borderColor = dark
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.black.withValues(alpha: 0.08);
    final hoverColor = dark ? const Color(0xFF26262F) : cs.surfaceContainerHigh;
    final selectedColor = cs.primary.withValues(alpha: 0.14);
    return Container(
      key: const Key('pili-context-menu'),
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
      padding: const EdgeInsets.all(6),
      child: Material(
        color: Colors.transparent,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: (maxHeight - 14).clamp(0.0, double.infinity),
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final item in items) ...[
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
                            ? () => onSelected(item.value)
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
                          child: Opacity(
                            opacity: item.opacity,
                            child: Row(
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
  }
}

double _estimatedHeight<T>(List<PiliPopoverMenuItem<T>> items) {
  // 12px outer padding plus the 1px border on each side.
  var height = 14.0;
  for (final item in items) {
    height += item.isHeader ? 24 : 36;
    if (item.dividerAfter) height += 9;
  }
  return height;
}
