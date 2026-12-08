import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/widgets/pili_context_menu.dart';
import '../../../../core/widgets/pili_loader.dart';
import '../../../../core/widgets/pili_popover_menu.dart';
import '../../../../core/widgets/pili_toast.dart';
import '../../../../models/message_models.dart';
import '../../../../providers/message_provider.dart';
import '../../../widgets/bili_motion.dart';
import '../../../widgets/bili_network_image.dart';
import '../../../widgets/content_state.dart';
import '../../../widgets/kirami_refresh_button.dart';
import '../../../widgets/kirami_segmented_pills.dart';
import 'message_link_opener.dart';

class MessageFeedList extends ConsumerStatefulWidget {
  const MessageFeedList({super.key, required this.category});

  final MessageCategory category;

  @override
  ConsumerState<MessageFeedList> createState() => _MessageFeedListState();
}

class _MessageFeedListState extends ConsumerState<MessageFeedList> {
  MessageReadFilter _filter = MessageReadFilter.all;

  @override
  void didUpdateWidget(covariant MessageFeedList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.category != widget.category) {
      _filter = MessageReadFilter.all;
    }
  }

  void _openVideo(String? bvid) {
    if (bvid == null || bvid.isEmpty) return;
    context.push('/player?bvid=${Uri.encodeQueryComponent(bvid)}');
  }

  void _openProfile(MessageUser user) {
    if (user.mid <= 0) return;
    context.push(
      '/profile?mid=${user.mid}'
      '&name=${Uri.encodeQueryComponent(user.name)}'
      '&face=${Uri.encodeQueryComponent(user.avatarUrl)}',
    );
  }

  Future<void> _openMessageUrl(String rawUrl, {String? title}) =>
      openMessageLink(context, rawUrl, title: title);

  @override
  Widget build(BuildContext context) {
    final asyncFeed = ref.watch(messageFeedProvider(widget.category));
    final loading =
        asyncFeed.isLoading || (asyncFeed.asData?.value.refreshing ?? false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _FeedHeaderBar(
          category: widget.category,
          filter: _filter,
          loading: loading,
          onFilterChanged: (next) => setState(() => _filter = next),
          onRefresh: () =>
              ref.read(messageFeedProvider(widget.category).notifier).refresh(),
        ),
        Expanded(
          child: asyncFeed.when(
            loading: () => const Center(child: _MessageLoadingSpinner()),
            error: (err, _) => ContentState(
              icon: Icons.cloud_off_rounded,
              title: '无法加载${widget.category.label}',
              description: err.toString(),
              action: FilledButton.tonal(
                onPressed: () => ref
                    .read(messageFeedProvider(widget.category).notifier)
                    .refresh(),
                child: const Text('重试'),
              ),
            ),
            data: (feed) {
              final visible = _filter == MessageReadFilter.all
                  ? feed.items
                  : [
                      for (final item in feed.items)
                        if (_isItemUnread(item)) item,
                    ];

              if (visible.isEmpty) {
                return ContentState(
                  icon: widget.category.icon,
                  title: _filter == MessageReadFilter.unreadOnly
                      ? '没有未读的${widget.category.label}'
                      : '暂无${widget.category.label}',
                  description: '当有新的互动或官方通知时，会同步展示在这里。',
                );
              }

              return ListView.separated(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                itemCount: visible.length + 1,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (context, index) {
                  if (index == visible.length) {
                    return _FeedFooter(
                      hasMore: feed.hasMore,
                      loadingMore: feed.loadingMore,
                      error: feed.loadMoreError,
                      onLoadMore: () => ref
                          .read(messageFeedProvider(widget.category).notifier)
                          .loadMore(),
                    );
                  }
                  final item = visible[index];
                  return switch (item) {
                    ReplyMessageItem reply => _ReplyCard(
                      item: reply,
                      onTapUser: () => _openProfile(reply.user),
                      onTapTarget: reply.bvid != null
                          ? () => _openVideo(reply.bvid)
                          : null,
                    ),
                    AtMessageItem at => _AtCard(
                      item: at,
                      onTapUser: () => _openProfile(at.user),
                      onTapTarget:
                          at.bvid != null ? () => _openVideo(at.bvid) : null,
                    ),
                    LikeMessageItem like => _LikeCard(
                      item: like,
                      onTapUser: like.users.isNotEmpty
                          ? () => _openProfile(like.users.first)
                          : null,
                      onTapTarget: like.bvid != null
                          ? () => _openVideo(like.bvid)
                          : null,
                    ),
                    SystemNotifyItem sys => _SystemNotifyCard(
                      item: sys,
                      onOpenLink: _openMessageUrl,
                    ),
                    _ => const SizedBox.shrink(),
                  };
                },
              );
            },
          ),
        ),
      ],
    );
  }

  bool _isItemUnread(Object item) => switch (item) {
    ReplyMessageItem r => r.isUnread,
    AtMessageItem a => a.isUnread,
    LikeMessageItem l => l.isUnread,
    _ => true,
  };
}

class _FeedHeaderBar extends StatelessWidget {
  const _FeedHeaderBar({
    required this.category,
    required this.filter,
    required this.loading,
    required this.onFilterChanged,
    required this.onRefresh,
  });

  final MessageCategory category;
  final MessageReadFilter filter;
  final bool loading;
  final ValueChanged<MessageReadFilter> onFilterChanged;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hairline = cs.onSurface.withValues(alpha: isDark ? 0.06 : 0.08);
    final showFilter = category != MessageCategory.system;
    return Container(
      key: const Key('message-feed-header'),
      height: 56,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: hairline)),
      ),
      child: Row(
        children: [
          Icon(category.activeIcon, size: 18, color: cs.primary),
          const SizedBox(width: 8),
          Text(
            category.label,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: cs.onSurface,
            ),
          ),
          const Spacer(),
          if (showFilter) ...[
            KiramiSegmentedPills<MessageReadFilter>(
              values: MessageReadFilter.values,
              selected: filter,
              label: (v) => v.label,
              onSelected: onFilterChanged,
            ),
            const SizedBox(width: 8),
          ],
          KiramiRefreshButton(
            loading: loading,
            label: '刷新',
            onPressed: loading ? null : onRefresh,
          ),
        ],
      ),
    );
  }
}

/// Shared Fluent + M3 elevated surface card with hover border tint & crisp spacing.
class _FluentMessageCard extends StatefulWidget {
  const _FluentMessageCard({
    required this.child,
    this.unread = false,
    this.onTap,
    this.copyText = '',
  });

  final Widget child;
  final bool unread;
  final VoidCallback? onTap;
  final String copyText;

  @override
  State<_FluentMessageCard> createState() => _FluentMessageCardState();
}

enum _FeedCardMenuAction { copy }

class _FluentMessageCardState extends State<_FluentMessageCard> {
  bool _hover = false;

  Future<void> _showContextMenu(Offset globalPos) async {
    final text = widget.copyText.trim();
    if (text.isEmpty) return;
    final selected = await showPiliContextMenu<_FeedCardMenuAction>(
      context: context,
      globalPosition: globalPos,
      items: const [
        PiliPopoverMenuItem(
          value: _FeedCardMenuAction.copy,
          label: '复制消息内容',
          icon: Icons.content_copy_rounded,
        ),
      ],
      width: 164,
    );
    if (selected != _FeedCardMenuAction.copy) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) PiliToast.show(context, '已复制消息内容');
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = _hover ? cs.surfaceContainerHigh : cs.surfaceContainer;
    final borderColor = _hover
        ? cs.primary.withValues(alpha: 0.28)
        : widget.unread
        ? cs.primary.withValues(alpha: 0.22)
        : cs.onSurface.withValues(alpha: isDark ? 0.04 : 0.06);

    Widget card = AnimatedContainer(
      duration: kMicroMotion,
      curve: kCurveM3,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor),
      ),
      child: widget.child,
    );

    final hasCopy = widget.copyText.trim().isNotEmpty;
    if (widget.onTap != null || hasCopy) {
      card = MouseRegion(
        cursor: widget.onTap != null
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onSecondaryTapUp: hasCopy
              ? (details) => unawaited(_showContextMenu(details.globalPosition))
              : null,
          child: card,
        ),
      );
    } else {
      card = MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: card,
      );
    }
    return card;
  }
}

class _ReplyCard extends StatelessWidget {
  const _ReplyCard({
    required this.item,
    required this.onTapUser,
    this.onTapTarget,
  });

  final ReplyMessageItem item;
  final VoidCallback onTapUser;
  final VoidCallback? onTapTarget;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return _FluentMessageCard(
      unread: item.isUnread,
      onTap: onTapTarget,
      copyText: item.replyContent,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _MessageAvatar(
            url: item.user.avatarUrl,
            name: item.user.name,
            onTap: onTapUser,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _MetaHeaderRow(
                  name: item.user.name,
                  action: '回复了你的${item.business.isNotEmpty ? item.business : "评论"}',
                  time: item.replyTime,
                  unread: item.isUnread,
                  onTapName: onTapUser,
                ),
                const SizedBox(height: 6),
                Text(
                  item.replyContent,
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.45,
                    color: cs.onSurface,
                  ),
                ),
                if (item.targetContent.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(8),
                      border: Border(
                        left: BorderSide(
                          color: cs.primary.withValues(alpha: 0.65),
                          width: 3,
                        ),
                      ),
                    ),
                    child: Text(
                      item.targetContent,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (item.coverUrl.isNotEmpty || item.sourceTitle.isNotEmpty) ...[
            const SizedBox(width: 12),
            _TargetPreviewThumb(
              coverUrl: item.coverUrl,
              title: item.sourceTitle,
              playable: item.bvid != null,
            ),
          ],
        ],
      ),
    );
  }
}

class _AtCard extends StatelessWidget {
  const _AtCard({
    required this.item,
    required this.onTapUser,
    this.onTapTarget,
  });

  final AtMessageItem item;
  final VoidCallback onTapUser;
  final VoidCallback? onTapTarget;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return _FluentMessageCard(
      unread: item.isUnread,
      onTap: onTapTarget,
      copyText: item.sourceContent,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _MessageAvatar(
            url: item.user.avatarUrl,
            name: item.user.name,
            onTap: onTapUser,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _MetaHeaderRow(
                  name: item.user.name,
                  action: '在${item.business.isNotEmpty ? item.business : "评论"}中 @了你',
                  time: item.atTime,
                  unread: item.isUnread,
                  onTapName: onTapUser,
                ),
                const SizedBox(height: 6),
                Text(
                  item.sourceContent,
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.45,
                    color: cs.onSurface,
                  ),
                ),
              ],
            ),
          ),
          if (item.coverUrl.isNotEmpty || item.sourceTitle.isNotEmpty) ...[
            const SizedBox(width: 12),
            _TargetPreviewThumb(
              coverUrl: item.coverUrl,
              title: item.sourceTitle,
              playable: item.bvid != null,
            ),
          ],
        ],
      ),
    );
  }
}

class _LikeCard extends StatelessWidget {
  const _LikeCard({
    required this.item,
    this.onTapUser,
    this.onTapTarget,
  });

  final LikeMessageItem item;
  final VoidCallback? onTapUser;
  final VoidCallback? onTapTarget;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final primaryUser = item.users.isNotEmpty ? item.users.first : null;
    final names = [
      for (final u in item.users.take(2)) u.name,
    ].join('、');
    final summary = item.totalCount > 2
        ? '$names 等 ${item.totalCount} 人赞了你的${item.business.isNotEmpty ? item.business : "内容"}'
        : '${names.isNotEmpty ? names : "有人"} 赞了你的${item.business.isNotEmpty ? item.business : "内容"}';

    return _FluentMessageCard(
      unread: item.isUnread,
      onTap: onTapTarget,
      copyText: item.itemDesc.isNotEmpty ? item.itemDesc : item.itemTitle,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _MessageAvatar(
            url: primaryUser?.avatarUrl ?? '',
            name: primaryUser?.name ?? '赞',
            onTap: onTapUser,
            fallbackIcon: Icons.thumb_up_rounded,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _MetaHeaderRow(
                  name: summary,
                  action: '',
                  time: item.likeTime,
                  unread: item.isUnread,
                  onTapName: onTapUser,
                ),
                if (item.itemDesc.isNotEmpty || item.itemTitle.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    item.itemDesc.isNotEmpty ? item.itemDesc : item.itemTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.45,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (item.coverUrl.isNotEmpty || item.itemTitle.isNotEmpty) ...[
            const SizedBox(width: 12),
            _TargetPreviewThumb(
              coverUrl: item.coverUrl,
              title: item.itemTitle,
              playable: item.bvid != null,
            ),
          ],
        ],
      ),
    );
  }
}

class _SystemNotifyCard extends StatelessWidget {
  const _SystemNotifyCard({required this.item, required this.onOpenLink});

  final SystemNotifyItem item;
  final Future<void> Function(String url, {String? title}) onOpenLink;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return _FluentMessageCard(
      copyText: '${item.title}\n${item.plainText}',
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: cs.primaryContainer,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Icon(
              Icons.campaign_rounded,
              size: 18,
              color: cs.onPrimaryContainer,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        item.title,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurface,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _formatMessageTime(item.notifyTime),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: cs.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  item.plainText,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.5,
                    color: cs.onSurfaceVariant,
                  ),
                ),
                if (item.links.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final link in item.links)
                        FilledButton.tonalIcon(
                          onPressed: () =>
                              onOpenLink(link.url, title: link.label),
                          style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                          ),
                          icon: const Icon(Icons.open_in_new_rounded, size: 14),
                          label: Text(
                            link.label,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MetaHeaderRow extends StatelessWidget {
  const _MetaHeaderRow({
    required this.name,
    required this.action,
    required this.time,
    required this.unread,
    this.onTapName,
  });

  final String name;
  final String action;
  final DateTime time;
  final bool unread;
  final VoidCallback? onTapName;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      children: [
        if (unread) ...[
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: cs.primary,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
        ],
        Flexible(
          child: GestureDetector(
            onTap: onTapName,
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: name,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurface,
                    ),
                  ),
                  if (action.isNotEmpty)
                    TextSpan(
                      text: '  $action',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w400,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Text(
          _formatMessageTime(time),
          style: TextStyle(
            fontSize: 11.5,
            color: cs.onSurfaceVariant,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _MessageAvatar extends StatelessWidget {
  const _MessageAvatar({
    required this.url,
    required this.name,
    this.onTap,
    this.fallbackIcon,
  });

  final String url;
  final String name;
  final VoidCallback? onTap;
  final IconData? fallbackIcon;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fallback = Container(
      width: 36,
      height: 36,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: cs.secondaryContainer,
        borderRadius: BorderRadius.circular(18),
      ),
      child: fallbackIcon != null
          ? Icon(fallbackIcon, size: 17, color: cs.onSecondaryContainer)
          : Text(
              name.isNotEmpty ? name.characters.first : 'B',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: cs.onSecondaryContainer,
              ),
            ),
    );

    final avatar = url.isNotEmpty
        ? ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: BiliNetworkImage(
              url: url,
              width: 36,
              height: 36,
              preset: BiliImagePreset.avatar,
              fallback: fallback,
            ),
          )
        : fallback;

    if (onTap == null) return avatar;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(onTap: onTap, child: avatar),
    );
  }
}

class _TargetPreviewThumb extends StatelessWidget {
  const _TargetPreviewThumb({
    required this.coverUrl,
    required this.title,
    required this.playable,
  });

  final String coverUrl;
  final String title;
  final bool playable;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (coverUrl.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Stack(
          alignment: Alignment.center,
          children: [
            BiliNetworkImage(
              url: coverUrl,
              width: 84,
              height: 52,
              preset: BiliImagePreset.videoCover,
              fallback: Container(
                width: 84,
                height: 52,
                color: cs.surfaceContainerHighest,
              ),
            ),
            if (playable)
              Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: const Icon(
                  Icons.play_arrow_rounded,
                  size: 15,
                  color: Colors.white,
                ),
              ),
          ],
        ),
      );
    }

    return Container(
      width: 96,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
      ),
    );
  }
}

class _FeedFooter extends StatelessWidget {
  const _FeedFooter({
    required this.hasMore,
    required this.loadingMore,
    required this.onLoadMore,
    this.error,
  });

  final bool hasMore;
  final bool loadingMore;
  final VoidCallback onLoadMore;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (!hasMore) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Center(
          child: Text(
            '已展示全部消息',
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
        ),
      );
    }
    if (error != null) {
      return Center(
        child: TextButton(onPressed: onLoadMore, child: Text(error!)),
      );
    }
    return Center(
      child: FilledButton.tonal(
        onPressed: loadingMore ? null : onLoadMore,
        child: Text(loadingMore ? '加载中...' : '加载更多'),
      ),
    );
  }
}

class _MessageLoadingSpinner extends StatelessWidget {
  const _MessageLoadingSpinner();

  @override
  Widget build(BuildContext context) {
    return const PiliLoader.page(size: 28);
  }
}

String _formatMessageTime(DateTime time) {
  if (time.millisecondsSinceEpoch <= 0) return '';
  final now = DateTime.now();
  final diff = now.difference(time);
  if (diff.inMinutes < 1) return '刚刚';
  if (diff.inHours < 1) return '${diff.inMinutes} 分钟前';
  if (now.year == time.year && now.month == time.month && now.day == time.day) {
    final h = time.hour.toString().padLeft(2, '0');
    final m = time.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }
  if (now.year == time.year) {
    final mo = time.month.toString().padLeft(2, '0');
    final da = time.day.toString().padLeft(2, '0');
    return '$mo-$da';
  }
  return '${time.year}-${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')}';
}
