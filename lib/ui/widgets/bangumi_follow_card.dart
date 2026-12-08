import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/bangumi_channel.dart';
import '../../providers/ambient_glow_provider.dart';
import 'bili_network_image.dart';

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
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: _enter,
      onExit: _exit,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: _hovered ? cs.surfaceContainer : cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              width: 1,
              color: _hovered
                  ? cs.primary.withValues(alpha: 0.45)
                  : dark
                  ? Colors.white.withValues(alpha: 0.06)
                  : cs.outlineVariant,
            ),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(7),
                child: SizedBox(
                  width: 64,
                  height: 85,
                  child: RepaintBoundary(
                    child: BiliNetworkImage(
                      url: item.coverUrl,
                      fit: BoxFit.cover,
                      memCacheWidth: 128,
                      preset: BiliImagePreset.bangumiPoster,
                      fallback: ColoredBox(color: cs.surfaceContainerHigh),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      children: [
                        Container(
                          height: 15,
                          padding: const EdgeInsets.symmetric(horizontal: 5),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: cs.primary.withValues(alpha: 0.13),
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: Text(
                            item.categoryLabel,
                            style: TextStyle(
                              color: cs.primary,
                              fontSize: 8.5,
                              height: 1,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: cs.onSurface,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      item.progressText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: cs.primary,
                        fontSize: 10.5,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: cs.primary,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.play_arrow_rounded,
                  color: cs.onPrimary,
                  size: 19,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
