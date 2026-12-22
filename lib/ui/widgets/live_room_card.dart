import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/live_room.dart';
import '../../providers/ambient_glow_provider.dart';
import 'bili_network_image.dart';
import 'media_card_hover.dart';

const Color kLiveIndicatorCoral = Color(0xFFFF6B6B);

String liveRoomParentName(LiveRoom room) {
  if (room.parentAreaName.isNotEmpty) return room.parentAreaName;
  return switch (room.parentAreaId) {
    1 => '娱乐',
    2 => '网游',
    3 => '手游',
    5 => '电台',
    6 => '单机游戏',
    9 => '虚拟主播',
    10 => '生活',
    11 => '知识',
    13 => '赛事',
    14 => '聊天室',
    15 => '互动玩法',
    16 => '购物',
    _ => '',
  };
}

String liveRoomAreaText(LiveRoom room) {
  final parent = liveRoomParentName(room);
  final area = room.areaName;
  if (parent.isEmpty) return area;
  if (area.isEmpty || area == parent) return parent;
  return '$parent · $area';
}

/// Compact matte dark pill used across live previews. Shows cumulative watched
/// (`watched_show`, e.g. `7.1万 人看过`) or, when only popularity is available,
/// `人气`. Never labels popularity as real-time online viewers.
class LiveViewerPill extends StatelessWidget {
  const LiveViewerPill({
    super.key,
    required this.text,
    this.suffix = '人看过',
  });

  final String text;
  final String suffix;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 20,
      padding: const EdgeInsets.symmetric(horizontal: 7),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        '$text $suffix',
        maxLines: 1,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          height: 1.0,
          fontWeight: FontWeight.w500,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// Restrained top-left LIVE pill (matte dark fill + coral dot, no neon pink).
class LiveBadgePill extends StatelessWidget {
  const LiveBadgePill({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 20,
      padding: const EdgeInsets.symmetric(horizontal: 7),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(10),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: kLiveIndicatorCoral,
              shape: BoxShape.circle,
            ),
            child: SizedBox(width: 5, height: 5),
          ),
          SizedBox(width: 5),
          Text(
            'LIVE',
            style: TextStyle(
              color: Colors.white,
              fontSize: 10,
              height: 1.0,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.5,
            ),
          ),
        ],
      ),
    );
  }
}

class LiveRoomCard extends ConsumerStatefulWidget {
  const LiveRoomCard({super.key, required this.room, required this.onTap});

  final LiveRoom room;
  final VoidCallback onTap;

  static const double _cardPadding = kMediaCardHoverPadding;
  static const double _surfaceInset = kMediaCardSurfaceInset;

  /// Estimated total height for a card slot of [cardWidth] so grids avoid
  /// clipping 2-line titles across narrow and wide viewports.
  static double estimatedHeight(double cardWidth) {
    final innerWidth = (cardWidth - _surfaceInset * 2).clamp(
      0.0,
      double.infinity,
    );
    final coverHeight = innerWidth * 9 / 16;
    // 18px padding + 1px inside border + cover + 10px gap + fixed 2-line
    // title block + meta row (56px) + one pixel of metric slack.
    return _surfaceInset * 2 + coverHeight + 10 + 57;
  }

  @override
  ConsumerState<LiveRoomCard> createState() => _LiveRoomCardState();
}

class _LiveRoomCardState extends ConsumerState<LiveRoomCard>
    with CoverHoverAccentMixin<LiveRoomCard> {
  bool _isHovered = false;

  @override
  void didUpdateWidget(covariant LiveRoomCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.room.coverUrl != widget.room.coverUrl) {
      syncCardHoverCover(widget.room.coverUrl);
    }
  }

  void _onEnter(PointerEvent event) {
    if (!acceptsCardHoverPointer(event)) return;
    prepareCardHoverAccent(
      widget.room.coverUrl,
      fallbackColor: Theme.of(context).colorScheme.primary,
    );
    if (!_isHovered) setState(() => _isHovered = true);
    ref
        .read(ambientGlowProvider.notifier)
        .hover(
          coverUrl: widget.room.coverUrl,
          fallback: Theme.of(context).colorScheme.primary,
        );
  }

  void _onExit(PointerEvent event) {
    if (_isHovered) setState(() => _isHovered = false);
    ref.read(ambientGlowProvider.notifier).leave();
  }

  @override
  Widget build(BuildContext context) {
    final room = widget.room;
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final areaTag = room.areaName.isNotEmpty
        ? room.areaName
        : liveRoomParentName(room);
    final hoverTokens = MediaCardHoverTokens.resolve(
      cs: cs,
      isDark: isDark,
      accentColor: cardHoverAccent,
    );
    return RepaintBoundary(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: _onEnter,
        onExit: _onExit,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: MediaCardSurface(
            surfaceKey: const Key('live-card-hover-frame'),
            padding: const EdgeInsets.all(LiveRoomCard._cardPadding),
            decoration: hoverTokens.decoration(hovered: _isHovered),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(kMediaCardCoverRadius),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        BiliNetworkImage(
                          url: room.coverUrl,
                          memCacheWidth: 320,
                          fallback: ColoredBox(color: cs.surfaceContainerHigh),
                        ),
                        CardCoverHoverOverlay(
                          hovered: _isHovered,
                          tokens: hoverTokens,
                          scrimKey: const Key('live-card-hover-scrim'),
                          opacityKey: const Key('live-card-play-opacity'),
                          badgeKey: const Key('live-card-play-badge'),
                        ),
                        const Positioned(
                          left: 8,
                          top: 8,
                          child: IgnorePointer(child: LiveBadgePill()),
                        ),
                        if (room.hasCardMetric)
                          Positioned(
                            right: 8,
                            bottom: 8,
                            child: IgnorePointer(
                              child: LiveViewerPill(
                                text: room.cardMetricText,
                                suffix: room.cardMetricSuffix,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHigh,
                        shape: BoxShape.circle,
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: room.ownerFace.isEmpty
                          ? Center(
                              child: Text(
                                room.ownerName.isEmpty
                                    ? '?'
                                    : room.ownerName.substring(0, 1),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            )
                          : BiliNetworkImage(
                              url: room.ownerFace,
                              width: 34,
                              height: 34,
                              memCacheWidth: 48,
                              preset: BiliImagePreset.avatar,
                              fallbackText: room.ownerName,
                            ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            height: 37,
                            child: AnimatedDefaultTextStyle(
                              key: const Key('live-card-title'),
                              duration: kMediaCardTitleDuration,
                              curve: kMediaCardHoverCurve,
                              style: TextStyle(
                                fontSize: 13.5,
                                height: 1.35,
                                fontWeight: FontWeight.w500,
                                color: _isHovered
                                    ? hoverTokens.titleHoverColor
                                    : cs.onSurface,
                              ),
                              child: Text(
                                room.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                          const SizedBox(height: 3),
                          Row(
                            children: [
                              Flexible(
                                child: AnimatedDefaultTextStyle(
                                  key: const Key('live-card-owner'),
                                  duration: kMediaCardTitleDuration,
                                  curve: kMediaCardHoverCurve,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    height: 1.25,
                                    color: _isHovered
                                        ? cs.onSurface
                                        : cs.onSurfaceVariant,
                                  ),
                                  child: Text(
                                    room.ownerName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                              if (areaTag.isNotEmpty) ...[
                                const SizedBox(width: 6),
                                Flexible(
                                  flex: 0,
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 76,
                                    ),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 5,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: cs.surfaceContainerHighest,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        areaTag,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          height: 1.15,
                                          fontWeight: FontWeight.w500,
                                          color: cs.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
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
