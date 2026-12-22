import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/comment/ai_comment_detector.dart';
import '../../core/comment/ai_comment_memory_store.dart';
import '../../core/content/bili_emote_parser.dart';
import '../../core/content/comment_image_saver.dart';
import '../../core/content/content_text.dart';
import '../../core/network/api_exception.dart';
import '../../core/widgets/pili_context_menu.dart';
import '../../core/widgets/pili_loader.dart';
import '../../core/widgets/pili_popover_menu.dart';
import '../../core/widgets/pili_toast.dart';
import '../../models/comment_item.dart';
import '../../models/comment_thread_tree.dart';
import '../../providers/ai_comment_provider.dart';
import '../../providers/content_providers.dart';
import 'ai_comment_controls.dart';
import 'bili_network_image.dart';
import 'comment_cloud_link_cards.dart';
import 'comment_composer.dart';
import 'comment_message.dart';
import 'skeleton/bili_matte_skeleton.dart';
import 'transient_overlays.dart';

/// Frameless YouTube-style comment item with curved `CustomPainter` branch
/// lines, 2-level local sub-reply nesting, top-right overflow menu, and clean
/// matte level/IP metadata micro-badges.
class CommentTile extends ConsumerStatefulWidget {
  const CommentTile({
    super.key,
    required this.comment,
    required this.aid,
    this.compact = false,
    this.ownerMid = 0,
    this.ownerAvatar = '',
    this.currentUserAvatar = '',
    this.currentUserFallback = '我',
    this.onSeek,
    this.onInsertTimecode,
    this.onReply,
    this.onSubmitReply,
    this.onOpenThread,
    this.liked,
    this.disliked,
    this.onLike,
    this.onDislike,
    this.onFetchReplies,
    this.onToggleReplyLike,
    this.onToggleReplyDislike,
    this.onReport,
    this.onAllowMid,
    this.aiVideoContext,
    this.metadataTrailing = const [],
  });

  final CommentItem comment;
  final int aid;
  final bool compact;
  final int ownerMid;
  final String ownerAvatar;
  final String currentUserAvatar;
  final String currentUserFallback;
  final ValueChanged<Duration>? onSeek;
  final String Function()? onInsertTimecode;
  final ValueChanged<CommentItem>? onReply;
  final Future<CommentItem?> Function(
    CommentItem target,
    String text,
    List<CommentEmote> emotes,
  )?
  onSubmitReply;
  final ValueChanged<CommentItem>? onOpenThread;
  final bool? liked;
  final bool? disliked;
  final VoidCallback? onLike;
  final VoidCallback? onDislike;
  final Future<CommentRepliesPage> Function(int rootRpid, int page)?
  onFetchReplies;
  final Future<void> Function(CommentItem reply, bool nextLiked)?
  onToggleReplyLike;
  final Future<void> Function(CommentItem reply, bool nextDisliked)?
  onToggleReplyDislike;
  final Future<void> Function(CommentItem target, int reason, String content)?
  onReport;
  final VoidCallback? onAllowMid;
  final AiVideoContext? aiVideoContext;
  final List<Widget> metadataTrailing;

  @override
  ConsumerState<CommentTile> createState() => _CommentTileState();
}

class _CommentTileState extends ConsumerState<CommentTile> {
  bool _commentHovered = false;
  bool _menuOpen = false;
  bool _expanded = false;
  bool _loadingReplies = false;
  bool _loadedReplies = false;
  bool _hasMoreReplies = false;
  bool _replyingInline = false;
  int _replyPage = 0;
  int _extraReplyCount = 0;
  String? _replyError;
  List<CommentItem> _replies = const [];
  final Set<int> _likingSubReplies = {};
  final Set<int> _dislikingSubReplies = {};
  final Set<int> _pendingOffenderMids = {};
  bool _offenderFlushScheduled = false;

  @override
  void didUpdateWidget(covariant CommentTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.comment.rpid != widget.comment.rpid) {
      _expanded = false;
      _loadingReplies = false;
      _loadedReplies = false;
      _hasMoreReplies = false;
      _replyingInline = false;
      _replyPage = 0;
      _extraReplyCount = 0;
      _replyError = null;
      _replies = const [];
    }
  }

  void _openSpace(int mid, String uname, String avatarUrl) {
    if (mid <= 0) return;
    TransientOverlays.closeAll();
    context.go(
      Uri(
        path: '/profile',
        queryParameters: {
          'mid': '$mid',
          if (uname.isNotEmpty) 'name': uname,
          if (avatarUrl.isNotEmpty) 'face': avatarUrl,
        },
      ).toString(),
    );
  }

  bool _savingImage = false;

  Future<void> _saveImage(String url) async {
    if (_savingImage) return;
    _savingImage = true;
    try {
      final saved = await saveCommentImage(url);
      if (!mounted) return;
      if (saved != null) {
        PiliToast.show(context, '图片已保存');
      }
    } catch (error) {
      if (!mounted) return;
      PiliToast.show(
        context,
        '保存图片失败：$error',
        icon: Icons.error_outline_rounded,
      );
    } finally {
      _savingImage = false;
    }
  }

  Future<void> _loadReplies({bool more = false}) async {
    if (_loadingReplies) return;
    final targetPage = more ? _replyPage + 1 : 1;
    setState(() {
      _loadingReplies = true;
      _replyError = null;
    });
    try {
      final page = widget.onFetchReplies != null
          ? await widget.onFetchReplies!(widget.comment.rpid, targetPage)
          : await (await ref.read(contentServiceProvider.future)).replies(
              aid: widget.aid,
              root: widget.comment.rpid,
              page: targetPage,
            );
      if (!mounted) return;
      final existingIds = more
          ? _replies.map((item) => item.rpid).toSet()
          : <int>{};
      setState(() {
        _replies = more
            ? [
                ..._replies,
                ...page.replies.where((item) => existingIds.add(item.rpid)),
              ]
            : page.replies;
        _replyPage = page.page;
        _hasMoreReplies = page.hasMore;
        _loadedReplies = true;
        _loadingReplies = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingReplies = false;
        _replyError = '回复加载失败，点击重试';
      });
    }
  }

  void _toggleExpanded() {
    if (widget.onOpenThread != null) {
      widget.onOpenThread!(widget.comment);
      return;
    }
    final next = !_expanded;
    setState(() => _expanded = next);
    if (next &&
        !_loadedReplies &&
        (widget.aid > 0 || widget.onFetchReplies != null)) {
      unawaited(_loadReplies());
    }
  }

  Future<void> _handleReplyTap(CommentItem target) async {
    if (widget.onReply != null) {
      widget.onReply!(target);
      return;
    }
    final narrowViewport = MediaQuery.sizeOf(context).width < 600;
    if (narrowViewport) {
      await showMobileReplySheet(
        context,
        avatarUrl: widget.currentUserAvatar,
        replyToName: target.uname,
        onInsertTimecode: widget.onInsertTimecode,
        onSubmitWithEmotes: (text, emotes) =>
            _submitInlineReply(target, text, emotes),
      );
      return;
    }
    setState(() => _replyingInline = !_replyingInline);
  }

  Future<void> _submitInlineReply(
    CommentItem target,
    String rawText,
    List<CommentEmote> emotes,
  ) async {
    final text = rawText.trim();
    if (text.isEmpty) return;

    final rootRpid = target.root > 0 ? target.root : target.rpid;
    final parentRpid = target.rpid;
    final formattedMessage = widget.compact && !text.startsWith('回复 @')
        ? '回复 @${target.uname} : $text'
        : text;
    final usedEmotes = [
      for (final emote in emotes)
        if (formattedMessage.contains(emote.key)) emote,
    ];

    CommentItem? created;
    if (widget.onSubmitReply != null) {
      created = await widget.onSubmitReply!(
        target,
        formattedMessage,
        usedEmotes,
      );
    } else {
      if (widget.aid <= 0) {
        throw StateError('评论信息尚未就绪');
      }
      final service = await ref.read(contentServiceProvider.future);
      final newRpid = await service.sendComment(
        aid: widget.aid,
        message: formattedMessage,
        root: rootRpid,
        parent: parentRpid,
      );
      created = CommentItem(
        rpid: newRpid,
        root: rootRpid,
        parent: parentRpid,
        mid: 0,
        uname: widget.currentUserFallback,
        avatarUrl: widget.currentUserAvatar,
        message: formattedMessage,
        emotes: usedEmotes,
        pictures: const [],
        likeCount: 0,
        replyCount: 0,
        createdAt: DateTime.now(),
        previewReplies: const [],
        timeLabel: '刚刚',
      );
      ref
          .read(commentFeedProvider(widget.aid).notifier)
          .incrementReplyCount(rootRpid);
    }
    if (!mounted) return;
    if (!widget.compact && created != null) {
      final replyItem = created;
      setState(() {
        _replyingInline = false;
        _expanded = true;
        _extraReplyCount++;
        final base = _loadedReplies ? _replies : widget.comment.previewReplies;
        if (!base.any((item) => item.rpid == replyItem.rpid)) {
          _replies = [...base, replyItem];
        }
        _loadedReplies = true;
      });
    } else {
      setState(() => _replyingInline = false);
    }
  }

  Future<void> _toggleSubReplyLike(CommentItem reply) async {
    if ((widget.aid <= 0 && widget.onToggleReplyLike == null) ||
        !_likingSubReplies.add(reply.rpid)) {
      return;
    }
    final nextLiked = !reply.liked;
    final nextCount = math.max(0, reply.likeCount + (nextLiked ? 1 : -1));
    void patch(CommentItem item) {
      _replies = [
        for (final entry in _replies)
          if (entry.rpid == reply.rpid) item else entry,
      ];
    }

    setState(() {
      patch(
        reply.copyWith(
          liked: nextLiked,
          disliked: nextLiked ? false : reply.disliked,
          likeCount: nextCount,
        ),
      );
    });
    try {
      if (widget.onToggleReplyLike != null) {
        await widget.onToggleReplyLike!(reply, nextLiked);
      } else {
        final service = await ref.read(contentServiceProvider.future);
        await service.likeComment(
          aid: widget.aid,
          rpid: reply.rpid,
          like: nextLiked,
        );
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => patch(reply));
      _showApiError(error, fallback: '点赞失败');
    } finally {
      _likingSubReplies.remove(reply.rpid);
    }
  }

  Future<void> _toggleSubReplyDislike(CommentItem reply) async {
    if ((widget.aid <= 0 && widget.onToggleReplyDislike == null) ||
        !_dislikingSubReplies.add(reply.rpid)) {
      return;
    }
    final nextDisliked = !reply.disliked;
    final nextLiked = nextDisliked ? false : reply.liked;
    final nextCount = (nextDisliked && reply.liked)
        ? math.max(0, reply.likeCount - 1)
        : reply.likeCount;
    void patch(CommentItem item) {
      _replies = [
        for (final entry in _replies)
          if (entry.rpid == reply.rpid) item else entry,
      ];
    }

    setState(() {
      patch(
        reply.copyWith(
          liked: nextLiked,
          disliked: nextDisliked,
          likeCount: nextCount,
        ),
      );
    });
    try {
      if (widget.onToggleReplyDislike != null) {
        await widget.onToggleReplyDislike!(reply, nextDisliked);
      } else {
        final service = await ref.read(contentServiceProvider.future);
        await service.dislikeComment(
          aid: widget.aid,
          rpid: reply.rpid,
          dislike: nextDisliked,
        );
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => patch(reply));
      _showApiError(error, fallback: '点踩失败');
    } finally {
      _dislikingSubReplies.remove(reply.rpid);
    }
  }

  void _showApiError(Object error, {required String fallback}) {
    final message = switch (error) {
      final StateError e => e.message,
      final BiliApiException e when e.message.isNotEmpty => e.message,
      _ => fallback,
    };
    PiliToast.show(context, message, icon: Icons.error_outline_rounded);
  }

  Future<void> _openMoreMenu(BuildContext anchorContext) async {
    final box = anchorContext.findRenderObject() as RenderBox?;
    if (box == null) return;
    const menuWidth = 176.0;
    final bottomRight = box.localToGlobal(
      Offset(box.size.width, box.size.height + 6),
    );
    final showWhitelist = widget.onAllowMid != null || widget.comment.mid > 0;
    setState(() => _menuOpen = true);
    final selected = await showPiliContextMenu<String>(
      context: context,
      globalPosition: Offset(bottomRight.dx - menuWidth, bottomRight.dy),
      width: menuWidth,
      items: [
        PiliPopoverMenuItem(
          value: 'copy',
          label: '复制评论',
          icon: Icons.content_copy_rounded,
          dividerAfter: !showWhitelist,
        ),
        if (showWhitelist)
          const PiliPopoverMenuItem(
            value: 'whitelist',
            label: '误判放行此用户',
            icon: Icons.verified_user_outlined,
            dividerAfter: true,
          ),
        const PiliPopoverMenuItem(
          value: 'report',
          label: '举报评论',
          icon: Icons.flag_outlined,
        ),
      ],
    );
    if (mounted) setState(() => _menuOpen = false);
    if (!mounted || selected == null) return;
    if (selected == 'copy') {
      await Clipboard.setData(ClipboardData(text: widget.comment.message));
      if (mounted) PiliToast.show(context, '已复制评论内容');
    } else if (selected == 'whitelist') {
      if (widget.onAllowMid != null) {
        widget.onAllowMid!();
      } else if (widget.comment.mid > 0) {
        ref
            .read(aiCommentMemoryProvider.notifier)
            .allowMid(widget.comment.mid);
        PiliToast.show(context, '已将 ${widget.comment.uname} 加入净评白名单');
      }
    } else if (selected == 'report') {
      await _promptAndReport();
    }
  }

  Future<void> _promptAndReport() async {
    const reasons = <(int code, String label)>[
      (1, '垃圾广告 / 刷屏'),
      (2, '色情低俗'),
      (4, '引战 / 人身攻击'),
      (9, '违法违规内容'),
      (0, '其他原因'),
    ];
    var picked = reasons.first.$1;
    final noteCtrl = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('举报评论'),
          content: SizedBox(
            width: 340,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final item in reasons)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      picked == item.$1
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_unchecked_rounded,
                      size: 18,
                      color: picked == item.$1
                          ? Theme.of(context).colorScheme.primary
                          : Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    title: Text(item.$2, style: const TextStyle(fontSize: 13)),
                    onTap: () => setDialogState(() => picked = item.$1),
                  ),
                const SizedBox(height: 8),
                TextField(
                  controller: noteCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    hintText: '补充说明（可选）',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogCtx).pop(true),
              child: const Text('提交举报'),
            ),
          ],
        ),
      ),
    );
    final note = noteCtrl.text.trim();
    noteCtrl.dispose();
    if (confirmed != true || !mounted) return;
    try {
      if (widget.onReport != null) {
        await widget.onReport!(widget.comment, picked, note);
      } else if (widget.aid > 0) {
        final service = await ref.read(contentServiceProvider.future);
        await service.reportComment(
          aid: widget.aid,
          rpid: widget.comment.rpid,
          reason: picked,
          content: note,
        );
      }
      if (mounted) PiliToast.show(context, '已提交举报');
    } catch (error) {
      if (mounted) _showApiError(error, fallback: '举报失败');
    }
  }

  void _queueOffender(int mid) {
    if (mid <= 0 || !_pendingOffenderMids.add(mid) || _offenderFlushScheduled) {
      return;
    }
    _offenderFlushScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _offenderFlushScheduled = false;
      if (!mounted || _pendingOffenderMids.isEmpty) return;
      final batch = _pendingOffenderMids.toList();
      _pendingOffenderMids.clear();
      ref.read(aiCommentMemoryProvider.notifier).recordOffenders(batch);
    });
  }

  String _formatCleanTime(CommentItem item) {
    final raw = (item.timeLabel ?? '').trim();
    if (raw.isNotEmpty) {
      return raw.replaceFirst(RegExp(r'发布$'), '').trim();
    }
    return formatRelativeTime(item.createdAt);
  }

  String _formatCleanLocation(String? raw) {
    final value = (raw ?? '').trim();
    if (value.isEmpty) return '';
    return value
        .replaceFirst(RegExp(r'^(IP属地|属地)\s*[:：]?\s*'), '')
        .trim();
  }

  AiDetectResult _evaluateSubAi(
    CommentItem reply, {
    required AiCommentConfig? aiConfig,
    required AiCommentDetector? aiDetector,
    required AiCommentMemoryState? aiMemory,
  }) {
    if (widget.aiVideoContext == null ||
        aiConfig == null ||
        aiDetector == null ||
        aiMemory == null ||
        !aiConfig.enabled) {
      return const AiDetectResult.clean();
    }
    final result = aiDetector.detect(
      reply,
      videoContext: widget.aiVideoContext!,
      config: aiConfig,
      whitelistMids: aiMemory.whitelistMids,
      offenderMids: aiMemory.offenderMids,
    );
    if (result.isHighConfidenceBot &&
        reply.mid > 0 &&
        !aiMemory.offenderMids.contains(reply.mid) &&
        !aiMemory.whitelistMids.contains(reply.mid)) {
      _queueOffender(reply.mid);
    }
    return result;
  }

  Widget _buildSubReplyTile(
    CommentItem reply, {
    required AiDetectResult aiResult,
  }) {
    Widget buildTile(List<Widget> trailing) => CommentTile(
      key: ValueKey(reply.rpid),
      comment: reply,
      aid: widget.aid,
      compact: true,
      ownerMid: widget.ownerMid,
      ownerAvatar: widget.ownerAvatar,
      currentUserAvatar: widget.currentUserAvatar,
      currentUserFallback: widget.currentUserFallback,
      onSeek: widget.onSeek,
      onInsertTimecode: widget.onInsertTimecode,
      liked: reply.liked,
      disliked: reply.disliked,
      onLike: () => unawaited(_toggleSubReplyLike(reply)),
      onDislike: () => unawaited(_toggleSubReplyDislike(reply)),
      onReply: widget.onReply,
      onSubmitReply: (target, text, emotes) async {
        final rootRpid = widget.comment.rpid;
        final formatted = text.startsWith('回复 @')
            ? text
            : '回复 @${target.uname} : $text';
        final usedEmotes = [
          for (final emote in emotes)
            if (formatted.contains(emote.key)) emote,
        ];
        CommentItem? created;
        if (widget.onSubmitReply != null) {
          created = await widget.onSubmitReply!(target, formatted, usedEmotes);
        } else {
          final service = await ref.read(contentServiceProvider.future);
          final newRpid = await service.sendComment(
            aid: widget.aid,
            message: formatted,
            root: rootRpid,
            parent: target.rpid,
          );
          created = CommentItem(
            rpid: newRpid,
            root: rootRpid,
            parent: target.rpid,
            mid: 0,
            uname: widget.currentUserFallback,
            avatarUrl: widget.currentUserAvatar,
            message: formatted,
            emotes: usedEmotes,
            pictures: const [],
            likeCount: 0,
            replyCount: 0,
            createdAt: DateTime.now(),
            previewReplies: const [],
            timeLabel: '刚刚',
          );
          ref
              .read(commentFeedProvider(widget.aid).notifier)
              .incrementReplyCount(rootRpid);
        }
        if (!mounted) return created;
        if (created != null) {
          final replyItem = created;
          setState(() {
            _extraReplyCount++;
            if (!_replies.any((item) => item.rpid == replyItem.rpid)) {
              _replies = [..._replies, replyItem];
            }
          });
        }
        return created;
      },
      onReport: widget.onReport,
      metadataTrailing: trailing,
    );

    if (widget.aiVideoContext == null) {
      return RepaintBoundary(
        key: ValueKey(reply.rpid),
        child: buildTile(const []),
      );
    }
    return RepaintBoundary(
      key: ValueKey(reply.rpid),
      child: AiGuardCommentSlot(
        comment: reply,
        result: aiResult,
        compact: true,
        builder: buildTile,
      ),
    );
  }

  Widget _buildThreadBranch(
    CommentThreadBranch branch, {
    required Color lineColor,
    required Map<int, AiDetectResult> aiResults,
  }) {
    final parent = branch.comment;
    final children = branch.children;
    final hasChildren = children.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Stack(
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _ThreadCurvePainter(
                  color: lineColor,
                  passThroughXs: const [20.0],
                  branchX: 20.0,
                  targetX: 40.0,
                  targetY: 16.0,
                  radius: 12.0,
                  branchStopsTrunk: false,
                  subTrunkStart: hasChildren ? (56.0, 32.0) : null,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(left: 44, top: 4),
              child: _buildSubReplyTile(
                parent,
                aiResult: aiResults[parent.rpid] ?? const AiDetectResult.clean(),
              ),
            ),
          ],
        ),
        for (var j = 0; j < children.length; j++)
          Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _ThreadCurvePainter(
                    color: lineColor,
                    passThroughXs: [20.0, if (j < children.length - 1) 56.0],
                    branchX: 56.0,
                    targetX: 74.0,
                    targetY: 16.0,
                    radius: 10.0,
                    branchStopsTrunk: j == children.length - 1,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: 78, top: 4),
                child: _buildSubReplyTile(
                  children[j],
                  aiResult:
                      aiResults[children[j].rpid] ??
                      const AiDetectResult.clean(),
                ),
              ),
            ],
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final comment = widget.comment;
    final isOwner = widget.ownerMid > 0 && comment.mid == widget.ownerMid;
    final isLiked = widget.liked ?? comment.liked;
    final isDisliked = widget.disliked ?? comment.disliked;
    final avatarSize = widget.compact ? 24.0 : 40.0;
    final avatarGap = widget.compact ? 10.0 : 16.0;
    final bottomSpace = widget.compact ? 10.0 : 22.0;
    final timeDesc = _formatCleanTime(comment);
    final location = _formatCleanLocation(comment.location);
    final totalReplies = math.max(
      comment.replyCount + _extraReplyCount,
      math.max(comment.previewReplies.length, _replies.length),
    );
    final rawReplies = _loadedReplies ? _replies : comment.previewReplies;
    final solidSurface = cs.surface.withValues(alpha: 1.0);
    final solidOutline = cs.outlineVariant.a < 1.0
        ? cs.onSurfaceVariant.withValues(alpha: 1.0)
        : cs.outlineVariant;
    final lineColor = Color.lerp(
      solidSurface,
      solidOutline,
      0.42,
    )!.withValues(alpha: 1.0);

    final hasAiContext = !widget.compact && widget.aiVideoContext != null;
    final aiConfig = hasAiContext ? ref.watch(aiCommentConfigProvider) : null;
    final aiDetector = hasAiContext
        ? ref.watch(aiCommentDetectorProvider)
        : null;
    final aiMemory = hasAiContext
        ? (ref.watch(aiCommentMemoryProvider).asData?.value ??
              AiCommentMemoryState())
        : null;

    final visibleReplies = <CommentItem>[];
    final subAiResults = <int, AiDetectResult>{};
    if (!widget.compact && _expanded && rawReplies.isNotEmpty) {
      final hideAi =
          aiConfig != null &&
          aiConfig.enabled &&
          aiConfig.mode == AiCommentFilterMode.hide;
      for (final reply in rawReplies) {
        final res = _evaluateSubAi(
          reply,
          aiConfig: aiConfig,
          aiDetector: aiDetector,
          aiMemory: aiMemory,
        );
        if (hideAi && res.shouldFilter) continue;
        visibleReplies.add(reply);
        subAiResults[reply.rpid] = res;
      }
    }
    final branches = (!widget.compact && _expanded && visibleReplies.isNotEmpty)
        ? buildCommentThreadTree(visibleReplies, rootRpid: comment.rpid)
        : const <CommentThreadBranch>[];
    final showRootTrunk = !widget.compact && totalReplies > 0;
    final hasMoreToFetch =
        _loadingReplies ||
        _hasMoreReplies ||
        (!_loadedReplies && totalReplies > rawReplies.length);

    final rootBody = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _CommentAvatar(
          size: avatarSize,
          url: comment.avatarUrl,
          fallbackText: comment.uname,
          enabled: comment.mid > 0,
          onTap: () => _openSpace(comment.mid, comment.uname, comment.avatarUrl),
        ),
        SizedBox(width: avatarGap),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (comment.pinned) ...[
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.push_pin_rounded,
                      size: 12,
                      color: cs.onSurfaceVariant,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '由 UP 主置顶',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
              ],
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 3,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          MouseRegion(
                            cursor: comment.mid > 0
                                ? SystemMouseCursors.click
                                : SystemMouseCursors.basic,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => _openSpace(
                                comment.mid,
                                comment.uname,
                                comment.avatarUrl,
                              ),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 168),
                                child: Text(
                                  comment.uname,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: widget.compact ? 12 : 13,
                                    fontWeight: FontWeight.w500,
                                    color: comment.isVip
                                        ? cs.primary
                                        : cs.onSurface.withValues(
                                            alpha: widget.compact ? 0.92 : 1.0,
                                          ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          _LevelMicroBadge(
                            level: comment.memberLevel,
                            isSenior: comment.isSeniorMember,
                          ),
                          if (isOwner)
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color: cs.secondaryContainer,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5.5,
                                  vertical: 1.5,
                                ),
                                child: Text(
                                  'UP主',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                    color: cs.onSecondaryContainer,
                                    height: 1.1,
                                  ),
                                ),
                              ),
                            ),
                          Text(
                            timeDesc,
                            style: TextStyle(
                              fontSize: widget.compact ? 11.5 : 12,
                              color: cs.onSurfaceVariant.withValues(alpha: 0.72),
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          if (location.isNotEmpty)
                            _IpLocationChip(location: location),
                          ...widget.metadataTrailing,
                        ],
                      ),
                    ),
                  ),
                  Builder(
                    builder: (btnCtx) => _CircleActionButton(
                      key: Key('comment-more-${comment.rpid}'),
                      tooltip: '更多操作',
                      icon: Icons.more_vert_rounded,
                      size: 26,
                      iconSize: 15,
                      inactiveColor: cs.onSurfaceVariant.withValues(
                        alpha: _commentHovered || _menuOpen ? 0.92 : 0.45,
                      ),
                      onTap: () => unawaited(_openMoreMenu(btnCtx)),
                    ),
                  ),
                ],
              ),
              SizedBox(height: widget.compact ? 3 : 4),
              CommentMessage(
                message: widget.compact
                    ? BiliEmoteParser.stripLeadingReplyPrefix(comment.message)
                    : comment.message,
                emotes: comment.emotes,
                biliJumpUrls: comment.biliJumpUrls,
                onSeek: widget.onSeek,
                highlightReplyMention: widget.compact,
                style: TextStyle(
                  fontSize: widget.compact ? 13 : 14,
                  fontWeight: FontWeight.w400,
                  height: widget.compact ? 1.48 : 1.55,
                  color: cs.onSurface.withValues(
                    alpha: widget.compact ? 0.90 : 1.0,
                  ),
                ),
              ),
              AutoCloudLinkCards(
                text: comment.message,
                jumpUrls: comment.jumpUrls,
                compact: widget.compact,
                padding: EdgeInsets.only(top: widget.compact ? 4 : 6),
              ),
              if (comment.pictures.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final picture in comment.pictures)
                      _CommentPictureThumb(
                        url: picture.url,
                        onOpen: () => showCommentImage(context, picture.url),
                        onSave: () => unawaited(_saveImage(picture.url)),
                      ),
                  ],
                ),
              ],
              SizedBox(height: widget.compact ? 4 : 6),
              Row(
                children: [
                  _CircleActionButton(
                    tooltip: isLiked ? '取消点赞' : '点赞',
                    icon: isLiked
                        ? Icons.thumb_up_rounded
                        : Icons.thumb_up_outlined,
                    active: isLiked,
                    activeColor: cs.primary,
                    size: widget.compact ? 26 : 30,
                    iconSize: widget.compact ? 14 : 16,
                    onTap: widget.onLike,
                  ),
                  if (comment.likeCount > 0) ...[
                    Text(
                      formatCount(comment.likeCount),
                      style: TextStyle(
                        fontSize: widget.compact ? 11.5 : 12,
                        color: isLiked ? cs.primary : cs.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],
                  _CircleActionButton(
                    tooltip: isDisliked ? '取消点踩' : '点踩',
                    icon: isDisliked
                        ? Icons.thumb_down_rounded
                        : Icons.thumb_down_outlined,
                    active: isDisliked,
                    activeColor: cs.onSurface,
                    size: widget.compact ? 26 : 30,
                    iconSize: widget.compact ? 14 : 16,
                    onTap: widget.onDislike,
                  ),
                  if (comment.upLiked) ...[
                    const SizedBox(width: 4),
                    _UpLikedHeartAvatar(
                      avatarUrl: widget.ownerAvatar,
                      surfaceColor: cs.surface,
                    ),
                  ],
                  const SizedBox(width: 4),
                  _ReplyPillButton(
                    key: const Key('comment-quick-reply'),
                    compact: widget.compact,
                    onTap: () => unawaited(_handleReplyTap(comment)),
                  ),
                ],
              ),
              if (_replyingInline)
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 4),
                  child: YouTubeCommentComposer(
                    key: Key('inline-reply-${comment.rpid}'),
                    avatarUrl: widget.currentUserAvatar,
                    avatarFallback: widget.currentUserFallback,
                    hintText: '回复 @${comment.uname}…',
                    submitLabel: '回复',
                    compact: true,
                    autofocus: true,
                    alwaysShowActions: true,
                    onInsertTimecode: widget.onInsertTimecode,
                    onCancel: () => setState(() => _replyingInline = false),
                    onSubmitWithEmotes: (text, emotes) =>
                        _submitInlineReply(comment, text, emotes),
                  ),
                ),
            ],
          ),
        ),
      ],
    );

    return MouseRegion(
      onEnter: (_) {
        if (!_commentHovered) setState(() => _commentHovered = true);
      },
      onExit: (_) {
        if (_commentHovered) setState(() => _commentHovered = false);
      },
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomSpace),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            showRootTrunk
                ? Stack(
                    children: [
                      Positioned(
                        left: 0,
                        top: 44,
                        bottom: 0,
                        width: 40,
                        child: CustomPaint(
                          painter: _ThreadCurvePainter(
                            color: lineColor,
                            passThroughXs: const [20.0],
                          ),
                        ),
                      ),
                      rootBody,
                    ],
                  )
                : rootBody,
            if (!widget.compact && totalReplies > 0 && !_expanded)
              Stack(
                children: [
                  Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    width: 48,
                    child: CustomPaint(
                      painter: _ThreadCurvePainter(
                        color: lineColor,
                        branchX: 20.0,
                        targetX: 40.0,
                        targetY: 15.0,
                        radius: 12.0,
                        branchStopsTrunk: true,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(left: 44),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: _RepliesTogglePill(
                        count: totalReplies,
                        expanded: false,
                        upReplied: comment.upReplied,
                        ownerAvatar: widget.ownerAvatar,
                        onTap: _toggleExpanded,
                      ),
                    ),
                  ),
                ],
              ),
            if (!widget.compact && totalReplies > 0 && _expanded) ...[
              for (final branch in branches)
                _buildThreadBranch(
                  branch,
                  lineColor: lineColor,
                  aiResults: subAiResults,
                ),
              if (_loadingReplies)
                _SubReplyLoadingSkeleton(
                  key: Key('comment-sub-reply-skeleton-${comment.rpid}'),
                  lineColor: lineColor,
                  count: (totalReplies - visibleReplies.length).clamp(1, 3),
                )
              else
                Stack(
                  children: [
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,
                      width: 48,
                      child: CustomPaint(
                        painter: _ThreadCurvePainter(
                          color: lineColor,
                          branchX: 20.0,
                          targetX: 40.0,
                          targetY: 17.0,
                          radius: 12.0,
                          branchStopsTrunk: true,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(left: 44, top: 2),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _ThreadActionPill(
                            key: Key('comment-collapse-thread-${comment.rpid}'),
                            icon: Icons.keyboard_arrow_up_rounded,
                            label: '收起回复',
                            onTap: _toggleExpanded,
                          ),
                          if (_replyError != null)
                            _ThreadActionPill(
                              label: _replyError!,
                              onTap: () => unawaited(
                                _loadReplies(more: _replyPage > 0),
                              ),
                            )
                          else if (hasMoreToFetch)
                            _ThreadActionPill(
                              label: '显示更多回复',
                              onTap: () => unawaited(
                                _loadReplies(more: _loadedReplies),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Paints vertical pass-through trunks and smooth YouTube quarter-circle elbow
/// connectors (`╰─`) anchored directly to avatar centers.
@visibleForTesting
typedef ThreadCurvePainter = _ThreadCurvePainter;

class _ThreadCurvePainter extends CustomPainter {
  const _ThreadCurvePainter({
    required this.color,
    this.passThroughXs = const [],
    this.branchX,
    this.targetX,
    this.targetY,
    this.radius = 12.0,
    this.branchStopsTrunk = false,
    this.subTrunkStart,
  });

  final Color color;
  final List<double> passThroughXs;
  final double? branchX;
  final double? targetX;
  final double? targetY;
  final double radius;
  final bool branchStopsTrunk;
  final (double x, double topY)? subTrunkStart;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color.withValues(alpha: 1.0)
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.butt
      ..strokeJoin = StrokeJoin.round;

    for (final x in passThroughXs) {
      if (branchStopsTrunk && branchX == x) continue;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }

    final subStart = subTrunkStart;
    if (subStart != null && subStart.$2 < size.height) {
      canvas.drawLine(
        Offset(subStart.$1, subStart.$2),
        Offset(subStart.$1, size.height),
        paint,
      );
    }

    final bx = branchX;
    final tx = targetX;
    if (bx != null && tx != null && tx > bx) {
      final cy = (targetY ?? size.height / 2).clamp(0.0, size.height);
      final r = math.min(radius, math.min(tx - bx, cy)).clamp(0.0, radius);
      final trunkContinues = !branchStopsTrunk && passThroughXs.contains(bx);
      final path = Path();
      if (trunkContinues) {
        // Branch off cleanly below the continuous vertical trunk to avoid any
        // overlapping double-stroke above the elbow tangent.
        path.moveTo(bx, cy - r);
      } else {
        path.moveTo(bx, 0);
        if (cy - r > 0) {
          path.lineTo(bx, cy - r);
        }
      }
      if (r > 0) {
        path.quadraticBezierTo(bx, cy, bx + r, cy);
      }
      path.lineTo(tx, cy);
      canvas.drawPath(path, paint);
    }
  }

  static bool _sameXs(List<double> a, List<double> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  bool shouldRepaint(covariant _ThreadCurvePainter oldDelegate) =>
      color != oldDelegate.color ||
      branchX != oldDelegate.branchX ||
      targetX != oldDelegate.targetX ||
      targetY != oldDelegate.targetY ||
      radius != oldDelegate.radius ||
      branchStopsTrunk != oldDelegate.branchStopsTrunk ||
      subTrunkStart != oldDelegate.subTrunkStart ||
      !_sameXs(passThroughXs, oldDelegate.passThroughXs);
}

class _LevelMicroBadge extends StatelessWidget {
  const _LevelMicroBadge({required this.level, required this.isSenior});

  final int level;
  final bool isSenior;

  static Color _baseColorFor(int level) {
    if (level >= 6) return const Color(0xFFFF9E7D);
    if (level == 5) return const Color(0xFFFFB774);
    if (level == 4) return const Color(0xFF7AD6A8);
    if (level == 3) return const Color(0xFF7CC4FA);
    return const Color(0xFFAEB6C2);
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final clamped = level.clamp(0, 6);
    final base = _baseColorFor(clamped);
    final fg = dark ? base : Color.lerp(base, Colors.black, 0.42)!;
    final bg = base.withValues(alpha: dark ? 0.16 : 0.20);
    final label = (clamped >= 6 && isSenior) ? 'Lv6⚡' : 'Lv$clamped';

    return DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            height: 1.1,
            color: fg,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

class _IpLocationChip extends StatelessWidget {
  const _IpLocationChip({required this.location});

  final String location;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.location_on_outlined,
              size: 10,
              color: cs.onSurface.withValues(alpha: 0.68),
            ),
            const SizedBox(width: 2),
            Text(
              location,
              style: TextStyle(
                fontSize: 10.5,
                height: 1.1,
                color: cs.onSurface.withValues(alpha: 0.78),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CommentAvatar extends StatefulWidget {
  const _CommentAvatar({
    required this.size,
    required this.url,
    required this.fallbackText,
    required this.enabled,
    required this.onTap,
  });

  final double size;
  final String url;
  final String fallbackText;
  final bool enabled;
  final VoidCallback onTap;

  @override
  State<_CommentAvatar> createState() => _CommentAvatarState();
}

class _CommentAvatarState extends State<_CommentAvatar> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final radius = widget.size / 2;
    return MouseRegion(
      cursor: widget.enabled
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) {
        if (widget.enabled && !_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? widget.onTap : null,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            boxShadow: _hovered
                ? [
                    BoxShadow(
                      color: cs.primary.withValues(alpha: 0.45),
                      spreadRadius: 1,
                    ),
                  ]
                : null,
          ),
          child: SizedBox(
            width: widget.size,
            height: widget.size,
            child: ClipOval(
              child: BiliNetworkImage(
                url: widget.url,
                memCacheWidth: widget.size >= 36 ? 96 : 64,
                preset: BiliImagePreset.avatar,
                fallbackText: widget.fallbackText,
                fadeInDuration: Duration.zero,
                fadeOutDuration: Duration.zero,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CircleActionButton extends StatefulWidget {
  const _CircleActionButton({
    super.key,
    required this.tooltip,
    required this.icon,
    this.active = false,
    this.activeColor,
    this.inactiveColor,
    this.size = 32,
    this.iconSize = 16,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final bool active;
  final Color? activeColor;
  final Color? inactiveColor;
  final double size;
  final double iconSize;
  final VoidCallback? onTap;

  @override
  State<_CircleActionButton> createState() => _CircleActionButtonState();
}

class _CircleActionButtonState extends State<_CircleActionButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final iconColor = widget.active
        ? (widget.activeColor ?? cs.primary)
        : (widget.inactiveColor ?? cs.onSurfaceVariant);
    final button = MouseRegion(
      cursor: widget.onTap != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) {
        if (!_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          width: widget.size,
          height: widget.size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _hovered ? cs.surfaceContainerHigh : Colors.transparent,
            borderRadius: BorderRadius.circular(widget.size / 2),
          ),
          child: Icon(widget.icon, size: widget.iconSize, color: iconColor),
        ),
      ),
    );
    if (widget.onTap == null) return button;
    return Tooltip(message: widget.tooltip, child: button);
  }
}

class _UpLikedHeartAvatar extends StatelessWidget {
  const _UpLikedHeartAvatar({
    required this.avatarUrl,
    required this.surfaceColor,
  });

  final String avatarUrl;
  final Color surfaceColor;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: 'UP 主觉得很赞',
      child: SizedBox(
        width: 22,
        height: 20,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: 0,
              top: 1,
              width: 18,
              height: 18,
              child: ClipOval(
                child: avatarUrl.isEmpty
                    ? ColoredBox(
                        color: cs.secondaryContainer,
                        child: Center(
                          child: Text(
                            'UP',
                            style: TextStyle(
                              fontSize: 7.5,
                              fontWeight: FontWeight.w600,
                              color: cs.onSecondaryContainer,
                            ),
                          ),
                        ),
                      )
                    : BiliNetworkImage(
                        url: avatarUrl,
                        memCacheWidth: 48,
                        preset: BiliImagePreset.avatar,
                        fallbackText: 'UP',
                        fadeInDuration: Duration.zero,
                        fadeOutDuration: Duration.zero,
                      ),
              ),
            ),
            Positioned(
              right: -1,
              bottom: -1,
              child: Container(
                width: 12,
                height: 12,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: surfaceColor,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Icon(
                  Icons.favorite_rounded,
                  size: 10,
                  color: Color(0xFFFF3B5C),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReplyPillButton extends StatefulWidget {
  const _ReplyPillButton({
    super.key,
    this.compact = false,
    required this.onTap,
  });

  final bool compact;
  final VoidCallback onTap;

  @override
  State<_ReplyPillButton> createState() => _ReplyPillButtonState();
}

class _ReplyPillButtonState extends State<_ReplyPillButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final height = widget.compact ? 24.0 : 28.0;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        if (!_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOutCubic,
          height: height,
          padding: EdgeInsets.symmetric(horizontal: widget.compact ? 8 : 10),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _hovered
                ? cs.primary.withValues(alpha: 0.10)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(_hovered ? 8 : height / 2),
          ),
          child: Text(
            '回复',
            style: TextStyle(
              fontSize: widget.compact ? 11.5 : 12,
              fontWeight: FontWeight.w500,
              color: _hovered ? cs.primary : cs.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}

class _RepliesTogglePill extends StatefulWidget {
  const _RepliesTogglePill({
    required this.count,
    required this.expanded,
    required this.upReplied,
    required this.ownerAvatar,
    required this.onTap,
  });

  final int count;
  final bool expanded;
  final bool upReplied;
  final String ownerAvatar;
  final VoidCallback onTap;

  @override
  State<_RepliesTogglePill> createState() => _RepliesTogglePillState();
}

class _RepliesTogglePillState extends State<_RepliesTogglePill> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        if (!_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOutCubic,
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: _hovered
                ? cs.primary.withValues(alpha: 0.10)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(15),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                widget.expanded
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.keyboard_arrow_down_rounded,
                size: 18,
                color: cs.primary,
              ),
              if (widget.upReplied) ...[
                const SizedBox(width: 4),
                SizedBox(
                  width: 18,
                  height: 18,
                  child: ClipOval(
                    child: widget.ownerAvatar.isEmpty
                        ? ColoredBox(
                            color: cs.secondaryContainer,
                            child: Center(
                              child: Text(
                                'UP',
                                style: TextStyle(
                                  fontSize: 7.5,
                                  fontWeight: FontWeight.w600,
                                  color: cs.onSecondaryContainer,
                                ),
                              ),
                            ),
                          )
                        : BiliNetworkImage(
                            url: widget.ownerAvatar,
                            memCacheWidth: 48,
                            preset: BiliImagePreset.avatar,
                            fallbackText: 'UP',
                            fadeInDuration: Duration.zero,
                            fadeOutDuration: Duration.zero,
                          ),
                  ),
                ),
                Text(
                  ' · ',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: cs.primary,
                  ),
                ),
              ] else
                const SizedBox(width: 4),
              Text(
                '${formatCount(widget.count)} 条回复',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: cs.primary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThreadActionPill extends StatefulWidget {
  const _ThreadActionPill({
    super.key,
    this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData? icon;
  final String label;
  final VoidCallback onTap;

  @override
  State<_ThreadActionPill> createState() => _ThreadActionPillState();
}

class _ThreadActionPillState extends State<_ThreadActionPill> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        if (!_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOutCubic,
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: _hovered
                ? cs.primary.withValues(alpha: 0.10)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(15),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.icon != null) ...[
                Icon(widget.icon, size: 17, color: cs.primary),
                const SizedBox(width: 4),
              ],
              Text(
                widget.label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: cs.primary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SubReplyLoadingSkeleton extends StatelessWidget {
  const _SubReplyLoadingSkeleton({
    super.key,
    required this.lineColor,
    required this.count,
  });

  final Color lineColor;
  final int count;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return BiliSkeletonScope(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < count; i++)
            if (i == 0)
              Stack(
                children: [
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _ThreadCurvePainter(
                        color: lineColor,
                        branchX: 20.0,
                        targetX: 40.0,
                        targetY: 16.0,
                        radius: 12.0,
                        branchStopsTrunk: true,
                      ),
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.only(left: 44, top: 4, bottom: 14),
                    child: _SubReplySkeletonItem(),
                  ),
                ],
              )
            else
              const Padding(
                padding: EdgeInsets.only(left: 44, top: 4, bottom: 14),
                child: _SubReplySkeletonItem(),
              ),
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 8),
            child: Center(
              child: PiliLoader.micro(
                size: 20,
                color: cs.onSurfaceVariant.withValues(alpha: 0.72),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SubReplySkeletonItem extends StatelessWidget {
  const _SubReplySkeletonItem();

  @override
  Widget build(BuildContext context) {
    return const Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        BiliMatteBone(width: 24, height: 24, borderRadius: 12),
        SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: EdgeInsets.only(top: 2),
                child: FractionallySizedBox(
                  widthFactor: 0.28,
                  child: BiliMatteBone(height: 11, borderRadius: 5.5),
                ),
              ),
              SizedBox(height: 8),
              BiliMatteBone(height: 11, borderRadius: 5.5),
              SizedBox(height: 6),
              BiliMatteBone(height: 11, borderRadius: 5.5),
              SizedBox(height: 8),
              Row(
                children: [
                  BiliMatteBone(width: 34, height: 12, borderRadius: 6),
                  SizedBox(width: 10),
                  BiliMatteBone(width: 34, height: 12, borderRadius: 6),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CommentPictureThumb extends StatefulWidget {
  const _CommentPictureThumb({
    required this.url,
    required this.onOpen,
    required this.onSave,
  });

  final String url;
  final VoidCallback onOpen;
  final VoidCallback onSave;

  @override
  State<_CommentPictureThumb> createState() => _CommentPictureThumbState();
}

class _CommentPictureThumbState extends State<_CommentPictureThumb> {
  bool _hovered = false;

  Future<void> _showContextMenu(BuildContext context, Offset globalPos) async {
    final action = await showPiliContextMenu<String>(
      context: context,
      globalPosition: globalPos,
      width: 152,
      items: const [
        PiliPopoverMenuItem(
          value: 'open',
          label: '查看大图',
          icon: Icons.open_in_full_rounded,
        ),
        PiliPopoverMenuItem(
          value: 'save',
          label: '保存图片',
          icon: Icons.download_rounded,
        ),
      ],
    );
    if (!mounted) return;
    if (action == 'open') widget.onOpen();
    if (action == 'save') widget.onSave();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        if (!_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: GestureDetector(
        onTap: widget.onOpen,
        onSecondaryTapDown: (details) =>
            unawaited(_showContextMenu(context, details.globalPosition)),
        child: Stack(
          children: [
            SizedBox(
              width: 96,
              height: 72,
              child: BiliNetworkImage(
                url: widget.url,
                memCacheWidth: 320,
                preset: BiliImagePreset.original,
                borderRadius: BorderRadius.circular(8),
                fadeInDuration: Duration.zero,
                fadeOutDuration: Duration.zero,
              ),
            ),
            if (_hovered)
              Positioned(
                right: 4,
                bottom: 4,
                child: Tooltip(
                  message: '保存图片',
                  child: GestureDetector(
                    onTap: widget.onSave,
                    child: Container(
                      width: 24,
                      height: 24,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: cs.scrim.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.download_rounded,
                        size: 14,
                        color: Colors.white,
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
}
