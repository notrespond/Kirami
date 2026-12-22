import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/widgets/pili_loader.dart';
import '../../../models/live_room.dart';
import '../../../providers/account_provider.dart';
import '../../../providers/ambient_glow_provider.dart';
import '../../../providers/live_providers.dart';
import '../../widgets/bili_network_image.dart';
import '../../widgets/content_state.dart';
import '../../widgets/kirami_refresh_button.dart';
import '../../widgets/live_room_card.dart';
import '../../widgets/media_card_hover.dart';

const _liveAreas = [
  ('all', '全部'),
  ('online', '网游'),
  ('mobile', '手游'),
  ('console', '单机游戏'),
  ('ent', '娱乐'),
  ('radio', '电台'),
  ('vtuber', '虚拟主播'),
  ('life', '生活'),
  ('knowledge', '知识'),
];

const _maxContentWidth = 1360.0;
const _gridCrossAxisSpacing = 16.0;
const _gridMainAxisSpacing = 22.0;
const _followedCardWidth = 248.0;
const _followedGap = 14.0;
const _followedRunSpacing = 18.0;
const _followedCardPadding = kMediaCardHoverPadding;
const _stickyHeaderHeight = 108.0;

class LivePage extends ConsumerStatefulWidget {
  const LivePage({super.key});

  @override
  ConsumerState<LivePage> createState() => _LivePageState();
}

class _LivePageState extends ConsumerState<LivePage>
    with SingleTickerProviderStateMixin {
  final _scroll = ScrollController();
  late final AnimationController _feedFade;
  late final CurvedAnimation _feedFadeCurved;
  bool _loadingMore = false;
  String _area = 'all';

  @override
  void initState() {
    super.initState();
    _feedFade = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 140),
      value: 1,
    );
    _feedFadeCurved = CurvedAnimation(
      parent: _feedFade,
      curve: Curves.easeOutCubic,
    );
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 400) _loadMore();
    });
  }

  @override
  void dispose() {
    _feedFadeCurved.dispose();
    _feedFade.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadMore() async {
    if (_loadingMore) return;
    final current = ref.read(liveRoomsProvider).asData?.value;
    if (current == null || !current.hasMore || current.loadingMore) return;
    _loadingMore = true;
    await ref.read(liveRoomsProvider.notifier).loadMore();
    if (mounted) _loadingMore = false;
  }

  void _selectArea(String next) {
    if (_area == next) return;
    setState(() => _area = next);
    _feedFade.forward(from: 0);
  }

  String _selectedAreaLabel() {
    for (final area in _liveAreas) {
      if (area.$1 == _area) return area.$2;
    }
    return '热门直播';
  }

  String _areaKey(LiveRoom room) {
    final parent = liveRoomParentName(room);
    if (parent.contains('网游')) return 'online';
    if (parent.contains('手游')) return 'mobile';
    if (parent.contains('单机')) return 'console';
    if (parent.contains('娱乐')) return 'ent';
    if (parent.contains('电台')) return 'radio';
    if (parent.contains('虚拟')) return 'vtuber';
    if (parent.contains('生活')) return 'life';
    if (parent.contains('知识')) return 'knowledge';
    final name = room.areaName;
    if (name.contains('网游') ||
        name.contains('英雄联盟') ||
        name.contains('CS') ||
        name.contains('刀塔') ||
        name.contains('赛事')) {
      return 'online';
    }
    if (name.contains('手游')) return 'mobile';
    if (name.contains('单机') || name.contains('主机')) return 'console';
    if (name.contains('电台') || name.contains('唱见')) return 'radio';
    if (name.contains('虚拟')) return 'vtuber';
    if (name.contains('户外') || name.contains('生活')) return 'life';
    if (name.contains('数码') || name.contains('科技') || name.contains('知识')) {
      return 'knowledge';
    }
    return 'ent';
  }

  int _columnCountFor(double width) {
    if (width >= 1180) return 5;
    if (width >= 900) return 4;
    if (width >= 640) return 3;
    return 2;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final state = ref.watch(liveRoomsProvider);
    final value = state.asData?.value;
    final account = ref.watch(accountProvider).asData?.value;
    final followed = account == null ? null : ref.watch(followedLiveProvider);
    final rooms = value?.rooms ?? const <LiveRoom>[];
    final rawFollowed = followed?.asData?.value ?? const <LiveRoom>[];

    // Deduplicate followed rooms first, then filter and deduplicate the main
    // stream so no roomId ever renders more than once on the same screen.
    final uniqueFollowed = <LiveRoom>[];
    final followedIds = <int>{};
    for (final room in rawFollowed) {
      if (room.roomId > 0 && followedIds.add(room.roomId)) {
        uniqueFollowed.add(room);
      }
    }
    final showFollowed =
        _area == 'all' && account != null && uniqueFollowed.isNotEmpty;
    final shownRoomIds = <int>{
      if (showFollowed)
        for (final room in uniqueFollowed) room.roomId,
    };
    final filtered = <LiveRoom>[];
    for (final room in rooms) {
      if (room.roomId <= 0) continue;
      if (_area != 'all' && _areaKey(room) != _area) continue;
      if (shownRoomIds.add(room.roomId)) {
        filtered.add(room);
      }
    }

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: LayoutBuilder(
        builder: (context, viewport) {
          final horizontalPadding = viewport.maxWidth < 520 ? 16.0 : 28.0;
          final headerBg = cs.surfaceContainerLow;
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _maxContentWidth),
              child: RefreshIndicator(
                onRefresh: () async {
                  final tasks = <Future<Object?>>[
                    ref.read(liveRoomsProvider.notifier).refresh(),
                  ];
                  if (account != null) {
                    ref.invalidate(followedLiveProvider);
                  }
                  await Future.wait(tasks);
                },
                child: CustomScrollView(
                  controller: _scroll,
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverPersistentHeader(
                      pinned: true,
                      delegate: _LiveStickyHeaderDelegate(
                        height: _stickyHeaderHeight,
                        horizontalPadding: horizontalPadding,
                        backgroundColor: headerBg,
                        selectedArea: _area,
                        refreshing: value?.refreshing ?? false,
                        onRefresh: value == null
                            ? null
                            : () {
                                ref.read(liveRoomsProvider.notifier).refresh();
                                if (account != null) {
                                  ref.invalidate(followedLiveProvider);
                                }
                              },
                        onSelectArea: _selectArea,
                      ),
                    ),
                    if (showFollowed)
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          horizontalPadding,
                          8,
                          horizontalPadding,
                          24,
                        ),
                        sliver: SliverToBoxAdapter(
                          child: _FollowedLiveSection(
                            rooms: uniqueFollowed,
                            onOpenRoom: (room) => context.push(
                              '/live/${room.roomId}',
                              extra: room,
                            ),
                          ),
                        ),
                      ),
                    if (state.isLoading && value == null)
                      const SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(child: PiliLoader.page()),
                      )
                    else if (state.hasError && value == null)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: ContentState(
                          icon: Icons.wifi_off_rounded,
                          title: '直播列表加载失败',
                          description: state.error?.toString() ?? '请稍后重试。',
                          action: FilledButton.tonalIcon(
                            onPressed: () => ref.invalidate(liveRoomsProvider),
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: const Text('重试'),
                          ),
                        ),
                      )
                    else if (value != null && rooms.isEmpty)
                      const SliverFillRemaining(
                        hasScrollBody: false,
                        child: ContentState(
                          icon: Icons.live_tv_outlined,
                          title: '暂无直播',
                          description: '当前没有可用的直播房间。',
                        ),
                      )
                    else if (value != null) ...[
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          horizontalPadding,
                          showFollowed ? 0 : 8,
                          horizontalPadding,
                          12,
                        ),
                        sliver: SliverToBoxAdapter(
                          child: Row(
                            children: [
                              Text(
                                _area == 'all'
                                    ? '热门直播'
                                    : _selectedAreaLabel(),
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (value.refreshError != null)
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(
                            horizontalPadding,
                            0,
                            horizontalPadding,
                            10,
                          ),
                          sliver: SliverToBoxAdapter(
                            child: Text(
                              value.refreshError!,
                              style: TextStyle(color: cs.error, fontSize: 12),
                            ),
                          ),
                        ),
                      SliverFadeTransition(
                        opacity: _feedFadeCurved,
                        sliver: filtered.isEmpty
                            ? SliverFillRemaining(
                                hasScrollBody: false,
                                child: ContentState(
                                  icon: Icons.live_tv_outlined,
                                  title: _area == 'all'
                                      ? '暂无更多直播'
                                      : '该分区暂无直播',
                                  description: _area == 'all'
                                      ? '当前热门直播均已在关注在播中展示，可稍后刷新。'
                                      : '切换其他分区或稍后刷新。',
                                ),
                              )
                            : SliverPadding(
                                padding: EdgeInsets.fromLTRB(
                                  horizontalPadding,
                                  0,
                                  horizontalPadding,
                                  24,
                                ),
                                sliver: SliverLayoutBuilder(
                                  builder: (context, constraints) {
                                    final columns = _columnCountFor(
                                      constraints.crossAxisExtent,
                                    );
                                    final cardWidth =
                                        (constraints.crossAxisExtent -
                                            _gridCrossAxisSpacing *
                                                (columns - 1)) /
                                        columns;
                                    return SliverGrid.builder(
                                      gridDelegate:
                                          SliverGridDelegateWithFixedCrossAxisCount(
                                            crossAxisCount: columns,
                                            mainAxisSpacing:
                                                _gridMainAxisSpacing,
                                            crossAxisSpacing:
                                                _gridCrossAxisSpacing,
                                            mainAxisExtent:
                                                LiveRoomCard.estimatedHeight(
                                                  cardWidth,
                                                ),
                                          ),
                                      itemCount: filtered.length,
                                      itemBuilder: (context, index) {
                                        final room = filtered[index];
                                        return LiveRoomCard(
                                          key: ValueKey(room.roomId),
                                          room: room,
                                          onTap: () => context.push(
                                            '/live/${room.roomId}',
                                            extra: room,
                                          ),
                                        );
                                      },
                                    );
                                  },
                                ),
                              ),
                      ),
                      if (value.loadingMore)
                        const SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.only(bottom: 24),
                            child: Center(
                              child: SizedBox(
                                width: 22,
                                height: 22,
                                child: PiliLoader.micro(),
                              ),
                            ),
                          ),
                        )
                      else if (!value.hasMore)
                        const SliverToBoxAdapter(child: SizedBox(height: 24)),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _LiveStickyHeaderDelegate extends SliverPersistentHeaderDelegate {
  const _LiveStickyHeaderDelegate({
    required this.height,
    required this.horizontalPadding,
    required this.backgroundColor,
    required this.selectedArea,
    required this.refreshing,
    required this.onRefresh,
    required this.onSelectArea,
  });

  final double height;
  final double horizontalPadding;
  final Color backgroundColor;
  final String selectedArea;
  final bool refreshing;
  final VoidCallback? onRefresh;
  final ValueChanged<String> onSelectArea;

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final cs = Theme.of(context).colorScheme;
    return ColoredBox(
      key: const Key('live-sticky-header'),
      color: backgroundColor,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          horizontalPadding,
          20,
          horizontalPadding,
          12,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 32,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  const Text(
                    '直播中心',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.2,
                    ),
                  ),
                  const Spacer(),
                  KiramiRefreshButton(
                    loading: refreshing,
                    iconSize: 18,
                    buttonSize: 32,
                    borderRadius: BorderRadius.circular(16),
                    hoverBorderRadius: BorderRadius.circular(16),
                    backgroundColor: cs.surfaceContainerHigh,
                    label: null,
                    tooltip: '刷新直播',
                    onPressed: onRefresh,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 32,
              child: _AreaCapsuleRail(
                selected: selectedArea,
                onSelect: onSelectArea,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _LiveStickyHeaderDelegate oldDelegate) =>
      oldDelegate.height != height ||
      oldDelegate.horizontalPadding != horizontalPadding ||
      oldDelegate.backgroundColor != backgroundColor ||
      oldDelegate.selectedArea != selectedArea ||
      oldDelegate.refreshing != refreshing ||
      oldDelegate.onRefresh != onRefresh ||
      oldDelegate.onSelectArea != onSelectArea;
}

class _AreaCapsuleRail extends StatefulWidget {
  const _AreaCapsuleRail({required this.selected, required this.onSelect});

  final String selected;
  final ValueChanged<String> onSelect;

  @override
  State<_AreaCapsuleRail> createState() => _AreaCapsuleRailState();
}

class _AreaCapsuleRailState extends State<_AreaCapsuleRail> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_scroll.hasClients) return;
    if (_scroll.position.maxScrollExtent <= 0) return;
    final delta = event.scrollDelta.dy != 0
        ? event.scrollDelta.dy
        : event.scrollDelta.dx;
    _scroll.jumpTo(
      (_scroll.offset + delta).clamp(0.0, _scroll.position.maxScrollExtent),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerSignal: _onPointerSignal,
      child: SingleChildScrollView(
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        physics: const ClampingScrollPhysics(),
        child: Row(
          children: [
            for (var i = 0; i < _liveAreas.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              _LiveAreaPill(
                key: Key('live-area-${_liveAreas[i].$1}'),
                label: _liveAreas[i].$2,
                selected: widget.selected == _liveAreas[i].$1,
                onTap: () => widget.onSelect(_liveAreas[i].$1),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _LiveAreaPill extends StatefulWidget {
  const _LiveAreaPill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_LiveAreaPill> createState() => _LiveAreaPillState();
}

class _LiveAreaPillState extends State<_LiveAreaPill> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(_hover ? 10 : 16);
    final unselectedBg = _hover
        ? Color.alphaBlend(
            cs.onSurface.withValues(alpha: dark ? 0.08 : 0.06),
            cs.surfaceContainerHigh,
          )
        : cs.surfaceContainerHigh;
    final bg = widget.selected ? cs.primaryContainer : unselectedBg;
    final fg = widget.selected
        ? cs.onPrimaryContainer
        : (_hover ? cs.onSurface : cs.onSurfaceVariant);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      height: 32,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: bg, borderRadius: radius),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: widget.onTap,
          onHover: (value) {
            if (_hover != value) setState(() => _hover = value);
          },
          borderRadius: radius,
          hoverColor: Colors.transparent,
          highlightColor: Colors.transparent,
          focusColor: Colors.transparent,
          splashColor: cs.onSurface.withValues(alpha: 0.06),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Center(
              child: Text(
                widget.label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.0,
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

/// Frameless horizontal preview strip for followed streamers who are live right
/// now. Controls (`<`, `>`, `展开全部`) appear only when the row actually
/// overflows the available width.
class _FollowedLiveSection extends StatefulWidget {
  const _FollowedLiveSection({required this.rooms, required this.onOpenRoom});

  final List<LiveRoom> rooms;
  final ValueChanged<LiveRoom> onOpenRoom;

  @override
  State<_FollowedLiveSection> createState() => _FollowedLiveSectionState();
}

class _FollowedLiveSectionState extends State<_FollowedLiveSection> {
  final _scroll = ScrollController();
  bool _expanded = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _scrollBy(double delta) {
    if (!_scroll.hasClients) return;
    final target = (_scroll.offset + delta).clamp(
      0.0,
      _scroll.position.maxScrollExtent,
    );
    _scroll.animateTo(
      target,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_scroll.hasClients) return;
    if (_scroll.position.maxScrollExtent <= 0) return;
    final delta = event.scrollDelta.dy != 0
        ? event.scrollDelta.dy
        : event.scrollDelta.dx;
    _scroll.jumpTo(
      (_scroll.offset + delta).clamp(0.0, _scroll.position.maxScrollExtent),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final rooms = widget.rooms;
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        final collapsedCardWidth = maxWidth < _followedCardWidth
            ? maxWidth
            : _followedCardWidth;
        final totalRowWidth =
            rooms.length * collapsedCardWidth +
            (rooms.length - 1) * _followedGap;
        final overflows = totalRowWidth > maxWidth + 0.5;
        final showControls = overflows || _expanded;

        final expandedColumns = ((maxWidth + _followedGap) /
                (_followedCardWidth + _followedGap))
            .floor()
            .clamp(1, rooms.length);
        final expandedCardWidth = expandedColumns == 1
            ? maxWidth
            : (maxWidth - (expandedColumns - 1) * _followedGap - 0.1) /
                  expandedColumns;
        final cardWidth = _expanded ? expandedCardWidth : collapsedCardWidth;

        // Share one Wrap tree across collapsed and expanded modes so card
        // keys and Element states survive the toggle without first-row jump.
        final cardWrap = Wrap(
          spacing: _followedGap,
          runSpacing: _followedRunSpacing,
          children: [
            for (final room in rooms)
              _FollowedLiveCard(
                key: ValueKey('followed-live-card-${room.roomId}'),
                width: cardWidth,
                room: room,
                onTap: () => widget.onOpenRoom(room),
              ),
          ],
        );

        return Column(
          key: const Key('followed-live-strip'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const DecoratedBox(
                  decoration: BoxDecoration(
                    color: kLiveIndicatorCoral,
                    shape: BoxShape.circle,
                  ),
                  child: SizedBox(width: 6, height: 6),
                ),
                const SizedBox(width: 8),
                const Text(
                  '关注在播',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                ),
                const SizedBox(width: 6),
                Container(
                  height: 18,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Text(
                    '${rooms.length}',
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.0,
                      fontWeight: FontWeight.w500,
                      color: cs.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const Spacer(),
                if (showControls) ...[
                  if (!_expanded) ...[
                    _StripArrowButton(
                      key: const Key('followed-live-prev'),
                      icon: Icons.chevron_left_rounded,
                      onTap: () =>
                          _scrollBy(-(collapsedCardWidth + _followedGap) * 2),
                    ),
                    const SizedBox(width: 6),
                    _StripArrowButton(
                      key: const Key('followed-live-next'),
                      icon: Icons.chevron_right_rounded,
                      onTap: () =>
                          _scrollBy((collapsedCardWidth + _followedGap) * 2),
                    ),
                    const SizedBox(width: 8),
                  ],
                  _StripExpandButton(
                    key: const Key('followed-live-expand'),
                    expanded: _expanded,
                    onTap: () => setState(() => _expanded = !_expanded),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
            ClipRect(
              child: AnimatedSize(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topLeft,
                child: Listener(
                  onPointerSignal: _expanded ? null : _onPointerSignal,
                  child: SingleChildScrollView(
                    controller: _scroll,
                    scrollDirection: _expanded
                        ? Axis.vertical
                        : Axis.horizontal,
                    physics: _expanded
                        ? const NeverScrollableScrollPhysics()
                        : const ClampingScrollPhysics(),
                    child: cardWrap,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _StripArrowButton extends StatefulWidget {
  const _StripArrowButton({super.key, required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback onTap;

  @override
  State<_StripArrowButton> createState() => _StripArrowButtonState();
}

class _StripArrowButtonState extends State<_StripArrowButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(_hover ? 8 : 13);
    final bg = _hover
        ? Color.alphaBlend(
            cs.onSurface.withValues(alpha: dark ? 0.08 : 0.06),
            cs.surfaceContainerHigh,
          )
        : cs.surfaceContainerHigh;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOutCubic,
      width: 26,
      height: 26,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: bg, borderRadius: radius),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: widget.onTap,
          onHover: (value) {
            if (_hover != value) setState(() => _hover = value);
          },
          borderRadius: radius,
          hoverColor: Colors.transparent,
          highlightColor: Colors.transparent,
          focusColor: Colors.transparent,
          splashColor: cs.onSurface.withValues(alpha: 0.06),
          child: Icon(
            widget.icon,
            size: 16,
            color: _hover ? cs.onSurface : cs.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _StripExpandButton extends StatefulWidget {
  const _StripExpandButton({
    super.key,
    required this.expanded,
    required this.onTap,
  });

  final bool expanded;
  final VoidCallback onTap;

  @override
  State<_StripExpandButton> createState() => _StripExpandButtonState();
}

class _StripExpandButtonState extends State<_StripExpandButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(_hover ? 8 : 13);
    final bg = _hover
        ? Color.alphaBlend(
            cs.onSurface.withValues(alpha: dark ? 0.08 : 0.06),
            cs.surfaceContainerHigh,
          )
        : cs.surfaceContainerHigh;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOutCubic,
      height: 26,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: bg, borderRadius: radius),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: widget.onTap,
          onHover: (value) {
            if (_hover != value) setState(() => _hover = value);
          },
          borderRadius: radius,
          hoverColor: Colors.transparent,
          highlightColor: Colors.transparent,
          focusColor: Colors.transparent,
          splashColor: cs.onSurface.withValues(alpha: 0.06),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  widget.expanded ? '收起' : '展开全部',
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.0,
                    fontWeight: FontWeight.w500,
                    color: _hover ? cs.onSurface : cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 2),
                Icon(
                  widget.expanded
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  size: 14,
                  color: _hover ? cs.onSurface : cs.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FollowedLiveCard extends ConsumerStatefulWidget {
  const _FollowedLiveCard({
    super.key,
    required this.width,
    required this.room,
    required this.onTap,
  });

  final double width;
  final LiveRoom room;
  final VoidCallback onTap;

  @override
  ConsumerState<_FollowedLiveCard> createState() => _FollowedLiveCardState();
}

class _FollowedLiveCardState extends ConsumerState<_FollowedLiveCard>
    with CoverHoverAccentMixin<_FollowedLiveCard> {
  bool _hover = false;

  @override
  void didUpdateWidget(covariant _FollowedLiveCard oldWidget) {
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
    if (!_hover) setState(() => _hover = true);
    ref
        .read(ambientGlowProvider.notifier)
        .hover(
          coverUrl: widget.room.coverUrl,
          fallback: Theme.of(context).colorScheme.primary,
        );
  }

  void _onExit(PointerEvent event) {
    if (_hover) setState(() => _hover = false);
    ref.read(ambientGlowProvider.notifier).leave();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final room = widget.room;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hoverTokens = MediaCardHoverTokens.resolve(
      cs: cs,
      isDark: isDark,
      accentColor: cardHoverAccent,
    );
    final meta = [
      if (room.ownerName.isNotEmpty) room.ownerName,
      if (room.areaName.isNotEmpty) room.areaName,
    ].join(' · ');

    return RepaintBoundary(
      child: SizedBox(
        width: widget.width,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: _onEnter,
          onExit: _onExit,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: MediaCardSurface(
              surfaceKey: const Key('followed-live-hover-frame'),
              padding: const EdgeInsets.all(_followedCardPadding),
              decoration: hoverTokens.decoration(hovered: _hover),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AspectRatio(
                    aspectRatio: 16 / 9,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(
                        kMediaCardCoverRadius,
                      ),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          BiliNetworkImage(
                            url: room.coverUrl,
                            memCacheWidth: 280,
                            fallback: ColoredBox(
                              color: cs.surfaceContainerHigh,
                            ),
                          ),
                          CardCoverHoverOverlay(
                            hovered: _hover,
                            tokens: hoverTokens,
                            scrimKey: const Key(
                              'followed-live-hover-scrim',
                            ),
                            opacityKey: const Key(
                              'followed-live-play-opacity',
                            ),
                            badgeKey: const Key('followed-live-play-badge'),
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
                  const SizedBox(height: 8),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Container(
                        width: 28,
                        height: 28,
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
                                    fontSize: 11,
                                    fontWeight: FontWeight.w500,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              )
                            : BiliNetworkImage(
                                url: room.ownerFace,
                                width: 28,
                                height: 28,
                                memCacheWidth: 48,
                                preset: BiliImagePreset.avatar,
                                fallbackText: room.ownerName,
                              ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            AnimatedDefaultTextStyle(
                              key: const Key('followed-live-title'),
                              duration: kMediaCardTitleDuration,
                              curve: kMediaCardHoverCurve,
                              style: TextStyle(
                                fontSize: 13,
                                height: 1.3,
                                fontWeight: FontWeight.w500,
                                color: _hover
                                    ? hoverTokens.titleHoverColor
                                    : cs.onSurface,
                              ),
                              child: Text(
                                room.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (meta.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              AnimatedDefaultTextStyle(
                                key: const Key('followed-live-meta'),
                                duration: kMediaCardTitleDuration,
                                curve: kMediaCardHoverCurve,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  height: 1.25,
                                  color: _hover
                                      ? cs.onSurface
                                      : cs.onSurfaceVariant,
                                ),
                                child: Text(
                                  meta,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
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
      ),
    );
  }
}
