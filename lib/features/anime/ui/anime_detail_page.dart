import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/widgets/pili_shimmer_scope.dart';
import '../../../core/widgets/pili_text_context_menu.dart';
import '../../../ui/widgets/bangumi_cover_image.dart';
import '../../../ui/widgets/bili_network_image.dart';

import 'package:bilipure/core/widgets/pili_toast.dart';

import '../../../models/bangumi_channel.dart';
import '../../../providers/account_provider.dart';
import '../../../providers/home_channel_providers.dart';
import '../../../ui/widgets/content_state.dart';
import '../../../ui/widgets/skeleton/bili_matte_skeleton.dart';
import '../../../ui/widgets/skeleton/delayed_skeleton_switcher.dart';
import '../metadata/anime_direct_detail_builder.dart';
import '../models/anime_item.dart';
import '../models/anime_source.dart';
import '../models/anime_stream_models.dart';
import '../models/anime_subject_detail.dart';
import '../models/anime_watch_progress.dart';
import '../models/bangumi_character_detail.dart';
import '../pgc_navigation.dart';
import '../state/anime_follow_actions.dart';
import '../state/anime_providers.dart';
import 'anime_source_picker.dart';
import 'anime_staff_display.dart';

class AnimeDetailPage extends ConsumerStatefulWidget {
  const AnimeDetailPage({super.key, required this.request});

  final AnimeDetailRequest request;

  @override
  ConsumerState<AnimeDetailPage> createState() => _AnimeDetailPageState();
}

class _AnimeDetailPageState extends ConsumerState<AnimeDetailPage> {
  final _scroll = ScrollController();
  AnimeSubjectDetail? _detail;
  Object? _error;
  bool _loading = true;
  bool _showTopTitle = false;
  bool _summaryExpanded = false;
  bool _charactersExpanded = false;
  bool _tagsExpanded = false;
  int _generation = 0;

  AnimeItem get _item => widget.request.item;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    unawaited(_load());
  }

  @override
  void dispose() {
    _scroll
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  void _onScroll() {
    final show = _scroll.hasClients && _scroll.offset > 180;
    if (show != _showTopTitle) setState(() => _showTopTitle = show);
  }

  Future<void> _load({bool refresh = false}) async {
    final generation = ++_generation;
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final detail = await _fetchDetail(refresh: refresh);
      if (!mounted || generation != _generation) return;
      setState(() {
        _detail = detail;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  Future<AnimeSubjectDetail> _fetchDetail({required bool refresh}) async {
    switch (_item.source) {
      case AnimeCatalogSource.pgc:
        final catalog = await ref.read(biliAnimeCatalogProvider.future);
        return catalog.fetchDetail(_item, refresh: refresh);
      case AnimeCatalogSource.bangumi:
        final catalog = await ref.read(bangumiAnimeCatalogProvider.future);
        return catalog.fetchDetail(_item, refresh: refresh);
      case AnimeCatalogSource.rule:
        final source = _resolveSource();
        if (source == null) {
          return AnimeSubjectDetail(
            id: 'direct:${_item.ruleId}:${_item.detailUrl}',
            title: _item.title,
            coverUrl: _item.coverUrl,
            summary: '',
            statusText: _item.badge,
            metadataSource: 'direct_source',
          );
        }
        final hit =
            widget.request.hit ??
            AnimeSearchHit(
              sourceId: source.id,
              sourceName: source.name,
              title: _item.title,
              detailUrl: _item.detailUrl ?? '',
              coverUrl: _item.coverUrl,
              latestEpisode: _item.badge,
            );
        return AnimeDirectDetailBuilder(ref.read(animeSourceParserProvider))
            .build(hit: hit, source: source, refresh: refresh);
    }
  }

  AnimeSource? _resolveSource() {
    final requested = widget.request.source;
    if (requested != null) return requested;
    final state = ref.read(animeSourcesProvider).asData?.value;
    final id = _item.ruleId ?? '';
    if (id.isEmpty) return null;
    for (final source in state?.sources ?? const <AnimeSource>[]) {
      if (source.id == id) return source;
    }
    return null;
  }

  AnimeWatchProgress? _watchRecord(List<AnimeWatchProgress> records) {
    if (_item.seasonId > 0) {
      for (final record in records) {
        if (record.key == 'pgc:${_item.seasonId}' &&
            record.episodeUrl.isNotEmpty) {
          return record;
        }
      }
    }
    final hit = widget.request.hit;
    if (hit != null) {
      final key = animeProgressKey(
        seasonId: _item.seasonId,
        ruleId: hit.sourceId,
        detailUrl: hit.detailUrl,
      );
      for (final record in records) {
        if (record.key == key && record.episodeUrl.isNotEmpty) return record;
      }
    }
    for (final record in records) {
      if (record.kind == 'rule' &&
          record.episodeUrl.isNotEmpty &&
          record.title == _item.title) {
        return record;
      }
    }
    return null;
  }

  void _play(List<AnimeWatchProgress> records) {
    final watch = _watchRecord(records);
    if (watch != null) {
      _resume(watch);
      return;
    }
    if (_item.isPgc) {
      openPgcPlayer(
        context,
        seasonId: _item.seasonId,
        title: _item.title,
        coverUrl: _item.coverUrl,
      );
      return;
    }
    final hit = widget.request.hit;
    if (hit != null) {
      _openHit(hit);
      return;
    }
    unawaited(_pickSource());
  }

  Future<void> _pickSource() async {
    final sources = ref.read(animeRankedSourcesProvider);
    if (sources.isEmpty) {
      PiliToast.show(context, '请先在源管理中启用番源');
      return;
    }
    final hit = await showAnimeSourcePicker(
      context,
      title: _item.title,
      sources: sources,
      alternateTitle: _detail?.originalTitle,
    );
    if (hit == null || !mounted) return;
    _openHit(hit);
  }

  void _openHit(AnimeSearchHit hit) {
    context.push(
      '/anime/player',
      extra: AnimePlaybackRequest(
        hit: hit,
        seasonId: _item.seasonId,
        title: _item.title,
        coverUrl: _item.coverUrl,
        progressKey: animeProgressKey(
          seasonId: _item.seasonId,
          ruleId: hit.sourceId,
          detailUrl: hit.detailUrl,
        ),
      ),
    );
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
    AnimeSource? source;
    for (final item in state?.enabledSources ?? const <AnimeSource>[]) {
      if (item.id == record.ruleId) {
        source = item;
        break;
      }
    }
    if (source == null) {
      PiliToast.show(context, '该记录对应的源已不可用');
      unawaited(_pickSource());
      return;
    }
    final hit = AnimeSearchHit(
      sourceId: source.id,
      sourceName: source.name,
      title: record.title,
      detailUrl: record.detailUrl,
      coverUrl: record.coverUrl,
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

  Future<void> _copyTitle() async {
    await Clipboard.setData(ClipboardData(text: _item.title));
    if (mounted) PiliToast.show(context, '已复制标题');
  }

  void _openRelation(AnimeRelation relation) {
    if (!relation.playable) return;
    context.push(
      '/anime/detail',
      extra: AnimeDetailRequest(item: relation.item),
    );
  }

  @override
  Widget build(BuildContext context) {
    final records =
        ref.watch(animeProgressProvider).asData?.value ??
        const <AnimeWatchProgress>[];
    final account = ref.watch(accountProvider).asData?.value;
    final accountFollowed = account == null
        ? const <FollowedBangumi>[]
        : (ref.watch(bangumiFollowProvider).asData?.value.items ??
              const <FollowedBangumi>[]);
    final detail = _detail;
    // Shared clock for the cover placeholders. It only runs while a cover is
    // actually loading, so a fully loaded page requests no extra frames.
    return PiliShimmerScope(
      child: Column(
        children: [
          _topBar(detail),
          Expanded(
            child: DelayedSkeletonSwitcher(
              loading: _loading,
              skeleton: const _DetailSkeleton(),
              child: _error != null
                  ? _errorView()
                  : detail == null
                  ? const SizedBox.shrink()
                  : _content(detail, records, accountFollowed),
            ),
          ),
        ],
      ),
    );
  }

  Widget _topBar(AnimeSubjectDetail? detail) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 12, 6),
      child: Row(
        children: [
          IconButton(
            tooltip: '返回',
            onPressed: () => context.pop(),
            icon: const Icon(Icons.arrow_back_rounded, size: 19),
          ),
          const SizedBox(width: 2),
          Expanded(
            child: AnimatedOpacity(
              opacity: _showTopTitle ? 1 : 0,
              duration: const Duration(milliseconds: 180),
              child: Text(
                detail?.title ?? _item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: cs.onSurface,
                ),
              ),
            ),
          ),
          _SourceBadge(source: detail?.metadataSource ?? _fallbackSource),
          const SizedBox(width: 4),
          IconButton(
            tooltip: '刷新',
            onPressed: _loading ? null : () => unawaited(_load(refresh: true)),
            icon: const Icon(Icons.refresh_rounded, size: 18),
          ),
        ],
      ),
    );
  }

  String get _fallbackSource => switch (_item.source) {
    AnimeCatalogSource.pgc => 'bili_pgc',
    AnimeCatalogSource.bangumi => 'bangumi',
    AnimeCatalogSource.rule => 'direct_source',
  };

  Widget _errorView() {
    return Center(
      child: ContentState(
        icon: Icons.movie_filter_outlined,
        title: '详情加载失败',
        description: '$_error',
        action: TextButton.icon(
          onPressed: () => unawaited(_load(refresh: true)),
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: const Text('重试'),
        ),
      ),
    );
  }

  Widget _content(
    AnimeSubjectDetail detail,
    List<AnimeWatchProgress> records,
    List<FollowedBangumi> accountFollowed,
  ) {
    final watch = _watchRecord(records);
    final followed = isAnimeFollowed(
      records,
      _item,
      accountFollowed: accountFollowed,
    );
    return SingleChildScrollView(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 36),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _hero(detail, records, watch, followed, accountFollowed),
              if (detail.summary.trim().isNotEmpty) ...[
                const SizedBox(height: 24),
                _summarySection(detail),
              ],
              if (detail.characters.isNotEmpty) ...[
                const SizedBox(height: 24),
                _charactersSection(detail),
              ],
              if (detail.staffGroups.isNotEmpty) ...[
                const SizedBox(height: 24),
                _staffSection(detail),
              ],
              if (detail.relations.isNotEmpty) ...[
                const SizedBox(height: 24),
                _relationsSection(detail),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _hero(
    AnimeSubjectDetail detail,
    List<AnimeWatchProgress> records,
    AnimeWatchProgress? watch,
    bool followed,
    List<FollowedBangumi> accountFollowed,
  ) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 700;
        final poster = _Poster(
          url: detail.coverUrl,
          placeholderUrl: _item.coverUrl,
          fallback: Theme.of(context).colorScheme.surfaceContainerHigh,
        );
        final info = _heroInfo(
          detail,
          records,
          watch,
          followed,
          accountFollowed,
        );
        if (!wide) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(child: poster),
              const SizedBox(height: 16),
              info,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            poster,
            const SizedBox(width: 24),
            Expanded(child: info),
          ],
        );
      },
    );
  }

  Widget _heroInfo(
    AnimeSubjectDetail detail,
    List<AnimeWatchProgress> records,
    AnimeWatchProgress? watch,
    bool followed,
    List<FollowedBangumi> accountFollowed,
  ) {
    final cs = Theme.of(context).colorScheme;
    final meta = <String>[
      if (detail.airDate?.isNotEmpty == true) detail.airDate!,
      if (detail.area?.isNotEmpty == true) detail.area!,
      if (detail.statusText?.isNotEmpty == true) detail.statusText!,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                detail.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: cs.onSurface,
                  fontSize: 22,
                  height: 1.25,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.2,
                ),
              ),
            ),
            IconButton(
              tooltip: '复制标题',
              onPressed: _copyTitle,
              icon: Icon(
                Icons.copy_rounded,
                size: 17,
                color: cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
        if (detail.originalTitle?.isNotEmpty == true) ...[
          const SizedBox(height: 2),
          Text(
            detail.originalTitle!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: cs.onSurfaceVariant,
              fontSize: 13,
              height: 1.4,
            ),
          ),
        ],
        if (meta.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [for (final value in meta) _MetaPill(text: value)],
          ),
        ],
        if (detail.score != null) ...[
          const SizedBox(height: 14),
          _ratingCard(detail),
        ],
        if (detail.tags.isNotEmpty) ...[
          const SizedBox(height: 14),
          _tags(detail),
        ],
        const SizedBox(height: 18),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton(
              onPressed: () => _play(records),
              style: _actionStyle(),
              child: Text(
                watch == null ? '立即播放' : '继续观看 · ${_episodeLabel(watch)}',
              ),
            ),
            OutlinedButton(
              onPressed: () => unawaited(_pickSource()),
              style: _actionStyle(border: true),
              child: const Text('切换播放源'),
            ),
            OutlinedButton(
              onPressed: () => unawaited(
                toggleAnimeFollow(
                  context,
                  ref,
                  _item,
                  accountFollowed: accountFollowed,
                ),
              ),
              style: _actionStyle(border: true),
              child: Text(followed ? '已追番' : '追番'),
            ),
          ],
        ),
      ],
    );
  }

  ButtonStyle _actionStyle({bool border = false}) => ButtonStyle(
    minimumSize: const WidgetStatePropertyAll(Size(0, 36)),
    padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 14)),
    textStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 12)),
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    ),
  );

  String _episodeLabel(AnimeWatchProgress record) {
    if (record.episodeTitle.isNotEmpty) return record.episodeTitle;
    return '第 ${record.episodeIndex + 1} 集';
  }

  Widget _ratingCard(AnimeSubjectDetail detail) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 14,
        runSpacing: 10,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                detail.score!.toStringAsFixed(1),
                style: TextStyle(
                  color: cs.onSurface,
                  fontSize: 30,
                  height: 1,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(width: 4),
              const Padding(
                padding: EdgeInsets.only(bottom: 3),
                child: Icon(
                  Icons.star_rounded,
                  size: 18,
                  color: Color(0xFFFFC45C),
                ),
              ),
            ],
          ),
          if (detail.ratingCount != null)
            Text(
              '${detail.ratingCount} 人评分',
              style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
            ),
          if (detail.rank != null) _MetaPill(text: 'Rank #${detail.rank}'),
          if (detail.scoreBuckets.isNotEmpty)
            Tooltip(
              message: '1–10 分评分人数分布',
              child: SizedBox(
                width: 120,
                height: 32,
                child: CustomPaint(
                  painter: _ScoreDistributionPainter(
                    buckets: detail.scoreBuckets,
                    color: cs.primary,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _tags(AnimeSubjectDetail detail) {
    final cs = Theme.of(context).colorScheme;
    final tags = _tagsExpanded ? detail.tags : detail.tags.take(10).toList();
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final tag in tags)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: cs.outlineVariant),
            ),
            child: Text(
              tag,
              style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
            ),
          ),
        if (detail.tags.length > 10)
          InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () => setState(() => _tagsExpanded = !_tagsExpanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
              child: Text(
                _tagsExpanded ? '收起' : '+${detail.tags.length - 10}',
                style: TextStyle(fontSize: 11, color: cs.primary),
              ),
            ),
          ),
      ],
    );
  }

  Widget _summarySection(AnimeSubjectDetail detail) {
    final cs = Theme.of(context).colorScheme;
    final canExpand = detail.summary.length > 180;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionTitle(title: '简介'),
        const SizedBox(height: 8),
        SelectionArea(
          contextMenuBuilder: buildPiliSelectableContextMenu,
          child: Text(
            detail.summary,
            maxLines: _summaryExpanded ? null : 4,
            overflow: _summaryExpanded ? null : TextOverflow.ellipsis,
            style: TextStyle(
              color: cs.onSurface.withValues(alpha: 0.88),
              fontSize: 13,
              height: 1.65,
            ),
          ),
        ),
        if (canExpand)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () =>
                  setState(() => _summaryExpanded = !_summaryExpanded),
              child: Text(_summaryExpanded ? '收起' : '展开全部'),
            ),
          ),
      ],
    );
  }

  Widget _charactersSection(AnimeSubjectDetail detail) {
    final cs = Theme.of(context).colorScheme;
    final expanded = _charactersExpanded || detail.characters.length <= 8;
    final items = expanded
        ? detail.characters
        : detail.characters.take(8).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionTitle(
          title: '角色与声优',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '共 ${detail.characters.length} 位',
                style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
              ),
              if (detail.characters.length > 8)
                TextButton(
                  onPressed: () => setState(
                    () => _charactersExpanded = !_charactersExpanded,
                  ),
                  child: Text(expanded ? '收起' : '展开全部'),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth >= 900
                ? 4
                : constraints.maxWidth >= 620
                ? 3
                : 2;
            const spacing = 10.0;
            final width =
                (constraints.maxWidth - spacing * (columns - 1)) / columns;
            return Wrap(
              spacing: spacing,
              runSpacing: spacing,
              children: [
                for (final character in items)
                  SizedBox(
                    width: width,
                    height: 62,
                    child: _CharacterCard(
                      character: character,
                      onTap: () => context.push(
                        '/anime/character',
                        extra: CharacterDetailRequest(
                          character: character,
                          subjectTitle: detail.title,
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _staffSection(AnimeSubjectDetail detail) {
    final cs = Theme.of(context).colorScheme;
    final groups = animeFeaturedStaffGroups(detail.staffGroups);
    final showFullList = animeStaffHasCollapsed(detail.staffGroups);
    final total = animeStaffTotalMembers(detail.staffGroups);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionTitle(
          title: '制作信息',
          trailing: showFullList
              ? TextButton(
                  onPressed: () => unawaited(_showFullStaffDialog(detail)),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    visualDensity: VisualDensity.compact,
                    textStyle: const TextStyle(fontSize: 11),
                  ),
                  child: Text('完整名单 ($total)'),
                )
              : null,
        ),
        if (groups.isNotEmpty) ...[
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 840 ? 3 : 2;
              const spacing = 16.0;
              final width =
                  (constraints.maxWidth - spacing * (columns - 1)) / columns;
              return Wrap(
                spacing: spacing,
                runSpacing: 10,
                children: [
                  for (final group in groups)
                    SizedBox(
                      width: width,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 76,
                            child: Text(
                              group.role,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              animeStaffPreviewText(group),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                height: 1.4,
                                color: cs.onSurface,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ],
    );
  }

  Future<void> _showFullStaffDialog(AnimeSubjectDetail detail) {
    return showDialog<void>(
      context: context,
      builder: (context) => _FullStaffDialog(groups: detail.staffGroups),
    );
  }

  Widget _relationsSection(AnimeSubjectDetail detail) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionTitle(title: '关联作品'),
        const SizedBox(height: 8),
        SizedBox(
          height: 206,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: detail.relations.length,
            separatorBuilder: (context, index) => const SizedBox(width: 12),
            itemBuilder: (context, index) {
              final relation = detail.relations[index];
              return _RelationCard(
                relation: relation,
                onTap: () => _openRelation(relation),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _MetaPill extends StatelessWidget {
  const _MetaPill({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 10.5, color: cs.onSurfaceVariant),
      ),
    );
  }
}

class _SourceBadge extends StatelessWidget {
  const _SourceBadge({required this.source});

  final String source;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final label = switch (source) {
      'bangumi' => 'Bangumi',
      'bili_pgc' => 'B站PGC',
      _ => '源站',
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: cs.primary.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w500,
          color: cs.primary,
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w500,
            color: cs.onSurface,
          ),
        ),
        const Spacer(),
        ?trailing,
      ],
    );
  }
}

class _FullStaffDialog extends StatefulWidget {
  const _FullStaffDialog({required this.groups});

  final List<AnimeStaffGroup> groups;

  @override
  State<_FullStaffDialog> createState() => _FullStaffDialogState();
}

class _FullStaffDialogState extends State<_FullStaffDialog> {
  final _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<AnimeStaffGroup> _filteredGroups() {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return widget.groups;
    final result = <AnimeStaffGroup>[];
    for (final group in widget.groups) {
      if (group.role.toLowerCase().contains(q)) {
        result.add(group);
        continue;
      }
      final matchedNames = [
        for (final name in group.names)
          if (name.toLowerCase().contains(q)) name,
      ];
      if (matchedNames.isNotEmpty) {
        result.add(AnimeStaffGroup(role: group.role, names: matchedNames));
      }
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final outerBorder = cs.onSurface.withValues(alpha: dark ? 0.10 : 0.12);
    final dividerColor = cs.onSurface.withValues(alpha: dark ? 0.08 : 0.09);
    final cardBorder = cs.onSurface.withValues(alpha: dark ? 0.06 : 0.08);
    final searchBorder = cs.onSurface.withValues(alpha: dark ? 0.09 : 0.10);
    final total = animeStaffTotalMembers(widget.groups);
    final showSearch = total > 12 || widget.groups.length > 4;
    final visible = _filteredGroups();
    final featured = animeFeaturedStaffGroups(visible);
    final featuredRoles = <String>{for (final g in featured) g.role};
    final others = [
      for (final group in visible)
        if (!featuredRoles.contains(group.role)) group,
    ];
    final isFiltering = _query.trim().isNotEmpty;
    final visibleTotal = animeStaffTotalMembers(visible);

    return Dialog(
      backgroundColor: cs.surfaceContainer,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: outerBorder),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 720,
          maxHeight: MediaQuery.sizeOf(context).height * 0.80,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 14, 12, 12),
              child: Row(
                children: [
                  Text(
                    '完整名单',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurface,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: cardBorder),
                    ),
                    child: Text(
                      '共 $total 人',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: cs.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      isFiltering
                          ? '匹配 $visibleTotal 人'
                          : '${widget.groups.length} 个职位',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: cs.onSurfaceVariant.withValues(alpha: 0.78),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(
                      Icons.close_rounded,
                      size: 18,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (showSearch)
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 0, 22, 14),
                child: SizedBox(
                  height: 36,
                  child: TextField(
                    key: const Key('staff-dialog-search'),
                    controller: _searchCtrl,
                    onChanged: (value) => setState(() => _query = value),
                    style: TextStyle(fontSize: 12.5, color: cs.onSurface),
                    decoration: InputDecoration(
                      hintText: '搜索职位或人名...',
                      hintStyle: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant.withValues(alpha: 0.72),
                      ),
                      prefixIcon: Icon(
                        Icons.search_rounded,
                        size: 16,
                        color: cs.onSurfaceVariant,
                      ),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 36,
                      ),
                      suffixIcon: isFiltering
                          ? IconButton(
                              tooltip: '清空',
                              padding: EdgeInsets.zero,
                              iconSize: 15,
                              onPressed: () {
                                _searchCtrl.clear();
                                setState(() => _query = '');
                              },
                              icon: Icon(
                                Icons.close_rounded,
                                color: cs.onSurfaceVariant,
                              ),
                            )
                          : null,
                      suffixIconConstraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                      filled: true,
                      fillColor: cs.surfaceContainerLow,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 0,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: searchBorder),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: searchBorder),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(
                          color: cs.primary.withValues(alpha: 0.75),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            Divider(height: 1, thickness: 1, color: dividerColor),
            Flexible(
              child: SelectionArea(
                contextMenuBuilder: buildPiliSelectableContextMenu,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(22, 16, 22, 22),
                  child: visible.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 42),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.search_off_rounded,
                                size: 28,
                                color: cs.onSurfaceVariant.withValues(
                                  alpha: 0.55,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                '未找到匹配的职位或人名',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (featured.isNotEmpty) ...[
                              _sectionHeader(
                                cs,
                                title: '核心主创',
                                count: featured.length,
                              ),
                              const SizedBox(height: 10),
                              _featuredGrid(cs, featured, cardBorder),
                            ],
                            if (featured.isNotEmpty && others.isNotEmpty)
                              const SizedBox(height: 20),
                            if (others.isNotEmpty) ...[
                              _sectionHeader(
                                cs,
                                title: '制作阵容',
                                count: others.length,
                              ),
                              const SizedBox(height: 10),
                              for (var i = 0; i < others.length; i++) ...[
                                _productionCard(cs, others[i], cardBorder),
                                if (i != others.length - 1)
                                  const SizedBox(height: 8),
                              ],
                            ],
                          ],
                        ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionHeader(
    ColorScheme cs, {
    required String title,
    required int count,
  }) {
    return Row(
      children: [
        Container(
          width: 3,
          height: 13,
          decoration: BoxDecoration(
            color: cs.primary,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          title,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: cs.onSurface,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          '$count',
          style: TextStyle(
            fontSize: 11,
            color: cs.onSurfaceVariant.withValues(alpha: 0.75),
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }

  Widget _featuredGrid(
    ColorScheme cs,
    List<AnimeStaffGroup> groups,
    Color cardBorder,
  ) {
    // Place multi-name roles (spanning full width) after compact pairs so
    // two-column cards stay symmetrically packed without orphaned gaps.
    final compact = [
      for (final group in groups)
        if (group.names.length <= 3) group,
    ];
    final wideGroups = [
      for (final group in groups)
        if (group.names.length > 3) group,
    ];
    final ordered = [...compact, ...wideGroups];
    return LayoutBuilder(
      builder: (context, constraints) {
        final twoCol = constraints.maxWidth >= 460;
        const spacing = 10.0;
        final halfWidth = (constraints.maxWidth - spacing) / 2;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final group in ordered)
              SizedBox(
                width: !twoCol || group.names.length > 3
                    ? constraints.maxWidth
                    : halfWidth,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(14, 9, 14, 10),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: cardBorder),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              group.role,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                color: cs.primary,
                              ),
                            ),
                          ),
                          if (group.names.length > 1) ...[
                            const SizedBox(width: 6),
                            _countPill(cs, group.names.length),
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        group.names.join(' / '),
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.5,
                          fontWeight: FontWeight.w500,
                          color: cs.onSurface,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _productionCard(
    ColorScheme cs,
    AnimeStaffGroup group,
    Color cardBorder,
  ) {
    final isLarge = group.names.length > 5;
    final namesText = Text(
      group.names.join(' / '),
      style: TextStyle(
        fontSize: 12.5,
        height: 1.7,
        color: cs.onSurface.withValues(alpha: 0.88),
      ),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 12),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cardBorder),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (isLarge || constraints.maxWidth < 460) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        group.role,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurface,
                        ),
                      ),
                    ),
                    if (group.names.length > 1) ...[
                      const SizedBox(width: 8),
                      _countPill(cs, group.names.length, suffix: ' 人'),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                namesText,
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 128,
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        group.role,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.7,
                          fontWeight: FontWeight.w500,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                    if (group.names.length > 1) ...[
                      const SizedBox(width: 6),
                      _countPill(cs, group.names.length),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(child: namesText),
            ],
          );
        },
      ),
    );
  }

  Widget _countPill(ColorScheme cs, int count, {String suffix = ''}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        '$count$suffix',
        style: TextStyle(
          fontSize: 10,
          height: 1.35,
          fontWeight: FontWeight.w500,
          color: cs.onSurfaceVariant,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _Poster extends StatelessWidget {
  const _Poster({
    required this.url,
    required this.fallback,
    this.placeholderUrl = '',
  });

  final String url;
  final Color fallback;

  /// The cover already cached by the catalog list. It paints immediately while
  /// the high-resolution poster is still downloading.
  final String placeholderUrl;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final placeholder = placeholderUrl.trim();
    final hasPlaceholder = placeholder.isNotEmpty && placeholder != url.trim();
    return Container(
      width: 184,
      height: 248,
      decoration: BoxDecoration(
        color: fallback,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: cs.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (hasPlaceholder)
            BangumiCoverImage(
              url: placeholder,
              width: 600,
              fit: BoxFit.cover,
              loadingPlaceholder: const SizedBox.shrink(),
              fallback: const SizedBox.shrink(),
            ),
          BangumiCoverImage(
            url: url,
            width: 600,
            fit: BoxFit.cover,
            loadingPlaceholder: hasPlaceholder ? const SizedBox.shrink() : null,
          ),
        ],
      ),
    );
  }
}

class _CharacterCard extends StatefulWidget {
  const _CharacterCard({required this.character, required this.onTap});

  final AnimeCharacter character;
  final VoidCallback onTap;

  @override
  State<_CharacterCard> createState() => _CharacterCardState();
}

class _CharacterCardState extends State<_CharacterCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final character = widget.character;
    final role = character.role ?? '';
    final isLead = role.contains('主角');
    return Semantics(
      button: true,
      label: character.name,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: _hover ? cs.surfaceContainerHigh : cs.surfaceContainerLow,
              borderRadius: BorderRadius.circular(_hover ? 14 : 10),
            ),
            child: Row(
              children: [
                _CharacterAvatar(character: character),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              character.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                                color: cs.onSurface,
                              ),
                            ),
                          ),
                          if (isLead) ...[
                            const SizedBox(width: 4),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 3,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: cs.primary.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(3),
                              ),
                              child: Text(
                                '主角',
                                style: TextStyle(
                                  fontSize: 8,
                                  color: cs.primary,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (character.cvName?.isNotEmpty == true) ...[
                        const SizedBox(height: 2),
                        Text(
                          'CV: ${character.cvName}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                AnimatedOpacity(
                  opacity: _hover ? 0.9 : 0.35,
                  duration: const Duration(milliseconds: 150),
                  child: Icon(
                    Icons.chevron_right_rounded,
                    size: 16,
                    color: cs.onSurfaceVariant,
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

class _CharacterAvatar extends StatelessWidget {
  const _CharacterAvatar({required this.character});

  final AnimeCharacter character;

  static const _softColors = [
    Color(0xFF6E7F80),
    Color(0xFF8C7A6B),
    Color(0xFF7C6F8F),
    Color(0xFF5F7A6B),
    Color(0xFF8F6F75),
    Color(0xFF6B7A8F),
  ];

  @override
  Widget build(BuildContext context) {
    final url = character.avatarUrl?.trim() ?? '';
    if (url.isNotEmpty) {
      return SizedBox(
        width: 42,
        height: 42,
        child: BiliNetworkImage(
          url: url,
          fit: BoxFit.cover,
          alignment: Alignment.topCenter,
          memCacheWidth: 96,
          borderRadius: BorderRadius.circular(21),
          fallback: _initial(context),
        ),
      );
    }
    return _initial(context);
  }

  Widget _initial(BuildContext context) {
    final name = character.name.trim();
    final initial = name.isEmpty ? '?' : name.characters.first;
    final color = _softColors[name.hashCode.abs() % _softColors.length];
    return Container(
      width: 42,
      height: 42,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.28),
        shape: BoxShape.circle,
      ),
      child: Text(
        initial,
        style: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w500,
          color: Theme.of(context).colorScheme.onSurface,
        ),
      ),
    );
  }
}

class _RelationCard extends StatelessWidget {
  const _RelationCard({required this.relation, required this.onTap});

  final AnimeRelation relation;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final card = SizedBox(
      width: 128,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Stack(
              children: [
                SizedBox(
                  width: 128,
                  height: 170,
                  child: BangumiCoverImage(
                    url: relation.item.coverUrl,
                    width: 400,
                    fit: BoxFit.cover,
                  ),
                ),
                if (relation.relationType.isNotEmpty)
                  Positioned(
                    left: 6,
                    top: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.62),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        relation.relationType,
                        style: const TextStyle(
                          fontSize: 9.5,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(
            relation.item.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              height: 1.3,
              color: relation.playable ? cs.onSurface : cs.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
    if (!relation.playable) {
      return Tooltip(message: '非动画作品，仅作展示', child: card);
    }
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: card,
    );
  }
}

class _ScoreDistributionPainter extends CustomPainter {
  const _ScoreDistributionPainter({required this.buckets, required this.color});

  final Map<int, int> buckets;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final maxValue = buckets.values.fold<int>(
      0,
      (max, value) => value > max ? value : max,
    );
    final barWidth = size.width / 10;
    final paint = Paint()..color = color.withValues(alpha: 0.55);
    for (var score = 1; score <= 10; score++) {
      final value = buckets[score] ?? 0;
      final height = maxValue > 0 ? (value / maxValue) * size.height : 0.0;
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(
          (score - 1) * barWidth + 1,
          size.height - height,
          barWidth - 2,
          height,
        ),
        const Radius.circular(1.5),
      );
      canvas.drawRRect(rect, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _ScoreDistributionPainter oldDelegate) =>
      oldDelegate.buckets != buckets || oldDelegate.color != color;
}

class _DetailSkeleton extends StatelessWidget {
  const _DetailSkeleton();

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 36),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const BiliMatteBone(
                    width: 184,
                    height: 248,
                    borderRadius: 10,
                  ),
                  const SizedBox(width: 24),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const BiliMatteBone(width: 280, height: 24),
                        const SizedBox(height: 12),
                        const BiliMatteBone(width: 180, height: 12),
                        const SizedBox(height: 18),
                        const BiliMatteBone(
                          width: 320,
                          height: 44,
                          borderRadius: 10,
                        ),
                        const SizedBox(height: 18),
                        BiliMatteSkeletonLines(
                          lines: 3,
                          lineHeight: 10,
                          widthFactors: const [0.8, 0.55, 0.7],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 30),
              BiliMatteSkeletonLines(
                lines: 5,
                lineHeight: 12,
                widthFactors: const [1.0, 0.92, 0.96, 0.7, 0.88],
              ),
              const SizedBox(height: 30),
              const BiliMatteBone(width: 120, height: 15),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (var index = 0; index < 4; index++)
                    const BiliMatteBone(
                      width: 220,
                      height: 62,
                      borderRadius: 8,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
