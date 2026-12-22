import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/comment/ai_comment_detector.dart';
import '../../core/comment/ai_comment_memory_store.dart';
import '../../core/content/content_text.dart';
import '../../core/network/api_exception.dart';
import '../../core/widgets/pili_loader.dart';
import '../../core/widgets/pili_toast.dart';
import '../../models/comment_item.dart';
import '../../providers/account_provider.dart';
import '../../providers/ai_comment_provider.dart';
import '../../providers/app_settings_provider.dart';
import '../../providers/content_providers.dart';
import 'ai_comment_controls.dart';
import 'comment_composer.dart';
import 'comment_fade_once.dart';
import 'comment_tile.dart';
import 'content_state.dart';
import 'm3e_controls.dart';
import 'skeleton/bili_matte_skeleton.dart';

/// Frameless YouTube-style comment section with single-row header (`count`,
/// borderless M3E `最热 | 最新` pill switcher, `AiCommentHeaderControl`),
/// top underline composer, and `RepaintBoundary`-wrapped comment items.
class CommentPanel extends ConsumerStatefulWidget {
  const CommentPanel({
    super.key,
    required this.aid,
    this.onOpenThread,
    this.ownerMid = 0,
    this.ownerAvatar = '',
    this.videoContext,
    this.onSeek,
    this.onInsertTimecode,
    this.onReply,
    this.mode,
    this.onModeChanged,
  });

  final int aid;
  final ValueChanged<CommentItem>? onOpenThread;
  final int ownerMid;
  final String ownerAvatar;
  final AiVideoContext? videoContext;
  final ValueChanged<Duration>? onSeek;
  final String Function()? onInsertTimecode;
  final ValueChanged<CommentItem>? onReply;
  final int? mode;
  final ValueChanged<int>? onModeChanged;

  @override
  ConsumerState<CommentPanel> createState() => _CommentPanelState();
}

class _CommentPanelState extends ConsumerState<CommentPanel> {
  final _scroll = ScrollController();
  final ValueNotifier<bool> _showBackToTop = ValueNotifier<bool>(false);
  late int _mode;
  ProviderSubscription<AsyncValue<CommentFeedState>>? _feedSub;
  final Set<int> _pendingOffenderMids = {};
  final Set<int> _likingRpids = {};
  final Set<int> _dislikingRpids = {};
  final Set<int> _revealedRpids = {};
  bool _offenderFlushScheduled = false;

  String _formatHeaderCount(int count) {
    if (count >= 100000) return '${formatCount(count)} 条评论';
    final digits = count.toString();
    if (digits.length <= 3) return '$digits 条评论';
    final buf = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      final remaining = digits.length - i;
      if (i > 0 && remaining % 3 == 0) buf.write(',');
      buf.write(digits[i]);
    }
    return '${buf.toString()} 条评论';
  }

  Future<void> _sendTopLevelComment(
    String text,
    List<CommentEmote> emotes,
  ) async {
    final service = await ref.read(contentServiceProvider.future);
    final rpid = await service.sendComment(
      aid: widget.aid,
      message: text,
      root: 0,
      parent: 0,
    );
    if (!mounted) return;
    final account = ref.read(accountProvider).asData?.value;
    final item = CommentItem(
      rpid: rpid,
      root: rpid,
      parent: 0,
      mid: account?.mid ?? 0,
      uname: account?.name ?? '我',
      avatarUrl: account?.avatarUrl ?? '',
      message: text,
      emotes: [
        for (final emote in emotes)
          if (text.contains(emote.key)) emote,
      ],
      pictures: const [],
      likeCount: 0,
      replyCount: 0,
      createdAt: DateTime.now(),
      previewReplies: const [],
      isVip: account?.vip.isActive ?? false,
      memberLevel: account?.level ?? 0,
      isSeniorMember: account?.isSeniorMember ?? false,
      timeLabel: '刚刚',
    );
    ref.read(commentFeedProvider(widget.aid).notifier).addComment(item);
    PiliToast.show(context, '评论已发送');
  }

  Future<void> _toggleLike(CommentItem comment) async {
    if (!_likingRpids.add(comment.rpid)) return;
    try {
      await ref
          .read(commentFeedProvider(widget.aid).notifier)
          .toggleLike(comment);
    } catch (error) {
      if (!mounted) return;
      _showActionError(error, fallback: '评论点赞失败，请稍后重试');
    } finally {
      _likingRpids.remove(comment.rpid);
    }
  }

  Future<void> _toggleDislike(CommentItem comment) async {
    if (!_dislikingRpids.add(comment.rpid)) return;
    try {
      await ref
          .read(commentFeedProvider(widget.aid).notifier)
          .toggleDislike(comment);
    } catch (error) {
      if (!mounted) return;
      _showActionError(error, fallback: '操作失败，请稍后重试');
    } finally {
      _dislikingRpids.remove(comment.rpid);
    }
  }

  void _showActionError(Object error, {required String fallback}) {
    final message = switch (error) {
      final StateError e => e.message,
      final BiliApiException e when e.message.isNotEmpty => e.message,
      _ => fallback,
    };
    PiliToast.show(context, message, icon: Icons.error_outline_rounded);
  }

  void _queueOffenders(Iterable<int> mids) {
    var added = false;
    for (final mid in mids) {
      if (mid > 0 && _pendingOffenderMids.add(mid)) added = true;
    }
    if (!added || _offenderFlushScheduled) return;
    _offenderFlushScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _offenderFlushScheduled = false;
      if (!mounted || _pendingOffenderMids.isEmpty) return;
      final batch = _pendingOffenderMids.toList();
      _pendingOffenderMids.clear();
      ref.read(aiCommentMemoryProvider.notifier).recordOffenders(batch);
    });
  }

  AiVideoContext _effectiveVideoContext() {
    final base = widget.videoContext;
    if (base == null) return AiVideoContext(ownerMid: widget.ownerMid);
    if (base.ownerMid > 0 || widget.ownerMid <= 0) return base;
    return AiVideoContext(
      title: base.title,
      tags: base.tags,
      ownerMid: widget.ownerMid,
    );
  }

  @override
  void initState() {
    super.initState();
    _mode = widget.mode ?? 3;
    _scroll.addListener(_onScroll);
    _bindMode();
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensureMode());
  }

  @override
  void didUpdateWidget(covariant CommentPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.aid != widget.aid) {
      if (_scroll.hasClients) _scroll.jumpTo(0);
      _showBackToTop.value = false;
      _revealedRpids.clear();
      _mode = widget.mode ?? 3;
      _bindMode();
      WidgetsBinding.instance.addPostFrameCallback((_) => _ensureMode());
    } else if (widget.mode != null && widget.mode != _mode) {
      _mode = widget.mode!;
    }
  }

  void _bindMode() {
    _feedSub?.close();
    _feedSub = ref.listenManual(commentFeedProvider(widget.aid), (_, next) {
      final data = next.asData?.value;
      if (data == null || data.mode == _mode) return;
      _ensureMode();
    });
  }

  void _ensureMode() {
    if (!mounted) return;
    final provider = commentFeedProvider(widget.aid);
    final data = ref.read(provider).asData?.value;
    if (data == null || data.mode == _mode) return;
    ref.read(provider.notifier).setMode(_mode);
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final position = _scroll.positions.first;
    final show = position.pixels > 480;
    if (_showBackToTop.value != show) {
      _showBackToTop.value = show;
    }
    if (position.extentAfter > 300) return;
    ref.read(commentFeedProvider(widget.aid).notifier).loadMore();
  }

  Future<void> _scrollToCommentTop() async {
    if (!_scroll.hasClients) return;
    final position = _scroll.positions.first;
    final current = position.pixels;
    if (current <= 0) return;
    if (current > 1600) {
      position.jumpTo(
        1200.0
            .clamp(position.minScrollExtent, position.maxScrollExtent)
            .toDouble(),
      );
      await position.animateTo(
        0,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      );
      return;
    }
    await position.animateTo(
      0,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    _feedSub?.close();
    _scroll.dispose();
    _showBackToTop.dispose();
    super.dispose();
  }

  Widget _buildHeader(
    BuildContext context, {
    required int allCount,
    required int hitCount,
    required AiVideoContext effectiveContext,
    required ValueChanged<int> onModeSelect,
  }) {
    final cs = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final gap = constraints.maxWidth >= 420 ? 20.0 : 10.0;
        return Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 12, 6),
          child: Row(
            children: [
              Flexible(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 84),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      _formatHeaderCount(allCount),
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
              SizedBox(width: gap),
              M3eSegmentedControl<int>(
                values: const [3, 2],
                selected: _mode,
                height: 32,
                fontSize: 12,
                label: (value) => value == 3 ? '最热' : '最新',
                onSelected: onModeSelect,
              ),
              const Spacer(),
              AiCommentHeaderControl(
                hitCount: hitCount,
                videoContext: effectiveContext,
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = commentFeedProvider(widget.aid);
    final async = ref.watch(provider);
    final account = ref.watch(accountProvider).asData?.value;
    final state = async.asData?.value;
    final effectiveContext = _effectiveVideoContext();
    final aiConfig = ref.watch(aiCommentConfigProvider);
    final detector = ref.watch(aiCommentDetectorProvider);
    final memory =
        ref.watch(aiCommentMemoryProvider).asData?.value ??
        AiCommentMemoryState();

    var hitCount = 0;
    final rootResults = <AiDetectResult>[];
    final newBots = <int>[];
    final countedRpids = <int>{};

    if (state != null) {
      for (final comment in state.comments) {
        final res = aiConfig.enabled
            ? detector.detect(
                comment,
                videoContext: effectiveContext,
                config: aiConfig,
                whitelistMids: memory.whitelistMids,
                offenderMids: memory.offenderMids,
              )
            : const AiDetectResult.clean();
        rootResults.add(res);
        if (res.shouldFilter && countedRpids.add(comment.rpid)) {
          hitCount++;
        }
        if (res.isHighConfidenceBot &&
            comment.mid > 0 &&
            !memory.offenderMids.contains(comment.mid) &&
            !memory.whitelistMids.contains(comment.mid)) {
          newBots.add(comment.mid);
        }
        if (aiConfig.enabled) {
          for (final reply in comment.previewReplies) {
            final replyRes = detector.detect(
              reply,
              videoContext: effectiveContext,
              config: aiConfig,
              whitelistMids: memory.whitelistMids,
              offenderMids: memory.offenderMids,
            );
            if (replyRes.shouldFilter && countedRpids.add(reply.rpid)) {
              hitCount++;
            }
            if (replyRes.isHighConfidenceBot &&
                reply.mid > 0 &&
                !memory.offenderMids.contains(reply.mid) &&
                !memory.whitelistMids.contains(reply.mid)) {
              newBots.add(reply.mid);
            }
          }
        }
      }
      if (newBots.isNotEmpty) _queueOffenders(newBots);
      if (state.hasMore && !state.loadingMore && state.error == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_scroll.hasClients) return;
          if (_scroll.position.extentAfter < 400) {
            ref.read(provider.notifier).loadMore();
          }
        });
      }
    }

    final hideMode =
        aiConfig.enabled && aiConfig.mode == AiCommentFilterMode.hide;
    final visibleIndices = <int>[
      if (state != null)
        for (var i = 0; i < state.comments.length; i++)
          if (!hideMode || !rootResults[i].shouldFilter) i,
    ];

    Widget body;
    if (async.isLoading && state == null) {
      body = const _CommentMatteSkeleton();
    } else if (async.hasError && state == null) {
      body = ContentState(
        icon: Icons.comment_outlined,
        title: '评论加载失败',
        description: '无法获取评论，请检查网络后重试。',
        action: TextButton.icon(
          onPressed: () => ref.invalidate(provider),
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: const Text('重试'),
        ),
      );
    } else if (state == null || state.comments.isEmpty) {
      body = ContentState(
        icon: Icons.comment_outlined,
        title: '暂无评论',
        description: (state?.allCount ?? 0) > 0
            ? '当前没有可显示的评论，登录后可能可以查看更多。'
            : '当前视频还没有评论。',
      );
    } else if (hideMode && visibleIndices.isEmpty) {
      body = ContentState(
        icon: Icons.visibility_off_outlined,
        title: '已过滤全部 $hitCount 条疑似 AI / 机器人评论',
        description: '当前处于直接隐藏模式，可在右上角设置中切换为折叠收纳。',
        action: TextButton.icon(
          onPressed: () => ref
              .read(appSettingsProvider.notifier)
              .setAiCommentFilterMode(AiCommentFilterMode.collapse),
          icon: const Icon(Icons.unfold_more_rounded, size: 18),
          label: const Text('切换为折叠收纳'),
        ),
      );
    } else {
      body = ListView.builder(
        key: PageStorageKey('player-comments-${widget.aid}'),
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 24),
        itemCount: visibleIndices.length + 1,
        itemBuilder: (context, index) {
          if (index < visibleIndices.length) {
            final sourceIndex = visibleIndices[index];
            final comment = state.comments[sourceIndex];
            final result = rootResults[sourceIndex];
            return RepaintBoundary(
              key: ValueKey(comment.rpid),
              child: CommentFadeOnce(
                rpid: comment.rpid,
                revealedRpids: _revealedRpids,
                child: AiGuardCommentSlot(
                  comment: comment,
                  result: result,
                  builder: (trailing) => CommentTile(
                    comment: comment,
                    aid: widget.aid,
                    onOpenThread: widget.onOpenThread,
                    ownerMid: widget.ownerMid,
                    ownerAvatar: widget.ownerAvatar,
                    currentUserAvatar: account?.avatarUrl ?? '',
                    currentUserFallback: account?.name ?? '我',
                    onSeek: widget.onSeek,
                    onInsertTimecode: widget.onInsertTimecode,
                    onReply: widget.onReply,
                    liked: comment.liked,
                    disliked: comment.disliked,
                    onLike: () => unawaited(_toggleLike(comment)),
                    onDislike: () => unawaited(_toggleDislike(comment)),
                    metadataTrailing: trailing,
                    aiVideoContext: effectiveContext,
                  ),
                ),
              ),
            );
          }
          return _Footer(
            state: state,
            loggedIn: account != null,
            onLoadMore: () => ref.read(provider.notifier).loadMore(),
          );
        },
      );
    }

    final listReady =
        state != null &&
        state.comments.isNotEmpty &&
        !(hideMode && visibleIndices.isEmpty);
    return Column(
      children: [
        _buildHeader(
          context,
          allCount: state?.allCount ?? 0,
          hitCount: hitCount,
          effectiveContext: effectiveContext,
          onModeSelect: (value) {
            setState(() {
              _mode = value;
              _revealedRpids.clear();
            });
            widget.onModeChanged?.call(value);
            ref.read(provider.notifier).setMode(value);
          },
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
          child: YouTubeCommentComposer(
            key: const Key('comment-input-pill'),
            fieldKey: const Key('comment-input'),
            avatarUrl: account?.avatarUrl ?? '',
            avatarFallback: account?.name ?? '我',
            onInsertTimecode: widget.onInsertTimecode,
            onSubmitWithEmotes: _sendTopLevelComment,
          ),
        ),
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              body,
              if (listReady)
                Positioned(
                  right: 16,
                  bottom: 16 + MediaQuery.paddingOf(context).bottom,
                  child: _CommentBackToTop(
                    key: const Key('comment-back-to-top'),
                    visibleListenable: _showBackToTop,
                    onPressed: () => unawaited(_scrollToCommentTop()),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CommentBackToTop extends StatelessWidget {
  const _CommentBackToTop({
    super.key,
    required this.visibleListenable,
    required this.onPressed,
  });

  final ValueListenable<bool> visibleListenable;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: visibleListenable,
      builder: (context, visible, _) {
        return AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOut,
          child: IgnorePointer(
            ignoring: !visible,
            child: _CommentBackToTopBody(onPressed: onPressed),
          ),
        );
      },
    );
  }
}

class _CommentBackToTopBody extends StatefulWidget {
  const _CommentBackToTopBody({required this.onPressed});

  final VoidCallback onPressed;

  @override
  State<_CommentBackToTopBody> createState() => _CommentBackToTopBodyState();
}

class _CommentBackToTopBodyState extends State<_CommentBackToTopBody> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: '回到顶部',
      child: Tooltip(
        message: '回到顶部',
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) {
            if (!_hovered) setState(() => _hovered = true);
          },
          onExit: (_) {
            if (_hovered) setState(() => _hovered = false);
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onPressed,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOut,
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(_hovered ? 14 : 20),
                border: Border.all(
                  color: cs.outlineVariant.withValues(
                    alpha: _hovered ? 0.85 : 0.55,
                  ),
                  width: 1,
                ),
              ),
              child: Icon(
                Icons.vertical_align_top_rounded,
                size: 20,
                color: _hovered ? cs.onSurface : cs.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer({
    required this.state,
    required this.loggedIn,
    required this.onLoadMore,
  });

  final CommentFeedState state;
  final bool loggedIn;
  final VoidCallback onLoadMore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    if (state.loadingMore) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 18),
        child: Center(
          child: SizedBox(width: 20, height: 20, child: PiliLoader.micro()),
        ),
      );
    }
    if (state.error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(state.error!, style: style),
            TextButton(onPressed: onLoadMore, child: const Text('重试')),
          ],
        ),
      );
    }
    if (state.hasMore) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Center(
          child: TextButton(
            onPressed: onLoadMore,
            child: const Text('加载更多评论'),
          ),
        ),
      );
    }
    final partial = state.allCount > state.comments.length;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Center(
        child: Text(
          partial
              ? '已显示 ${state.comments.length} 条，共 ${state.allCount} 条评论'
                    '${loggedIn ? '（其余由接口折叠）' : '（登录后可加载更多）'}'
              : '没有更多评论了',
          style: style,
        ),
      ),
    );
  }
}

class _CommentMatteSkeleton extends StatelessWidget {
  const _CommentMatteSkeleton();

  @override
  Widget build(BuildContext context) {
    return BiliSkeletonScope(
      child: ListView.builder(
        key: const Key('comment-list-skeleton'),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
        itemCount: 4,
        itemBuilder: (context, index) => const Padding(
          padding: EdgeInsets.only(bottom: 20),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              BiliMatteBone(width: 40, height: 40, borderRadius: 20),
              SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        BiliMatteBone(width: 82, height: 9),
                        SizedBox(width: 8),
                        BiliMatteBone(width: 40, height: 9),
                      ],
                    ),
                    SizedBox(height: 10),
                    BiliMatteBone(height: 9),
                    SizedBox(height: 6),
                    FractionallySizedBox(
                      widthFactor: 0.72,
                      child: BiliMatteBone(height: 9),
                    ),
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
