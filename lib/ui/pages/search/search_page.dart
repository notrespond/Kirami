import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../widgets/bili_video_card.dart';
import '../../widgets/bili_video_sliver_grid.dart';
import '../../widgets/kirami_filter_menu.dart';
import '../../widgets/kirami_micro_loader.dart';
import '../../widgets/kirami_morph_tabs.dart';
import '../../widgets/kirami_segmented_pills.dart';
import '../../widgets/live_room_card.dart';
import '../../widgets/search_source_badge.dart';
import '../../widgets/skeleton/bili_skeleton_templates.dart';
import '../../../core/content/content_text.dart';
import '../../../features/anime/models/anime_item.dart';
import '../../../features/anime/models/anime_source.dart';
import '../../../features/anime/models/anime_watch_progress.dart';
import '../../../features/anime/models/vod_search_scope.dart';
import '../../../features/anime/state/anime_providers.dart';
import '../../../features/anime/state/anime_search_grouping.dart';
import '../../../features/anime/ui/anime_aggregated_poster_card.dart';
import '../../../features/anime/ui/anime_filter_chip.dart';
import '../../../features/anime/ui/anime_rule_manager_dialog.dart';
import '../../../features/anime/ui/anime_source_manager_button.dart';
import '../../../features/anime/ui/anime_source_picker.dart';
import '../../../models/bangumi_channel.dart';
import '../../../models/global_search.dart';
import '../../../models/search_items.dart' as legacy;
import '../../../models/video_summary.dart';
import '../../../providers/account_provider.dart';
import '../../../providers/global_search_provider.dart';
import '../../../providers/home_channel_providers.dart';
import '../../../providers/search_providers.dart';
import 'widgets/search_cards.dart';
import 'widgets/search_latency_button.dart';
import '../../widgets/search_semantic_colors.dart';
import 'widgets/search_navigation.dart';
import 'widgets/search_spotlight.dart';

enum _BangumiFilter { all, library, bilibili }

enum _FtFilter { all, bilibili, vod }

class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key, required this.keyword, this.scope});

  final String keyword;
  final SearchScope? scope;

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  GlobalSearchController? _controller;
  Timer? _spotlightTimer;
  bool _spotlightDecided = false;
  legacy.BangumiSearchItem? _spotlightPgc;
  AnimeItem? _spotlightLibrary;
  _BangumiFilter _bangumiFilter = _BangumiFilter.all;
  _FtFilter _ftFilter = _FtFilter.all;
  VodSearchScope _vodFilter = VodSearchScope.all;
  String? _vodSourceId;

  @override
  void initState() {
    super.initState();
    _bind();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncFromRoute();
    });
  }

  @override
  void didUpdateWidget(covariant SearchPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.keyword == widget.keyword &&
        oldWidget.scope == widget.scope) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncFromRoute();
    });
  }

  @override
  void dispose() {
    _spotlightTimer?.cancel();
    _unbind();
    super.dispose();
  }

  void _bind() {
    final controller = ref.read(globalSearchProvider.notifier);
    if (identical(_controller, controller)) return;
    _unbind();
    _controller = controller;
    controller.focusSlice.addListener(_onFocusSlice);
  }

  void _unbind() {
    _controller?.focusSlice.removeListener(_onFocusSlice);
    _controller = null;
  }

  void _syncFromRoute() {
    _bind();
    final controller = _controller!;
    final keyword = widget.keyword.trim();
    if (keyword.isEmpty) {
      if (ref.read(globalSearchProvider).keyword.isNotEmpty) controller.clear();
      _resetSpotlight();
      return;
    }
    final current = ref.read(globalSearchProvider);
    final scope = widget.scope ?? current.scope;
    final same = current.keyword == keyword && current.scope == scope;
    if (same) {
      // Returning to an already-loaded result must not stay on the skeleton:
      // the focus slice is resolved and will not notify again.
      _maybeDecideSpotlight();
      return;
    }
    _resetSpotlight();
    setState(() {
      _bangumiFilter = _BangumiFilter.all;
      _ftFilter = _FtFilter.all;
      _vodFilter = switch (scope) {
        SearchScope.bangumi => VodSearchScope.animeOnly,
        SearchScope.ft => VodSearchScope.filmTvOnly,
        _ => VodSearchScope.all,
      };
      _vodSourceId = null;
    });
    controller.setTab(tabForScope(scope));
    unawaited(controller.submit(keyword, scope: scope));
  }

  void _resetSpotlight() {
    _spotlightTimer?.cancel();
    _spotlightTimer = null;
    if (mounted) {
      setState(() {
        _spotlightDecided = false;
        _spotlightPgc = null;
        _spotlightLibrary = null;
      });
    } else {
      _spotlightDecided = false;
      _spotlightPgc = null;
      _spotlightLibrary = null;
    }
  }

  void _onFocusSlice() {
    _maybeDecideSpotlight();
  }

  void _maybeDecideSpotlight() {
    if (!mounted || _spotlightDecided) return;
    final controller = _controller;
    if (controller == null) return;
    final focus = controller.focusSlice.value;
    if (!focus.pgcResolved) return;
    final pgc = _bestPgc(focus);
    if (pgc != null) {
      _decideSpotlight(pgc: pgc);
      return;
    }
    if (focus.libraryResolved) {
      _decideSpotlight(library: _bestLibrary(focus.library));
      return;
    }
    _spotlightTimer ??= Timer(const Duration(milliseconds: 250), () {
      _spotlightTimer = null;
      if (!mounted || _spotlightDecided) return;
      _decideSpotlight(
        library: _bestLibrary(_controller!.focusSlice.value.library),
      );
    });
  }

  legacy.BangumiSearchItem? _bestPgc(GlobalFocusSearchSlice focus) {
    final keyword = ref.read(globalSearchProvider).keyword;
    final candidates = [...focus.pgcBangumi, ...focus.pgcFilms];
    for (final item in candidates) {
      if (_isRelevant(item.title, keyword)) return item;
    }
    return null;
  }

  AnimeItem? _bestLibrary(List<AnimeItem> library) {
    final keyword = ref.read(globalSearchProvider).keyword;
    for (final item in library) {
      if (_isRelevant(item.title, keyword)) return item;
    }
    return null;
  }

  bool _isRelevant(String title, String keyword) {
    final normalized = keyword.trim();
    if (vodEffectiveKeywordLength(normalized) < 2) return true;
    return isVodRelevant(name: title, keyword: normalized);
  }

  void _decideSpotlight({legacy.BangumiSearchItem? pgc, AnimeItem? library}) {
    if (!mounted || _spotlightDecided) return;
    setState(() {
      _spotlightDecided = true;
      _spotlightPgc = pgc;
      _spotlightLibrary = library;
    });
  }

  void _selectTab(SearchTab tab) {
    final controller = _controller!;
    controller.setTab(tab);
    unawaited(controller.ensureTab(tab));
    if (tab == SearchTab.vod && _vodFilter != VodSearchScope.all) {
      unawaited(controller.searchVodForScope(_vodFilter));
    }
  }

  @override
  Widget build(BuildContext context) {
    _bind();
    final search = ref.watch(globalSearchProvider);
    final progress =
        ref.watch(animeProgressProvider).asData?.value ??
        const <AnimeWatchProgress>[];
    final sources = ref.watch(animeRankedSourcesProvider);
    final sourceCount =
        ref.watch(animeSourcesProvider).asData?.value.enabledCount ?? 0;
    final keyword = widget.keyword.trim();
    if (keyword.isEmpty) {
      return _ExploreSurface(
        onSearch: (term) {
          context.go(
            Uri(
              path: '/search',
              queryParameters: {'q': term, 'scope': search.scope.name},
            ).toString(),
          );
        },
      );
    }
    if (search.keyword.isEmpty) {
      return const SearchSkeletonView();
    }
    final tab = search.tab;
    final account = ref.watch(accountProvider).asData?.value;
    final accountFollowed = account == null
        ? const <FollowedBangumi>[]
        : (ref.watch(bangumiFollowProvider).asData?.value.items ??
              const <FollowedBangumi>[]);
    return Column(
      children: [
        _buildToolbar(tab, sourceCount),
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 160),
            child: KeyedSubtree(
              key: ValueKey<SearchTab>(tab),
              child: _body(tab, progress, accountFollowed, sources),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildToolbar(SearchTab tab, int sourceCount) {
    final controller = _controller!;
    final hasTools =
        tab == SearchTab.all || tab == SearchTab.video || tab == SearchTab.vod;
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 560;
        final tabStrip = Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: KiramiMorphTabs<SearchTab>(
              values: SearchTab.values,
              selected: tab,
              label: (value) => value.label,
              onSelected: _selectTab,
              trailingBuilder: (value) => value == SearchTab.vod
                  ? _VodTabStatus(listenable: controller.vodSlice)
                  : null,
            ),
          ),
        );
        final tools = _toolSlot(tab, sourceCount);
        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 44,
                child: Row(
                  children: [
                    tabStrip,
                    if (!narrow && hasTools) ...[
                      const SizedBox(width: 12),
                      tools,
                    ],
                  ],
                ),
              ),
              if (narrow && hasTools)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: SizedBox(
                    height: 32,
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: tools,
                    ),
                  ),
                ),
              if (tab == SearchTab.bangumi)
                _subFilterRow(
                  child: KiramiSegmentedPills<_BangumiFilter>(
                    values: _BangumiFilter.values,
                    selected: _bangumiFilter,
                    label: (value) => switch (value) {
                      _BangumiFilter.all => '全部',
                      _BangumiFilter.library => '内置番剧库',
                      _BangumiFilter.bilibili => 'B站番剧',
                    },
                    onSelected: (value) =>
                        setState(() => _bangumiFilter = value),
                  ),
                )
              else if (tab == SearchTab.ft)
                _subFilterRow(
                  child: KiramiSegmentedPills<_FtFilter>(
                    values: _FtFilter.values,
                    selected: _ftFilter,
                    label: (value) => switch (value) {
                      _FtFilter.all => '全部',
                      _FtFilter.bilibili => 'B站影视',
                      _FtFilter.vod => '内置片源',
                    },
                    onSelected: (value) {
                      setState(() => _ftFilter = value);
                      if (value == _FtFilter.vod) {
                        unawaited(
                          controller.searchVodForScope(
                            VodSearchScope.filmTvOnly,
                          ),
                        );
                      }
                    },
                  ),
                )
              else if (tab == SearchTab.vod)
                _subFilterRow(
                  child: Row(
                    children: [
                      KiramiSegmentedPills<VodSearchScope>(
                        values: const [
                          VodSearchScope.all,
                          VodSearchScope.animeOnly,
                          VodSearchScope.filmTvOnly,
                        ],
                        selected: _vodFilter,
                        label: (value) => switch (value) {
                          VodSearchScope.all => '全部',
                          VodSearchScope.animeOnly => '仅动漫',
                          VodSearchScope.filmTvOnly => '仅影视',
                        },
                        onSelected: (value) {
                          setState(() {
                            _vodFilter = value;
                            _vodSourceId = null;
                          });
                          unawaited(controller.searchVodForScope(value));
                        },
                      ),
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: _VodProgress(listenable: controller.vodSlice),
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

  Widget _subFilterRow({required Widget child}) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: SizedBox(height: 36, child: child),
  );

  Widget _toolSlot(SearchTab tab, int sourceCount) {
    if (tab == SearchTab.vod) {
      final controller = _controller!;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SearchLatencyButton(
            latency: controller.vodLatency,
            testing: controller.vodLatencyTesting,
            onPressed: () =>
                unawaited(controller.measureVodSources(force: true)),
          ),
          const SizedBox(width: 6),
          AnimeSourceManagerButton(
            count: sourceCount,
            onTap: () => showAnimeSourceManager(context),
          ),
        ],
      );
    }
    if (tab == SearchTab.all || tab == SearchTab.video) {
      return ValueListenableBuilder<GlobalVideoSearchSlice>(
        valueListenable: _controller!.videoSlice,
        builder: (context, video, _) {
          final filters = video.filters;
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              KiramiFilterMenu<legacy.SearchOrder>(
                label: '排序：${_shortOrder(filters.order)}',
                value: filters.order,
                active: filters.order != legacy.SearchOrder.general,
                options: [
                  for (final value in legacy.SearchOrder.values)
                    KiramiFilterMenuOption(value: value, label: value.label),
                ],
                onChanged: (value) => unawaited(
                  _controller!.setVideoFilters(filters.copyWith(order: value)),
                ),
              ),
              const SizedBox(width: 8),
              KiramiFilterMenu<legacy.SearchDuration>(
                label: '时长：${_shortDuration(filters.duration)}',
                value: filters.duration,
                active: filters.duration != legacy.SearchDuration.all,
                options: [
                  for (final value in legacy.SearchDuration.values)
                    KiramiFilterMenuOption(value: value, label: value.label),
                ],
                onChanged: (value) => unawaited(
                  _controller!.setVideoFilters(
                    filters.copyWith(duration: value),
                  ),
                ),
              ),
            ],
          );
        },
      );
    }
    return const SizedBox.shrink();
  }

  String _shortOrder(legacy.SearchOrder value) => switch (value) {
    legacy.SearchOrder.general => '综合',
    legacy.SearchOrder.views => '播放',
    legacy.SearchOrder.newest => '最新',
    legacy.SearchOrder.danmaku => '弹幕',
    legacy.SearchOrder.favorites => '收藏',
  };

  String _shortDuration(legacy.SearchDuration value) => switch (value) {
    legacy.SearchDuration.all => '全部',
    legacy.SearchDuration.under10 => '10分内',
    legacy.SearchDuration.from10To30 => '10-30分',
    legacy.SearchDuration.from30To60 => '30-60分',
    legacy.SearchDuration.over60 => '60分以上',
  };

  Widget _body(
    SearchTab tab,
    List<AnimeWatchProgress> progress,
    List<FollowedBangumi> accountFollowed,
    List<AnimeSource> sources,
  ) {
    switch (tab) {
      case SearchTab.all:
        return _allBody(progress, accountFollowed, sources);
      case SearchTab.video:
        return _videoBody();
      case SearchTab.bangumi:
        return _bangumiBody(progress, accountFollowed);
      case SearchTab.ft:
        return _ftBody(progress, accountFollowed, sources);
      case SearchTab.vod:
        return _vodBody(sources);
      case SearchTab.live:
        return _liveBody();
      case SearchTab.up:
        return _userBody();
    }
  }

  Widget _allBody(
    List<AnimeWatchProgress> progress,
    List<FollowedBangumi> accountFollowed,
    List<AnimeSource> sources,
  ) {
    if (!_spotlightDecided) {
      return const SearchSkeletonView();
    }
    final controller = _controller!;
    final primary = _primary(progress, accountFollowed);
    final up = _spotlightUp();
    final keyword = ref.read(globalSearchProvider).keyword;
    final exactUp = primary == null ? _exactUp(keyword) : null;
    return ValueListenableBuilder<GlobalVideoSearchSlice>(
      valueListenable: controller.videoSlice,
      builder: (context, video, _) => CustomScrollView(
        slivers: [
          const SliverToBoxAdapter(child: SizedBox(height: 14)),
          if (primary != null)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              sliver: SliverToBoxAdapter(
                child: SpotlightRow(
                  primary: primary,
                  up: up,
                  onUpTap: up == null
                      ? null
                      : () => openSearchUser(context, up),
                  vodListenable: controller.vodSlice,
                  latencyListenable: controller.vodLatency,
                  latencyTesting: controller.vodLatencyTesting,
                  onMeasureLatency: () =>
                      unawaited(controller.measureVodSources(force: true)),
                  sources: sources,
                  onVodTap: _playVod,
                  onAllVod: () => _selectTab(SearchTab.vod),
                ),
              ),
            ),
          if (exactUp != null)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(24, 14, 24, 0),
              sliver: SliverToBoxAdapter(
                child: CompactUpCard(
                  user: exactUp,
                  onTap: () => openSearchUser(context, exactUp),
                ),
              ),
            ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              24,
              primary == null && exactUp == null ? 0 : 24,
              24,
              10,
            ),
            sliver: SliverToBoxAdapter(
              child: Text(
                'B 站相关视频',
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              ),
            ),
          ),
          ..._videoSlivers(
            video,
            const EdgeInsets.fromLTRB(24, 0, 24, 0),
            controller.loadMoreVideos,
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 32)),
        ],
      ),
    );
  }

  SpotlightPrimary? _primary(
    List<AnimeWatchProgress> progress,
    List<FollowedBangumi> accountFollowed,
  ) {
    final pgc = _spotlightPgc;
    if (pgc != null) {
      final item = animeItemFromPgc(pgc);
      return SpotlightPrimary(
        title: pgc.title,
        coverUrl: pgc.coverUrl,
        summary: pgc.desc.isEmpty ? 'B 站官源搜索结果' : pgc.desc,
        meta: _pgcMeta(pgc),
        sourceLabel: 'B站官源',
        sourceKind: SearchSourceBadgeKind.bilibili,
        score: pgc.score,
        followed: isAnimeFollowed(
          progress,
          item,
          accountFollowed: accountFollowed,
        ),
        onFollow: item.seasonId > 0
            ? () => unawaited(
                toggleAnimeFollow(
                  context,
                  ref,
                  item,
                  accountFollowed: accountFollowed,
                ),
              )
            : null,
        onPlay: () => openPgcSearchItem(context, pgc),
      );
    }
    final library = _spotlightLibrary;
    if (library == null) return null;
    return SpotlightPrimary(
      title: library.title,
      coverUrl: library.coverUrl,
      summary: '内置番剧库',
      meta: library.badge ?? '',
      sourceLabel: '番剧库',
      sourceKind: SearchSourceBadgeKind.library,
      score: library.score,
      followed: isAnimeFollowed(progress, library),
      onFollow: () => unawaited(toggleAnimeFollow(context, ref, library)),
      onPlay: () => openAnimeLibraryItem(context, library),
    );
  }

  legacy.SearchUserItem? _spotlightUp() {
    final users = _controller!.userSlice.value.items;
    return users.isEmpty ? null : users.first;
  }

  legacy.SearchUserItem? _exactUp(String keyword) {
    final query = normalizeVodText(keyword);
    if (query.isEmpty) return null;
    for (final user in _controller!.userSlice.value.items) {
      if (normalizeVodText(user.name) == query) return user;
    }
    return null;
  }

  String _pgcMeta(legacy.BangumiSearchItem item) {
    final parts = <String>[
      if (item.seasonTypeName.isNotEmpty) item.seasonTypeName,
      if (item.pubtime > 0)
        '${DateTime.fromMillisecondsSinceEpoch(item.pubtime * 1000).year}',
      if (item.areas.isNotEmpty) item.areas,
    ];
    return parts.join(' · ');
  }

  Widget _videoBody() {
    final controller = _controller!;
    return ValueListenableBuilder<GlobalVideoSearchSlice>(
      valueListenable: controller.videoSlice,
      builder: (context, video, _) => CustomScrollView(
        slivers: [
          const SliverToBoxAdapter(child: SizedBox(height: 10)),
          ..._videoSlivers(
            video,
            const EdgeInsets.fromLTRB(24, 0, 24, 0),
            controller.loadMoreVideos,
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 32)),
        ],
      ),
    );
  }

  Widget _bangumiBody(
    List<AnimeWatchProgress> progress,
    List<FollowedBangumi> accountFollowed,
  ) {
    return ValueListenableBuilder<GlobalFocusSearchSlice>(
      valueListenable: _controller!.focusSlice,
      builder: (context, focus, _) {
        final entries = <Widget>[
          if (_bangumiFilter != _BangumiFilter.library)
            for (final item in focus.pgcBangumi)
              _pgcMediaCard(item, progress, accountFollowed),
          if (_bangumiFilter != _BangumiFilter.bilibili)
            for (final item in focus.library) _libraryMediaCard(item, progress),
        ];
        if (entries.isEmpty) {
          return const _StateHint(
            icon: Icons.live_tv_outlined,
            text: '没有找到相关番剧',
          );
        }
        return _mediaGrid(entries);
      },
    );
  }

  Widget _ftBody(
    List<AnimeWatchProgress> progress,
    List<FollowedBangumi> accountFollowed,
    List<AnimeSource> sources,
  ) {
    return ValueListenableBuilder<GlobalFocusSearchSlice>(
      valueListenable: _controller!.focusSlice,
      builder: (context, focus, _) {
        final showBili = _ftFilter != _FtFilter.vod;
        final showVod = _ftFilter != _FtFilter.bilibili;
        final biliCards = showBili
            ? [
                for (final item in focus.pgcFilms)
                  _pgcFilmCard(item, progress, accountFollowed),
              ]
            : const <Widget>[];
        return ValueListenableBuilder<Map<String, int>>(
          valueListenable: _controller!.vodLatency,
          builder: (context, _, _) =>
              ValueListenableBuilder<GlobalVodSearchSlice>(
                valueListenable: _controller!.vodSlice,
                builder: (context, vod, _) {
                  final vodGroups = showVod
                      ? aggregateSearchHits(_sortedVodHits(vod.items))
                      : const <AnimeAggregatedSearchGroup>[];
                  if (biliCards.isEmpty && vodGroups.isEmpty) {
                    return const _StateHint(
                      icon: Icons.movie_outlined,
                      text: '没有找到相关影视',
                    );
                  }
                  return CustomScrollView(
                    slivers: [
                      const SliverToBoxAdapter(child: SizedBox(height: 10)),
                      if (biliCards.isNotEmpty) ...[
                        _sectionTitle('B 站影视'),
                        _mediaGridSliver(biliCards),
                      ],
                      if (vodGroups.isNotEmpty) ...[
                        _sectionTitle('内置片源'),
                        _vodPosterGridSliver(vodGroups, sources),
                      ],
                      const SliverToBoxAdapter(child: SizedBox(height: 32)),
                    ],
                  );
                },
              ),
        );
      },
    );
  }

  Widget _vodBody(List<AnimeSource> sources) {
    return ValueListenableBuilder<Map<String, int>>(
      valueListenable: _controller!.vodLatency,
      builder: (context, _, _) => ValueListenableBuilder<GlobalVodSearchSlice>(
        valueListenable: _controller!.vodSlice,
        builder: (context, vod, _) {
          if (vod.loading && vod.items.isEmpty) {
            return const Center(child: KiramiMicroLoader(size: 18));
          }
          if (vod.items.isEmpty) {
            return _StateHint(
              icon: Icons.travel_explore_rounded,
              text: vod.total == 0 ? '请先在源管理中启用番源' : '没有找到相关片源',
            );
          }
          final sortedHits = _sortedVodHits(vod.items);
          final sourceFilters = _collectVodSourceFilters(sortedHits);
          final activeSourceId =
              sourceFilters.any((entry) => entry.sourceId == _vodSourceId)
              ? _vodSourceId
              : null;
          final allGroups = aggregateSearchHits(sortedHits);
          final groups = activeSourceId == null
              ? allGroups
              : aggregateSearchHits([
                  for (final hit in sortedHits)
                    if (hit.sourceId == activeSourceId) hit,
                ]);
          return CustomScrollView(
            slivers: [
              if (sourceFilters.length > 1)
                _vodSourceFilterSliver(
                  sourceFilters,
                  activeSourceId: activeSourceId,
                  allCount: allGroups.length,
                )
              else
                const SliverToBoxAdapter(child: SizedBox(height: 10)),
              _vodPosterGridSliver(groups, sources),
              const SliverToBoxAdapter(child: SizedBox(height: 32)),
            ],
          );
        },
      ),
    );
  }

  Widget _liveBody() {
    return ValueListenableBuilder<GlobalLiveSearchSlice>(
      valueListenable: _controller!.liveSlice,
      builder: (context, live, _) {
        if (live.items.isEmpty) {
          return const _StateHint(
            icon: Icons.sensors_rounded,
            text: '没有找到相关直播',
          );
        }
        return CustomScrollView(
          slivers: [
            const SliverToBoxAdapter(child: SizedBox(height: 10)),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              sliver: SliverLayoutBuilder(
                builder: (context, constraints) {
                  const spacing = 16.0;
                  final width = constraints.crossAxisExtent;
                  final columns = width >= 1180
                      ? 5
                      : width >= 900
                      ? 4
                      : width >= 640
                      ? 3
                      : 2;
                  final cardWidth =
                      (width - spacing * (columns - 1)) / columns;
                  return SliverGrid.builder(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      mainAxisSpacing: 22,
                      crossAxisSpacing: spacing,
                      mainAxisExtent: LiveRoomCard.estimatedHeight(cardWidth),
                    ),
                    itemCount: live.items.length,
                    itemBuilder: (context, index) {
                      final item = live.items[index];
                      return LiveRoomCard(
                        key: ValueKey(item.roomId),
                        room: liveRoomFromSearch(item),
                        onTap: () => openSearchLive(context, item),
                      );
                    },
                  );
                },
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 32)),
          ],
        );
      },
    );
  }

  Widget _userBody() {
    return ValueListenableBuilder<GlobalUserSearchSlice>(
      valueListenable: _controller!.userSlice,
      builder: (context, user, _) {
        if (user.items.isEmpty) {
          return const _StateHint(
            icon: Icons.person_search_rounded,
            text: '没有找到相关 UP 主',
          );
        }
        return CustomScrollView(
          slivers: [
            const SliverToBoxAdapter(child: SizedBox(height: 10)),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              sliver: SliverGrid.builder(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 420,
                  mainAxisSpacing: 14,
                  crossAxisSpacing: 14,
                  mainAxisExtent: 78,
                ),
                itemCount: user.items.length,
                itemBuilder: (context, index) {
                  final item = user.items[index];
                  return SearchUserCard(
                    user: item,
                    onTap: () => openSearchUser(context, item),
                  );
                },
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 32)),
          ],
        );
      },
    );
  }

  Widget _mediaGrid(List<Widget> entries) {
    return CustomScrollView(
      slivers: [
        const SliverToBoxAdapter(child: SizedBox(height: 10)),
        _mediaGridSliver(entries),
        const SliverToBoxAdapter(child: SizedBox(height: 32)),
      ],
    );
  }

  Widget _mediaGridSliver(List<Widget> entries) => SliverPadding(
    padding: const EdgeInsets.symmetric(horizontal: 24),
    sliver: SliverGrid.builder(
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 560,
        mainAxisSpacing: 16,
        crossAxisSpacing: 16,
        mainAxisExtent: 162,
      ),
      itemCount: entries.length,
      itemBuilder: (context, index) => entries[index],
    ),
  );

  Widget _vodSourceFilterSliver(
    List<({String sourceId, String label, int hitCount})> entries, {
    required String? activeSourceId,
    required int allCount,
  }) => SliverToBoxAdapter(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(24, 6, 24, 14),
      child: SizedBox(
        height: 30,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              AnimeFilterChip(
                key: const Key('vod-source-chip-all'),
                label: '全部源 ($allCount)',
                selected: activeSourceId == null,
                onTap: () => setState(() => _vodSourceId = null),
              ),
              for (final entry in entries) ...[
                const SizedBox(width: 8),
                AnimeFilterChip(
                  key: ValueKey('vod-source-chip-${entry.sourceId}'),
                  label: '${entry.label} (${entry.hitCount})',
                  selected: activeSourceId == entry.sourceId,
                  onTap: () => setState(() => _vodSourceId = entry.sourceId),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );

  Widget _vodPosterGridSliver(
    List<AnimeAggregatedSearchGroup> groups,
    List<AnimeSource> sources,
  ) => SliverPadding(
    padding: const EdgeInsets.symmetric(horizontal: 24),
    sliver: SliverLayoutBuilder(
      builder: (context, constraints) {
        final viewportWidth = constraints.crossAxisExtent + 48;
        final columns = viewportWidth >= 1200
            ? 7
            : viewportWidth >= 960
            ? 6
            : viewportWidth >= 720
            ? 4
            : viewportWidth >= 500
            ? 3
            : 2;
        final cellWidth =
            (constraints.crossAxisExtent - (columns - 1) * 14) / columns;
        return SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: 14,
            mainAxisSpacing: 18,
            mainAxisExtent: cellWidth * 4 / 3 + 48,
          ),
          itemCount: groups.length,
          itemBuilder: (context, index) {
            final group = groups[index];
            return AnimeAggregatedPosterCard(
              key: ValueKey('vod-poster-${group.key}'),
              group: group,
              sourceBaseUrl: _sourceBaseUrlForGroup(group),
              fallbackCoverUrl: _fallbackCoverFor(group.title),
              sourceDisplayNames: [
                for (final name in group.sourceNames) displaySourceName(name),
              ],
              onTap: () => unawaited(_openVodGroup(group, sources)),
            );
          },
        );
      },
    ),
  );

  Widget _sectionTitle(String text) => SliverPadding(
    padding: const EdgeInsets.fromLTRB(24, 18, 24, 10),
    sliver: SliverToBoxAdapter(
      child: Text(
        text,
        style: TextStyle(
          fontSize: 14.5,
          fontWeight: FontWeight.w600,
          color: Theme.of(context).colorScheme.onSurface,
        ),
      ),
    ),
  );

  Widget _pgcMediaCard(
    legacy.BangumiSearchItem item,
    List<AnimeWatchProgress> progress,
    List<FollowedBangumi> accountFollowed,
  ) {
    final anime = animeItemFromPgc(item);
    return SearchMediaCard(
      title: item.title,
      coverUrl: item.coverUrl,
      meta: _pgcMeta(item),
      description: item.desc,
      sourceLabel: 'B站官源',
      sourceKind: SearchSourceBadgeKind.bilibili,
      score: item.score,
      followed: isAnimeFollowed(
        progress,
        anime,
        accountFollowed: accountFollowed,
      ),
      onFollow: anime.seasonId > 0
          ? () => unawaited(
              toggleAnimeFollow(
                context,
                ref,
                anime,
                accountFollowed: accountFollowed,
              ),
            )
          : null,
      onPlay: () => openPgcSearchItem(context, item),
    );
  }

  Widget _pgcFilmCard(
    legacy.BangumiSearchItem item,
    List<AnimeWatchProgress> progress,
    List<FollowedBangumi> accountFollowed,
  ) => _pgcMediaCard(item, progress, accountFollowed);

  Widget _libraryMediaCard(AnimeItem item, List<AnimeWatchProgress> progress) {
    return SearchMediaCard(
      title: item.title,
      coverUrl: item.coverUrl,
      meta: [
        if (item.badge?.isNotEmpty == true) item.badge!,
        if (item.originalTitle?.isNotEmpty == true) item.originalTitle!,
      ].join(' · '),
      description: '内置番剧库',
      sourceLabel: '番剧库',
      sourceKind: SearchSourceBadgeKind.library,
      score: item.score,
      followed: isAnimeFollowed(progress, item),
      onFollow: () => unawaited(toggleAnimeFollow(context, ref, item)),
      onPlay: () => openAnimeLibraryItem(context, item),
    );
  }

  List<AnimeSearchHit> _sortedVodHits(List<AnimeSearchHit> hits) {
    final indexed = hits.indexed.toList();
    int rank(String sourceId) {
      final value = _vodLatency(sourceId);
      if (value > 0) return value;
      if (value < 0) return 0x6fffffff;
      return 0x7fffffff;
    }

    indexed.sort((a, b) {
      final compared = rank(a.$2.sourceId).compareTo(rank(b.$2.sourceId));
      return compared != 0 ? compared : a.$1.compareTo(b.$1);
    });
    return [for (final entry in indexed) entry.$2];
  }

  List<({String sourceId, String label, int hitCount})> _collectVodSourceFilters(
    List<AnimeSearchHit> hits,
  ) {
    final counts = <String, int>{};
    final labels = <String, String>{};
    final order = <String>[];
    for (final hit in hits) {
      final sourceId = hit.sourceId.trim();
      if (sourceId.isEmpty) continue;
      if (!counts.containsKey(sourceId)) {
        order.add(sourceId);
        final raw = hit.sourceName.trim().isEmpty ? sourceId : hit.sourceName;
        labels[sourceId] = displaySourceName(raw);
        counts[sourceId] = 1;
      } else {
        counts[sourceId] = counts[sourceId]! + 1;
      }
    }
    return [
      for (final id in order)
        (sourceId: id, label: labels[id]!, hitCount: counts[id]!),
    ];
  }

  String? _sourceBaseUrlForGroup(AnimeAggregatedSearchGroup group) {
    final coverHit = group.hits.firstWhere(
      (hit) => hit.coverUrl.trim().isNotEmpty,
      orElse: () => group.primary,
    );
    return _sourceBaseUrl(coverHit.sourceId);
  }

  int _vodLatency(String sourceId) {
    final measured = _controller!.vodLatency.value[sourceId];
    if (measured != null) return measured;
    for (final source in ref.read(animeRankedSourcesProvider)) {
      if (source.id == sourceId) return source.latencyMs;
    }
    return 0;
  }

  String? _sourceBaseUrl(String sourceId) {
    for (final source in ref.read(animeRankedSourcesProvider)) {
      if (source.id != sourceId) continue;
      if (source.baseUrl.trim().isNotEmpty) return source.baseUrl.trim();
      if (source.apiUrl.trim().isNotEmpty) return source.apiUrl.trim();
      return null;
    }
    return null;
  }

  String? _fallbackCoverFor(String title) {
    final key = looseSearchTitle(title);
    if (key.isEmpty) return null;
    final focus = _controller!.focusSlice.value;
    for (final item in focus.pgc) {
      if (item.coverUrl.trim().isNotEmpty &&
          looseSearchTitle(item.title) == key) {
        return item.coverUrl;
      }
    }
    for (final item in focus.library) {
      if (item.coverUrl.trim().isNotEmpty &&
          looseSearchTitle(item.title) == key) {
        return item.coverUrl;
      }
    }
    return null;
  }

  List<AnimeSearchHit> _alternateHitsFor(
    AnimeSearchHit primary,
    Iterable<AnimeSearchHit> pool,
  ) {
    final key = looseSearchTitle(primary.title);
    final alternates = <AnimeSearchHit>[];
    final seen = <String>{primary.sourceId};
    for (final item in pool) {
      if (item.sourceId == primary.sourceId) continue;
      if (key.isNotEmpty && looseSearchTitle(item.title) != key) continue;
      if (!seen.add(item.sourceId)) continue;
      alternates.add(item);
      if (alternates.length >= 3) break;
    }
    return alternates;
  }

  Future<void> _openVodGroup(
    AnimeAggregatedSearchGroup group,
    List<AnimeSource> sources,
  ) async {
    final AnimeSearchHit chosen;
    if (group.sourceCount > 1) {
      final picked = await showAnimeSourcePicker(
        context,
        title: group.title,
        sources: sources,
        initialHits: group.hits,
      );
      if (picked == null || !mounted) return;
      chosen = picked;
    } else {
      chosen = group.primary;
    }
    final cover = chosen.coverUrl.trim().isNotEmpty
        ? chosen.coverUrl
        : group.coverUrl;
    openVodHit(
      context,
      chosen,
      title: group.title,
      coverUrl: cover,
      alternateHits: _alternateHitsFor(chosen, group.hits),
    );
  }

  void _playVod(AnimeSearchHit hit) {
    final all = _controller!.vodSlice.value.items;
    openVodHit(
      context,
      hit,
      title: hit.title,
      coverUrl: hit.coverUrl,
      alternateHits: _alternateHitsFor(hit, all),
    );
  }

  List<Widget> _videoSlivers(
    GlobalVideoSearchSlice video,
    EdgeInsets padding,
    Future<void> Function() onLoadMore,
  ) {
    if (video.loading && video.items.isEmpty) {
      return const [
        SliverToBoxAdapter(
          child: SizedBox(
            height: 280,
            child: Center(child: KiramiMicroLoader(size: 18)),
          ),
        ),
      ];
    }
    if (video.items.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: _StateHint(
            icon: Icons.video_library_outlined,
            text: video.error == null ? '没有找到相关视频' : '视频搜索失败',
          ),
        ),
      ];
    }
    return [
      BiliVideoSliverGrid(
        itemCount: video.items.length,
        padding: padding,
        maxCrossAxisExtent: 268,
        crossAxisSpacing: 18,
        mainAxisSpacing: 22,
        itemBuilder: (context, index) {
          final item = video.items[index];
          return BiliVideoCard(
            video: _videoData(item),
            onTap: () => openSearchVideo(context, item),
            onOwnerTap: item.ownerMid > 0
                ? () => context.push('/profile?mid=${item.ownerMid}')
                : null,
          );
        },
      ),
      if (video.loadingMore)
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 18),
            child: Center(child: KiramiMicroLoader(size: 16)),
          ),
        )
      else if (video.hasMore)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Center(
              child: TextButton(
                onPressed: onLoadMore,
                child: const Text('加载更多'),
              ),
            ),
          ),
        ),
    ];
  }

  BiliVideoItemData _videoData(VideoSummary video) => BiliVideoItemData(
    id: video.bvid,
    bvid: video.bvid,
    aid: video.aid,
    cid: video.cid,
    ownerMid: video.ownerMid,
    title: video.title,
    titleHtml: video.titleHtml,
    upName: video.ownerName,
    upNameHtml: video.ownerNameHtml,
    viewsText: formatCount(video.viewCount),
    danmakuText: formatCount(video.danmakuCount),
    publishedText: formatRelativeTime(video.publishedAt),
    duration: video.durationText,
    badge: video.typeName ?? '',
    category: video.typeName ?? '',
    coverUrl: video.coverUrl,
    avatarUrl: video.ownerAvatarUrl,
  );
}

class _VodTabStatus extends StatelessWidget {
  const _VodTabStatus({required this.listenable});

  final ValueListenable<GlobalVodSearchSlice> listenable;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<GlobalVodSearchSlice>(
      valueListenable: listenable,
      builder: (context, vod, _) {
        if (vod.loading) {
          return const KiramiMicroLoader(size: 14);
        }
        if (vod.items.isEmpty && vod.searched == 0) {
          return const SizedBox.shrink();
        }
        return Container(
          height: 18,
          constraints: const BoxConstraints(minWidth: 18),
          padding: const EdgeInsets.symmetric(horizontal: 5),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: SearchSemanticColors.vodFill(context),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Text(
            '${aggregateSearchHits(vod.items).length}',
            style: TextStyle(
              fontSize: 10.5,
              height: 1,
              fontWeight: FontWeight.w500,
              color: SearchSemanticColors.vod(context),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        );
      },
    );
  }
}

class _VodProgress extends StatelessWidget {
  const _VodProgress({required this.listenable});

  final ValueListenable<GlobalVodSearchSlice> listenable;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<GlobalVodSearchSlice>(
      valueListenable: listenable,
      builder: (context, vod, _) {
        final cs = Theme.of(context).colorScheme;
        final groupCount = aggregateSearchHits(vod.items).length;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (vod.loading) ...[
              const KiramiMicroLoader(size: 14),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(
                '已检索 ${vod.searched}/${vod.total} 源 · 聚合 $groupCount 部 (${vod.items.length} 条)',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: cs.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _StateHint extends StatelessWidget {
  const _StateHint({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 28, color: cs.onSurfaceVariant),
          const SizedBox(height: 10),
          Text(
            text,
            style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _ExploreSurface extends ConsumerWidget {
  const _ExploreSurface({required this.onSearch});

  final ValueChanged<String> onSearch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final historyNotifier = ref.watch(globalSearchProvider.notifier).history;
    final hot = ref.watch(hotWordsProvider);
    return ValueListenableBuilder<List<String>>(
      valueListenable: historyNotifier,
      builder: (context, history, _) => ListView(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
        children: [
          Text(
            '搜索',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w600,
              color: cs.onSurface,
            ),
          ),
          const SizedBox(height: 18),
          if (history.isNotEmpty) ...[
            Text(
              '最近搜索',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final term in history)
                  _ExploreChip(label: term, onTap: () => onSearch(term)),
              ],
            ),
            const SizedBox(height: 22),
          ],
          Text(
            'B 站热搜',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
              color: cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          hot.when(
            loading: () => const Center(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: KiramiMicroLoader(size: 18),
              ),
            ),
            error: (_, _) => Text(
              '热搜加载失败',
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
            data: (items) => Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final item in items.take(12))
                  _ExploreChip(
                    label: item.showName,
                    onTap: () => onSearch(item.keyword),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ExploreChip extends StatelessWidget {
  const _ExploreChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(15),
        ),
        child: Text(label, style: TextStyle(fontSize: 12, color: cs.onSurface)),
      ),
    );
  }
}
