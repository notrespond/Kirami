import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/widgets/pili_loader.dart';
import '../../../features/anime/pgc_navigation.dart';
import '../../../models/account.dart';
import '../../../models/bangumi_channel.dart';
import '../../../models/home_channel.dart';
import '../../../providers/account_provider.dart';
import '../../../providers/app_providers.dart';
import '../../../providers/content_providers.dart';
import '../../../providers/home_channel_providers.dart';
import '../../widgets/bangumi_follow_card.dart';
import '../../widgets/bangumi_poster_card.dart';
import '../../widgets/bili_video_card.dart' show kCurveSpring;
import '../../widgets/content_state.dart';
import '../../widgets/skeleton/bili_skeleton_templates.dart';
import '../../widgets/skeleton/delayed_skeleton_switcher.dart';
import '../../widgets/skeleton/staggered_reveal_item.dart';

class BangumiChannelView extends ConsumerStatefulWidget {
  const BangumiChannelView({super.key});

  @override
  ConsumerState<BangumiChannelView> createState() => _BangumiChannelViewState();
}

class _BangumiChannelViewState extends ConsumerState<BangumiChannelView> {
  final _scroll = ScrollController();
  final _followScroll = ScrollController();
  bool _canFollowBack = false;
  bool _canFollowForward = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _followScroll.addListener(_syncFollowArrows);
  }

  void _onScroll() {
    if (!_scroll.hasClients || _scroll.position.extentAfter > 600) return;
    ref.read(bangumiShelfProvider.notifier).loadMore();
  }

  void _syncFollowArrows() {
    if (!_followScroll.hasClients) return;
    final pos = _followScroll.position;
    final nextBack = pos.pixels > 2;
    final nextForward = pos.pixels < pos.maxScrollExtent - 2;
    if (nextBack != _canFollowBack || nextForward != _canFollowForward) {
      setState(() {
        _canFollowBack = nextBack;
        _canFollowForward = nextForward;
      });
    }
  }

  void _scrollFollowRail(int direction) {
    if (!_followScroll.hasClients) return;
    final pos = _followScroll.position;
    final step = math.max(280.0, pos.viewportDimension * 0.72);
    final target = (pos.pixels + direction * step).clamp(
      0.0,
      pos.maxScrollExtent,
    );
    _followScroll.animateTo(
      target,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  void _handleFollowWheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_followScroll.hasClients) return;
    if (event.scrollDelta.dx != 0 || event.scrollDelta.dy == 0) return;
    final pos = _followScroll.position;
    final target = (pos.pixels + event.scrollDelta.dy).clamp(
      0.0,
      pos.maxScrollExtent,
    );
    if ((target - pos.pixels).abs() < 0.5) return;
    _followScroll.jumpTo(target);
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _followScroll.removeListener(_syncFollowArrows);
    _followScroll.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final account = ref.read(accountProvider).asData?.value;
    await Future.wait([
      ref.read(bangumiShelfProvider.notifier).refresh(),
      if (account != null) ref.read(bangumiFollowProvider.notifier).refresh(),
    ]);
  }

  void _retryNetworkAndShelf() {
    ref.invalidate(biliClientProvider);
    ref.invalidate(networkProvider);
    ref.invalidate(homeServiceProvider);
    ref.invalidate(bangumiShelfProvider);
  }

  void _retryNetworkAndFollow() {
    ref.invalidate(biliClientProvider);
    ref.invalidate(networkProvider);
    ref.invalidate(homeServiceProvider);
    ref.invalidate(bangumiFollowProvider);
  }

  void _open(String url) {
    if (url.isEmpty) return;
    if (openPgcFromUrl(context, url)) return;
    context.push(
      Uri(path: '/bangumi', queryParameters: {'url': url}).toString(),
    );
  }

  void _openAllFollowed(Account account) {
    context.go(
      Uri(
        path: '/profile',
        queryParameters: {'mid': '${account.mid}', 'tab': '3'},
      ).toString(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final account = ref.watch(accountProvider).asData?.value;
    final follow = ref.watch(bangumiFollowProvider);
    final shelf = ref.watch(bangumiShelfProvider);
    if (shelf.hasError && !shelf.hasValue) {
      return Center(
        child: ContentState(
          icon: Icons.cloud_off_rounded,
          title: '番剧加载失败',
          description: '无法获取番剧内容，请检查网络后重试。',
          action: TextButton.icon(
            onPressed: _retryNetworkAndShelf,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('重试'),
          ),
        ),
      );
    }
    final shelfData = shelf.asData?.value;
    final schedule = shelfData?.schedule ?? BangumiSchedule.all;
    final filter = shelfData?.filter ?? BangumiFilter.all;
    final followCount = follow.asData?.value.items.length ?? 0;
    final showFollowArrows =
        account != null &&
        followCount > 0 &&
        (_canFollowBack || _canFollowForward);
    final shelfTitle = schedule == BangumiSchedule.all
        ? '热播番剧'
        : '新番时间表 · ${schedule.label}';

    final content = RefreshIndicator(
      onRefresh: _refresh,
      child: CustomScrollView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 6, 24, 8),
              child: Row(
                children: [
                  Expanded(
                    child: _SectionTitle(
                      title: '正在追番',
                      trailing: followCount > 0 ? '$followCount 部' : null,
                    ),
                  ),
                  if (showFollowArrows) ...[
                    _RailArrowButton(
                      icon: Icons.chevron_left_rounded,
                      tooltip: '向左翻看',
                      enabled: _canFollowBack,
                      onTap: () => _scrollFollowRail(-1),
                    ),
                    const SizedBox(width: 4),
                    _RailArrowButton(
                      icon: Icons.chevron_right_rounded,
                      tooltip: '向右翻看',
                      enabled: _canFollowForward,
                      onTap: () => _scrollFollowRail(1),
                    ),
                    const SizedBox(width: 6),
                  ],
                  if (account != null && followCount > 0)
                    _ViewAllLink(
                      key: const Key('bangumi-follow-view-all'),
                      onTap: () => _openAllFollowed(account),
                    ),
                ],
              ),
            ),
          ),
          _followSliver(context, account, follow),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 22, 24, 12),
              child: Row(
                children: [
                  Flexible(
                    child: _SectionTitle(title: shelfTitle),
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    flex: 2,
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            color: dark
                                ? Colors.black.withValues(alpha: 0.22)
                                : cs.surfaceContainerHigh,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: dark
                                  ? Colors.white.withValues(alpha: 0.06)
                                  : Colors.black.withValues(alpha: 0.05),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final value in BangumiSchedule.values)
                                _ScheduleChip(
                                  key: Key('bangumi-schedule-${value.name}'),
                                  label: value.label,
                                  selected: schedule == value,
                                  onTap: () => ref
                                      .read(bangumiShelfProvider.notifier)
                                      .setSchedule(value),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: AnimatedSwitcher(
              duration: disableAnimations
                  ? Duration.zero
                  : const Duration(milliseconds: 200),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, anim) =>
                  FadeTransition(opacity: anim, child: child),
              child: KeyedSubtree(
                key: ValueKey('${schedule.name}-${filter.name}'),
                child: _shelfContent(context, shelf),
              ),
            ),
          ),
          if (shelfData != null && shelfData.items.isNotEmpty)
            SliverToBoxAdapter(
              child: _ShelfFooter(
                loadingMore: shelfData.loadingMore,
                hasMore: shelfData.hasMore,
                showEndLabel:
                    schedule == BangumiSchedule.all &&
                    shelfData.items.length >= 12,
              ),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 28)),
        ],
      ),
    );
    return DelayedSkeletonSwitcher(
      loading: shelf.isLoading && !shelf.hasValue,
      skeleton: const HomeBangumiSkeleton(),
      child: content,
    );
  }

  Widget _followSliver(
    BuildContext context,
    Account? account,
    AsyncValue<PagedState<FollowedBangumi>> follow,
  ) {
    if (account == null) {
      return SliverToBoxAdapter(
        child: _LoginPrompt(onTap: () => context.go('/vip')),
      );
    }
    return follow.when(
      loading: () => const SliverToBoxAdapter(
        child: DelayedSkeletonSwitcher(
          loading: true,
          skeleton: BangumiFollowSkeletonGrid(),
          child: SizedBox.shrink(),
        ),
      ),
      error: (error, _) => SliverToBoxAdapter(
        child: _InlineError(
          message: '追番列表加载失败',
          onRetry: _retryNetworkAndFollow,
        ),
      ),
      data: (state) {
        if (state.items.isEmpty) {
          return const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(24, 4, 24, 6),
              child: Text(
                '还没有追番，在下方时间表发现新作品。',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ),
          );
        }
        return SliverToBoxAdapter(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth.isFinite
                  ? constraints.maxWidth
                  : 1120.0;
              final cardWidth = math.min(268.0, math.max(220.0, width - 72));
              return NotificationListener<ScrollMetricsNotification>(
                onNotification: (_) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) _syncFollowArrows();
                  });
                  return false;
                },
                child: Listener(
                  onPointerSignal: _handleFollowWheel,
                  child: SizedBox(
                    key: const Key('bangumi-follow-rail'),
                    height: 92,
                    child: ListView.separated(
                      controller: _followScroll,
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(24, 2, 24, 2),
                      itemCount: state.items.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 12),
                      itemBuilder: (context, index) => SizedBox(
                        width: cardWidth,
                        child: StaggeredRevealItem(
                          index: math.min(index, 6),
                          child: BangumiFollowCard(
                            item: state.items[index],
                            onTap: () => _open(state.items[index].url),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _shelfContent(
    BuildContext context,
    AsyncValue<BangumiShelfState> shelf,
  ) {
    return shelf.when(
      loading: () => const DelayedSkeletonSwitcher(
        loading: true,
        skeleton: BangumiSkeletonGrid(),
        child: SizedBox.shrink(),
      ),
      error: (error, _) => _InlineError(
        message: '番剧内容加载失败',
        onRetry: _retryNetworkAndShelf,
      ),
      data: (state) {
        if (state.items.isEmpty) {
          return const Padding(
            padding: EdgeInsets.fromLTRB(24, 32, 24, 32),
            child: Center(
              child: Text(
                '当前筛选下暂无番剧更新。',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ),
          );
        }
        return LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth.isFinite
                ? constraints.maxWidth
                : 1120.0;
            final columns = width >= 960
                ? 6
                : width >= 720
                ? 4
                : width >= 500
                ? 3
                : 2;
            final cellWidth = (width - 48 - (columns - 1) * 14) / columns;
            final hasPlay = state.items.any((e) => e.playText.isNotEmpty);
            final extraHeight = hasPlay ? 46.0 : 34.0;
            return GridView.builder(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 8),
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: state.items.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                crossAxisSpacing: 14,
                mainAxisSpacing: 18,
                mainAxisExtent: cellWidth * 4 / 3 + extraHeight,
              ),
              itemBuilder: (context, index) {
                final item = state.items[index];
                return StaggeredRevealItem(
                  index: index,
                  child: BangumiPosterCard(
                    item: item,
                    onTap: () => _open(item.url),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, this.trailing});

  final String title;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: cs.onSurface,
              fontSize: 15,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: 8),
          Text(
            trailing!,
            style: TextStyle(
              color: cs.onSurfaceVariant,
              fontSize: 11.5,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ],
    );
  }
}

class _RailArrowButton extends StatelessWidget {
  const _RailArrowButton({
    required this.icon,
    required this.tooltip,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: enabled ? onTap : null,
        child: Container(
          width: 26,
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: dark
                ? Colors.white.withValues(alpha: enabled ? 0.06 : 0.025)
                : cs.surfaceContainerHigh.withValues(alpha: enabled ? 1 : 0.5),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(
            icon,
            size: 16,
            color: cs.onSurfaceVariant.withValues(alpha: enabled ? 0.92 : 0.35),
          ),
        ),
      ),
    );
  }
}

class _ViewAllLink extends StatefulWidget {
  const _ViewAllLink({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  State<_ViewAllLink> createState() => _ViewAllLinkState();
}

class _ViewAllLinkState extends State<_ViewAllLink> {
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
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '查看全部',
                style: TextStyle(
                  color: _hover ? cs.primary : cs.onSurfaceVariant,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                Icons.chevron_right_rounded,
                size: 15,
                color: _hover ? cs.primary : cs.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ScheduleChip extends StatelessWidget {
  const _ScheduleChip({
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
    final dark = Theme.of(context).brightness == Brightness.dark;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: kCurveSpring,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: selected
                ? (dark
                      ? cs.primary.withValues(alpha: 0.22)
                      : cs.primaryContainer)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? cs.primary : cs.onSurfaceVariant,
              fontSize: 11.5,
              fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
            ),
          ),
        ),
      ),
    );
  }
}

class _ShelfFooter extends StatelessWidget {
  const _ShelfFooter({
    required this.loadingMore,
    required this.hasMore,
    required this.showEndLabel,
  });

  final bool loadingMore;
  final bool hasMore;
  final bool showEndLabel;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (loadingMore) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Center(child: PiliLoader.micro(size: 18)),
      );
    }
    if (!hasMore && showEndLabel) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Center(
          child: Text(
            '已展示全部',
            style: TextStyle(
              color: cs.onSurfaceVariant.withValues(alpha: 0.65),
              fontSize: 11.5,
            ),
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }
}

class _LoginPrompt extends StatelessWidget {
  const _LoginPrompt({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 2, 24, 4),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: dark
              ? Colors.white.withValues(alpha: 0.04)
              : cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: dark
                ? Colors.white.withValues(alpha: 0.07)
                : cs.outlineVariant.withValues(alpha: 0.45),
          ),
        ),
        child: Row(
          children: [
            Icon(Icons.bookmark_border_rounded, color: cs.primary, size: 19),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '登录后查看你的追番进度',
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
              ),
            ),
            TextButton(onPressed: onTap, child: const Text('去登录')),
          ],
        ),
      ),
    );
  }
}

class _InlineError extends StatelessWidget {
  const _InlineError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
      child: Row(
        children: [
          Icon(Icons.cloud_off_rounded, size: 18, color: cs.error),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
            ),
          ),
          TextButton(onPressed: onRetry, child: const Text('重试')),
        ],
      ),
    );
  }
}
