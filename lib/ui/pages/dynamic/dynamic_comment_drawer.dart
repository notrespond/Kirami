import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/comment/ai_comment_detector.dart';
import '../../../core/comment/ai_comment_memory_store.dart';
import '../../../core/content/content_text.dart';
import '../../../core/widgets/pili_loader.dart';
import '../../../core/widgets/pili_toast.dart';
import '../../../models/comment_item.dart';
import '../../../models/dynamic_item.dart';
import '../../../providers/account_provider.dart';
import '../../../providers/ai_comment_provider.dart';
import '../../../providers/dynamic_providers.dart';
import '../../widgets/ai_comment_controls.dart';
import '../../widgets/bili_network_image.dart';
import '../../widgets/comment_composer.dart';
import '../../widgets/comment_fade_once.dart';
import '../../widgets/comment_tile.dart';
import '../../widgets/m3e_controls.dart';

class DynamicCommentDrawer extends ConsumerStatefulWidget {
  const DynamicCommentDrawer({
    super.key,
    required this.item,
    required this.onClose,
    required this.onCommentCountChanged,
  });

  final DynamicItem item;
  final VoidCallback onClose;
  final ValueChanged<int> onCommentCountChanged;

  @override
  ConsumerState<DynamicCommentDrawer> createState() =>
      _DynamicCommentDrawerState();
}

class _DynamicCommentDrawerState extends ConsumerState<DynamicCommentDrawer> {
  final _scroll = ScrollController();

  List<CommentItem> _comments = const [];
  int _mode = 3;
  String? _nextOffset;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  String? _error;
  int _allCount = 0;

  final Set<int> _liked = {};
  final Set<int> _disliked = {};
  final Map<int, int> _likeCounts = {};
  final Set<int> _revealedRpids = {};

  String get _oid => widget.item.commentOid;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (!_scroll.hasClients) return;
      if (_scroll.position.extentAfter < 220) _loadMore();
    });
    _load(reset: true);
  }

  @override
  void didUpdateWidget(covariant DynamicCommentDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_targetKey(oldWidget.item) == _targetKey(widget.item)) return;
    _liked.clear();
    _disliked.clear();
    _likeCounts.clear();
    _revealedRpids.clear();
    _load(reset: true);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  String _targetKey(DynamicItem item) =>
      '${item.commentType}:${item.commentOid}:${item.id}';

  Future<void> _load({bool reset = false}) async {
    if (_oid.isEmpty) {
      setState(() {
        _loading = false;
        _error = '这条动态缺少评论参数';
      });
      return;
    }
    if (reset) {
      _revealedRpids.clear();
      setState(() {
        _loading = true;
        _loadingMore = false;
        _error = null;
        _comments = const [];
        _nextOffset = null;
        _hasMore = true;
      });
    } else {
      if (_loadingMore || !_hasMore) return;
      setState(() {
        _loadingMore = true;
        _error = null;
      });
    }
    try {
      final service = await ref.read(dynamicServiceProvider.future);
      final page = await service.comments(
        type: widget.item.commentType,
        oid: _oid,
        mode: _mode,
        offset: reset ? null : _nextOffset,
      );
      if (!mounted) return;
      final seen = reset
          ? <int>{}
          : _comments.map((comment) => comment.rpid).toSet();
      setState(() {
        for (final c in page.comments) {
          if (c.liked) _liked.add(c.rpid);
          if (c.disliked) _disliked.add(c.rpid);
        }
        _comments = [
          ..._comments,
          ...page.comments.where((comment) => seen.add(comment.rpid)),
        ];
        _nextOffset = page.nextOffset;
        _hasMore = !page.isEnd && page.nextOffset != null;
        _allCount = page.allCount > 0 ? page.allCount : _comments.length;
        _loading = false;
        _loadingMore = false;
      });
      widget.onCommentCountChanged(_allCount);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = '$error';
      });
    }
  }

  void _loadMore() => unawaited(_load());

  Future<void> _sendTopLevel(
    String message,
    List<CommentEmote> emotes,
  ) async {
    final service = await ref.read(dynamicServiceProvider.future);
    var comment = await service.addComment(
      type: widget.item.commentType,
      oid: _oid,
      message: message,
      root: 0,
      parent: 0,
    );
    final usedEmotes = [
      for (final emote in emotes)
        if (message.contains(emote.key)) emote,
    ];
    if (comment.emotes.isEmpty && usedEmotes.isNotEmpty) {
      comment = comment.copyWith(emotes: usedEmotes);
    }
    if (!mounted) return;
    setState(() {
      _comments = [comment, ..._comments];
      _allCount += 1;
    });
    widget.onCommentCountChanged(_allCount);
    PiliToast.show(context, '评论已发布');
  }

  Future<CommentItem?> _submitDynamicReply(
    CommentItem target,
    String message,
    List<CommentEmote> emotes,
  ) async {
    final service = await ref.read(dynamicServiceProvider.future);
    final rootRpid = target.root > 0 ? target.root : target.rpid;
    var reply = await service.addComment(
      type: widget.item.commentType,
      oid: _oid,
      message: message,
      root: rootRpid,
      parent: target.rpid,
    );
    final usedEmotes = [
      for (final emote in emotes)
        if (message.contains(emote.key)) emote,
    ];
    if (reply.emotes.isEmpty && usedEmotes.isNotEmpty) {
      reply = reply.copyWith(emotes: usedEmotes);
    }
    if (!mounted) return reply;
    setState(() {
      _allCount += 1;
      _comments = [
        for (final item in _comments)
          if (item.rpid == rootRpid)
            item.copyWith(replyCount: item.replyCount + 1)
          else
            item,
      ];
    });
    widget.onCommentCountChanged(_allCount);
    PiliToast.show(context, '回复已发布');
    return reply;
  }

  Future<void> _toggleLike(CommentItem comment) async {
    final liked = !_liked.contains(comment.rpid);
    final previousCount = _likeCounts[comment.rpid] ?? comment.likeCount;
    final wasDisliked = _disliked.contains(comment.rpid);
    setState(() {
      if (liked) {
        _liked.add(comment.rpid);
        _disliked.remove(comment.rpid);
        _likeCounts[comment.rpid] = previousCount + 1;
      } else {
        _liked.remove(comment.rpid);
        _likeCounts[comment.rpid] = math.max(0, previousCount - 1);
      }
    });
    try {
      final service = await ref.read(dynamicServiceProvider.future);
      await service.likeComment(
        type: widget.item.commentType,
        oid: _oid,
        rpid: comment.rpid,
        like: liked,
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        if (liked) {
          _liked.remove(comment.rpid);
        } else {
          _liked.add(comment.rpid);
        }
        if (wasDisliked) _disliked.add(comment.rpid);
        _likeCounts[comment.rpid] = previousCount;
      });
      PiliToast.show(context, error is StateError ? error.message : '评论点赞失败');
    }
  }

  Future<void> _toggleDislike(CommentItem comment) async {
    final disliked = !_disliked.contains(comment.rpid);
    final wasLiked = _liked.contains(comment.rpid);
    final previousCount = _likeCounts[comment.rpid] ?? comment.likeCount;
    setState(() {
      if (disliked) {
        _disliked.add(comment.rpid);
        if (wasLiked) {
          _liked.remove(comment.rpid);
          _likeCounts[comment.rpid] = math.max(0, previousCount - 1);
        }
      } else {
        _disliked.remove(comment.rpid);
      }
    });
    try {
      final service = await ref.read(dynamicServiceProvider.future);
      await service.dislikeComment(
        type: widget.item.commentType,
        oid: _oid,
        rpid: comment.rpid,
        dislike: disliked,
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        if (disliked) {
          _disliked.remove(comment.rpid);
        } else {
          _disliked.add(comment.rpid);
        }
        if (wasLiked) _liked.add(comment.rpid);
        _likeCounts[comment.rpid] = previousCount;
      });
      PiliToast.show(context, error is StateError ? error.message : '操作失败');
    }
  }

  Widget _commentTile(
    CommentItem comment, {
    required AiVideoContext aiContext,
    required String userAvatar,
    required String userName,
    List<Widget> trailing = const [],
  }) {
    final effective = comment.copyWith(
      likeCount: _likeCounts[comment.rpid] ?? comment.likeCount,
      liked: _liked.contains(comment.rpid),
      disliked: _disliked.contains(comment.rpid),
    );
    return CommentTile(
      comment: effective,
      aid: int.tryParse(_oid) ?? 0,
      ownerMid: widget.item.author.mid,
      ownerAvatar: widget.item.author.face,
      currentUserAvatar: userAvatar,
      currentUserFallback: userName,
      onLike: () => _toggleLike(effective),
      onDislike: () => _toggleDislike(effective),
      onFetchReplies: (root, page) async {
        final service = await ref.read(dynamicServiceProvider.future);
        return service.replies(
          type: widget.item.commentType,
          oid: _oid,
          root: root,
          page: page,
        );
      },
      onToggleReplyLike: (reply, nextLiked) async {
        final service = await ref.read(dynamicServiceProvider.future);
        await service.likeComment(
          type: widget.item.commentType,
          oid: _oid,
          rpid: reply.rpid,
          like: nextLiked,
        );
      },
      onToggleReplyDislike: (reply, nextDisliked) async {
        final service = await ref.read(dynamicServiceProvider.future);
        await service.dislikeComment(
          type: widget.item.commentType,
          oid: _oid,
          rpid: reply.rpid,
          dislike: nextDisliked,
        );
      },
      onSubmitReply: _submitDynamicReply,
      onReport: (target, reason, content) async {
        final service = await ref.read(dynamicServiceProvider.future);
        await service.reportComment(
          type: widget.item.commentType,
          oid: _oid,
          rpid: target.rpid,
          reason: reason,
          content: content,
        );
      },
      aiVideoContext: aiContext,
      metadataTrailing: trailing,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final account = ref.watch(accountProvider).asData?.value;
    final aiContext = AiVideoContext(ownerMid: widget.item.author.mid);
    final aiConfig = ref.watch(aiCommentConfigProvider);
    final detector = ref.watch(aiCommentDetectorProvider);
    final memory =
        ref.watch(aiCommentMemoryProvider).asData?.value ??
        AiCommentMemoryState();

    var hitCount = 0;
    final results = <AiDetectResult>[];
    for (final comment in _comments) {
      final res = aiConfig.enabled
          ? detector.detect(
              comment,
              videoContext: aiContext,
              config: aiConfig,
              whitelistMids: memory.whitelistMids,
              offenderMids: memory.offenderMids,
            )
          : const AiDetectResult.clean();
      results.add(res);
      if (res.shouldFilter) hitCount++;
    }
    final hideMode =
        aiConfig.enabled && aiConfig.mode == AiCommentFilterMode.hide;
    final visibleIndices = <int>[
      for (var i = 0; i < _comments.length; i++)
        if (!hideMode || !results[i].shouldFilter) i,
    ];

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.24),
            blurRadius: 28,
            offset: const Offset(-8, 0),
          ),
        ],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 8, 4),
              child: Row(
                children: [
                  SizedBox(
                    width: 28,
                    height: 28,
                    child: ClipOval(
                      child: BiliNetworkImage(
                        url: widget.item.author.face,
                        memCacheWidth: 80,
                        preset: BiliImagePreset.avatar,
                        fallbackText: widget.item.author.name,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.item.author.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭评论',
                    onPressed: widget.onClose,
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 14, 6),
              child: Row(
                children: [
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '${formatCount(_allCount)} 条评论',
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
                  const SizedBox(width: 14),
                  M3eSegmentedControl<int>(
                    values: const [3, 2],
                    selected: _mode,
                    height: 32,
                    fontSize: 12,
                    label: (value) => value == 3 ? '最热' : '最新',
                    onSelected: (value) {
                      if (_mode == value) return;
                      setState(() => _mode = value);
                      _load(reset: true);
                    },
                  ),
                  const Spacer(),
                  AiCommentHeaderControl(
                    hitCount: hitCount,
                    videoContext: aiContext,
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: YouTubeCommentComposer(
                fieldKey: const Key('dynamic-comment-input'),
                avatarUrl: account?.avatarUrl ?? '',
                avatarFallback: account?.name ?? '我',
                onSubmitWithEmotes: _sendTopLevel,
              ),
            ),
            Expanded(
              child: _buildFeed(
                visibleIndices: visibleIndices,
                results: results,
                aiContext: aiContext,
                userAvatar: account?.avatarUrl ?? '',
                userName: account?.name ?? '我',
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFeed({
    required List<int> visibleIndices,
    required List<AiDetectResult> results,
    required AiVideoContext aiContext,
    required String userAvatar,
    required String userName,
  }) {
    if (_loading && _comments.isEmpty) {
      return const Center(child: PiliLoader.stream());
    }
    if (_error != null && _comments.isEmpty) {
      return _ErrorState(message: _error!, onRetry: () => _load(reset: true));
    }
    if (visibleIndices.isEmpty) {
      return const Center(child: Text('暂无评论', style: TextStyle(fontSize: 13)));
    }
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
      itemCount: visibleIndices.length + 1,
      itemBuilder: (context, index) {
        if (index < visibleIndices.length) {
          final sourceIndex = visibleIndices[index];
          final comment = _comments[sourceIndex];
          final result = results[sourceIndex];
          return RepaintBoundary(
            key: ValueKey(comment.rpid),
            child: CommentFadeOnce(
              rpid: comment.rpid,
              revealedRpids: _revealedRpids,
              child: AiGuardCommentSlot(
                comment: comment,
                result: result,
                builder: (trailing) => _commentTile(
                  comment,
                  aiContext: aiContext,
                  userAvatar: userAvatar,
                  userName: userName,
                  trailing: trailing,
                ),
              ),
            ),
          );
        }
        if (_loadingMore) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(
              child: SizedBox(width: 18, height: 18, child: PiliLoader.micro()),
            ),
          );
        }
        if (_error != null) {
          return Center(
            child: TextButton(
              onPressed: _loadMore,
              child: const Text('加载更多失败，重试'),
            ),
          );
        }
        if (_hasMore) {
          return Center(
            child: TextButton(
              onPressed: _loadMore,
              child: const Text('加载更多评论'),
            ),
          );
        }
        return const SizedBox(height: 12);
      },
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.error,
              ),
            ),
            const SizedBox(height: 8),
            TextButton(onPressed: onRetry, child: const Text('重试')),
          ],
        ),
      ),
    );
  }
}
