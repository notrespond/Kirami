import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/constants/api_constants.dart';
import '../../core/widgets/pili_loader.dart';
import '../../core/widgets/pili_toast.dart';
import '../../models/live_room.dart';
import 'bili_network_image.dart';

const Map<String, String> liveEmoteImageHeaders = ApiConstants.liveImageHeaders;

/// Compact borderless emote trigger for the live chat input bar.
class LiveEmoteButton extends StatefulWidget {
  const LiveEmoteButton({
    super.key,
    required this.active,
    required this.onTap,
  });

  final bool active;
  final VoidCallback onTap;

  @override
  State<LiveEmoteButton> createState() => _LiveEmoteButtonState();
}

class _LiveEmoteButtonState extends State<LiveEmoteButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final radius = widget.active || _hovered ? 10.0 : 15.0;
    final color = widget.active
        ? cs.primaryContainer
        : _hovered
        ? cs.surfaceContainerHigh
        : Colors.transparent;
    final iconColor = widget.active
        ? cs.onPrimaryContainer
        : cs.onSurfaceVariant;
    return Tooltip(
      message: '表情',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) {
          if (!_hovered) setState(() => _hovered = true);
        },
        onExit: (_) {
          if (_hovered) setState(() => _hovered = false);
        },
        child: GestureDetector(
          key: const Key('live-emote-button'),
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOutCubic,
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(radius),
            ),
            child: Icon(
              Icons.sentiment_satisfied_alt_rounded,
              size: 18,
              color: iconColor,
            ),
          ),
        ),
      ),
    );
  }
}

/// Matte, borderless live-room emote panel. Desktop anchors above the input
/// bar; narrow screens pin it to the bottom edge. No BackdropFilter and no
/// ScaleTransition are used.
class LiveEmotePanel extends StatefulWidget {
  const LiveEmotePanel({
    super.key,
    required this.catalogListenable,
    required this.anchorRect,
    required this.onInlineEmoji,
    required this.onSticker,
    required this.onClose,
    this.onRetry,
  });

  final ValueListenable<LiveEmoteCatalog> catalogListenable;
  final Rect anchorRect;
  final ValueChanged<LiveEmoteItem> onInlineEmoji;
  final ValueChanged<LiveEmoteItem> onSticker;
  final VoidCallback onClose;
  final Future<void> Function()? onRetry;

  @override
  State<LiveEmotePanel> createState() => _LiveEmotePanelState();
}

class _LiveEmotePanelState extends State<LiveEmotePanel> {
  int _selectedPackage = 0;

  static const _lockedGrey = ColorFilter.matrix(<double>[
    0.2126, 0.7152, 0.0722, 0, 0,
    0.2126, 0.7152, 0.0722, 0, 0,
    0.2126, 0.7152, 0.0722, 0, 0,
    0, 0, 0, 1, 0,
  ]);

  void _handleTap(LiveEmoteItem item) {
    if (item.isLocked) {
      PiliToast.show(
        context,
        '${item.displayName}：${item.unlockHint}',
        icon: Icons.lock_outline_rounded,
      );
      return;
    }
    if (item.isInlineEmoji) {
      final token = item.token;
      if (token.isEmpty) return;
      widget.onInlineEmoji(item);
      widget.onClose();
      return;
    }
    if (!item.canSendSticker) {
      PiliToast.show(
        context,
        '该表情暂不支持发送',
        icon: Icons.error_outline_rounded,
      );
      return;
    }
    widget.onSticker(item);
    widget.onClose();
  }

  Widget _emojiCell(LiveEmoteItem item, ColorScheme cs) {
    final locked = item.isLocked;
    final image = BiliNetworkImage(
      url: item.url,
      width: double.infinity,
      height: double.infinity,
      memCacheWidth: 96,
      preset: BiliImagePreset.original,
      fit: BoxFit.contain,
      headers: liveEmoteImageHeaders,
      fadeInDuration: Duration.zero,
      fadeOutDuration: Duration.zero,
      loadingPlaceholder: const SizedBox.shrink(),
      fallback: Center(
        child: Text(
          item.displayName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
        ),
      ),
    );
    return Tooltip(
      message: locked
          ? '${item.displayName} · ${item.unlockHint}'
          : item.displayName,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          key: ValueKey('live-emote-item-${item.emoticonUnique}'),
          behavior: HitTestBehavior.opaque,
          onTap: () => _handleTap(item),
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: cs.surfaceContainerLowest.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Opacity(
                  opacity: locked ? 0.42 : 1,
                  child: locked
                      ? ColorFiltered(colorFilter: _lockedGrey, child: image)
                      : image,
                ),
                if (locked)
                  Positioned(
                    right: 2,
                    bottom: 2,
                    child: Container(
                      width: 15,
                      height: 15,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.58),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Icon(
                        Icons.lock_rounded,
                        size: 9,
                        color: Colors.white,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tabList(List<LiveEmotePackage> packages, int index, ColorScheme cs) {
    return SizedBox(
      height: 42,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        itemCount: packages.length,
        separatorBuilder: (_, _) => const SizedBox(width: 4),
        itemBuilder: (context, i) {
          final pkg = packages[i];
          final selected = i == index;
          return Tooltip(
            message: pkg.label,
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                key: ValueKey('live-emote-tab-${pkg.id}'),
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _selectedPackage = i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  curve: Curves.easeOutCubic,
                  width: 34,
                  height: 32,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: selected
                        ? cs.primaryContainer
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: pkg.coverUrl.isNotEmpty
                      ? BiliNetworkImage(
                          url: pkg.coverUrl,
                          width: 24,
                          height: 24,
                          memCacheWidth: 72,
                          preset: BiliImagePreset.original,
                          fit: BoxFit.contain,
                          headers: liveEmoteImageHeaders,
                          fadeInDuration: Duration.zero,
                          fadeOutDuration: Duration.zero,
                          loadingPlaceholder: const SizedBox.shrink(),
                          fallback: Text(
                            pkg.label.characters.first,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              color: selected
                                  ? cs.onPrimaryContainer
                                  : cs.onSurfaceVariant,
                            ),
                          ),
                        )
                      : Text(
                          pkg.label.characters.first,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: selected
                                ? cs.onPrimaryContainer
                                : cs.onSurfaceVariant,
                          ),
                        ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    LiveEmoteCatalog catalog,
    ColorScheme cs,
  ) {
    if (catalog.loading) {
      return const Center(child: PiliLoader.micro(size: 24));
    }
    if (catalog.error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                catalog.error!,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
              if (widget.onRetry != null) ...[
                const SizedBox(height: 6),
                TextButton(
                  onPressed: widget.onRetry == null
                      ? null
                      : () => widget.onRetry!(),
                  child: const Text(
                    '重试',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }
    final packages = catalog.packages;
    if (packages.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            '当前直播间暂无可用表情',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
        ),
      );
    }
    final index = _selectedPackage.clamp(0, packages.length - 1);
    final current = packages[index];
    return Column(
      children: [
        _tabList(packages, index, cs),
        Divider(
          height: 1,
          thickness: 1,
          color: cs.outlineVariant.withValues(alpha: 0.35),
        ),
        Expanded(
          child: GridView.builder(
            key: const Key('live-emote-grid'),
            padding: const EdgeInsets.all(10),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 6,
              mainAxisSpacing: 6,
              crossAxisSpacing: 6,
            ),
            itemCount: current.emotes.length,
            itemBuilder: (context, i) => _emojiCell(current.emotes[i], cs),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final screen = MediaQuery.sizeOf(context);
    final compact = screen.width < 600;
    return LayoutBuilder(
      builder: (context, _) {
        final panelWidth = compact
            ? math.max(220.0, screen.width - 24)
            : math.min(340.0, math.max(240.0, screen.width - 24));
        final panelHeight = compact
            ? math.min(340.0, math.max(240.0, screen.height * 0.48))
            : math.min(310.0, math.max(230.0, screen.height - 60));
        final double left;
        final double top;
        if (compact) {
          left = (screen.width - panelWidth) / 2;
          top = screen.height - panelHeight;
        } else {
          left = (widget.anchorRect.left).clamp(
            12.0,
            math.max(12.0, screen.width - panelWidth - 12),
          );
          top = (widget.anchorRect.top - 8 - panelHeight).clamp(
            12.0,
            math.max(12.0, screen.height - panelHeight - 12),
          );
        }
        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: widget.onClose,
              ),
            ),
            Positioned(
              left: left,
              top: top,
              width: panelWidth,
              height: panelHeight,
              child: Material(
                color: cs.surfaceContainerHigh,
                elevation: 8,
                shadowColor: cs.shadow.withValues(alpha: 0.25),
                borderRadius: BorderRadius.circular(14),
                clipBehavior: Clip.antiAlias,
                child: SafeArea(
                  top: false,
                  bottom: compact,
                  child: ValueListenableBuilder<LiveEmoteCatalog>(
                    valueListenable: widget.catalogListenable,
                    builder: (context, catalog, _) =>
                        _buildBody(context, catalog, cs),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
