import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Builds Kirami's M3E text context menu for [TextField] and [SelectableText].
Widget buildPiliEditableContextMenu(
  BuildContext context,
  EditableTextState editableTextState,
) {
  return _PiliTextContextMenu(
    anchors: editableTextState.contextMenuAnchors,
    buttonItems: editableTextState.contextMenuButtonItems,
  );
}

/// Builds Kirami's M3E text context menu from explicit toolbar [buttonItems].
Widget buildPiliContextMenuFromItems(
  BuildContext context, {
  required TextSelectionToolbarAnchors anchors,
  required List<ContextMenuButtonItem> buttonItems,
}) {
  return _PiliTextContextMenu(
    anchors: anchors,
    buttonItems: buttonItems,
  );
}

/// Builds Kirami's M3E text context menu for [SelectionArea].
Widget buildPiliSelectableContextMenu(
  BuildContext context,
  SelectableRegionState selectableRegionState,
) {
  return _PiliTextContextMenu(
    anchors: selectableRegionState.contextMenuAnchors,
    buttonItems: selectableRegionState.contextMenuButtonItems,
  );
}

class _PiliTextContextMenu extends StatelessWidget {
  const _PiliTextContextMenu({
    required this.anchors,
    required this.buttonItems,
  });

  final TextSelectionToolbarAnchors anchors;
  final List<ContextMenuButtonItem> buttonItems;

  static const _menuWidth = 188.0;

  @override
  Widget build(BuildContext context) {
    if (buttonItems.isEmpty) return const SizedBox.shrink();
    final dark = Theme.of(context).brightness == Brightness.dark;
    final cs = Theme.of(context).colorScheme;
    final shellColor = dark ? const Color(0xFF1B1B1F) : Colors.white;
    final borderColor = dark
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.black.withValues(alpha: 0.08);
    final anchor = anchors.primaryAnchor;

    return TextFieldTapRegion(
      child: CustomSingleChildLayout(
        delegate: _TextContextMenuLayoutDelegate(anchor: anchor),
        child: Container(
          key: const Key('pili-text-context-menu'),
          width: _menuWidth,
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(
            color: shellColor,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: borderColor),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: dark ? 0.40 : 0.16),
                blurRadius: 24,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Material(
            color: Colors.transparent,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final item in buttonItems)
                  _TextContextMenuRow(
                    key: Key('pili-text-menu-${item.type.name}'),
                    item: item,
                    dark: dark,
                    colorScheme: cs,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TextContextMenuRow extends StatefulWidget {
  const _TextContextMenuRow({
    super.key,
    required this.item,
    required this.dark,
    required this.colorScheme,
  });

  final ContextMenuButtonItem item;
  final bool dark;
  final ColorScheme colorScheme;

  @override
  State<_TextContextMenuRow> createState() => _TextContextMenuRowState();
}

class _TextContextMenuRowState extends State<_TextContextMenuRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = widget.colorScheme;
    final enabled = widget.item.onPressed != null;
    final meta = _buttonMeta(context, widget.item);
    final hoverBg = widget.dark
        ? const Color(0xFF282832)
        : cs.surfaceContainerHigh;
    final fgColor = enabled
        ? (widget.dark ? const Color(0xFFE4E4EA) : cs.onSurface)
        : cs.onSurfaceVariant.withValues(alpha: 0.4);

    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) {
        if (enabled && !_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? () => widget.item.onPressed?.call() : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: _hovered ? hoverBg : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Row(
            children: [
              Icon(meta.icon, size: 15, color: _hovered ? cs.primary : fgColor),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  meta.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: _hovered ? cs.onSurface : fgColor,
                  ),
                ),
              ),
              if (meta.shortcut != null)
                Text(
                  meta.shortcut!,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontFamily: 'Consolas',
                    color: cs.onSurfaceVariant.withValues(alpha: 0.65),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  ({IconData icon, String label, String? shortcut}) _buttonMeta(
    BuildContext context,
    ContextMenuButtonItem item,
  ) => switch (item.type) {
    ContextMenuButtonType.cut => (
      icon: Icons.content_cut_rounded,
      label: '剪切',
      shortcut: 'Ctrl+X',
    ),
    ContextMenuButtonType.copy => (
      icon: Icons.copy_rounded,
      label: '复制',
      shortcut: 'Ctrl+C',
    ),
    ContextMenuButtonType.paste => (
      icon: Icons.paste_rounded,
      label: '粘贴',
      shortcut: 'Ctrl+V',
    ),
    ContextMenuButtonType.selectAll => (
      icon: Icons.select_all_rounded,
      label: '全选',
      shortcut: 'Ctrl+A',
    ),
    ContextMenuButtonType.delete => (
      icon: Icons.backspace_outlined,
      label: '删除',
      shortcut: null,
    ),
    _ => (
      icon: Icons.more_horiz_rounded,
      label: item.label ?? AdaptiveTextSelectionToolbar.getButtonLabel(context, item),
      shortcut: null,
    ),
  };
}

class _TextContextMenuLayoutDelegate extends SingleChildLayoutDelegate {
  _TextContextMenuLayoutDelegate({required this.anchor});

  final Offset anchor;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    const padding = 8.0;
    final maxX = math.max(padding, size.width - childSize.width - padding);
    final maxY = math.max(padding, size.height - childSize.height - padding);
    final x = anchor.dx.clamp(padding, maxX).toDouble();
    final y = (anchor.dy + 4 <= maxY
            ? anchor.dy + 4
            : anchor.dy - childSize.height - 4)
        .clamp(padding, maxY)
        .toDouble();
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_TextContextMenuLayoutDelegate oldDelegate) =>
      oldDelegate.anchor != anchor;
}
