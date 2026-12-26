import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/comment/ai_comment_detector.dart';
import '../../../core/content/content_text.dart';
import '../../../core/content/watch_keys.dart';
import '../../../core/player/player_session.dart';
import '../../../models/interactive_video.dart';
import '../../../models/player_route_preview.dart';
import '../../../models/player_v2_meta.dart' show VideoChapter;
import '../../../models/video_detail.dart';
import '../../../models/video_summary.dart';
import '../../../providers/content_providers.dart';
import '../../../providers/watched_episodes_provider.dart';
import '../../widgets/bili_network_image.dart';
import '../../widgets/comment_panel.dart';
import '../../widgets/danmaku_pool_tab.dart';
import '../../widgets/floating_glass_player_dock.dart' show kCurveM3;
import '../../widgets/skeleton/bili_matte_skeleton.dart';
import '../../widgets/skeleton/delayed_skeleton_switcher.dart';
import '../../widgets/video_detail_actions.dart';

class PlayerSidebar extends ConsumerStatefulWidget {
  const PlayerSidebar({
    super.key,
    required this.session,
    this.preview,
    this.onSeek,
  });

  final PlayerSession session;
  final PlayerRoutePreview? preview;
  final ValueChanged<Duration>? onSeek;

  @override
  ConsumerState<PlayerSidebar> createState() => _PlayerSidebarState();
}

class _PlayerSidebarState extends ConsumerState<PlayerSidebar> {
  int get _tab => widget.session.sidebarTab;
  final Set<int> _visitedTabs = {0};

  @override
  void initState() {
    super.initState();
    _visitedTabs.add(_tab);
  }

  @override
  void didUpdateWidget(covariant PlayerSidebar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.session, widget.session)) {
      _visitedTabs
        ..clear()
        ..add(_tab);
    }
  }

  void _selectTab(int tab) {
    setState(() {
      _visitedTabs.add(tab);
      widget.session.sidebarTab = tab;
    });
  }

  void _seek(Duration target) {
    unawaited(widget.session.seek(target));
    widget.onSeek?.call(target);
  }

  String _timecode() {
    final total = widget.session.position.inSeconds;
    final hours = total ~/ 3600;
    final minutes = (total % 3600) ~/ 60;
    final seconds = total % 60;
    return hours > 0
        ? '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}'
        : '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final session = widget.session;
    final video = session.video;
    final preview = widget.preview;
    final aid = video?.aid ?? preview?.aid ?? 0;
    final aiVideoContext = AiVideoContext(
      title: video?.title ?? preview?.title ?? '',
      tags: video?.tags ?? const [],
      ownerMid: video?.ownerMid ?? preview?.upMid ?? 0,
    );
    final commentCount = aid > 0
        ? ref.watch(commentFeedProvider(aid)).asData?.value.allCount
        : null;
    final countLabel = commentCount == null || commentCount == 0
        ? '评论'
        : '评论 ($commentCount)';
    return Material(
      color: cs.surfaceContainer,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: cs.outlineVariant),
      ),
      child: Stack(
        children: [
          Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(10),
                child: Container(
                  height: 38,
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: cs.outlineVariant),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: _SegmentButton(
                          key: const Key('player-tab-comments'),
                          label: countLabel,
                          selected: _tab == 0,
                          onTap: () => _selectTab(0),
                        ),
                      ),
                      Expanded(
                        child: _SegmentButton(
                          key: const Key('player-tab-pool'),
                          label: '弹幕池',
                          selected: _tab == 1,
                          onTap: () => _selectTab(1),
                        ),
                      ),
                      Expanded(
                        child: _SegmentButton(
                          key: const Key('player-tab-info'),
                          label: '选集与推荐',
                          selected: _tab == 2,
                          onTap: () => _selectTab(2),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (_visitedTabs.contains(0))
                      Offstage(
                        offstage: _tab != 0,
                        child: TickerMode(
                          enabled: _tab == 0,
                          child: aid > 0
                              ? CommentPanel(
                                  aid: aid,
                                  mode: session.commentMode,
                                  onModeChanged: (mode) =>
                                      session.commentMode = mode,
                                  ownerMid:
                                      video?.ownerMid ?? preview?.upMid ?? 0,
                                  ownerAvatar:
                                      video?.ownerFace ??
                                      preview?.upAvatar ??
                                      '',
                                  videoContext: aiVideoContext,
                                  onSeek: _seek,
                                  onInsertTimecode: _timecode,
                                )
                              : const _SidebarSkeleton(),
                        ),
                      ),
                    if (_visitedTabs.contains(1))
                      Offstage(
                        offstage: _tab != 1,
                        child: TickerMode(
                          enabled: _tab == 1,
                          child: video != null
                              ? DanmakuPoolTab(session: session)
                              : const _SidebarSkeleton(),
                        ),
                      ),
                    if (_visitedTabs.contains(2))
                      Offstage(
                        offstage: _tab != 2,
                        child: TickerMode(
                          enabled: _tab == 2,
                          child: _InfoTab(
                            session: session,
                            preview: preview,
                            onSeek: _seek,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SegmentButton extends StatelessWidget {
  const _SegmentButton({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: kCurveM3,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? cs.surfaceContainerHighest : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
            color: selected ? cs.onSurface : cs.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _InfoTab extends ConsumerWidget {
  const _InfoTab({required this.session, this.preview, this.onSeek});

  final PlayerSession session;
  final PlayerRoutePreview? preview;
  final ValueChanged<Duration>? onSeek;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final video = session.video;
    if (video == null) return _InfoTabPreview(preview: preview);
    final pages = video.pages;
    final watched =
        ref.watch(watchedEpisodesProvider).asData?.value[ugcMediaWatchKey(
              video.bvid,
            )] ??
        const <String>{};
    final related = ref.watch(relatedVideosProvider(video.bvid));
    final relatedContent = related.when(
      loading: () => const SizedBox.shrink(),
      error: (_, _) => Row(
        children: [
          Expanded(
            child: Text(
              '相关推荐加载失败',
              style: TextStyle(fontSize: 11, color: cs.error),
            ),
          ),
          TextButton(
            onPressed: () => ref.invalidate(relatedVideosProvider(video.bvid)),
            child: const Text('重试'),
          ),
        ],
      ),
      data: (items) {
        if (items.isEmpty) {
          return Text(
            '暂无相关推荐',
            style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
          );
        }
        return Column(
          key: const Key('player-related-list'),
          children: [
            for (final item in items.take(8)) _RelatedVideoTile(video: item),
          ],
        );
      },
    );
    return KeyedSubtree(
      key: const Key('player-info-list'),
      child: ListView(
        key: PageStorageKey('player-info-${video.bvid}'),
        padding: const EdgeInsets.all(14),
        children: [
          if (video.ownerName.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: OwnerProfileButton(
                ownerMid: video.ownerMid,
                ownerName: video.ownerName,
                ownerFace: video.ownerFace,
                avatarSize: 34,
              ),
            ),
          if (session.isInteractive &&
              session.interactiveStoryList.isNotEmpty) ...[
            const SizedBox(height: 18),
            _buildInteractiveStorySection(theme, cs),
          ],
          if (pages.length > 1) ...[
            const SizedBox(height: 18),
            Row(
              children: [
                Text(
                  '选集',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${pages.length} 个视频',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            for (final page in pages)
              _buildPageTile(theme, video.bvid, page, watched),
          ],
          if (session.chapters.length >= 2) ...[
            const SizedBox(height: 18),
            _buildChaptersSection(theme, cs, session.chapters),
          ],
          const SizedBox(height: 18),
          Row(
            children: [
              Text(
                '相关推荐',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          DelayedSkeletonSwitcher(
            loading: related.isLoading,
            skeleton: BiliSkeletonScope(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: const [
                  BiliMatteBone(
                    width: double.infinity,
                    height: 54,
                    borderRadius: 8,
                  ),
                  SizedBox(height: 10),
                  BiliMatteBone(
                    width: double.infinity,
                    height: 54,
                    borderRadius: 8,
                  ),
                  SizedBox(height: 10),
                  BiliMatteBone(
                    width: double.infinity,
                    height: 54,
                    borderRadius: 8,
                  ),
                ],
              ),
            ),
            child: relatedContent,
          ),
        ],
      ),
    );
  }

  Widget _buildChaptersSection(
    ThemeData theme,
    ColorScheme cs,
    List<VideoChapter> chapters,
  ) {
    return Column(
      key: const Key('player-chapters-section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              '分段章节',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '${chapters.length} 段',
              style: theme.textTheme.bodySmall?.copyWith(
                color: cs.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ValueListenableBuilder<Duration>(
          valueListenable: session.positionNotifier,
          builder: (context, position, _) {
            final currentIdx = session.chapterIndexAt(position);
            return Column(
              children: [
                for (var i = 0; i < chapters.length; i++)
                  _buildChapterTile(
                    theme,
                    cs,
                    i,
                    chapters[i],
                    selected: i == currentIdx,
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildChapterTile(
    ThemeData theme,
    ColorScheme cs,
    int index,
    VideoChapter chapter, {
    required bool selected,
  }) {
    return ListTile(
      key: ValueKey('player-chapter-$index'),
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      selected: selected,
      selectedTileColor: cs.secondaryContainer,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      leading: SizedBox(
        width: 46,
        child: Text(
          formatSeconds(chapter.from.inSeconds),
          style: theme.textTheme.labelMedium?.copyWith(
            color: selected ? cs.onSecondaryContainer : cs.primary,
            fontWeight: FontWeight.w500,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
      title: Text(
        chapter.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodySmall?.copyWith(
          fontSize: 12,
          color: selected ? cs.onSecondaryContainer : cs.onSurface,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
        ),
      ),
      trailing: selected
          ? Icon(
              Icons.play_arrow_rounded,
              size: 18,
              color: cs.onSecondaryContainer,
            )
          : null,
      onTap: () {
        if (onSeek != null) {
          onSeek!(chapter.from);
        } else {
          unawaited(session.seek(chapter.from));
        }
      },
    );
  }

  Widget _buildPageTile(
    ThemeData theme,
    String bvid,
    VideoPageEntry page,
    Set<String> watched,
  ) {
    final cs = theme.colorScheme;
    final isCurrent = page.cid == session.currentCid;
    final isWatched =
        !isCurrent && watched.contains(ugcPageWatchKey(bvid, page.cid));
    final watchedTitle = cs.onSurfaceVariant.withValues(alpha: 0.60);
    final watchedHint = cs.onSurfaceVariant.withValues(alpha: 0.45);
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      selected: isCurrent,
      selectedTileColor: cs.secondaryContainer,
      tileColor: isWatched
          ? cs.surfaceContainerHigh.withValues(alpha: 0.55)
          : null,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      leading: SizedBox(
        width: 28,
        child: Text(
          '${page.page}',
          textAlign: TextAlign.center,
          style: theme.textTheme.labelLarge?.copyWith(
            color: isWatched ? watchedHint : null,
          ),
        ),
      ),
      title: Text(
        page.part.isEmpty ? 'P${page.page}' : page.part,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: isWatched ? TextStyle(color: watchedTitle) : null,
      ),
      subtitle: Text(
        formatSeconds(page.duration.inSeconds),
        style: isWatched ? TextStyle(color: watchedHint) : null,
      ),
      trailing: isCurrent
          ? Icon(Icons.play_arrow_rounded, color: cs.onSecondaryContainer)
          : isWatched
          ? Icon(Icons.check_rounded, size: 16, color: watchedHint)
          : null,
      enabled: !session.switchingQuality,
      onTap: () => session.selectPage(page),
    );
  }

  Widget _buildInteractiveStorySection(ThemeData theme, ColorScheme cs) {
    final nodes = session.interactiveStoryList;
    final currentEdgeId = session.interactiveEdge?.edgeId ?? 0;
    final allowJump =
        !session.switchingInteractiveBranch &&
        !(session.interactiveEdge?.noBacktracking ?? false);

    return Column(
      key: const Key('interactive-story-section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              '剧情节点',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '${nodes.length} 步',
              style: theme.textTheme.bodySmall?.copyWith(
                color: cs.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const Spacer(),
            TextButton.icon(
              key: const Key('interactive-restart-btn'),
              onPressed: session.switchingInteractiveBranch
                  ? null
                  : () => unawaited(session.restartInteractiveStory()),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              ),
              icon: const Icon(Icons.replay_rounded, size: 15),
              label: const Text('重玩', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
        const SizedBox(height: 6),
        for (var i = 0; i < nodes.length; i++)
          _buildInteractiveNodeTile(
            theme,
            cs,
            nodes[i],
            i + 1,
            isCurrent:
                nodes[i].isCurrent ||
                (currentEdgeId > 0 && nodes[i].edgeId == currentEdgeId),
            enabled: allowJump,
          ),
      ],
    );
  }

  Widget _buildInteractiveNodeTile(
    ThemeData theme,
    ColorScheme cs,
    InteractiveStoryNode node,
    int stepNumber, {
    required bool isCurrent,
    required bool enabled,
  }) {
    return _InteractiveStoryNodeTile(
      key: Key('interactive-node-${node.edgeId}'),
      node: node,
      stepNumber: stepNumber,
      isCurrent: isCurrent,
      enabled: enabled,
      onTap: enabled && !isCurrent
          ? () => unawaited(session.jumpToInteractiveNode(node))
          : null,
    );
  }
}

class _InteractiveStoryNodeTile extends StatefulWidget {
  const _InteractiveStoryNodeTile({
    super.key,
    required this.node,
    required this.stepNumber,
    required this.isCurrent,
    required this.enabled,
    this.onTap,
  });

  final InteractiveStoryNode node;
  final int stepNumber;
  final bool isCurrent;
  final bool enabled;
  final VoidCallback? onTap;

  @override
  State<_InteractiveStoryNodeTile> createState() =>
      _InteractiveStoryNodeTileState();
}

class _InteractiveStoryNodeTileState extends State<_InteractiveStoryNodeTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final title = widget.node.title.isNotEmpty
        ? widget.node.title
        : '节点 ${widget.node.edgeId}';
    final clickable = widget.onTap != null;
    final bg = widget.isCurrent
        ? cs.secondaryContainer
        : (_hovered && clickable
              ? cs.surfaceContainerHigh
              : cs.surfaceContainerLow);

    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: MouseRegion(
        cursor: clickable ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: (_) {
          if (clickable && !_hovered) setState(() => _hovered = true);
        },
        onExit: (_) {
          if (_hovered) setState(() => _hovered = false);
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 24,
                  child: Text(
                    '${widget.stepNumber}',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                      fontWeight: FontWeight.w600,
                      color: widget.isCurrent
                          ? cs.onSecondaryContainer
                          : cs.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: widget.isCurrent
                          ? FontWeight.w600
                          : FontWeight.w400,
                      color: widget.isCurrent
                          ? cs.onSecondaryContainer
                          : cs.onSurface,
                    ),
                  ),
                ),
                if (widget.isCurrent)
                  Icon(
                    Icons.play_arrow_rounded,
                    size: 18,
                    color: cs.onSecondaryContainer,
                  )
                else if (widget.enabled)
                  Icon(
                    Icons.undo_rounded,
                    size: 15,
                    color: cs.onSurfaceVariant.withValues(alpha: 0.72),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SidebarSkeleton extends StatelessWidget {
  const _SidebarSkeleton();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.all(14),
      child: BiliSkeletonScope(
        child: BiliMatteSkeletonLines(lines: 7, lineHeight: 11, spacing: 12),
      ),
    );
  }
}

class _InfoTabPreview extends StatelessWidget {
  const _InfoTabPreview({this.preview});

  final PlayerRoutePreview? preview;

  @override
  Widget build(BuildContext context) {
    final value = preview;
    if (value == null || !value.hasHeader) {
      return const DelayedSkeletonSwitcher(
        loading: true,
        skeleton: _SidebarSkeleton(),
        child: SizedBox.shrink(),
      );
    }
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return ListView(
      key: const Key('player-info-preview'),
      padding: const EdgeInsets.all(14),
      children: [
        Row(
          children: [
            SizedBox(
              width: 34,
              height: 34,
              child: BiliNetworkImage(
                url: value.upAvatar,
                memCacheWidth: 80,
                preset: BiliImagePreset.avatar,
                borderRadius: BorderRadius.circular(17),
                fallback: CircleAvatar(
                  backgroundColor: cs.surfaceContainerHigh,
                  child: Text(
                    value.upName.isEmpty ? 'UP' : value.upName.characters.first,
                    style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                value.upName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        const BiliSkeletonScope(
          child: BiliMatteSkeletonLines(lines: 6, lineHeight: 11, spacing: 12),
        ),
      ],
    );
  }
}

class _RelatedVideoTile extends StatefulWidget {
  const _RelatedVideoTile({required this.video});

  final VideoSummary video;

  @override
  State<_RelatedVideoTile> createState() => _RelatedVideoTileState();
}

class _RelatedVideoTileState extends State<_RelatedVideoTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final video = widget.video;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        margin: const EdgeInsets.only(bottom: 2),
        decoration: BoxDecoration(
          color: _hovered ? cs.surfaceContainerHigh : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: InkWell(
          onTap: () => context.go(
            '/player?bvid=${video.bvid}'
            '${video.cid > 0 ? '&cid=${video.cid}' : ''}',
          ),
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 96,
                  height: 54,
                  child: BiliNetworkImage(
                    url: video.coverUrl,
                    memCacheWidth: 320,
                    borderRadius: BorderRadius.circular(7),
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        video.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: _hovered ? cs.primary : cs.onSurface,
                          fontSize: 11.5,
                          height: 1.35,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        video.ownerName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: cs.onSurfaceVariant,
                          fontSize: 10.5,
                          height: 1.2,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Icon(
                            Icons.play_arrow_rounded,
                            size: 11,
                            color: cs.onSurfaceVariant,
                          ),
                          const SizedBox(width: 2),
                          Text(
                            formatCount(video.viewCount),
                            style: TextStyle(
                              color: cs.onSurfaceVariant,
                              fontSize: 10,
                              height: 1,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(
                            Icons.subtitles_outlined,
                            size: 10,
                            color: cs.onSurfaceVariant,
                          ),
                          const SizedBox(width: 2),
                          Text(
                            formatCount(video.danmakuCount),
                            style: TextStyle(
                              color: cs.onSurfaceVariant,
                              fontSize: 10,
                              height: 1,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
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
        ),
      ),
    );
  }
}
