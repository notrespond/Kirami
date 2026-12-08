import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../providers/ambient_glow_provider.dart';
import '../../../ui/pages/search/widgets/vod_cover_image.dart';
import '../../../ui/widgets/bili_network_image.dart';
import '../state/anime_search_grouping.dart';
import 'anime_cover_placeholder.dart';

/// Poster-sized card for hits aggregated across playback sources.
///
/// Its geometry mirrors [BangumiPosterCard] so the direct-source mode sits in
/// the same 3:4 wall as the timeline and index tabs.
class AnimeAggregatedPosterCard extends ConsumerStatefulWidget {
  const AnimeAggregatedPosterCard({
    super.key,
    required this.group,
    required this.onTap,
    this.sourceBaseUrl,
    this.fallbackCoverUrl,
    this.sourceDisplayNames,
  });

  final AnimeAggregatedSearchGroup group;
  final VoidCallback onTap;
  final String? sourceBaseUrl;
  final String? fallbackCoverUrl;
  final List<String>? sourceDisplayNames;

  @override
  ConsumerState<AnimeAggregatedPosterCard> createState() =>
      _AnimeAggregatedPosterCardState();
}

class _AnimeAggregatedPosterCardState
    extends ConsumerState<AnimeAggregatedPosterCard> {
  bool _hovered = false;

  void _enter(PointerEvent _) {
    setState(() => _hovered = true);
    final cover = widget.group.coverUrl.trim();
    final fallback = widget.fallbackCoverUrl?.trim() ?? '';
    ref
        .read(ambientGlowProvider.notifier)
        .hover(
          coverUrl: cover.isNotEmpty ? cover : fallback,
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
    final group = widget.group;
    final cover = group.coverUrl.trim();
    final fallbackCover = widget.fallbackCoverUrl?.trim() ?? '';
    final names = widget.sourceDisplayNames ?? group.sourceNames;
    final sourceCount = group.sourceCount > 0 ? group.sourceCount : 1;
    final sourceLabel = '$sourceCount 源';
    final sourceLine = names.isEmpty ? '点击选择播放源' : names.join(' · ');
    final useVodLoader =
        widget.sourceBaseUrl != null || fallbackCover.isNotEmpty;
    return RepaintBoundary(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: _enter,
        onExit: _exit,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AspectRatio(
                  aspectRatio: 3 / 4,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        AnimatedScale(
                          scale: _hovered ? 1.03 : 1.0,
                          duration: const Duration(milliseconds: 180),
                          curve: Curves.easeOutCubic,
                          alignment: Alignment.center,
                          filterQuality: FilterQuality.medium,
                          child: useVodLoader
                              ? VodCoverImage(
                                  rawUrl: cover,
                                  sourceBaseUrl: widget.sourceBaseUrl,
                                  fallbackCoverUrl: fallbackCover,
                                  cacheWidth: 360,
                                  preset: BiliImagePreset.bangumiPoster,
                                  fallback: const AnimeCoverPlaceholder(
                                    iconSize: 26,
                                  ),
                                )
                              : cover.isEmpty
                              ? const AnimeCoverPlaceholder(iconSize: 26)
                              : BiliNetworkImage(
                                  url: cover,
                                  fit: BoxFit.cover,
                                  memCacheWidth: 360,
                                  preset: BiliImagePreset.bangumiPoster,
                                  fallback: const AnimeCoverPlaceholder(
                                    iconSize: 26,
                                  ),
                                ),
                        ),
                        Positioned(
                          right: 6,
                          top: 6,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 96),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.66),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                sourceLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 9.5,
                                  height: 1.2,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ),
                        ),
                        IgnorePointer(
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: Container(
                              height: 34,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              decoration: const BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.bottomCenter,
                                  end: Alignment.topCenter,
                                  colors: [
                                    Color(0xE6000000),
                                    Color(0x00000000),
                                  ],
                                ),
                              ),
                              alignment: Alignment.centerLeft,
                              child: Text(
                                group.latestEpisode,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10.5,
                                  height: 1.5,
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          right: 6,
                          bottom: 6,
                          child: IgnorePointer(
                            ignoring: !_hovered,
                            child: AnimatedOpacity(
                              opacity: _hovered ? 1 : 0,
                              duration: const Duration(milliseconds: 180),
                              curve: Curves.easeOutCubic,
                              child: Material(
                                color: Colors.black.withValues(alpha: 0.62),
                                shape: const CircleBorder(),
                                child: InkWell(
                                  customBorder: const CircleBorder(),
                                  onTap: widget.onTap,
                                  child: const SizedBox(
                                    width: 30,
                                    height: 30,
                                    child: Icon(
                                      Icons.play_arrow_rounded,
                                      color: Colors.white,
                                      size: 18,
                                    ),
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
                const SizedBox(height: 7),
                Text(
                  group.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: cs.onSurface,
                    fontSize: 12.5,
                    height: 1.35,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        sourceLine,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: cs.onSurfaceVariant,
                          fontSize: 10.5,
                        ),
                      ),
                    ),
                    Container(
                      height: 14,
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(3),
                        border: Border.all(
                          color: cs.outlineVariant.withValues(alpha: 0.8),
                        ),
                      ),
                      child: Text(
                        group.sourceCount > 1 ? '聚合' : '单源',
                        style: TextStyle(
                          color: cs.onSurfaceVariant,
                          fontSize: 8.5,
                          height: 1,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
