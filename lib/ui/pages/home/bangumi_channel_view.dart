import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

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

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  void _onScroll() {
    if (!_scroll.hasClients || _scroll.position.extentAfter > 600) return;
    ref.read(bangumiFollowProvider.notifier).loadMore();
    ref.read(bangumiShelfProvider.notifier).loadMore();
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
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

  @override
  Widget build(BuildContext context) {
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
    final schedule = shelf.asData?.value.schedule ?? BangumiSchedule.all;
    final content = RefreshIndicator(
      onRefresh: _refresh,
      child: CustomScrollView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 10),
              child: _SectionTitle(
                title: '正在追番',
                trailing: follow.asData?.value.items.isEmpty == false
                    ? '${follow.asData!.value.items.length} 部'
                    : null,
              ),
            ),
          ),
          _followSliver(context, account, follow),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 22, 24, 10),
              child: Row(
                children: [
                  const Expanded(child: _SectionTitle(title: '热播与新番时间表')),
                  const SizedBox(width: 12),
                  Flexible(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final value in BangumiSchedule.values) ...[
                            _ScheduleChip(
                              key: Key('bangumi-schedule-${value.name}'),
                              label: value.label,
                              selected: schedule == value,
                              onTap: () => ref
                                  .read(bangumiShelfProvider.notifier)
                                  .setSchedule(value),
                            ),
                            const SizedBox(width: 4),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          _shelfSliver(context, shelf),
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
              padding: EdgeInsets.fromLTRB(24, 6, 24, 6),
              child: Text(
                '还没有追番，去番剧频道发现新作品。',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ),
          );
        }
        return SliverLayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.crossAxisExtent;
            final columns = width >= 900
                ? 3
                : width >= 620
                ? 2
                : 1;
            return SliverPadding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 6),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 10,
                  mainAxisExtent: 104,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, index) => StaggeredRevealItem(
                    index: index,
                    child: BangumiFollowCard(
                      item: state.items[index],
                      onTap: () => _open(state.items[index].url),
                    ),
                  ),
                  childCount: state.items.length,
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _shelfSliver(
    BuildContext context,
    AsyncValue<BangumiShelfState> shelf,
  ) {
    return shelf.when(
      loading: () => const SliverToBoxAdapter(
        child: DelayedSkeletonSwitcher(
          loading: true,
          skeleton: BangumiSkeletonGrid(),
          child: SizedBox.shrink(),
        ),
      ),
      error: (error, _) => SliverToBoxAdapter(
        child: _InlineError(
          message: '番剧内容加载失败',
          onRetry: _retryNetworkAndShelf,
        ),
      ),
      data: (state) {
        if (state.items.isEmpty) {
          return const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(24, 30, 24, 30),
              child: Center(
                child: Text(
                  '当前筛选下暂无番剧更新。',
                  style: TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ),
            ),
          );
        }
        return SliverLayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.crossAxisExtent;
            final columns = width >= 960
                ? 6
                : width >= 720
                ? 4
                : width >= 500
                ? 3
                : 2;
            final cellWidth = (width - 48 - (columns - 1) * 14) / columns;
            return SliverPadding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 8),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  crossAxisSpacing: 14,
                  mainAxisSpacing: 18,
                  mainAxisExtent: cellWidth * 4 / 3 + 46,
                ),
                delegate: SliverChildBuilderDelegate((context, index) {
                  final item = state.items[index];
                  return StaggeredRevealItem(
                    index: index,
                    child: BangumiPosterCard(
                      item: item,
                      onTap: () => _open(item.url),
                    ),
                  );
                }, childCount: state.items.length),
              ),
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
      children: [
        Text(
          title,
          style: TextStyle(
            color: cs.onSurface,
            fontSize: 15,
            fontWeight: FontWeight.w500,
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: 8),
          Text(
            trailing!,
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 11),
          ),
        ],
      ],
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
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: kCurveSpring,
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: selected
              ? cs.primary.withValues(alpha: 0.14)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? cs.primary : cs.onSurfaceVariant,
            fontSize: 10.5,
            fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}

class _LoginPrompt extends StatelessWidget {
  const _LoginPrompt({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 2, 24, 4),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: cs.surfaceContainer,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.45)),
        ),
        child: Row(
          children: [
            Icon(Icons.bookmark_border_rounded, color: cs.primary, size: 20),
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
