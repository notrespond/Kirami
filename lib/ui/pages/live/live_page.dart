import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../../core/widgets/pili_loader.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../models/live_room.dart';
import '../../../providers/account_provider.dart';
import '../../../providers/live_providers.dart';
import '../../widgets/bili_filter_chip.dart';
import '../../widgets/bili_network_image.dart';
import '../../widgets/content_state.dart';
import '../../widgets/kirami_refresh_button.dart';
import '../../widgets/live_pulse_dot.dart';
import '../../widgets/live_room_card.dart';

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

const _contentPadding = 28.0;
const _maxContentWidth = 1360.0;

class LivePage extends ConsumerStatefulWidget {
  const LivePage({super.key});

  @override
  ConsumerState<LivePage> createState() => _LivePageState();
}

class _LivePageState extends ConsumerState<LivePage> {
  final _scroll = ScrollController();
  bool _loadingMore = false;
  String _area = 'all';
  int? _heroRoomId;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 400) _loadMore();
    });
  }

  @override
  void dispose() {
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

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(liveRoomsProvider);
    final value = state.asData?.value;
    final account = ref.watch(accountProvider).asData?.value;
    final followed = account == null ? null : ref.watch(followedLiveProvider);
    final rooms = value?.rooms ?? const <LiveRoom>[];
    final filtered = _area == 'all'
        ? rooms
        : rooms.where((room) => _areaKey(room) == _area).toList();
    final heroRooms = rooms.take(4).toList();
    final hero = heroRooms.isEmpty
        ? null
        : heroRooms.firstWhere(
            (room) => room.roomId == _heroRoomId,
            orElse: () => heroRooms.first,
          );
    final followedRooms = followed?.asData?.value ?? const <LiveRoom>[];

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: TweenAnimationBuilder<double>(
        duration: const Duration(milliseconds: 320),
        curve: const Cubic(0.2, 0, 0, 1),
        tween: Tween(begin: 0, end: 1),
        builder: (context, value, child) => Opacity(
          opacity: value,
          child: Transform.translate(
            offset: Offset(0, 12 * (1 - value)),
            child: child,
          ),
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _maxContentWidth),
            child: RefreshIndicator(
              onRefresh: () => ref.read(liveRoomsProvider.notifier).refresh(),
              child: CustomScrollView(
                controller: _scroll,
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(
                      _contentPadding,
                      28,
                      _contentPadding,
                      14,
                    ),
                    sliver: SliverToBoxAdapter(
                      child: _Header(
                        onlineCount: rooms.length,
                        onRefresh: value == null
                            ? null
                            : () => ref
                                  .read(liveRoomsProvider.notifier)
                                  .refresh(),
                        refreshing: value?.refreshing ?? false,
                      ),
                    ),
                  ),
                  if (followedRooms.isNotEmpty)
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(
                        _contentPadding,
                        0,
                        _contentPadding,
                        14,
                      ),
                      sliver: SliverToBoxAdapter(
                        child: _FollowedLiveStrip(
                          rooms: followedRooms,
                          onOpenRoom: (room) =>
                              context.push('/live/${room.roomId}', extra: room),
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
                    if (hero != null)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(
                          _contentPadding,
                          0,
                          _contentPadding,
                          18,
                        ),
                        sliver: SliverToBoxAdapter(
                          child: _LiveHeroStage(
                            rooms: heroRooms,
                            active: hero,
                            onSelect: (room) =>
                                setState(() => _heroRoomId = room.roomId),
                            onOpen: (room) => context.push(
                              '/live/${room.roomId}',
                              extra: room,
                            ),
                          ),
                        ),
                      ),
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(
                        _contentPadding,
                        0,
                        _contentPadding,
                        14,
                      ),
                      sliver: SliverToBoxAdapter(
                        child: _AreaFilters(
                          selected: _area,
                          onSelect: (value) => setState(() => _area = value),
                        ),
                      ),
                    ),
                    if (value.refreshError != null)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(
                          _contentPadding,
                          0,
                          _contentPadding,
                          10,
                        ),
                        sliver: SliverToBoxAdapter(
                          child: Text(
                            value.refreshError!,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ),
                    if (filtered.isEmpty)
                      const SliverFillRemaining(
                        hasScrollBody: false,
                        child: ContentState(
                          icon: Icons.live_tv_outlined,
                          title: '该分区暂无直播',
                          description: '切换其他分区或稍后刷新。',
                        ),
                      )
                    else
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(
                          _contentPadding,
                          12,
                          _contentPadding,
                          24,
                        ),
                        sliver: SliverGrid.builder(
                          gridDelegate:
                              const SliverGridDelegateWithMaxCrossAxisExtent(
                                maxCrossAxisExtent: 300,
                                mainAxisSpacing: 20,
                                crossAxisSpacing: 18,
                                childAspectRatio: 1.18,
                              ),
                          itemCount: filtered.length,
                          itemBuilder: (context, index) {
                            final room = filtered[index];
                            return LiveRoomCard(
                              key: ValueKey('live-room-${room.roomId}'),
                              room: room,
                              onTap: () => context.push(
                                '/live/${room.roomId}',
                                extra: room,
                              ),
                            );
                          },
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
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.onlineCount,
    required this.onRefresh,
    required this.refreshing,
  });

  final int onlineCount;
  final VoidCallback? onRefresh;
  final bool refreshing;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        const Text(
          '直播中心',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.2,
          ),
        ),
        const SizedBox(width: 10),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: cs.secondaryContainer,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const LivePulseDot(),
              const SizedBox(width: 6),
              Text(
                '$onlineCount 个正在直播',
                style: TextStyle(
                  fontSize: 10.5,
                  color: cs.onSecondaryContainer,
                ),
              ),
            ],
          ),
        ),
        const Spacer(),
        KiramiRefreshButton(
          loading: refreshing,
          iconSize: 18,
          label: null,
          tooltip: '刷新直播',
          onPressed: onRefresh,
        ),
      ],
    );
  }
}

/// Full-width strip of followed channels that are live right now.
///
/// Default state is a single horizontally scrollable row that also accepts the
/// mouse wheel; tapping 展开全部 switches to a wrapped grid so nothing is
/// truncated.
class _FollowedLiveStrip extends StatefulWidget {
  const _FollowedLiveStrip({required this.rooms, required this.onOpenRoom});

  final List<LiveRoom> rooms;
  final ValueChanged<LiveRoom> onOpenRoom;

  @override
  State<_FollowedLiveStrip> createState() => _FollowedLiveStripState();
}

class _FollowedLiveStripState extends State<_FollowedLiveStrip> {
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
    if (event is! PointerScrollEvent) return;
    if (!_scroll.hasClients) return;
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
    return Container(
      key: const Key('followed-live-strip'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: cs.outlineVariant,
          width: 1.5,
          strokeAlign: BorderSide.strokeAlignInside,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    const LivePulseDot(size: 7),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        '正在直播的关注主播 (${rooms.length})',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (!_expanded) ...[
                _StripArrow(
                  key: const Key('followed-live-prev'),
                  icon: Icons.chevron_left_rounded,
                  onTap: () => _scrollBy(-220),
                ),
                const SizedBox(width: 2),
                _StripArrow(
                  key: const Key('followed-live-next'),
                  icon: Icons.chevron_right_rounded,
                  onTap: () => _scrollBy(220),
                ),
                const SizedBox(width: 6),
              ],
              KeyedSubtree(
                key: const Key('followed-live-expand'),
                child: _ExpandButton(
                  expanded: _expanded,
                  count: rooms.length,
                  onTap: () => setState(() => _expanded = !_expanded),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (_expanded)
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                for (final room in rooms)
                  _FollowedLiveChip(
                    room: room,
                    onTap: () => widget.onOpenRoom(room),
                  ),
              ],
            )
          else
            SizedBox(
              height: 32,
              child: Listener(
                onPointerSignal: _onPointerSignal,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final width = constraints.maxWidth;
                    final fadeStart = width > 28 ? (width - 28) / width : 0.0;
                    return ShaderMask(
                      blendMode: BlendMode.dstIn,
                      shaderCallback: (bounds) => LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        colors: const [
                          Colors.white,
                          Colors.white,
                          Colors.transparent,
                        ],
                        stops: [0, fadeStart, 1],
                      ).createShader(bounds),
                      child: SingleChildScrollView(
                        controller: _scroll,
                        scrollDirection: Axis.horizontal,
                        physics: const ClampingScrollPhysics(),
                        child: Row(
                          children: [
                            for (final room in rooms) ...[
                              _FollowedLiveChip(
                                room: room,
                                onTap: () => widget.onOpenRoom(room),
                              ),
                              const SizedBox(width: 10),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _StripArrow extends StatefulWidget {
  const _StripArrow({super.key, required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback onTap;

  @override
  State<_StripArrow> createState() => _StripArrowState();
}

class _StripArrowState extends State<_StripArrow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            color: _hover ? cs.surfaceContainerHigh : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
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

class _ExpandButton extends StatefulWidget {
  const _ExpandButton({
    required this.expanded,
    required this.count,
    required this.onTap,
  });

  final bool expanded;
  final int count;
  final VoidCallback onTap;

  @override
  State<_ExpandButton> createState() => _ExpandButtonState();
}

class _ExpandButtonState extends State<_ExpandButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          height: 22,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: _hover ? cs.surfaceContainerHigh : cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: cs.outlineVariant),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.expanded ? '收起' : '展开全部 (${widget.count})',
                style: const TextStyle(fontSize: 10.5),
              ),
              const SizedBox(width: 3),
              Icon(
                widget.expanded
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.keyboard_arrow_down_rounded,
                size: 14,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FollowedLiveChip extends StatefulWidget {
  const _FollowedLiveChip({required this.room, required this.onTap});

  final LiveRoom room;
  final VoidCallback onTap;

  @override
  State<_FollowedLiveChip> createState() => _FollowedLiveChipState();
}

class _FollowedLiveChipState extends State<_FollowedLiveChip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final room = widget.room;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: _hover ? cs.surfaceContainerHigh : cs.surfaceContainer,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: cs.outlineVariant),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 22,
                height: 20,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    ClipOval(
                      child: room.ownerFace.isEmpty
                          ? Container(
                              width: 20,
                              height: 20,
                              color: cs.surfaceContainerHighest,
                              alignment: Alignment.center,
                              child: Text(
                                room.ownerName.isEmpty
                                    ? '?'
                                    : room.ownerName.substring(0, 1),
                                style: TextStyle(
                                  fontSize: 9,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            )
                          : BiliNetworkImage(
                              url: room.ownerFace,
                              width: 20,
                              height: 20,
                              memCacheWidth: 80,
                              preset: BiliImagePreset.avatar,
                              fallbackText: room.ownerName,
                            ),
                    ),
                    const Positioned(
                      right: -1,
                      bottom: -1,
                      child: LivePulseDot(size: 6),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Text(room.ownerName, style: const TextStyle(fontSize: 11.5)),
              const SizedBox(width: 5),
              Text(
                room.areaName,
                style: TextStyle(fontSize: 10.5, color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LiveHeroStage extends StatelessWidget {
  const _LiveHeroStage({
    required this.rooms,
    required this.active,
    required this.onSelect,
    required this.onOpen,
  });

  final List<LiveRoom> rooms;
  final LiveRoom active;
  final ValueChanged<LiveRoom> onSelect;
  final ValueChanged<LiveRoom> onOpen;

  static const _wideBreakpoint = 980.0;
  static const _narrowRailWidth = 272.0;
  static const _gap = 12.0;

  @override
  Widget build(BuildContext context) {
    return KeyedSubtree(
      key: const Key('live-hero-stage'),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final heroHeight = (width * 0.27).clamp(290.0, 352.0);
          final preview = _HeroPreview(room: active, onOpen: onOpen);
          if (width >= _wideBreakpoint) {
            return SizedBox(
              height: heroHeight,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AspectRatio(aspectRatio: 16 / 9, child: preview),
                  const SizedBox(width: _gap),
                  Expanded(
                    child: _HeroFocusGrid(
                      rooms: rooms,
                      active: active,
                      onSelect: onSelect,
                      onOpen: onOpen,
                    ),
                  ),
                ],
              ),
            );
          }
          return SizedBox(
            height: heroHeight,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: preview),
                const SizedBox(width: _gap),
                SizedBox(
                  key: const Key('live-hero-focus-rail'),
                  width: _narrowRailWidth,
                  child: _HeroFocusList(
                    rooms: _compactRooms(),
                    active: active,
                    onSelect: onSelect,
                    onOpen: onOpen,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// The narrow rail always keeps the active room visible even when it is the
  /// fourth hero room selected on a wider layout.
  List<LiveRoom> _compactRooms() {
    final visible = rooms.take(3).toList();
    if (active.roomId == 0 ||
        visible.any((room) => room.roomId == active.roomId)) {
      return visible;
    }
    if (visible.length == 3) {
      visible[2] = active;
    } else {
      visible.add(active);
    }
    return visible;
  }
}

class _HeroPreview extends StatelessWidget {
  const _HeroPreview({required this.room, required this.onOpen});

  final LiveRoom room;
  final ValueChanged<LiveRoom> onOpen;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        // The preview shrinks with the window; keep the cover readable instead
        // of letting the bottom overlay overflow a very narrow left column.
        final showDetails = constraints.maxWidth >= 160;
        final showButton = constraints.maxWidth >= 360;
        final meta = [
          if (room.ownerName.isNotEmpty) room.ownerName,
          if (room.hasOnline) '${room.onlineText} 人在看',
        ].join(' · ');
        final info = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _Tag(
                  color: const Color(0xFFE11D48),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.circle, size: 6, color: Colors.white),
                      SizedBox(width: 5),
                      Text(
                        'LIVE',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                _Tag(
                  color: Colors.white.withValues(alpha: 0.15),
                  child: Text(
                    liveRoomAreaText(room),
                    style: const TextStyle(color: Colors.white, fontSize: 10.5),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              room.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w500,
              ),
            ),
            if (meta.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                meta,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.75),
                  fontSize: 11.5,
                ),
              ),
            ],
          ],
        );
        return InkWell(
          onTap: () => onOpen(room),
          borderRadius: BorderRadius.circular(16),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Stack(
              fit: StackFit.expand,
              children: [
                BiliNetworkImage(
                  url: room.coverUrl,
                  memCacheWidth: 1400,
                  fallback: ColoredBox(color: cs.surfaceContainerHigh),
                ),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, Color(0xE6000000)],
                      stops: [0.4, 1],
                    ),
                  ),
                ),
                if (showDetails)
                  Positioned(
                    left: 16,
                    right: 16,
                    bottom: 14,
                    child: showButton
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Expanded(child: info),
                              const SizedBox(width: 12),
                              FilledButton.icon(
                                onPressed: () => onOpen(room),
                                icon: const Icon(
                                  Icons.play_arrow_rounded,
                                  size: 18,
                                ),
                                label: const Text('进入直播间'),
                              ),
                            ],
                          )
                        : info,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.color, required this.child});

  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(4),
    ),
    child: child,
  );
}

/// Wide-screen focus wall: a 2x2 grid that fills the full stage height beside
/// the main preview, with no header row and no empty column.
class _HeroFocusGrid extends StatelessWidget {
  const _HeroFocusGrid({
    required this.rooms,
    required this.active,
    required this.onSelect,
    required this.onOpen,
  });

  final List<LiveRoom> rooms;
  final LiveRoom active;
  final ValueChanged<LiveRoom> onSelect;
  final ValueChanged<LiveRoom> onOpen;

  @override
  Widget build(BuildContext context) {
    final rowCount = (rooms.length + 1) ~/ 2;
    return Column(
      children: [
        for (var row = 0; row < rowCount; row++) ...[
          if (row > 0) const SizedBox(height: 10),
          Expanded(
            child: Row(
              children: [
                Expanded(child: _card(rooms[row * 2])),
                if (row * 2 + 1 < rooms.length) ...[
                  const SizedBox(width: 10),
                  Expanded(child: _card(rooms[row * 2 + 1])),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _card(LiveRoom room) => _HeroGridCard(
    key: Key('live-hero-grid-${room.roomId}'),
    room: room,
    active: room.roomId == active.roomId,
    onSelect: () => onSelect(room),
    onOpen: () => onOpen(room),
  );
}

/// Narrow-screen focus rail with a strict 272px width so the main preview can
/// never leave a wide empty strip on the right.
class _HeroFocusList extends StatelessWidget {
  const _HeroFocusList({
    required this.rooms,
    required this.active,
    required this.onSelect,
    required this.onOpen,
  });

  final List<LiveRoom> rooms;
  final LiveRoom active;
  final ValueChanged<LiveRoom> onSelect;
  final ValueChanged<LiveRoom> onOpen;

  @override
  Widget build(BuildContext context) {
    if (rooms.isEmpty) return const SizedBox.shrink();
    return Column(
      children: [
        for (var index = 0; index < rooms.length; index++) ...[
          if (index > 0) const SizedBox(height: 8),
          Expanded(
            child: _HeroCompactCard(
              key: Key('live-hero-compact-${rooms[index].roomId}'),
              room: rooms[index],
              active: rooms[index].roomId == active.roomId,
              onSelect: () => onSelect(rooms[index]),
              onOpen: () => onOpen(rooms[index]),
            ),
          ),
        ],
      ],
    );
  }
}

class _HeroGridCard extends StatefulWidget {
  const _HeroGridCard({
    super.key,
    required this.room,
    required this.active,
    required this.onSelect,
    required this.onOpen,
  });

  final LiveRoom room;
  final bool active;
  final VoidCallback onSelect;
  final VoidCallback onOpen;

  @override
  State<_HeroGridCard> createState() => _HeroGridCardState();
}

class _HeroGridCardState extends State<_HeroGridCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final room = widget.room;
    final meta = [
      if (room.ownerName.isNotEmpty) room.ownerName,
      if (room.hasOnline) '${room.onlineText} 人气',
    ].join(' · ');
    return RepaintBoundary(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onSelect,
          onDoubleTap: widget.onOpen,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Stack(
              fit: StackFit.expand,
              children: [
                AnimatedScale(
                  scale: _hover ? 1.03 : 1,
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  filterQuality: FilterQuality.medium,
                  child: BiliNetworkImage(
                    url: room.coverUrl,
                    memCacheWidth: 720,
                    fallback: ColoredBox(color: cs.surfaceContainerHigh),
                  ),
                ),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, Color(0xD9000000)],
                      stops: [0.42, 1],
                    ),
                  ),
                ),
                Positioned(
                  left: 10,
                  right: 10,
                  bottom: 8,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        room.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          height: 1.3,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (meta.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          meta,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.72),
                            fontSize: 10.5,
                            height: 1.3,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (widget.active)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: cs.primary,
                            width: 1.5,
                            strokeAlign: BorderSide.strokeAlignInside,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (widget.active)
                  const Positioned(
                    left: 8,
                    top: 8,
                    child: IgnorePointer(child: _NowPreviewPill()),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HeroCompactCard extends StatefulWidget {
  const _HeroCompactCard({
    super.key,
    required this.room,
    required this.active,
    required this.onSelect,
    required this.onOpen,
  });

  final LiveRoom room;
  final bool active;
  final VoidCallback onSelect;
  final VoidCallback onOpen;

  @override
  State<_HeroCompactCard> createState() => _HeroCompactCardState();
}

class _HeroCompactCardState extends State<_HeroCompactCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final room = widget.room;
    final active = widget.active;
    final meta = [
      if (room.ownerName.isNotEmpty) room.ownerName,
      if (room.hasOnline) '${room.onlineText} 人气',
    ].join(' · ');
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onSelect,
        onDoubleTap: widget.onOpen,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: const Cubic(0.2, 0, 0, 1),
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: active
                ? cs.surfaceContainerHigh
                : (_hover ? cs.surfaceContainer : Colors.transparent),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: active
                  ? cs.primary
                  : (_hover ? cs.outlineVariant : Colors.transparent),
              width: active ? 1.5 : 1,
              strokeAlign: BorderSide.strokeAlignInside,
            ),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 96,
                height: 54,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      RepaintBoundary(
                        child: BiliNetworkImage(
                          url: room.coverUrl,
                          memCacheWidth: 280,
                          fallback: ColoredBox(color: cs.surfaceContainerHigh),
                        ),
                      ),
                      if (active)
                        const Positioned(left: 5, top: 5, child: _PreviewDot()),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      room.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        height: 1.35,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (meta.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        meta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          height: 1.3,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NowPreviewPill extends StatelessWidget {
  const _NowPreviewPill();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 16,
      padding: const EdgeInsets.symmetric(horizontal: 5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.58),
        borderRadius: BorderRadius.circular(8),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _PreviewDot(),
          SizedBox(width: 4),
          Text(
            '当前预览',
            style: TextStyle(
              color: Colors.white,
              fontSize: 9,
              height: 1,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

class _PreviewDot extends StatelessWidget {
  const _PreviewDot();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 5,
      height: 5,
      decoration: const BoxDecoration(
        color: Color(0xFFFF5C8A),
        shape: BoxShape.circle,
      ),
    );
  }
}

class _AreaFilters extends StatelessWidget {
  const _AreaFilters({required this.selected, required this.onSelect});

  final String selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final area in _liveAreas) ...[
            BiliFilterChip(
              key: Key('live-area-${area.$1}'),
              label: area.$2,
              selected: selected == area.$1,
              onTap: () => onSelect(area.$1),
            ),
            const SizedBox(width: 4),
          ],
        ],
      ),
    );
  }
}
