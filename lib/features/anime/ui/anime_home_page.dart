import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/widgets/pili_loader.dart';
import '../../../core/widgets/pili_shimmer_scope.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/content/content_text.dart';
import '../../../models/bangumi_channel.dart';
import '../../../providers/app_settings_provider.dart';
import '../../../ui/widgets/bangumi_cover_image.dart';
import '../../../ui/widgets/bili_filter_chip.dart';
import '../../../ui/widgets/kirami_morph_tabs.dart';

import 'package:bilipure/core/widgets/pili_toast.dart';

import '../../../ui/widgets/bangumi_poster_card.dart';
import '../../../ui/widgets/content_state.dart';
import '../../../ui/widgets/skeleton/bili_matte_skeleton.dart';
import '../../../ui/widgets/skeleton/bili_skeleton_templates.dart';
import '../../../ui/widgets/skeleton/delayed_skeleton_switcher.dart';
import '../../../ui/widgets/skeleton/staggered_reveal_item.dart';
import '../metadata/anime_metadata_provider.dart';
import '../models/anime_item.dart';
import '../pgc_navigation.dart';
import '../models/anime_subject_detail.dart';
import '../models/anime_stream_models.dart';
import '../models/anime_watch_progress.dart';
import '../state/anime_providers.dart';
import '../state/anime_timeline_filter.dart';
import 'anime_cover_placeholder.dart';
import 'anime_filter_chip.dart';
import 'anime_rule_manager_dialog.dart';
import 'anime_source_manager_button.dart';
import 'anime_source_picker.dart';

enum AnimeTab { timeline, trending, catalog, watch }

enum _WatchFilter { all, recent, followed }

class AnimeHomePage extends ConsumerStatefulWidget {
  const AnimeHomePage({super.key});

  @override
  ConsumerState<AnimeHomePage> createState() => _AnimeHomePageState();
}

class _AnimeHomePageState extends ConsumerState<AnimeHomePage> {
  AnimeTab _tab = AnimeTab.timeline;
  int _weekday = DateTime.now().weekday;
  _WatchFilter _watchFilter = _WatchFilter.all;
  final _indexScroll = ScrollController();
  final _trendingScroll = ScrollController();
  final _timelineScroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _indexScroll.addListener(_onIndexScroll);
    _trendingScroll.addListener(_onTrendingScroll);
  }

  @override
  void dispose() {
    _indexScroll
      ..removeListener(_onIndexScroll)
      ..dispose();
    _trendingScroll
      ..removeListener(_onTrendingScroll)
      ..dispose();
    _timelineScroll.dispose();
    super.dispose();
  }

  void _onIndexScroll() {
    if (!_indexScroll.hasClients) return;
    if (_indexScroll.position.extentAfter < 500) {
      unawaited(ref.read(animeIndexProvider.notifier).loadMore());
    }
  }

  void _onTrendingScroll() {
    if (!_trendingScroll.hasClients) return;
    if (_trendingScroll.position.extentAfter < 500) {
      unawaited(ref.read(animeTrendingProvider.notifier).loadMore());
    }
  }

  @override
  Widget build(BuildContext context) {
    final sourceCount =
        ref.watch(animeSourcesProvider).asData?.value.enabledCount ?? 0;
    // One shared shimmer clock for every cover placeholder on this page.
    return PiliShimmerScope(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 18, 24, 10),
            child: Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: KiramiMorphTabs<AnimeTab>(
                      values: AnimeTab.values,
                      selected: _tab,
                      label: (value) => switch (value) {
                        AnimeTab.timeline => '放送表',
                        AnimeTab.trending => '热门趋势',
                        AnimeTab.catalog => '番剧索引',
                        AnimeTab.watch => '追番记录',
                      },
                      onSelected: (value) => setState(() => _tab = value),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                AnimeSourceManagerButton(
                  count: sourceCount,
                  onTap: () => showAnimeSourceManager(context),
                ),
              ],
            ),
          ),
          Expanded(
            child: switch (_tab) {
              AnimeTab.timeline => _buildTimeline(),
              AnimeTab.trending => _buildTrending(),
              AnimeTab.catalog => _buildIndex(),
              AnimeTab.watch => _buildWatch(),
            },
          ),
        ],
      ),
    );
  }

  Widget _buildTimeline() {
    final async = ref.watch(animeTimelineProvider);
    final records =
        ref.watch(animeProgressProvider).asData?.value ??
        const <AnimeWatchProgress>[];
    final activeFilter = ref.watch(
      appSettingsProvider.select((s) => s.animeTimelineFilter),
    );
    final preferredSort = ref.watch(
      appSettingsProvider.select((s) => s.animeTimelineSort),
    );

    return async.when(
      loading: () => const _PosterSkeleton(),
      error: (error, _) => ContentState(
        icon: Icons.live_tv_outlined,
        title: '放送表加载失败',
        description: '$error',
        action: TextButton.icon(
          onPressed: () => ref.invalidate(animeTimelineProvider),
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: const Text('重试'),
        ),
      ),
      data: (days) {
        if (days.isEmpty) {
          return const ContentState(
            icon: Icons.live_tv_outlined,
            title: '暂无放送数据',
          );
        }
        final selected = days.any((day) => day.weekday == _weekday)
            ? _weekday
            : days.first.weekday;
        final rawItems = days.firstWhere((day) => day.weekday == selected).items;
        final availableSorts = availableTimelineSortModes(days);
        final activeSort = effectiveTimelineSortMode(
          preferredSort,
          availableSorts,
        );
        final items = filterAndSortTimelineItems(
          items: rawItems,
          records: records,
          filter: activeFilter,
          sortMode: activeSort,
        );
        return CustomScrollView(
          controller: _timelineScroll,
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 2, 24, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (var day = 1; day <= 7; day++) ...[
                            BiliFilterChip(
                              label: _weekdayLabel(day),
                              selected: day == selected,
                              onTap: () => setState(() => _weekday = day),
                            ),
                            if (day < 7) const SizedBox(width: 6),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    _timelineToolbar(
                      activeFilter: activeFilter,
                      activeSort: activeSort,
                      availableSorts: availableSorts,
                      totalCount: rawItems.length,
                      filteredCount: items.length,
                    ),
                  ],
                ),
              ),
            ),
            if (items.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 32, 24, 32),
                  child: ContentState(
                    icon: Icons.filter_alt_off_rounded,
                    title: activeFilter == TimelineWatchFilter.all
                        ? '当天暂无放送番剧'
                        : '当前筛选下暂无番剧',
                    description: activeFilter == TimelineWatchFilter.following
                        ? '在番剧详情页点击「追番」后，相关更新会聚合到这里。'
                        : activeFilter == TimelineWatchFilter.hideCompleted
                        ? '当天放送的番剧均已在你的观看记录中标记看完。'
                        : null,
                    action: activeFilter != TimelineWatchFilter.all
                        ? _M3eActionPill(
                            key: const Key('timeline-reset-filter'),
                            label: '重置筛选',
                            icon: Icons.restart_alt_rounded,
                            onTap: () => unawaited(
                              ref
                                  .read(appSettingsProvider.notifier)
                                  .setAnimeTimelineFilter(
                                    TimelineWatchFilter.all,
                                  ),
                            ),
                          )
                        : null,
                  ),
                ),
              )
            else
              _posterGrid(items, (item) => _openDetail(item)),
          ],
        );
      },
    );
  }

  Widget _timelineToolbar({
    required TimelineWatchFilter activeFilter,
    required TimelineSortMode activeSort,
    required List<TimelineSortMode> availableSorts,
    required int totalCount,
    required int filteredCount,
  }) {
    final cs = Theme.of(context).colorScheme;
    final settings = ref.read(appSettingsProvider.notifier);
    return Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            _M3eTonalChip(
              key: const Key('timeline-filter-all'),
              label: '全部',
              selected: activeFilter == TimelineWatchFilter.all,
              onTap: () =>
                  unawaited(settings.setAnimeTimelineFilter(TimelineWatchFilter.all)),
            ),
            _M3eTonalChip(
              key: const Key('timeline-filter-following'),
              label: '只看在追',
              selected: activeFilter == TimelineWatchFilter.following,
              onTap: () => unawaited(
                settings.setAnimeTimelineFilter(TimelineWatchFilter.following),
              ),
            ),
            _M3eTonalChip(
              key: const Key('timeline-filter-hide-completed'),
              label: '隐藏已看完',
              selected: activeFilter == TimelineWatchFilter.hideCompleted,
              onTap: () => unawaited(
                settings.setAnimeTimelineFilter(
                  TimelineWatchFilter.hideCompleted,
                ),
              ),
            ),
          ],
        ),
        if (availableSorts.length > 1)
          Container(
            width: 1,
            height: 16,
            color: cs.outlineVariant.withValues(alpha: 0.45),
          ),
        if (availableSorts.length > 1)
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final mode in availableSorts)
                _M3eTonalChip(
                  key: Key('timeline-sort-${mode.name}'),
                  label: switch (mode) {
                    TimelineSortMode.original => '默认顺序',
                    TimelineSortMode.scoreDesc => '评分优先',
                    TimelineSortMode.popularityDesc => '热度优先',
                  },
                  selected: activeSort == mode,
                  onTap: () => unawaited(settings.setAnimeTimelineSort(mode)),
                ),
            ],
          ),
        if (activeFilter != TimelineWatchFilter.all)
          Text(
            '$filteredCount/$totalCount 部',
            style: TextStyle(
              fontSize: 11.5,
              color: cs.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
      ],
    );
  }

  Widget _buildTrending() {
    final cs = Theme.of(context).colorScheme;
    final state = ref.watch(animeTrendingProvider);
    final notifier = ref.read(animeTrendingProvider.notifier);

    return CustomScrollView(
      controller: _trendingScroll,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 2, 24, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (var i = 0; i < animeTrendingTags.length; i++) ...[
                        _M3eTonalChip(
                          key: Key('trending-tag-${animeTrendingTags[i]}'),
                          label: animeTrendingTags[i],
                          selected: state.selectedTag == animeTrendingTags[i],
                          onTap: () =>
                              notifier.selectTag(animeTrendingTags[i]),
                        ),
                        if (i < animeTrendingTags.length - 1)
                          const SizedBox(width: 6),
                      ],
                    ],
                  ),
                ),
                if (state.usingFallback) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.info_outline_rounded,
                          size: 14,
                          color: cs.onSurfaceVariant,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Bangumi 趋势接口暂不可用，已切换至 B 站番剧热门索引',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (state.loadingInitial && state.items.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: _PosterSkeleton(),
          )
        else if (state.items.isEmpty && state.error != null)
          SliverFillRemaining(
            hasScrollBody: false,
            child: ContentState(
              icon: Icons.local_fire_department_outlined,
              title: '热门趋势加载失败',
              description: state.error!,
              action: _M3eActionPill(
                key: const Key('trending-retry-initial'),
                label: '重试',
                icon: Icons.refresh_rounded,
                onTap: () => unawaited(notifier.refresh()),
              ),
            ),
          )
        else if (state.items.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: ContentState(
              icon: Icons.local_fire_department_outlined,
              title: '该题材下暂无热门番剧',
              action: state.selectedTag != '全部'
                  ? _M3eActionPill(
                      label: '查看全部',
                      onTap: () => notifier.selectTag('全部'),
                    )
                  : null,
            ),
          )
        else ...[
          _posterGrid(state.items, (item) => _openDetail(item)),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 28),
              child: Center(
                child: state.loadingMore
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: PiliLoader.micro(),
                      )
                    : state.error != null
                    ? _M3eActionPill(
                        key: const Key('trending-retry-more'),
                        label: '加载失败，点此重试',
                        icon: Icons.refresh_rounded,
                        onTap: () => unawaited(notifier.loadMore()),
                      )
                    : !state.hasMore
                    ? Text(
                        '已加载全部',
                        style: TextStyle(
                          fontSize: 11,
                          color: cs.onSurfaceVariant,
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildIndex() {
    final state = ref.watch(animeIndexProvider);
    if (state.items.isEmpty && state.error == null) {
      return const _PosterSkeleton();
    }
    if (state.items.isEmpty && state.error != null) {
      return ContentState(
        icon: Icons.grid_view_outlined,
        title: '番剧索引加载失败',
        description: state.error!,
        action: TextButton.icon(
          onPressed: () => ref.read(animeIndexProvider.notifier).refresh(),
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: const Text('重试'),
        ),
      );
    }
    return CustomScrollView(
      controller: _indexScroll,
      slivers: [
        _posterGrid(state.items, (item) => _openDetail(item)),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 28),
            child: Center(
              child: state.loadingMore
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: PiliLoader.micro(),
                    )
                  : state.error != null
                  ? TextButton(
                      onPressed: () =>
                          ref.read(animeIndexProvider.notifier).loadMore(),
                      child: Text('加载失败：${state.error}'),
                    )
                  : !state.hasMore
                  ? Text(
                      '已加载全部',
                      style: TextStyle(
                        fontSize: 11,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildWatch() {
    final async = ref.watch(animeProgressProvider);
    return async.when(
      loading: () => const _LineSkeleton(),
      error: (error, _) => ContentState(
        icon: Icons.history_toggle_off_rounded,
        title: '追番记录读取失败',
        description: '$error',
      ),
      data: (records) {
        if (records.isEmpty) {
          return const ContentState(
            icon: Icons.video_library_outlined,
            title: '还没有观看记录',
            description: '从放送表或直搜番源开始观看后会自动记录进度。',
          );
        }
        final recent = records
            .where((record) => record.positionMs > 0 || record.completed)
            .toList();
        final followed = records.where((record) => record.followed).toList();
        final filtered = switch (_watchFilter) {
          _WatchFilter.all => records,
          _WatchFilter.recent => recent,
          _WatchFilter.followed => followed,
        };
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 2, 24, 8),
              child: _watchToolbar(
                all: records.length,
                recent: recent.length,
                followed: followed.length,
              ),
            ),
            Expanded(
              child: filtered.isEmpty
                  ? const ContentState(
                      icon: Icons.filter_alt_off_rounded,
                      title: '该筛选下暂无记录',
                      description: '切换筛选，或开始观看后会自动记录进度。',
                    )
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        final width = constraints.maxWidth;
                        final columns = width < 780
                            ? 1
                            : width < 1280
                            ? 2
                            : 3;
                        return GridView.builder(
                          padding: const EdgeInsets.fromLTRB(24, 2, 24, 28),
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: columns,
                                crossAxisSpacing: 12,
                                mainAxisSpacing: 12,
                                mainAxisExtent: 114,
                              ),
                          itemCount: filtered.length,
                          itemBuilder: (context, index) {
                            final record = filtered[index];
                            return _WatchCard(
                              key: ValueKey('watch-${record.key}'),
                              record: record,
                              onPlay: record.episodeUrl.isNotEmpty
                                  ? () => _resume(record)
                                  : () => _openWatchDetail(record),
                              onDetail: () => _openWatchDetail(record),
                              onRemove: () => _removeWatchRecord(record),
                            );
                          },
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _watchToolbar({
    required int all,
    required int recent,
    required int followed,
  }) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      height: 36,
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  AnimeFilterChip(
                    label: '全部 ($all)',
                    selected: _watchFilter == _WatchFilter.all,
                    onTap: () =>
                        setState(() => _watchFilter = _WatchFilter.all),
                  ),
                  const SizedBox(width: 6),
                  AnimeFilterChip(
                    label: '最近观看 ($recent)',
                    selected: _watchFilter == _WatchFilter.recent,
                    onTap: () =>
                        setState(() => _watchFilter = _WatchFilter.recent),
                  ),
                  const SizedBox(width: 6),
                  AnimeFilterChip(
                    label: '已追番 ($followed)',
                    selected: _watchFilter == _WatchFilter.followed,
                    onTap: () =>
                        setState(() => _watchFilter = _WatchFilter.followed),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          TextButton.icon(
            onPressed: _confirmClearWatchRecords,
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 30),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              foregroundColor: cs.onSurfaceVariant,
              textStyle: const TextStyle(fontSize: 11),
            ),
            icon: const Icon(Icons.delete_sweep_outlined, size: 15),
            label: const Text('清空记录'),
          ),
        ],
      ),
    );
  }

  void _removeWatchRecord(AnimeWatchProgress record) {
    final notifier = ref.read(animeProgressProvider.notifier);
    notifier.remove(record.key);
    PiliToast.show(
      context,
      '已移除「${record.title}」',
      kind: PiliToastKind.success,
      action: PiliToastAction(
        label: '撤销',
        onPressed: () => notifier.recordProgress(record),
      ),
    );
  }

  Future<void> _confirmClearWatchRecords() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清空追番记录'),
        content: const Text('会删除全部观看进度与追番状态，此操作不可自动恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await ref.read(animeProgressProvider.notifier).clear();
      if (mounted) PiliToast.show(context, '已清空追番记录');
    } catch (error) {
      if (mounted) PiliToast.show(context, '清空失败：$error');
    }
  }

  Widget _posterGrid(List<AnimeItem> items, ValueChanged<AnimeItem> onTap) {
    if (items.isEmpty) {
      return const SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.fromLTRB(24, 30, 24, 30),
          child: Center(
            child: Text('当前筛选下暂无番剧更新。', style: TextStyle(fontSize: 12)),
          ),
        ),
      );
    }
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.crossAxisExtent;
        return SliverPadding(
          padding: const EdgeInsets.fromLTRB(24, 2, 24, 24),
          sliver: SliverGrid(
            gridDelegate: _posterGridDelegate(width),
            delegate: SliverChildBuilderDelegate((context, index) {
              final item = items[index];
              return StaggeredRevealItem(
                key: ValueKey('anime-${item.key}-$index'),
                index: index,
                child: BangumiPosterCard(
                  item: _poster(item),
                  onTap: () => onTap(item),
                  onPlay: () => _playItem(item),
                ),
              );
            }, childCount: items.length),
          ),
        );
      },
    );
  }

  SliverGridDelegateWithFixedCrossAxisCount _posterGridDelegate(double width) {
    final columns = width >= 1200
        ? 7
        : width >= 960
        ? 6
        : width >= 720
        ? 4
        : width >= 500
        ? 3
        : 2;
    final cellWidth = (width - 48 - (columns - 1) * 14) / columns;
    return SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: columns,
      crossAxisSpacing: 14,
      mainAxisSpacing: 18,
      mainAxisExtent: cellWidth * 4 / 3 + 46,
    );
  }

  BangumiPosterItem _poster(AnimeItem item) => BangumiPosterItem(
    seasonId: item.seasonId,
    seasonType: 1,
    title: item.title,
    coverUrl: item.coverUrl,
    episodesText: item.badge ?? '',
    url: item.detailUrl ?? '',
    score: item.score,
  );

  void _openDetail(AnimeItem item) {
    context.push('/anime/detail', extra: AnimeDetailRequest(item: item));
  }

  void _openWatchDetail(AnimeWatchProgress record) {
    final item = AnimeItem(
      key: record.seasonId > 0
          ? 'pgc:${record.seasonId}'
          : 'rule:${record.ruleId}:${record.detailUrl}',
      title: record.title,
      coverUrl: record.coverUrl,
      detailUrl: record.detailUrl,
      seasonId: record.seasonId,
      source: record.seasonId > 0
          ? AnimeCatalogSource.pgc
          : AnimeCatalogSource.rule,
      ruleId: record.ruleId,
      ruleName: record.ruleName,
      badge: record.episodeTitle,
    );
    context.push('/anime/detail', extra: AnimeDetailRequest(item: item));
  }

  Future<void> _playItem(AnimeItem item) async {
    if (item.isPgc) {
      openPgcPlayer(
        context,
        seasonId: item.seasonId,
        title: item.title,
        coverUrl: item.coverUrl,
      );
      return;
    }
    final sources = ref.read(animeRankedSourcesProvider);
    if (sources.isEmpty) {
      PiliToast.show(context, '请先在源管理中启用番源');
      return;
    }
    final hit = await showAnimeSourcePicker(
      context,
      title: item.title,
      sources: sources,
      alternateTitle: item.originalTitle,
    );
    if (hit == null || !mounted) return;
    _openHit(
      hit,
      seasonId: item.seasonId,
      title: item.title,
      coverUrl: item.coverUrl,
    );
  }

  void _openHit(
    AnimeSearchHit hit, {
    int seasonId = 0,
    String title = '',
    String coverUrl = '',
  }) {
    final request = AnimePlaybackRequest(
      hit: hit,
      seasonId: seasonId,
      title: title,
      coverUrl: coverUrl,
      progressKey: animeProgressKey(
        seasonId: seasonId,
        ruleId: hit.sourceId,
        detailUrl: hit.detailUrl,
      ),
    );
    context.push('/anime/player', extra: request);
  }

  void _resume(AnimeWatchProgress record) {
    if (record.seasonId > 0) {
      final target = parsePgcTarget(record.episodeUrl);
      openPgcPlayer(
        context,
        seasonId: record.seasonId,
        epId: target?.epId ?? 0,
        title: record.title,
        coverUrl: record.coverUrl,
        startPositionMs: record.positionMs,
      );
      return;
    }
    final state = ref.read(animeSourcesProvider).asData?.value;
    if (state == null) {
      PiliToast.show(context, '该记录对应的源已不可用');
      return;
    }
    final index = state.sources.indexWhere(
      (source) => source.id == record.ruleId,
    );
    if (index < 0 || !state.isEnabled(state.sources[index].id)) {
      PiliToast.show(context, '该记录对应的源已不可用');
      return;
    }
    final source = state.sources[index];
    final hit = AnimeSearchHit(
      sourceId: source.id,
      sourceName: source.name,
      title: record.title,
      detailUrl: record.detailUrl,
      coverUrl: record.coverUrl,
      vodId: '',
      playFrom: '',
      playUrl: '',
    );
    context.push(
      '/anime/player',
      extra: AnimePlaybackRequest(
        hit: hit,
        seasonId: record.seasonId,
        title: record.title,
        coverUrl: record.coverUrl,
        routeIndex: record.routeIndex,
        episodeIndex: record.episodeIndex,
        episodeUrl: record.episodeUrl,
        startPositionMs: record.positionMs,
        progressKey: record.key,
      ),
    );
  }

  static String _weekdayLabel(int day) => switch (day) {
    1 => '周一',
    2 => '周二',
    3 => '周三',
    4 => '周四',
    5 => '周五',
    6 => '周六',
    _ => '周日',
  };
}

class _MetaBadge extends StatelessWidget {
  const _MetaBadge({required this.label, this.maxWidth = 110});

  final String label;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    if (label.trim().isEmpty) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
        decoration: BoxDecoration(
          color: cs.onSurface.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 10.5,
            color: dark ? const Color(0xFFB4B4BE) : cs.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _CardIconButton extends StatefulWidget {
  const _CardIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  State<_CardIconButton> createState() => _CardIconButtonState();
}

class _CardIconButtonState extends State<_CardIconButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: widget.tooltip,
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
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _hover
                  ? cs.onSurface.withValues(alpha: 0.08)
                  : Colors.transparent,
              shape: BoxShape.circle,
            ),
            child: Icon(widget.icon, size: 15, color: cs.onSurfaceVariant),
          ),
        ),
      ),
    );
  }
}

class _RoundPlayButton extends StatelessWidget {
  const _RoundPlayButton({
    required this.hovered,
    required this.onTap,
    required this.size,
  });

  final bool hovered;
  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOutCubic,
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: hovered ? cs.primary : cs.onSurface.withValues(alpha: 0.06),
          shape: BoxShape.circle,
        ),
        child: AnimatedScale(
          alignment: Alignment.center,
          scale: hovered ? 1.06 : 1,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          child: Padding(
            padding: const EdgeInsets.only(left: 1.5),
            child: TweenAnimationBuilder<Color?>(
              tween: ColorTween(
                end: hovered ? cs.onPrimary : cs.onSurfaceVariant,
              ),
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOutCubic,
              builder: (context, color, child) => Icon(
                Icons.play_arrow_rounded,
                size: size * 0.64,
                color: color,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WatchCard extends StatefulWidget {
  const _WatchCard({
    super.key,
    required this.record,
    required this.onPlay,
    required this.onDetail,
    required this.onRemove,
  });

  final AnimeWatchProgress record;
  final VoidCallback onPlay;
  final VoidCallback onDetail;
  final VoidCallback onRemove;

  @override
  State<_WatchCard> createState() => _WatchCardState();
}

class _WatchCardState extends State<_WatchCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final record = widget.record;
    final baseColor = dark ? const Color(0xFF222228) : cs.surfaceContainerLow;
    final hoverColor = dark ? const Color(0xFF2A2A32) : cs.surfaceContainerHigh;
    final borderColor = _hover
        ? cs.primary.withValues(alpha: 0.45)
        : dark
        ? Colors.white.withValues(alpha: 0.06)
        : cs.outlineVariant;
    final started = record.positionMs > 0 || record.completed;
    final progress = started && record.durationMs >= 5000
        ? record.progress
        : 0.0;
    final status = _statusText(cs);
    final episode = record.episodeTitle.trim().isNotEmpty
        ? record.episodeTitle.trim()
        : started
        ? '第 ${record.episodeIndex + 1} 集'
        : '';
    final source = record.ruleName.trim().isNotEmpty
        ? record.ruleName.trim()
        : '番剧';
    final timeText = _relativeTime(record.updatedAt);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onPlay,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _hover ? hoverColor : baseColor,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(width: 1, color: borderColor),
          ),
          child: Row(
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onDetail,
                child: SizedBox(
                  width: 66,
                  height: 92,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        RepaintBoundary(
                          child: record.coverUrl.trim().isEmpty
                              ? const AnimeCoverPlaceholder(iconSize: 20)
                              : BangumiCoverImage(
                                  url: record.coverUrl,
                                  width: 400,
                                  fit: BoxFit.cover,
                                  fallback: const AnimeCoverPlaceholder(
                                    iconSize: 20,
                                  ),
                                ),
                        ),
                        if (record.followed)
                          Positioned(
                            left: 4,
                            top: 4,
                            child: Container(
                              width: 16,
                              height: 16,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.55),
                                borderRadius: BorderRadius.circular(5),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.14),
                                ),
                              ),
                              child: Icon(
                                Icons.bookmark_rounded,
                                size: 10,
                                color: cs.primary,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            record.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w500,
                              height: 1.25,
                              color: cs.onSurface,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        AnimatedOpacity(
                          opacity: _hover ? 1 : 0,
                          duration: const Duration(milliseconds: 140),
                          curve: Curves.easeOutCubic,
                          child: IgnorePointer(
                            ignoring: !_hover,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _CardIconButton(
                                  icon: Icons.info_outline_rounded,
                                  tooltip: '详情',
                                  onTap: widget.onDetail,
                                ),
                                _CardIconButton(
                                  icon: Icons.close_rounded,
                                  tooltip: '移除记录',
                                  onTap: widget.onRemove,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const Spacer(),
                    Row(
                      children: [
                        Flexible(
                          child: _MetaBadge(label: source, maxWidth: 96),
                        ),
                        if (episode.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              episode,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                color: dark
                                    ? const Color(0xFFB4B4BE)
                                    : cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ] else
                          const Spacer(),
                        if (timeText.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          Text(
                            timeText,
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 10.5,
                              color: dark
                                  ? const Color(0xFF7A7A85)
                                  : cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const Spacer(),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(999),
                                child: LinearProgressIndicator(
                                  value: progress.clamp(0.0, 1.0),
                                  minHeight: 4,
                                  backgroundColor: dark
                                      ? Colors.white.withValues(alpha: 0.08)
                                      : cs.onSurface.withValues(alpha: 0.10),
                                  valueColor: AlwaysStoppedAnimation(
                                    cs.primary,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                status.text,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: status.color,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        _RoundPlayButton(
                          hovered: _hover,
                          onTap: widget.onPlay,
                          size: 30,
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
    );
  }

  ({String text, Color color}) _statusText(ColorScheme cs) {
    final record = widget.record;
    if (record.completed || record.progress >= 0.95) {
      return (text: '本集已看完', color: cs.primary);
    }
    if (record.durationMs < 5000 || record.positionMs <= 0) {
      return (text: '未开始', color: cs.onSurfaceVariant);
    }
    if (record.durationMs > 0) {
      return (
        text:
            '${formatSeconds(record.positionMs ~/ 1000)} / '
            '${formatSeconds(record.durationMs ~/ 1000)}',
        color: cs.onSurfaceVariant,
      );
    }
    return (
      text: '已看 ${(record.progress * 100).round()}%',
      color: cs.onSurfaceVariant,
    );
  }
}

String _relativeTime(DateTime time) {
  final difference = DateTime.now().difference(time);
  if (difference.isNegative || difference.inMinutes < 1) return '刚刚';
  if (difference.inHours < 1) return '${difference.inMinutes}分钟前';
  if (difference.inHours < 24) return '${difference.inHours}小时前';
  if (difference.inDays < 2) return '昨天';
  if (difference.inDays < 7) return '${difference.inDays}天前';
  return '${time.month}月${time.day}日';
}

class _PosterSkeleton extends StatelessWidget {
  const _PosterSkeleton();

  @override
  Widget build(BuildContext context) {
    return const DelayedSkeletonSwitcher(
      loading: true,
      skeleton: BangumiSkeletonGrid(),
      child: SizedBox.shrink(),
    );
  }
}

class _LineSkeleton extends StatelessWidget {
  const _LineSkeleton();

  @override
  Widget build(BuildContext context) {
    return const DelayedSkeletonSwitcher(
      loading: true,
      skeleton: BiliSkeletonScope(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: BiliMatteSkeletonLines(lines: 8, lineHeight: 12, spacing: 12),
        ),
      ),
      child: SizedBox.shrink(),
    );
  }
}

class _M3eTonalChip extends StatefulWidget {
  const _M3eTonalChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_M3eTonalChip> createState() => _M3eTonalChipState();
}

class _M3eTonalChipState extends State<_M3eTonalChip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = widget.selected
        ? cs.primaryContainer
        : _hover
        ? cs.surfaceContainerHighest
        : cs.surfaceContainerHigh;
    final fg = widget.selected
        ? cs.onPrimaryContainer
        : _hover
        ? cs.onSurface
        : cs.onSurfaceVariant;
    final radius = widget.selected ? 10.0 : 15.0;

    return Semantics(
      button: true,
      selected: widget.selected,
      label: widget.label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) {
          if (!_hover) setState(() => _hover = true);
        },
        onExit: (_) {
          if (_hover) setState(() => _hover = false);
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(radius),
            ),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.2,
                  fontWeight: widget.selected
                      ? FontWeight.w600
                      : FontWeight.w500,
                  color: fg,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _M3eActionPill extends StatefulWidget {
  const _M3eActionPill({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
  });

  final String label;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  State<_M3eActionPill> createState() => _M3eActionPillState();
}

class _M3eActionPillState extends State<_M3eActionPill> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = _hover
        ? cs.primaryContainer
        : cs.surfaceContainerHigh;
    final fg = _hover ? cs.onPrimaryContainer : cs.primary;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(_hover ? 12 : 17),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.icon != null) ...[
                Icon(widget.icon, size: 16, color: fg),
                const SizedBox(width: 6),
              ],
              Text(
                widget.label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
