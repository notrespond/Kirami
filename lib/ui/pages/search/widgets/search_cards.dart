import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/content/content_text.dart';
import '../../../../core/content/source_display_name.dart';
import '../../../../core/widgets/pili_toast.dart';
import '../../../../features/anime/models/anime_item.dart';
import '../../../../models/search_items.dart';
import '../../../../providers/account_provider.dart';
import '../../../../providers/search_providers.dart';
import '../../../widgets/bili_level_badge.dart';
import '../../../widgets/bili_network_image.dart';
import '../../../widgets/kirami_connected_segment.dart';
import '../../../widgets/morphing_avatar.dart';
import '../../../widgets/search_source_badge.dart';
import '../../../widgets/search_semantic_colors.dart';
import 'vod_cover_image.dart';

/// A shared connected pair used by the spotlight and the rich media cards.
class SearchActionPair extends StatelessWidget {
  const SearchActionPair({
    super.key,
    required this.primaryLabel,
    required this.onPrimary,
    this.secondaryLabel,
    this.onSecondary,
    this.height = 36,
  });

  final String primaryLabel;
  final VoidCallback onPrimary;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;
  final double height;

  @override
  Widget build(BuildContext context) {
    final hasSecondary = secondaryLabel != null && onSecondary != null;
    return SizedBox(
      height: height,
      child: Row(
        children: [
          Expanded(
            child: _segment(
              context,
              key: const ValueKey('search-action-primary'),
              label: primaryLabel,
              onTap: onPrimary,
              primary: true,
              innerLeft: false,
              innerRight: hasSecondary,
            ),
          ),
          if (hasSecondary) ...[
            const SizedBox(width: 2),
            Expanded(
              child: _segment(
                context,
                key: const ValueKey('search-action-secondary'),
                label: secondaryLabel!,
                onTap: onSecondary!,
                primary: false,
                innerLeft: true,
                innerRight: false,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _segment(
    BuildContext context, {
    required Key key,
    required String label,
    required VoidCallback onTap,
    required bool primary,
    required bool innerLeft,
    required bool innerRight,
  }) {
    final cs = Theme.of(context).colorScheme;
    final outer = Radius.circular(height / 2);
    final base = primary
        ? cs.primary
        : Color.alphaBlend(
            cs.primary.withValues(alpha: 0.12),
            cs.surfaceContainer,
          );
    final foreground = primary ? cs.onPrimary : cs.primary;
    Radius inner(bool hover, bool pressed) =>
        Radius.circular(pressed ? 12 : (hover ? 8 : 4));
    return KiramiConnectedSegment(
      buttonKey: key,
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      radiusBuilder: (hover, pressed, active) => BorderRadius.only(
        topLeft: innerLeft ? inner(hover, pressed) : outer,
        bottomLeft: innerLeft ? inner(hover, pressed) : outer,
        topRight: innerRight ? inner(hover, pressed) : outer,
        bottomRight: innerRight ? inner(hover, pressed) : outer,
      ),
      colorBuilder: (hover, pressed, active) {
        if (primary) {
          if (pressed) {
            return Color.alphaBlend(
              cs.onPrimary.withValues(alpha: 0.14),
              base,
            );
          }
          if (hover) {
            return Color.alphaBlend(
              cs.onPrimary.withValues(alpha: 0.08),
              base,
            );
          }
          return base;
        }
        if (pressed) return cs.primary.withValues(alpha: 0.24);
        if (hover) return cs.primary.withValues(alpha: 0.20);
        return base;
      },
      splashColor: primary
          ? cs.onPrimary.withValues(alpha: 0.12)
          : cs.onSurface.withValues(alpha: 0.06),
      childBuilder: (hover, pressed, active) => Center(
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: foreground,
          ),
        ),
      ),
      onTap: onTap,
    );
  }
}

class SearchMediaCard extends StatelessWidget {
  const SearchMediaCard({
    super.key,
    required this.title,
    required this.coverUrl,
    required this.meta,
    required this.description,
    required this.sourceLabel,
    required this.sourceKind,
    required this.onPlay,
    this.score,
    this.followed,
    this.onFollow,
    this.onOpen,
  });

  final String title;
  final String coverUrl;
  final String meta;
  final String description;
  final String sourceLabel;
  final SearchSourceBadgeKind sourceKind;
  final VoidCallback onPlay;
  final double? score;
  final bool? followed;
  final VoidCallback? onFollow;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onOpen ?? onPlay,
      child: Container(
        decoration: BoxDecoration(
          color: cs.surfaceContainer,
          borderRadius: BorderRadius.circular(22),
        ),
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                width: 98,
                height: 132,
                child: BiliNetworkImage(
                  url: coverUrl,
                  memCacheWidth: 196,
                  preset: BiliImagePreset.bangumiPoster,
                  fallback: const ColoredBox(color: Colors.black12),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                            color: cs.onSurface,
                          ),
                        ),
                      ),
                      if (score != null) ...[
                        const SizedBox(width: 8),
                        Text(
                          '${score!.toStringAsFixed(1)} 分',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: SearchSemanticColors.score(context),
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      SearchSourceBadge(label: sourceLabel, kind: sourceKind),
                      if (meta.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            meta,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.5,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 7),
                  Expanded(
                    child: Text(
                      description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.45,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 30,
                    child: SearchActionPair(
                      height: 30,
                      primaryLabel: '立即播放',
                      onPrimary: onPlay,
                      secondaryLabel: onFollow == null
                          ? null
                          : (followed == true ? '已追番' : '加入追番'),
                      onSecondary: onFollow,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SearchVodCard extends StatelessWidget {
  const SearchVodCard({
    super.key,
    required this.hit,
    required this.sourceDisplayName,
    required this.latencyMs,
    required this.onTap,
    this.sourceBaseUrl,
    this.fallbackCoverUrl,
  });

  final AnimeSearchHit hit;
  final String sourceDisplayName;
  final int latencyMs;
  final VoidCallback onTap;
  final String? sourceBaseUrl;
  final String? fallbackCoverUrl;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: cs.surfaceContainer,
          borderRadius: BorderRadius.circular(18),
        ),
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 62,
              height: 84,
              child: VodCoverImage(
                rawUrl: hit.coverUrl,
                sourceBaseUrl: sourceBaseUrl,
                fallbackCoverUrl: fallbackCoverUrl,
                cacheWidth: 124,
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    hit.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      color: cs.onSurface,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Flexible(
                        child: Tooltip(
                          message: hit.sourceName,
                          waitDuration: const Duration(milliseconds: 500),
                          child: SearchSourceBadge(
                            label: sourceDisplayName,
                            kind: SearchSourceBadgeKind.vod,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      _LatencyDot(latencyMs: latencyMs),
                      const SizedBox(width: 4),
                      Text(
                        latencyMs > 0
                            ? '$latencyMs ms'
                            : latencyMs < 0
                            ? '超时'
                            : '未测速',
                        style: TextStyle(
                          fontSize: 10,
                          color: cs.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      if (hit.tags.isNotEmpty) ...[
                        Container(
                          height: 20,
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerHigh,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            hit.tags.first,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                      ],
                      Expanded(
                        child: Text(
                          [
                            if (hit.latestEpisode?.trim().isNotEmpty == true)
                              hit.latestEpisode!,
                            if (hit.year.isNotEmpty) hit.year,
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10.5,
                            color: cs.onSurfaceVariant.withValues(
                              alpha: dark ? 0.9 : 0.85,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LatencyDot extends StatelessWidget {
  const _LatencyDot({required this.latencyMs});

  final int latencyMs;

  @override
  Widget build(BuildContext context) {
    final color = SearchSemanticColors.latency(context, latencyMs);
    return Container(
      width: 5,
      height: 5,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

class SearchUserCard extends StatelessWidget {
  const SearchUserCard({super.key, required this.user, required this.onTap});

  final SearchUserItem user;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: cs.surfaceContainer,
          borderRadius: BorderRadius.circular(18),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          children: [
            MorphingAvatar(imageUrl: user.faceUrl, label: user.name, size: 42),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          user.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                            color: cs.onSurface,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      BiliLevelBadge(
                        level: user.level,
                        isSeniorMember: user.isSeniorMember,
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${formatCount(user.fans)} 粉丝 · ${formatCount(user.videoCount)} 投稿',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: cs.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            SearchUserFollowButton(user: user),
          ],
        ),
      ),
    );
  }
}

class SearchUserFollowButton extends ConsumerStatefulWidget {
  const SearchUserFollowButton({super.key, required this.user});

  final SearchUserItem user;

  @override
  ConsumerState<SearchUserFollowButton> createState() =>
      _SearchUserFollowButtonState();
}

class _SearchUserFollowButtonState
    extends ConsumerState<SearchUserFollowButton> {
  bool? _following;
  bool _busy = false;
  bool _loadStarted = false;

  Future<void> _load() async {
    if (_loadStarted) return;
    _loadStarted = true;
    final account = ref.read(accountProvider).asData?.value;
    if (account == null) {
      _loadStarted = false;
      return;
    }
    try {
      final service = await ref.read(searchServiceProvider.future);
      final value = await service.following(widget.user.mid);
      if (mounted) setState(() => _following = value);
    } catch (_) {
      if (mounted) setState(() => _following = false);
    }
  }

  Future<void> _toggle() async {
    if (_busy) return;
    final account = ref.read(accountProvider).asData?.value;
    if (account == null) {
      PiliToast.show(context, '请先登录后再关注');
      return;
    }
    setState(() => _busy = true);
    try {
      final service = await ref.read(searchServiceProvider.future);
      final next = !(_following ?? false);
      await service.follow(widget.user.mid, next);
      if (mounted) setState(() => _following = next);
    } catch (error) {
      if (mounted) PiliToast.show(context, '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final account = ref.watch(accountProvider).asData?.value;
    if (account != null && !_loadStarted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load();
      });
    }
    final followed = _following == true;
    return _SmallTonalButton(
      label: _busy ? '…' : (followed ? '已关注' : '关注'),
      onTap: _toggle,
      background: followed
          ? cs.surfaceContainerHigh
          : cs.primary.withValues(alpha: 0.14),
      foreground: followed ? cs.onSurfaceVariant : cs.primary,
    );
  }
}

class _SmallTonalButton extends StatefulWidget {
  const _SmallTonalButton({
    required this.label,
    required this.onTap,
    required this.background,
    required this.foreground,
  });

  final String label;
  final VoidCallback onTap;
  final Color background;
  final Color foreground;

  @override
  State<_SmallTonalButton> createState() => _SmallTonalButtonState();
}

class _SmallTonalButtonState extends State<_SmallTonalButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _hover
                ? Color.alphaBlend(
                    Theme.of(context).colorScheme.onSurface
                        .withValues(alpha: 0.06),
                    widget.background,
                  )
                : widget.background,
            borderRadius: BorderRadius.circular(15),
          ),
          child: Text(
            widget.label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              color: widget.foreground,
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact 440×60 UP card shown above the pure-UGC video stream.
class CompactUpCard extends StatelessWidget {
  const CompactUpCard({super.key, required this.user, required this.onTap});

  final SearchUserItem user;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            height: 60,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: cs.surfaceContainer,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              children: [
                MorphingAvatar(
                  imageUrl: user.faceUrl,
                  label: user.name,
                  size: 36,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        user.name,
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
                        '${formatCount(user.fans)} 粉丝 · ${formatCount(user.videoCount)} 投稿',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          color: cs.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                _SmallTonalButton(
                  label: '主页',
                  onTap: onTap,
                  background: cs.primary.withValues(alpha: 0.12),
                  foreground: cs.primary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Shared source-name cleanup for cards.
String displaySourceName(String raw) => formatSourceDisplayName(raw);
