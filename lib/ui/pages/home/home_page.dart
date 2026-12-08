import 'package:flutter/material.dart';

import '../../../core/widgets/pili_loader.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/content/content_text.dart';
import '../../../core/network/api_exception.dart';
import '../../../models/home_channel.dart';
import '../../../models/player_route_preview.dart';
import '../../../models/video_summary.dart';
import '../../../providers/app_providers.dart';
import '../../../providers/home_channel_providers.dart';
import '../../widgets/skeleton/bili_skeleton_templates.dart';
import '../../widgets/skeleton/delayed_skeleton_switcher.dart';
import '../../widgets/skeleton/staggered_reveal_item.dart';
import '../../widgets/bili_network_image.dart';
import '../../widgets/bili_video_card.dart';
import '../../widgets/bili_video_sliver_grid.dart';
import '../../widgets/content_state.dart';
import 'bangumi_channel_view.dart';
import 'home_channel_bar.dart';

class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  void _onScroll() {
    if (!_scroll.hasClients || _scroll.position.extentAfter > 600) return;
    final channel = ref.read(homeChannelProvider);
    if (channel == HomeChannel.bangumi) return;
    ref.read(homeChannelFeedProvider(channel).notifier).loadMore();
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _openVideo(VideoSummary item, {int? cid}) {
    final bvid = item.bvid;
    if (bvid.isEmpty) return;
    final uri = Uri(
      path: '/player',
      queryParameters: {
        'bvid': bvid,
        if (cid != null && cid > 0) 'cid': '$cid',
      },
    );
    context.go(
      uri.toString(),
      extra: PlayerRoutePreview.fromSummary(item, cid: cid),
    );
  }

  void _selectChannel(HomeChannel value) {
    ref.read(homeChannelProvider.notifier).select(value);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final channel = ref.watch(homeChannelProvider);
    final isBangumi = channel == HomeChannel.bangumi;
    final feed = isBangumi ? null : ref.watch(homeChannelFeedProvider(channel));
    final shelf = isBangumi ? ref.watch(bangumiShelfProvider) : null;
    final sort = feed?.asData?.value.sort ?? RegionSort.popular;
    final bangumiFilter = shelf?.asData?.value.filter ?? BangumiFilter.all;
    final refreshing = isBangumi
        ? shelf?.asData?.value.refreshing ?? false
        : feed?.asData?.value.refreshing ?? false;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 18, 24, 12),
          child: HomeChannelBar(
            channel: channel,
            sort: sort,
            bangumiFilter: bangumiFilter,
            refreshing: refreshing,
            onSelectChannel: _selectChannel,
            onSort: (value) => ref
                .read(homeChannelFeedProvider(channel).notifier)
                .setSort(value),
            onBangumiFilter: (value) =>
                ref.read(bangumiShelfProvider.notifier).setFilter(value),
            onRefresh: () {
              if (isBangumi) {
                ref.read(bangumiShelfProvider.notifier).refresh();
              } else {
                ref.read(homeChannelFeedProvider(channel).notifier).refresh();
              }
            },
          ),
        ),
        Expanded(
          child: isBangumi
              ? const BangumiChannelView()
              : _videoFeedBody(feed!, channel),
        ),
      ],
    );
  }

  Widget _videoFeedBody(
    AsyncValue<HomeChannelFeedState> feed,
    HomeChannel channel,
  ) {
    // The 150ms gate keeps fast responses from flashing a skeleton; existing
    // items stay visible while 换一换/refresh is in flight.
    return DelayedSkeletonSwitcher(
      loading: feed.isLoading && !feed.hasValue,
      skeleton: const HomeVideoSkeletonGrid(),
      child: _videoFeedContent(feed, channel),
    );
  }

  Widget _videoFeedContent(
    AsyncValue<HomeChannelFeedState> feed,
    HomeChannel channel,
  ) {
    if (feed.hasError && !feed.hasValue) {
      return _ChannelErrorView(
        channel: channel,
        error: feed.error,
        onRetry: () {
          // Recover a failed startup network initialization as well as the
          // channel feed; ProviderScope disables automatic provider retries.
          ref.invalidate(biliClientProvider);
          ref.invalidate(networkProvider);
          ref.invalidate(homeServiceProvider);
          ref.invalidate(homeChannelFeedProvider(channel));
        },
      );
    }
    final state = feed.value;
    if (state == null) return const SizedBox.shrink();
    BiliNetworkImage.prefetchCovers(
      state.items.map((item) => item.coverUrl),
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
    );
    if (state.items.isEmpty && !state.refreshing) {
      return Center(
        child: ContentState(
          icon: Icons.video_library_outlined,
          title: '${channel.label}暂无内容',
          description: '当前频道没有可展示的视频，稍后再试。',
          action: TextButton.icon(
            onPressed: () =>
                ref.read(homeChannelFeedProvider(channel).notifier).refresh(),
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('刷新'),
          ),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: () =>
          ref.read(homeChannelFeedProvider(channel).notifier).refresh(),
      child: CustomScrollView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          BiliVideoSliverGrid(
            itemCount: state.items.length,
            itemBuilder: (context, index) {
              final item = state.items[index];
              return StaggeredRevealItem(
                key: ValueKey('video-${item.bvid}'),
                index: index,
                child: BiliVideoCard(
                  video: _videoData(item, channel),
                  onTap: () => _openVideo(item, cid: item.cid),
                  enablePreview: true,
                ),
              );
            },
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
            crossAxisSpacing: 20,
            mainAxisSpacing: 24,
          ),
          SliverToBoxAdapter(
            child: _Footer(
              loading: state.loadingMore || state.refreshing,
              error: state.error,
              hasMore: state.hasMore,
              onRetry: () => ref
                  .read(homeChannelFeedProvider(channel).notifier)
                  .loadMore(),
            ),
          ),
        ],
      ),
    );
  }

  BiliVideoItemData _videoData(VideoSummary item, HomeChannel channel) {
    return BiliVideoItemData(
      id: item.bvid,
      bvid: item.bvid,
      aid: item.aid,
      cid: item.cid,
      ownerMid: item.ownerMid,
      title: item.title,
      upName: item.ownerName,
      viewsText: formatCount(item.viewCount),
      danmakuText: formatCount(item.danmakuCount),
      publishedText: formatRelativeTime(item.publishedAt),
      duration: item.durationText,
      badge: item.typeName ?? channel.label,
      category: item.typeName ?? channel.label,
      coverUrl: item.coverUrl,
      avatarUrl: item.ownerAvatarUrl,
    );
  }
}

class _ChannelErrorView extends StatelessWidget {
  const _ChannelErrorView({
    required this.channel,
    required this.error,
    required this.onRetry,
  });

  final HomeChannel channel;
  final Object? error;
  final VoidCallback onRetry;

  String get _reason => switch (error) {
    final BiliApiException e when e.message.isNotEmpty => e.message,
    _ => '请检查网络连接后重试。',
  };

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ContentState(
        icon: Icons.cloud_off_rounded,
        title: '${channel.label}加载失败',
        description: _reason,
        action: TextButton.icon(
          onPressed: onRetry,
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: const Text('重试'),
        ),
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer({
    required this.loading,
    required this.error,
    required this.hasMore,
    required this.onRetry,
  });

  final bool loading;
  final String? error;
  final bool hasMore;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    if (loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(
          child: SizedBox(width: 22, height: 22, child: PiliLoader.micro()),
        ),
      );
    }
    if (error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(error!, style: style),
            TextButton(onPressed: onRetry, child: const Text('重试')),
          ],
        ),
      );
    }
    if (!hasMore) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Center(child: Text('没有更多内容了', style: style)),
      );
    }
    return const SizedBox(height: 24);
  }
}
