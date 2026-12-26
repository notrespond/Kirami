import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/bangumi_channel.dart';
import '../../providers/ambient_glow_provider.dart';
import 'bangumi_cover_image.dart';

class BangumiPosterCard extends ConsumerStatefulWidget {
  const BangumiPosterCard({
    super.key,
    required this.item,
    required this.onTap,
    this.onPlay,
  });

  final BangumiPosterItem item;
  final VoidCallback onTap;
  final VoidCallback? onPlay;

  @override
  ConsumerState<BangumiPosterCard> createState() => _BangumiPosterCardState();
}

class _BangumiPosterCardState extends ConsumerState<BangumiPosterCard> {
  bool _isHovered = false;

  void _enter(PointerEvent _) {
    setState(() => _isHovered = true);
    ref
        .read(ambientGlowProvider.notifier)
        .hover(
          coverUrl: widget.item.thumbCoverUrl,
          fallback: Theme.of(context).colorScheme.primary,
        );
  }

  void _exit(PointerEvent _) {
    setState(() => _isHovered = false);
    ref.read(ambientGlowProvider.notifier).leave();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final item = widget.item;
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
                          scale: _isHovered ? 1.03 : 1.0,
                          duration: const Duration(milliseconds: 180),
                          curve: Curves.easeOutCubic,
                          alignment: Alignment.center,
                          filterQuality: FilterQuality.medium,
                          child: BangumiCoverImage(
                            url: item.coverUrl,
                            width: 400,
                            fit: BoxFit.cover,
                            fallback: ColoredBox(
                              color: cs.surfaceContainerHigh,
                            ),
                          ),
                        ),
                        if (item.seasonType == 4)
                          Positioned(
                            left: 7,
                            top: 7,
                            child: IgnorePointer(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.54),
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: const Text(
                                  '国创',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 9.5,
                                    height: 1.15,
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
                              height: 38,
                              padding: const EdgeInsets.fromLTRB(8, 0, 8, 5),
                              decoration: const BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.bottomCenter,
                                  end: Alignment.topCenter,
                                  colors: [
                                    Color(0xD9000000),
                                    Color(0x00000000),
                                  ],
                                ),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Expanded(
                                    child: Text(
                                      item.episodesText,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 10.5,
                                        height: 1.35,
                                      ),
                                    ),
                                  ),
                                  if (item.scoreText.isNotEmpty)
                                    AnimatedOpacity(
                                      opacity: _isHovered ? 0 : 1,
                                      duration: const Duration(
                                        milliseconds: 180,
                                      ),
                                      curve: Curves.easeOutCubic,
                                      child: Text(
                                        item.scoreText,
                                        style: const TextStyle(
                                          color: Color(0xFFFFC45C),
                                          fontSize: 12,
                                          height: 1.25,
                                          fontWeight: FontWeight.w600,
                                          fontFeatures: [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        if (widget.onPlay != null)
                          Positioned(
                            right: 6,
                            bottom: 6,
                            child: IgnorePointer(
                              ignoring: !_isHovered,
                              child: AnimatedOpacity(
                                opacity: _isHovered ? 1 : 0,
                                duration: const Duration(milliseconds: 180),
                                curve: Curves.easeOutCubic,
                                child: Material(
                                  color: Colors.black.withValues(alpha: 0.62),
                                  shape: const CircleBorder(),
                                  child: InkWell(
                                    customBorder: const CircleBorder(),
                                    onTap: widget.onPlay,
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
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: cs.onSurface,
                    fontSize: 12.5,
                    height: 1.35,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (item.playText.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    '${item.playText}播放',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: cs.onSurfaceVariant,
                      fontSize: 10.5,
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
