import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/bangumi_channel.dart';
import '../../providers/ambient_glow_provider.dart';
import 'bili_network_image.dart';
import 'media_card_hover.dart';

class BangumiFollowCard extends ConsumerStatefulWidget {
  const BangumiFollowCard({super.key, required this.item, required this.onTap});

  final FollowedBangumi item;
  final VoidCallback onTap;

  @override
  ConsumerState<BangumiFollowCard> createState() => _BangumiFollowCardState();
}

class _BangumiFollowCardState extends ConsumerState<BangumiFollowCard> {
  bool _hovered = false;

  void _enter(PointerEvent _) {
    setState(() => _hovered = true);
    ref
        .read(ambientGlowProvider.notifier)
        .hover(
          coverUrl: widget.item.thumbCoverUrl,
          fallback: Theme.of(context).colorScheme.primary,
        );
  }

  void _exit(PointerEvent _) {
    setState(() => _hovered = false);
    ref.read(ambientGlowProvider.notifier).leave();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final item = widget.item;
    final bg = dark
        ? Colors.white.withValues(alpha: _hovered ? 0.08 : 0.04)
        : (_hovered ? cs.surfaceContainerHigh : cs.surfaceContainerLow);
    final border = _hovered
        ? cs.primary.withValues(alpha: 0.38)
        : (dark
              ? Colors.white.withValues(alpha: 0.07)
              : Colors.black.withValues(alpha: 0.06));
    final subtitle = item.seasonType == 4
        ? '国创 · ${item.progressText}'
        : item.progressText;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: _enter,
      onExit: _exit,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: MediaCardSurface(
          padding: const EdgeInsets.all(7),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(width: 1, color: border),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 56,
                  height: 74,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      RepaintBoundary(
                        child: BiliNetworkImage(
                          url: item.coverUrl,
                          fit: BoxFit.cover,
                          memCacheWidth: 128,
                          preset: BiliImagePreset.bangumiPoster,
                          fallback: ColoredBox(color: cs.surfaceContainerHigh),
                        ),
                      ),
                      IgnorePointer(
                        child: AnimatedOpacity(
                          opacity: _hovered ? 1 : 0,
                          duration: const Duration(milliseconds: 160),
                          curve: Curves.easeOutCubic,
                          child: ColoredBox(
                            color: Colors.black.withValues(alpha: 0.38),
                            child: Center(
                              child: Container(
                                width: 28,
                                height: 28,
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.56),
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.play_arrow_rounded,
                                  color: Colors.white,
                                  size: 18,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: cs.onSurface,
                        fontSize: 12.5,
                        height: 1.3,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: _hovered
                            ? cs.primary
                            : cs.onSurfaceVariant.withValues(alpha: 0.88),
                        fontSize: 11,
                        height: 1.2,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
            ],
          ),
        ),
      ),
    );
  }
}
