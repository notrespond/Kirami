import 'package:flutter/material.dart';

import '../../core/widgets/pili_loader.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/content_providers.dart';
import 'bili_video_sliver_grid.dart';
import 'content_state.dart';
import 'skeleton/bili_loading_transition.dart';
import 'skeleton/staggered_reveal_item.dart';

class PagedGrid<T> extends StatefulWidget {
  const PagedGrid({
    super.key,
    required this.async,
    required this.onLoadMore,
    required this.onRetry,
    required this.itemBuilder,
    required this.emptyTitle,
    this.skeleton,
    this.emptyDescription,
  });

  final AsyncValue<PagedState<T>> async;
  final Future<void> Function() onLoadMore;
  final VoidCallback onRetry;
  final Widget Function(BuildContext context, T item) itemBuilder;
  final String emptyTitle;
  final Widget? skeleton;
  final String? emptyDescription;

  @override
  State<PagedGrid<T>> createState() => _PagedGridState<T>();
}

class _PagedGridState<T> extends State<PagedGrid<T>> {
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.extentAfter > 600) return;
    widget.onLoadMore();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BiliLoadingTransition(
      loading: widget.async.isLoading && !widget.async.hasValue,
      skeleton:
          widget.skeleton ?? const Center(child: PiliLoader.page(size: 36)),
      child: widget.async.when(
        loading: () => const SizedBox.shrink(),
        error: (error, _) => ContentState(
          icon: Icons.cloud_off_rounded,
          title: '搜索失败',
          description: '无法获取搜索结果，请检查网络后重试。',
          action: TextButton.icon(
            onPressed: widget.onRetry,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('重试'),
          ),
        ),
        data: (state) {
          if (state.items.isEmpty) {
            return ContentState(
              icon: Icons.search_off_rounded,
              title: widget.emptyTitle,
              description: widget.emptyDescription,
            );
          }
          return CustomScrollView(
            controller: _scroll,
            slivers: [
              BiliVideoSliverGrid(
                itemCount: state.items.length,
                itemBuilder: (context, index) => StaggeredRevealItem(
                  index: index,
                  child: widget.itemBuilder(context, state.items[index]),
                ),
              ),
              SliverToBoxAdapter(
                child: _SearchFooter(
                  loading: state.loadingMore,
                  error: state.error,
                  hasMore: state.hasMore,
                  onRetry: widget.onLoadMore,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SearchFooter extends StatelessWidget {
  const _SearchFooter({
    required this.loading,
    required this.error,
    required this.hasMore,
    required this.onRetry,
  });

  final bool loading;
  final String? error;
  final bool hasMore;
  final Future<void> Function() onRetry;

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
            TextButton(onPressed: () => onRetry(), child: const Text('重试')),
          ],
        ),
      );
    }
    if (!hasMore) return const SizedBox(height: 24);
    return const SizedBox(height: 24);
  }
}
