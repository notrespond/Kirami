import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/widgets/pili_loader.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/content/content_text.dart';
import '../../../features/anime/pgc_navigation.dart';
import '../../../models/history_entry.dart';
import '../../../providers/account_provider.dart';
import '../../../providers/history_provider.dart';
import '../../widgets/bili_network_image.dart';
import '../../widgets/bili_text_field.dart';
import 'package:bilipure/core/widgets/pili_toast.dart';
import '../../widgets/content_state.dart';

class HistoryPage extends ConsumerStatefulWidget {
  const HistoryPage({super.key});

  @override
  ConsumerState<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends ConsumerState<HistoryPage> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  String _query = '';
  Timer? _readyTimer;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    // Give the navigation pill/icon 120ms of uninterrupted animation before
    // kicking off the local history read and first list layout.
    _readyTimer = Timer(const Duration(milliseconds: 120), () {
      if (mounted) setState(() => _ready = true);
    });
  }

  @override
  void dispose() {
    _readyTimer?.cancel();
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients || _query.trim().isNotEmpty) return;
    final syncState = ref.read(historySyncStateProvider);
    if (!syncState.hasMore || syncState.loadingMore || syncState.syncing) {
      return;
    }
    final position = _scroll.position;
    if (position.pixels >= position.maxScrollExtent - 240) {
      unawaited(
        ref.read(historyProvider.notifier).loadMore().catchError((Object _) {}),
      );
    }
  }

  Future<void> _syncNow() async {
    try {
      await ref.read(historyProvider.notifier).refresh();
    } catch (error) {
      if (!mounted) return;
      _toast('同步失败：$error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = _ready
        ? ref.watch(historyProvider)
        : const AsyncLoading<List<HistoryEntry>>();
    if (_ready) ref.watch(historyCloudSyncProvider);
    final account = _ready ? ref.watch(accountProvider).asData?.value : null;
    final syncState = _ready
        ? ref.watch(historySyncStateProvider)
        : const HistorySyncState();
    final all = async.asData?.value ?? const <HistoryEntry>[];
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final query = _query.trim().toLowerCase();
    final items = query.isEmpty
        ? all
        : [
            for (final item in all)
              if (item.title.toLowerCase().contains(query) ||
                  item.ownerName.toLowerCase().contains(query) ||
                  item.bvid.toLowerCase().contains(query) ||
                  item.partTitle.toLowerCase().contains(query))
                item,
          ];
    final showFooter =
        query.isEmpty && (syncState.loadingMore || syncState.hasMore);
    return RepaintBoundary(
      child: ContentPage(
        key: const Key('history-page'),
        title: '观看历史',
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: narrow ? 108 : 210,
              child: BiliTextField(
                fieldKey: const Key('history-search'),
                controller: _search,
                hintText: '搜索标题、UP 主或 BV 号',
                height: 32,
                fontSize: 11,
                borderRadius: BorderRadius.circular(8),
                fillColor: Theme.of(context).colorScheme.surfaceContainerHigh,
                showBorder: false,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                onChanged: (value) => setState(() => _query = value),
                prefix: Icon(
                  Icons.search_rounded,
                  size: 15,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            if (account != null) ...[
              const SizedBox(width: 8),
              IconButton(
                key: const Key('history-sync'),
                tooltip: syncState.syncing ? '正在同步云端历史' : '同步云端历史',
                onPressed: syncState.syncing ? null : _syncNow,
                icon: _SpinningSyncIcon(syncing: syncState.syncing),
              ),
            ],
            const SizedBox(width: 8),
            OutlinedButton.icon(
              key: const Key('history-clear'),
              onPressed: all.isEmpty ? null : _clear,
              icon: const Icon(Icons.delete_sweep_outlined, size: 16),
              label: Text(narrow ? '清空' : '清空历史'),
            ),
          ],
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: async.when(
              loading: () => const Center(child: PiliLoader.page()),
              error: (error, _) => ContentState(
                icon: Icons.history_rounded,
                title: '历史加载失败',
                description: '$error',
                action: TextButton.icon(
                  onPressed: () => ref.invalidate(historyProvider),
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('重试'),
                ),
              ),
              data: (_) {
                if (items.isEmpty) {
                  return ContentState(
                    icon: Icons.history_rounded,
                    title: query.isEmpty ? '暂无观看历史' : '没有匹配的历史',
                    description: query.isEmpty
                        ? (account != null
                              ? '打开视频或番剧播放后会自动记录，也可点击右上角同步云端历史。'
                              : '打开视频播放后，会自动记录观看进度。')
                        : '尝试更换标题、UP 主或 BV 号。',
                  );
                }
                return ListView.builder(
                  key: const Key('history-list'),
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 48),
                  itemCount: items.length + (showFooter ? 1 : 0),
                  itemBuilder: (context, index) {
                    if (index >= items.length) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Center(
                          child: syncState.loadingMore
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: PiliLoader.micro(),
                                )
                              : TextButton.icon(
                                  key: const Key('history-load-more'),
                                  onPressed: () => unawaited(
                                    ref
                                        .read(historyProvider.notifier)
                                        .loadMore()
                                        .catchError((Object e) {
                                          if (mounted) _toast('加载失败：$e');
                                        }),
                                  ),
                                  icon: const Icon(
                                    Icons.expand_more_rounded,
                                    size: 18,
                                  ),
                                  label: const Text('加载更多云端历史'),
                                ),
                        ),
                      );
                    }
                    final item = items[index];
                    final resume = resumeSeconds(
                      item.position,
                      item.duration,
                      completed: item.completed,
                    );
                    return _HistoryRow(
                      item: item,
                      onOpen: item.kind == 'pgc' && item.seasonId > 0
                          ? () => openPgcPlayer(
                              context,
                              seasonId: item.seasonId,
                              epId: item.epId,
                              title: item.title,
                              coverUrl: item.coverUrl,
                              startPositionMs: item.completed
                                  ? 0
                                  : item.position.inMilliseconds,
                            )
                          : () => context.go(
                              '/player?bvid=${item.bvid}'
                              '${item.cid > 0 ? '&cid=${item.cid}' : ''}'
                              '${resume != null ? '&t=$resume' : ''}',
                            ),
                      onDelete: () => _remove(item.historyKey),
                    );
                  },
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _clear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清空观看历史'),
        content: const Text('将删除本地保存的全部观看记录（不会删除 B 站账号云端记录），此操作不可撤销。'),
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
    if (confirmed != true || !mounted) return;
    try {
      await ref.read(historyProvider.notifier).clear();
    } catch (error) {
      if (!mounted) return;
      _toast('清空失败：$error');
    }
  }

  Future<void> _remove(String key) async {
    try {
      await ref.read(historyProvider.notifier).remove(key);
    } catch (error) {
      if (!mounted) return;
      _toast('删除失败：$error');
    }
  }

  void _toast(String message) {
    PiliToast.show(context, message);
  }
}

class _SpinningSyncIcon extends StatefulWidget {
  const _SpinningSyncIcon({required this.syncing});

  final bool syncing;

  @override
  State<_SpinningSyncIcon> createState() => _SpinningSyncIconState();
}

class _SpinningSyncIconState extends State<_SpinningSyncIcon>
    with SingleTickerProviderStateMixin {
  static const _period = Duration(milliseconds: 900);
  late final AnimationController _controller;
  late final Animation<double> _turns;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: _period);
    // Icons.sync_rounded arrows curve counter-clockwise, so negative turns
    // rotate naturally in the direction of the arrows.
    _turns = Tween<double>(begin: 0, end: -1).animate(_controller);
    if (widget.syncing) _controller.repeat();
  }

  @override
  void didUpdateWidget(covariant _SpinningSyncIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.syncing == widget.syncing) return;
    if (widget.syncing) {
      _controller.repeat();
      return;
    }
    final remaining = (1 - _controller.value) * _period.inMilliseconds;
    final milliseconds = remaining.round().clamp(140, _period.inMilliseconds);
    _controller
        .animateTo(
          1,
          duration: Duration(milliseconds: milliseconds),
          curve: Curves.easeOutCubic,
        )
        .whenCompleteOrCancel(() {
          if (mounted && !widget.syncing) _controller.value = 0;
        });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return RotationTransition(
      turns: _turns,
      child: Icon(
        Icons.sync_rounded,
        size: 18,
        color: widget.syncing ? cs.primary : null,
      ),
    );
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({
    required this.item,
    required this.onOpen,
    required this.onDelete,
  });

  final HistoryEntry item;
  final VoidCallback onOpen;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final timeLabel = item.completed
        ? '已看完 · ${formatSeconds(item.duration.inSeconds)}'
        : '看到 ${formatSeconds(item.position.inSeconds)} / ${formatSeconds(item.duration.inSeconds)}';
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
                  width: 176,
                  height: 99,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: BiliNetworkImage(
                          url: item.coverUrl,
                          memCacheWidth: 320,
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: 3,
                        child: ClipRRect(
                          borderRadius: const BorderRadius.vertical(
                            bottom: Radius.circular(8),
                          ),
                          child: LinearProgressIndicator(
                            value: item.completed ? 1 : item.progress,
                            minHeight: 3,
                            backgroundColor: Colors.black26,
                            color: cs.primary,
                          ),
                        ),
                      ),
                      Positioned(
                        right: 6,
                        bottom: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.72),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            timeLabel,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 9.5,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            height: 18,
                            padding: const EdgeInsets.symmetric(horizontal: 5),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: cs.primary.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              item.qualityLabel.isEmpty
                                  ? '视频'
                                  : item.qualityLabel,
                              style: TextStyle(
                                color: cs.primary,
                                fontSize: 9,
                                height: 1,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              [
                                if (item.bvid.isNotEmpty)
                                  item.bvid
                                else if (item.epId > 0)
                                  'ep${item.epId}'
                                else if (item.seasonId > 0)
                                  'ss${item.seasonId}',
                                if (item.partTitle.isNotEmpty) item.partTitle,
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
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
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: item.ownerMid > 0
                                  ? () => context.go(
                                      Uri(
                                        path: '/profile',
                                        queryParameters: {
                                          'mid': '${item.ownerMid}',
                                          if (item.ownerName.isNotEmpty)
                                            'name': item.ownerName,
                                        },
                                      ).toString(),
                                    )
                                  : null,
                              child: Text(
                                item.ownerName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: cs.onSurfaceVariant,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                          ),
                          Text(
                            formatRelativeTime(item.updatedAt),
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
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  key: const Key('history-delete'),
                  tooltip: '删除记录',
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
