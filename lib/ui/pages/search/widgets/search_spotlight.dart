import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../../core/content/source_display_name.dart';
import '../../../../core/content/content_text.dart';
import '../../../../features/anime/models/anime_item.dart';
import '../../../../features/anime/models/anime_source.dart';
import '../../../../models/search_items.dart';
import '../../../../providers/global_search_provider.dart';
import '../../../widgets/bili_network_image.dart';
import '../../../widgets/kirami_micro_loader.dart';
import '../../../widgets/morphing_avatar.dart';
import '../../../widgets/search_source_badge.dart';
import 'search_cards.dart';
import 'search_latency_button.dart';
import '../../../widgets/search_semantic_colors.dart';

class SpotlightPrimary {
  const SpotlightPrimary({
    required this.title,
    required this.coverUrl,
    required this.summary,
    required this.meta,
    required this.sourceLabel,
    required this.sourceKind,
    required this.onPlay,
    this.score,
    this.followed,
    this.onFollow,
  });

  final String title;
  final String coverUrl;
  final String summary;
  final String meta;
  final String sourceLabel;
  final SearchSourceBadgeKind sourceKind;
  final VoidCallback onPlay;
  final double? score;
  final bool? followed;
  final VoidCallback? onFollow;
}

class SpotlightRow extends StatelessWidget {
  const SpotlightRow({
    super.key,
    required this.primary,
    required this.vodListenable,
    required this.latencyListenable,
    required this.latencyTesting,
    required this.onMeasureLatency,
    required this.sources,
    required this.onVodTap,
    required this.onAllVod,
    this.up,
    this.onUpTap,
  });

  final SpotlightPrimary primary;
  final SearchUserItem? up;
  final VoidCallback? onUpTap;
  final ValueListenable<GlobalVodSearchSlice> vodListenable;
  final ValueListenable<Map<String, int>> latencyListenable;
  final ValueListenable<bool> latencyTesting;
  final VoidCallback onMeasureLatency;
  final List<AnimeSource> sources;
  final ValueChanged<AnimeSearchHit> onVodTap;
  final VoidCallback onAllVod;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      key: const Key('spotlight-row'),
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 960;
        if (!wide) {
          return Column(
            children: [
              SizedBox(height: 196, child: _PrimaryCard(primary)),
              if (up != null) ...[
                const SizedBox(height: 14),
                SizedBox(
                  height: 60,
                  child: _UpCard(up: up!, onTap: onUpTap),
                ),
              ],
              const SizedBox(height: 14),
              SizedBox(
                height: 124,
                child: _VodSlot(
                  vodListenable: vodListenable,
                  latencyListenable: latencyListenable,
                  latencyTesting: latencyTesting,
                  onMeasureLatency: onMeasureLatency,
                  sources: sources,
                  onVodTap: onVodTap,
                  onAllVod: onAllVod,
                ),
              ),
            ],
          );
        }
        return SizedBox(
          height: 196,
          child: Row(
            children: [
              Expanded(flex: 140, child: _PrimaryCard(primary)),
              const SizedBox(width: 16),
              Expanded(
                flex: 100,
                child: Column(
                  children: [
                    if (up != null) ...[
                      SizedBox(
                        height: 60,
                        child: _UpCard(up: up!, onTap: onUpTap),
                      ),
                      const SizedBox(height: 12),
                    ],
                    Expanded(
                      child: _VodSlot(
                        vodListenable: vodListenable,
                        latencyListenable: latencyListenable,
                        latencyTesting: latencyTesting,
                        onMeasureLatency: onMeasureLatency,
                        sources: sources,
                        onVodTap: onVodTap,
                        onAllVod: onAllVod,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _PrimaryCard extends StatelessWidget {
  const _PrimaryCard(this.primary);

  final SpotlightPrimary primary;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 430;
        final padding = compact ? 14.0 : 20.0;
        final posterWidth = compact ? 86.0 : 114.0;
        final posterHeight = compact ? 120.0 : 156.0;
        final gap = compact ? 14.0 : 20.0;
        return Container(
          key: const Key('spotlight-primary'),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            gradient: RadialGradient(
              center: Alignment.topLeft,
              radius: 1.1,
              colors: [
                Color.alphaBlend(
                  cs.primary.withValues(alpha: 0.09),
                  cs.surfaceContainer,
                ),
                cs.surfaceContainer,
              ],
              stops: const [0, 0.85],
            ),
          ),
          padding: EdgeInsets.all(padding),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(compact ? 12 : 16),
                child: SizedBox(
                  width: posterWidth,
                  height: posterHeight,
                  child: BiliNetworkImage(
                    url: primary.coverUrl,
                    memCacheWidth: posterWidth.round(),
                    preset: BiliImagePreset.bangumiPoster,
                    fallback: const ColoredBox(color: Colors.black12),
                  ),
                ),
              ),
              SizedBox(width: gap),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            primary.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: compact ? 16 : 18,
                              fontWeight: FontWeight.w600,
                              color: cs.onSurface,
                            ),
                          ),
                        ),
                        if (primary.score != null) ...[
                          const SizedBox(width: 8),
                          Text(
                            '${primary.score!.toStringAsFixed(1)} 分',
                            style: TextStyle(
                              fontSize: compact ? 12 : 13,
                              fontWeight: FontWeight.w500,
                              color: SearchSemanticColors.score(context),
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        SearchSourceBadge(
                          label: primary.sourceLabel,
                          kind: primary.sourceKind,
                        ),
                        if (primary.meta.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          Flexible(
                            child: Container(
                              height: 20,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              decoration: BoxDecoration(
                                color: cs.surfaceContainerHigh,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Center(
                                widthFactor: 1,
                                child: Text(
                                  primary.meta,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    SizedBox(height: compact ? 7 : 10),
                    Text(
                      primary.summary,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: compact ? 11.5 : 12.5,
                        height: 1.55,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const Spacer(),
                    SearchActionPair(
                      height: 36,
                      primaryLabel: '立即播放',
                      onPrimary: primary.onPlay,
                      secondaryLabel: primary.onFollow == null
                          ? null
                          : (primary.followed == true ? '已追番' : '加入追番'),
                      onSecondary: primary.onFollow,
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _UpCard extends StatelessWidget {
  const _UpCard({required this.up, this.onTap});

  final SearchUserItem up;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: cs.surfaceContainer,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          children: [
            MorphingAvatar(imageUrl: up.faceUrl, label: up.name, size: 36),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    up.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: cs.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${formatCount(up.fans)} 粉丝 · ${formatCount(up.videoCount)} 投稿',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            Container(
              height: 30,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: cs.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(15),
              ),
              child: Text(
                '主页',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: cs.primary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _VodSlot extends StatelessWidget {
  const _VodSlot({
    required this.vodListenable,
    required this.latencyListenable,
    required this.latencyTesting,
    required this.onMeasureLatency,
    required this.sources,
    required this.onVodTap,
    required this.onAllVod,
  });

  final ValueListenable<GlobalVodSearchSlice> vodListenable;
  final ValueListenable<Map<String, int>> latencyListenable;
  final ValueListenable<bool> latencyTesting;
  final VoidCallback onMeasureLatency;
  final List<AnimeSource> sources;
  final ValueChanged<AnimeSearchHit> onVodTap;
  final VoidCallback onAllVod;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      key: const Key('spotlight-vod'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '内置片源速选',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: cs.onSurface,
                ),
              ),
              const Spacer(),
              SearchLatencyButton(
                latency: latencyListenable,
                testing: latencyTesting,
                onPressed: onMeasureLatency,
              ),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: onAllVod,
                child: Text(
                  '全部 ${sources.length} 源 →',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: SearchSemanticColors.vod(context),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ValueListenableBuilder<GlobalVodSearchSlice>(
              valueListenable: vodListenable,
              builder: (context, vod, _) {
                if (vod.loading && vod.items.isEmpty) {
                  return Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const KiramiMicroLoader(size: 16),
                        const SizedBox(width: 8),
                        Text(
                          '后台并发检索内置片源中...',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  );
                }
                return ValueListenableBuilder<Map<String, int>>(
                  valueListenable: latencyListenable,
                  builder: (context, measured, _) {
                    final groups = _fastestSources(
                      vod.items,
                      sources,
                      measured,
                    );
                    if (groups.isEmpty) {
                      return Center(
                        child: Text(
                          '当前仅 B 站官源可用',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: cs.onSurfaceVariant.withValues(alpha: 0.72),
                          ),
                        ),
                      );
                    }
                    return Row(
                      children: [
                        for (var index = 0; index < groups.length; index++) ...[
                          Expanded(
                            child: _SourceBlock(
                              group: groups[index],
                              first: index == 0,
                              last: index == groups.length - 1,
                              onTap: () => onVodTap(groups[index].hit),
                            ),
                          ),
                          if (index != groups.length - 1)
                            const SizedBox(width: 2),
                        ],
                      ],
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  List<_FastSource> _fastestSources(
    List<AnimeSearchHit> hits,
    List<AnimeSource> sources,
    Map<String, int> measured,
  ) {
    final latency = {
      for (final source in sources) source.id: source.latencyMs,
      ...measured,
    };
    final seen = <String>{};
    final result = <_FastSource>[];
    for (final hit in hits) {
      if (!seen.add(hit.sourceId)) continue;
      result.add(
        _FastSource(
          hit: hit,
          name: formatSourceDisplayName(hit.sourceName),
          latencyMs: latency[hit.sourceId] ?? 0,
        ),
      );
    }
    result.sort((a, b) {
      final aLatency = a.latencyMs <= 0 ? 999999 : a.latencyMs;
      final bLatency = b.latencyMs <= 0 ? 999999 : b.latencyMs;
      return aLatency.compareTo(bLatency);
    });
    return result.take(3).toList(growable: false);
  }
}

class _FastSource {
  const _FastSource({
    required this.hit,
    required this.name,
    required this.latencyMs,
  });

  final AnimeSearchHit hit;
  final String name;
  final int latencyMs;
}

class _SourceBlock extends StatefulWidget {
  const _SourceBlock({
    required this.group,
    required this.first,
    required this.last,
    required this.onTap,
  });

  final _FastSource group;
  final bool first;
  final bool last;
  final VoidCallback onTap;

  @override
  State<_SourceBlock> createState() => _SourceBlockState();
}

class _SourceBlockState extends State<_SourceBlock> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final innerRadius = Radius.circular(_hover ? 8 : 4);
    final outerRadius = const Radius.circular(14);
    final color = SearchSemanticColors.latency(context, widget.group.latencyMs);
    return Tooltip(
      message: widget.group.hit.sourceName,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: _hover
                  ? cs.surfaceContainerHighest
                  : cs.surfaceContainerHigh,
              borderRadius: BorderRadius.only(
                topLeft: widget.first ? outerRadius : innerRadius,
                bottomLeft: widget.first ? outerRadius : innerRadius,
                topRight: widget.last ? outerRadius : innerRadius,
                bottomRight: widget.last ? outerRadius : innerRadius,
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.group.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: cs.onSurface,
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Container(
                      width: 5,
                      height: 5,
                      decoration: BoxDecoration(
                        color: color,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      widget.group.latencyMs > 0
                          ? '${widget.group.latencyMs} ms'
                          : widget.group.latencyMs < 0
                          ? '超时'
                          : '未测速',
                      style: TextStyle(
                        fontSize: 9.5,
                        color: cs.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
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
