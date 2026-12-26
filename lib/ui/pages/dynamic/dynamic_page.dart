import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/content/bili_emote_parser.dart';
import '../../../core/widgets/pili_loader.dart';
import '../../../core/widgets/pili_text_context_menu.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/content/content_text.dart';
import '../../../core/network/api_exception.dart';
import '../../../features/anime/pgc_navigation.dart';
import '../../../models/account.dart';
import '../../../models/comment_item.dart';
import '../../../models/dynamic_item.dart';
import '../../../models/live_room.dart';
import '../../../providers/account_provider.dart';
import '../../../providers/dynamic_providers.dart';
import '../../../providers/live_providers.dart';
import '../../widgets/bili_network_image.dart';
import '../../widgets/bili_segmented_control.dart';
import 'package:bilipure/core/widgets/pili_toast.dart';
import '../../widgets/comment_message.dart';
import '../../widgets/content_state.dart';
import '../../widgets/live_pulse_dot.dart';
import '../messages/widgets/message_link_opener.dart';
import '../vip/qr_login_dialog.dart';
import 'dynamic_comment_drawer.dart';

class DynamicPage extends ConsumerStatefulWidget {
  const DynamicPage({super.key});

  @override
  ConsumerState<DynamicPage> createState() => _DynamicPageState();
}

class _DynamicPageState extends ConsumerState<DynamicPage>
    with SingleTickerProviderStateMixin {
  final _scroll = ScrollController();
  final _commentFocus = FocusNode(debugLabel: 'Dynamic comments');
  late final AnimationController _commentCtrl;
  late final Animation<Offset> _commentSlide;
  bool _loadingMore = false;
  bool _loginBusy = false;
  DynamicItem? _commentItem;
  bool _commentOpen = false;

  @override
  void initState() {
    super.initState();
    _commentCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
      reverseDuration: const Duration(milliseconds: 220),
    );
    _commentSlide =
        Tween<Offset>(begin: const Offset(1.05, 0), end: Offset.zero).animate(
          CurvedAnimation(parent: _commentCtrl, curve: Curves.easeOutCubic),
        );
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 400) _loadMore();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(dynamicUnreadProvider.notifier).clear();
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _commentFocus.dispose();
    _commentCtrl.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    setState(() => _loginBusy = true);
    try {
      final loggedIn = await showQrLogin(context);
      if (loggedIn == true && mounted) {
        await ref.read(accountProvider.notifier).refresh();
        ref.invalidate(dynamicFeedProvider);
        ref.invalidate(followedLiveProvider);
      }
    } finally {
      if (mounted) setState(() => _loginBusy = false);
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore) return;
    final current = ref.read(dynamicFeedProvider).asData?.value;
    if (current == null || !current.hasMore || current.loadingMore) return;
    _loadingMore = true;
    try {
      await ref.read(dynamicFeedProvider.notifier).loadMore();
    } finally {
      if (mounted) _loadingMore = false;
    }
  }

  void _openComments(DynamicItem item) {
    if (_commentOpen && _commentItem?.id == item.id) {
      _closeComments();
      return;
    }
    final wasOpen = _commentOpen;
    setState(() {
      _commentItem = item;
      _commentOpen = true;
    });
    if (!wasOpen) _commentCtrl.forward(from: 0);
    _commentFocus.requestFocus();
  }

  void _closeComments() {
    if (!_commentOpen) return;
    setState(() => _commentOpen = false);
    _commentCtrl.reverse();
    _commentFocus.unfocus();
  }

  @override
  Widget build(BuildContext context) {
    final accountState = ref.watch(accountProvider);
    final account =
        accountState.asData?.value ??
        ref.read(accountProvider.notifier).lastAccount;
    if (accountState.isLoading && account == null) {
      return const Center(child: PiliLoader.page());
    }
    if (account == null) {
      return Center(
        child: ContentState(
          icon: Icons.dynamic_feed_outlined,
          title: '登录后查看关注动态',
          description: '动态和关注直播需要登录 B 站账号。',
          action: FilledButton.icon(
            onPressed: _loginBusy ? null : _login,
            icon: const Icon(Icons.qr_code_rounded, size: 18),
            label: Text(_loginBusy ? '正在登录…' : '扫码登录'),
          ),
        ),
      );
    }
    final feed = ref.watch(dynamicFeedProvider);
    final value = feed.asData?.value;
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 1180;
    final drawerWidth = wide ? 400.0 : math.min(420.0, width - 24);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _closeComments,
      },
      child: Focus(
        focusNode: _commentFocus,
        child: Stack(
          fit: StackFit.expand,
          children: [
            AnimatedBuilder(
              animation: _commentCtrl,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: LayoutBuilder(
                  builder: (context, constraints) => Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 760),
                      child: SizedBox(
                        height: constraints.maxHeight,
                        child: RefreshIndicator(
                          onRefresh: () async {
                            ref.invalidate(followedLiveProvider);
                            await ref
                                .read(dynamicFeedProvider.notifier)
                                .refresh();
                          },
                          child: CustomScrollView(
                            controller: _scroll,
                            physics: const AlwaysScrollableScrollPhysics(),
                            slivers: [
                              SliverPadding(
                                padding: const EdgeInsets.fromLTRB(
                                  0,
                                  24,
                                  0,
                                  16,
                                ),
                                sliver: SliverToBoxAdapter(
                                  child: _header(context, account),
                                ),
                              ),
                              if (value != null && value.refreshError != null)
                                SliverToBoxAdapter(
                                  child: Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: Text(
                                      value.refreshError!,
                                      style: TextStyle(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .error,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                                ),
                              if (feed.isLoading && value == null)
                                const SliverFillRemaining(
                                  hasScrollBody: false,
                                  child: Center(child: PiliLoader.page()),
                                )
                              else if (feed.hasError && value == null)
                                SliverFillRemaining(
                                  hasScrollBody: false,
                                  child: ContentState(
                                    icon: Icons.wifi_off_rounded,
                                    title: '关注动态加载失败',
                                    description:
                                        feed.error?.toString() ?? '请稍后重试。',
                                    action: FilledButton.tonalIcon(
                                      onPressed: () =>
                                          ref.invalidate(dynamicFeedProvider),
                                      icon: const Icon(
                                        Icons.refresh_rounded,
                                        size: 18,
                                      ),
                                      label: const Text('重试'),
                                    ),
                                  ),
                                )
                              else if (value != null) ...[
                                if (value.items.isEmpty)
                                  const SliverFillRemaining(
                                    hasScrollBody: false,
                                    child: ContentState(
                                      icon: Icons.dynamic_feed_outlined,
                                      title: '暂无关注动态',
                                      description: '关注 UP 主后，动态会显示在这里。',
                                    ),
                                  )
                                else
                                  SliverList.separated(
                                    itemCount: value.items.length,
                                    separatorBuilder: (_, _) =>
                                        const SizedBox(height: 12),
                                    itemBuilder: (context, index) {
                                      final item = value.items[index];
                                      return _DynamicCard(
                                        key: ValueKey(item.id),
                                        item: item,
                                        activeCommentId: _commentItem?.id,
                                        onOpenComments: () =>
                                            _openComments(item),
                                      );
                                    },
                                  ),
                                if (value.loadingMore)
                                  const SliverToBoxAdapter(
                                    child: Padding(
                                      padding: EdgeInsets.only(
                                        top: 16,
                                        bottom: 20,
                                      ),
                                      child: Center(
                                        child: SizedBox(
                                          width: 22,
                                          height: 22,
                                          child: PiliLoader.micro(),
                                        ),
                                      ),
                                    ),
                                  ),
                                if (value.error != null)
                                  SliverToBoxAdapter(
                                    child: Padding(
                                      padding: const EdgeInsets.only(
                                        top: 12,
                                        bottom: 12,
                                      ),
                                      child: Text(
                                        value.error!,
                                        style: TextStyle(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .error,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                              const SliverToBoxAdapter(
                                child: SizedBox(height: 48),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              builder: (context, child) {
                final shift = wide
                    ? (drawerWidth + 12) /
                          2 *
                          Curves.easeOutCubic.transform(_commentCtrl.value)
                    : 0.0;
                return ClipRect(
                  child: Transform.translate(
                    offset: Offset(-shift, 0),
                    child: child,
                  ),
                );
              },
            ),
            if (_commentOpen && !wide)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _closeComments,
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: 0.42),
                  ),
                ),
              ),
            if (_commentItem != null)
              Positioned(
                top: wide ? 12 : 0,
                right: wide ? 12 : 0,
                bottom: wide ? 12 : 0,
                width: drawerWidth,
                child: IgnorePointer(
                  ignoring: !_commentOpen,
                  child: SlideTransition(
                    position: _commentSlide,
                    child: FadeTransition(
                      opacity: _commentCtrl,
                      child: DynamicCommentDrawer(
                        key: ValueKey(
                          '${_commentItem!.id}:'
                          '${_commentItem!.commentType}:'
                          '${_commentItem!.commentOid}',
                        ),
                        item: _commentItem!,
                        onClose: _closeComments,
                        onCommentCountChanged: (count) {
                          final item = _commentItem;
                          if (item != null) {
                            ref
                                .read(dynamicFeedProvider.notifier)
                                .setCommentCount(item.id, count);
                          }
                        },
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context, Account account) {
    final feed = ref.watch(dynamicFeedProvider).asData?.value;
    final type = feed?.type ?? 'all';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _FollowedLiveRow(rooms: ref.watch(followedLiveProvider)),
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '关注动态',
                    style: Theme.of(context).textTheme.titleLarge
                        ?.copyWith(fontWeight: FontWeight.w500),
                  ),
                ],
              ),
            ),
            BiliSegmentedControl<String>(
              values: const ['all', 'video'],
              selected: type,
              label: (value) => value == 'all' ? '全部' : '投稿视频',
              onSelected: ref.read(dynamicFeedProvider.notifier).setType,
              scrollable: false,
            ),
          ],
        ),
        const SizedBox(height: 14),
      ],
    );
  }
}

class _FollowedLiveRow extends StatelessWidget {
  const _FollowedLiveRow({required this.rooms});

  final AsyncValue<List<LiveRoom>> rooms;

  @override
  Widget build(BuildContext context) {
    final value = rooms.asData?.value ?? const <LiveRoom>[];
    if (rooms.hasError || value.isEmpty) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: _cardBorderColor(context),
          width: 1.5,
          strokeAlign: BorderSide.strokeAlignInside,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: const BoxDecoration(
                  color: Color(0xFFE53935),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 7),
              const Text(
                '正在直播的关注 UP 主',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 74,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: value.length,
              separatorBuilder: (_, _) => const SizedBox(width: 18),
              itemBuilder: (context, index) {
                final room = value[index];
                return InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () =>
                      context.push('/live/${room.roomId}', extra: room),
                  child: SizedBox(
                    width: 64,
                    child: Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(2),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: const Color(0xFFE53935),
                              width: 1.5,
                            ),
                          ),
                          child: ClipOval(
                            child: BiliNetworkImage(
                              url: room.ownerFace,
                              width: 42,
                              height: 42,
                              memCacheWidth: 80,
                              preset: BiliImagePreset.avatar,
                              fallbackText: room.ownerName,
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          room.ownerName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 10.5),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

Color _cardBorderColor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? Colors.white.withValues(alpha: 0.10)
    : Colors.black.withValues(alpha: 0.10);

class _DynamicRichText extends StatefulWidget {
  const _DynamicRichText({
    required this.text,
    required this.jumpUrls,
    required this.style,
    this.maxLines,
    this.overflow,
  });

  final String text;
  final List<BiliJumpUrlItem> jumpUrls;
  final TextStyle style;
  final int? maxLines;
  final TextOverflow? overflow;

  @override
  State<_DynamicRichText> createState() => _DynamicRichTextState();
}

class _DynamicRichTextState extends State<_DynamicRichText> {
  final List<TapGestureRecognizer> _recognizers = [];
  TextSpan? _span;
  String? _sourceText;
  List<BiliJumpUrlItem>? _sourceJumpUrls;
  Color? _primaryColor;
  double? _fontSize;

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  TextSpan _ensureSpan(Color primary) {
    final same = _span != null &&
        _sourceText == widget.text &&
        identical(_sourceJumpUrls, widget.jumpUrls) &&
        _primaryColor == primary &&
        _fontSize == widget.style.fontSize;
    if (same) return _span!;
    _disposeRecognizers();
    _sourceText = widget.text;
    _sourceJumpUrls = widget.jumpUrls;
    _primaryColor = primary;
    _fontSize = widget.style.fontSize;
    _span = BiliEmoteParser.buildRichSpan(
      message: widget.text,
      emotes: const [],
      jumpUrls: widget.jumpUrls,
      primaryColor: primary,
      onOpenLink: (url) {
        if (mounted) unawaited(openMessageLink(context, url));
      },
      recognizers: _recognizers,
      fontSize: widget.style.fontSize ?? 13,
      detectExternalLinks: false,
    );
    return _span!;
  }

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return SelectionArea(
      contextMenuBuilder: buildPiliSelectableContextMenu,
      child: Text.rich(
        _ensureSpan(primary),
        style: widget.style,
        maxLines: widget.maxLines,
        overflow: widget.overflow ?? TextOverflow.clip,
      ),
    );
  }
}

class _DynamicCard extends ConsumerWidget {
  const _DynamicCard({
    super.key,
    required this.item,
    required this.activeCommentId,
    required this.onOpenComments,
  });

  final DynamicItem item;
  final String? activeCommentId;
  final VoidCallback onOpenComments;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final active = activeCommentId == item.id;
    return Container(
      key: Key('dynamic-card-${item.id}'),
      padding: const EdgeInsets.all(16),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: _cardBorderColor(context),
          width: 1.5,
          strokeAlign: BorderSide.strokeAlignInside,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _AuthorHeader(
            author: item.author,
            timeText: item.timeText,
            onTap: item.author.mid > 0
                ? () => _openProfile(context, item.author)
                : null,
          ),
          if (item.text.isNotEmpty) ...[
            const SizedBox(height: 10),
            _DynamicRichText(
              text: item.text,
              jumpUrls: item.biliJumpUrls,
              style: const TextStyle(fontSize: 13, height: 1.55),
            ),
          ] else if (item.original == null &&
              item.images.isEmpty &&
              !item.isVideo &&
              !item.isLive &&
              item.title.isEmpty &&
              item.coverUrl.isEmpty) ...[
            const SizedBox(height: 10),
            Text(
              '该动态暂无可用正文，请在 B 站客户端查看。',
              style: TextStyle(
                color: cs.onSurfaceVariant,
                fontSize: 12,
                height: 1.5,
              ),
            ),
          ],
          if (item.original != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: _OriginalDynamicCard(item: item.original!),
            ),
          if (item.images.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: _DynamicImages(images: item.images),
            )
          else if (item.isLive)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: _LivePreview(item: item),
            )
          else if (item.isPgc)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: _MediaPreview(
                coverUrl: item.coverUrl,
                title: item.title,
                subtitle: item.stats,
                badge: '番剧',
                onTap: () => openPgcPlayer(
                  context,
                  seasonId: item.seasonId,
                  epId: item.epId,
                  title: item.title,
                  coverUrl: item.coverUrl,
                ),
              ),
            )
          else if (item.isVideo)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: _MediaPreview(
                coverUrl: item.coverUrl,
                title: item.title.isEmpty ? item.bvid : item.title,
                subtitle: item.stats,
                badge: '视频',
                onTap: () => context.push('/player?bvid=${item.bvid}'),
              ),
            )
          else if (item.title.isNotEmpty || item.coverUrl.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: _MediaPreview(
                coverUrl: item.coverUrl,
                title: item.title,
                subtitle: item.originalText,
                badge: '内容',
                onTap: null,
              ),
            ),
          const SizedBox(height: 12),
          Divider(
            height: 1,
            color: Theme.of(context).brightness == Brightness.dark
                ? Colors.white.withValues(alpha: 0.06)
                : Colors.black.withValues(alpha: 0.06),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              _DynamicActionButton(
                icon: Icons.repeat_rounded,
                count: item.forwardCount,
                tooltip: '转发',
              ),
              _DynamicActionButton(
                key: Key('dynamic-comment-${item.id}'),
                icon: Icons.chat_bubble_outline_rounded,
                count: item.commentCount,
                tooltip: '评论',
                active: active,
                onTap: onOpenComments,
              ),
              _DynamicActionButton(
                key: Key('dynamic-like-${item.id}'),
                icon: item.liked
                    ? Icons.thumb_up_rounded
                    : Icons.thumb_up_outlined,
                count: item.likeCount,
                tooltip: item.liked ? '取消点赞' : '点赞',
                active: item.liked,
                onTap: () => _toggleLike(context, ref),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _toggleLike(BuildContext context, WidgetRef ref) async {
    try {
      await ref.read(dynamicFeedProvider.notifier).toggleLike(item);
    } catch (error) {
      if (!context.mounted) return;
      PiliToast.show(
        context,
        error is StateError
            ? error.message
            : error is BiliApiException
            ? error.message
            : '动态点赞失败，请稍后重试',
      );
    }
  }
}

void _openProfile(BuildContext context, DynamicAuthor author) {
  if (author.mid <= 0) return;
  context.go(
    Uri(
      path: '/profile',
      queryParameters: {
        'mid': '${author.mid}',
        if (author.name.isNotEmpty) 'name': author.name,
        if (author.face.isNotEmpty) 'face': author.face,
      },
    ).toString(),
  );
}

class _AuthorHeader extends StatelessWidget {
  const _AuthorHeader({
    required this.author,
    required this.timeText,
    this.onTap,
    this.compact = false,
  });

  final DynamicAuthor author;
  final String timeText;
  final VoidCallback? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final size = compact ? 26.0 : 34.0;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Row(
        children: [
          ClipOval(
            child: BiliNetworkImage(
              url: author.face,
              width: size,
              height: size,
              memCacheWidth: 80,
              preset: BiliImagePreset.avatar,
              fallbackText: author.name,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  author.name.isEmpty ? '未知 UP 主' : author.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: compact ? 11.5 : 12.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (timeText.isNotEmpty)
                  Text(
                    timeText,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _OriginalDynamicCard extends StatelessWidget {
  const _OriginalDynamicCard({required this.item});

  final DynamicItem item;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _AuthorHeader(
            author: item.author,
            timeText: item.timeText,
            compact: true,
            onTap: item.author.mid > 0
                ? () => _openProfile(context, item.author)
                : null,
          ),
          if (item.text.isNotEmpty) ...[
            const SizedBox(height: 8),
            _DynamicRichText(
              text: item.text,
              jumpUrls: item.biliJumpUrls,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, height: 1.5),
            ),
          ],
          if (item.images.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _DynamicImages(images: item.images),
            )
          else if (item.isLive)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _LivePreview(item: item),
            )
          else if (item.isPgc)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _MediaPreview(
                coverUrl: item.coverUrl,
                title: item.title,
                subtitle: item.stats,
                badge: '番剧',
                onTap: () => openPgcPlayer(
                  context,
                  seasonId: item.seasonId,
                  epId: item.epId,
                  title: item.title,
                  coverUrl: item.coverUrl,
                ),
              ),
            )
          else if (item.isVideo)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _MediaPreview(
                coverUrl: item.coverUrl,
                title: item.title.isEmpty ? item.bvid : item.title,
                subtitle: item.stats,
                badge: '视频',
                onTap: () => context.push('/player?bvid=${item.bvid}'),
              ),
            )
          else if (item.title.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              item.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: cs.onSurface,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _LivePreview extends StatelessWidget {
  const _LivePreview({required this.item});

  final DynamicItem item;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => context.push(
        '/live/${item.roomId}',
        extra: LiveRoom(
          roomId: item.roomId,
          uid: 0,
          title: item.title,
          coverUrl: item.coverUrl,
          ownerName: item.author.name,
          ownerFace: item.author.face,
          areaName: item.areaName,
          areaId: 0,
          parentAreaId: 0,
          online: 0,
          live: true,
        ),
      ),
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 148,
              height: 83,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(7),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    BiliNetworkImage(
                      url: item.coverUrl,
                      memCacheWidth: 320,
                      preset: BiliImagePreset.videoCover,
                      fallback: ColoredBox(color: cs.surfaceContainerHighest),
                    ),
                    Positioned(
                      left: 5,
                      top: 5,
                      child: Container(
                        height: 19,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        decoration: BoxDecoration(
                          color: const Color(0xFFE53935),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            LivePulseDot(size: 5, color: Colors.white),
                            SizedBox(width: 4),
                            Text(
                              'LIVE',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 9,
                                height: 1,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title.isEmpty ? '直播中' : item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      height: 1.35,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (item.areaName.isNotEmpty) ...[
                    const SizedBox(height: 5),
                    Text(
                      item.areaName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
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
    );
  }
}

class _MediaPreview extends StatelessWidget {
  const _MediaPreview({
    required this.coverUrl,
    required this.title,
    required this.subtitle,
    required this.badge,
    required this.onTap,
  });

  final String coverUrl;
  final String title;
  final String subtitle;
  final String badge;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final content = Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 148,
            height: 83,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(7),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  BiliNetworkImage(
                    url: coverUrl,
                    memCacheWidth: 320,
                    preset: BiliImagePreset.videoCover,
                    fallback: ColoredBox(color: cs.surfaceContainerHighest),
                  ),
                  Positioned(
                    left: 5,
                    top: 5,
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
                        badge,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 9.5,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w400,
                    height: 1.35,
                  ),
                ),
                if (subtitle.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return content;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: content,
    );
  }
}

class _DynamicImages extends StatelessWidget {
  const _DynamicImages({required this.images});

  final List<String> images;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final count = images.length;
        final columns = count == 1
            ? 1
            : count == 2 || count == 4
            ? 2
            : 3;
        final available = count == 1
            ? math.min(360.0, constraints.maxWidth)
            : constraints.maxWidth;
        final width = columns == 1
            ? available
            : (available - (columns - 1) * 6) / columns;
        final height = columns == 1 ? width * 3 / 4 : width;
        return Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final url in images)
              SizedBox(
                width: width,
                height: height,
                child: InkWell(
                  onTap: () => showCommentImage(context, url),
                  borderRadius: BorderRadius.circular(8),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: BiliNetworkImage(
                      url: url,
                      memCacheWidth: 360,
                      preset: BiliImagePreset.original,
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

class _DynamicActionButton extends StatefulWidget {
  const _DynamicActionButton({
    super.key,
    required this.icon,
    required this.count,
    required this.tooltip,
    this.active = false,
    this.onTap,
  });

  final IconData icon;
  final int count;
  final String tooltip;
  final bool active;
  final VoidCallback? onTap;

  @override
  State<_DynamicActionButton> createState() => _DynamicActionButtonState();
}

class _DynamicActionButtonState extends State<_DynamicActionButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final active = widget.active || (_hover && widget.onTap != null);
    final color = active ? cs.primary : cs.onSurfaceVariant;
    final content = MouseRegion(
      cursor: widget.onTap == null
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(widget.icon, size: 16, color: color),
              const SizedBox(width: 4),
              Text(
                formatCount(widget.count),
                style: TextStyle(
                  color: color,
                  fontSize: 11,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final tooltip = Tooltip(message: widget.tooltip, child: content);
    if (widget.onTap == null) return tooltip;
    return Semantics(button: true, label: widget.tooltip, child: tooltip);
  }
}
