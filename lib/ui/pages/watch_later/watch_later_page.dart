import 'package:flutter/material.dart';

import '../../../core/widgets/pili_loader.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/content/content_text.dart';
import '../../../models/watch_later_item.dart';
import '../../../providers/account_provider.dart';
import '../../../providers/watch_later_provider.dart';
import '../../widgets/bili_network_image.dart';
import 'package:bilipure/core/widgets/pili_toast.dart';
import '../../widgets/content_state.dart';

class WatchLaterPage extends ConsumerWidget {
  const WatchLaterPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(accountProvider).asData?.value;
    final async = ref.watch(watchLaterProvider);
    final items = async.asData?.value ?? const <WatchLaterItem>[];
    Future<void> playAll() async {
      final first = ref.read(watchLaterQueueProvider.notifier).start(items);
      if (first == null) return;
      context.go('/player?bvid=$first&playlist=watchlater');
    }

    Future<void> clear() async {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('清空稍后再看'),
          content: const Text('将从账号中移除全部稍后再看视频，此操作不可撤销。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('清空'),
            ),
          ],
        ),
      );
      if (confirmed != true || !context.mounted) return;
      try {
        await ref.read(watchLaterProvider.notifier).clear();
        if (!context.mounted) return;
        PiliToast.show(context, '稍后再看已清空');
      } catch (error) {
        if (!context.mounted) return;
        PiliToast.show(context, '清空失败：$error');
      }
    }

    if (account == null) {
      return const ContentState(
        icon: Icons.watch_later_outlined,
        title: '登录后使用稍后再看',
        description: '稍后再看保存在 B 站账号中，登录后可跨设备同步。',
      );
    }
    return ContentPage(
      key: const Key('watch-later-page'),
      title: '稍后再看',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          FilledButton.icon(
            key: const Key('watch-later-play-all'),
            onPressed: items.isEmpty ? null : playAll,
            icon: const Icon(Icons.play_arrow_rounded, size: 17),
            label: const Text('全部连播'),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            key: const Key('watch-later-clear'),
            onPressed: items.isEmpty ? null : clear,
            icon: const Icon(Icons.delete_sweep_outlined, size: 16),
            label: const Text('清空列表'),
          ),
        ],
      ),
      child: async.when(
        loading: () => const Center(child: PiliLoader.page()),
        error: (error, _) => ContentState(
          icon: Icons.cloud_off_rounded,
          title: '稍后再看加载失败',
          description: '$error',
          action: TextButton.icon(
            onPressed: () => ref.invalidate(watchLaterProvider),
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('重试'),
          ),
        ),
        data: (items) {
          if (items.isEmpty) {
            return const ContentState(
              icon: Icons.watch_later_outlined,
              title: '稍后再看为空',
              description: '在视频卡片右上角点击时钟图标，即可加入稍后再看。',
            );
          }
          return ListView.builder(
            key: const Key('watch-later-list'),
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
            itemCount: items.length,
            itemBuilder: (context, index) {
              final item = items[index];
              final resume = resumeSeconds(item.progress, item.duration);
              return _WatchLaterRow(
                index: index + 1,
                item: item,
                onOpen: () => context.go(
                  '/player?bvid=${item.bvid}'
                  '${resume != null ? '&t=$resume' : ''}',
                ),
                onDelete: () => _remove(context, ref, item),
              );
            },
          );
        },
      ),
    );
  }

  Future<void> _remove(
    BuildContext context,
    WidgetRef ref,
    WatchLaterItem item,
  ) async {
    try {
      await ref.read(watchLaterProvider.notifier).remove(
        item.aid,
        bvid: item.bvid,
      );
      if (!context.mounted) return;
      PiliToast.show(context, '已移出稍后再看');
    } catch (error) {
      if (!context.mounted) return;
      PiliToast.show(context, '移除失败：$error');
    }
  }
}

class _WatchLaterRow extends StatelessWidget {
  const _WatchLaterRow({
    required this.index,
    required this.item,
    required this.onOpen,
    required this.onDelete,
  });

  final int index;
  final WatchLaterItem item;
  final VoidCallback onOpen;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onOpen,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                SizedBox(
                  width: 26,
                  child: Text(
                    '$index',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: cs.onSurfaceVariant,
                      fontSize: 12,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Stack(
                  children: [
                    SizedBox(
                      width: 168,
                      height: 94.5,
                      child: BiliNetworkImage(
                        url: item.coverUrl,
                        memCacheWidth: 480,
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    Positioned(
                      right: 5,
                      bottom: 5,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.7),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          formatSeconds(item.duration.inSeconds),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          _MetaPill(text: 'BV', color: cs.primary),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              item.bvid,
                              style: TextStyle(
                                color: cs.onSurfaceVariant,
                                fontSize: 10.5,
                                fontFamily: 'Consolas',
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                          Text(
                            '${formatCount(item.viewCount)} 播放',
                            style: TextStyle(
                              color: cs.onSurfaceVariant,
                              fontSize: 10.5,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        item.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: cs.onSurface,
                          fontSize: 13,
                          height: 1.35,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        item.ownerName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: cs.onSurfaceVariant,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  key: const Key('watch-later-delete'),
                  tooltip: '移出稍后再看',
                  onPressed: onDelete,
                  icon: const Icon(Icons.close_rounded, size: 18),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MetaPill extends StatelessWidget {
  const _MetaPill({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    height: 18,
    padding: const EdgeInsets.symmetric(horizontal: 5),
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(
      text,
      style: TextStyle(
        color: color,
        fontSize: 9,
        height: 1,
        fontWeight: FontWeight.w500,
      ),
    ),
  );
}
