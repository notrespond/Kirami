import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/player/player_session.dart';
import '../../models/danmaku_comment.dart';

import 'package:bilipure/core/widgets/pili_toast.dart';

class DanmakuPoolTab extends StatelessWidget {
  const DanmakuPoolTab({super.key, required this.session});

  final PlayerSession session;

  Future<void> _retry(BuildContext context) async {
    await session.retryDanmaku();
    if (!context.mounted) return;
    final error = session.danmakuError;
    PiliToast.show(
      context,
      error ?? '弹幕已重新加载',
      icon: error == null
          ? Icons.subtitles_rounded
          : Icons.error_outline_rounded,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (session.danmakuError != null) {
      return Center(
        key: const Key('danmaku-pool-error'),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.subtitles_off_rounded,
                size: 26,
                color: cs.onSurfaceVariant,
              ),
              const SizedBox(height: 10),
              Text(
                '弹幕加载失败，点击重试',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 10),
              FilledButton.tonalIcon(
                key: const Key('danmaku-pool-retry'),
                onPressed: () => unawaited(_retry(context)),
                icon: const Icon(Icons.refresh_rounded, size: 15),
                label: const Text('重试', style: TextStyle(fontSize: 11.5)),
              ),
            ],
          ),
        ),
      );
    }
    final comments = session.visibleComments;
    if (comments.isEmpty) {
      return Center(
        child: Text(
          '本视频暂无弹幕',
          style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
        ),
      );
    }
    unawaited(session.ensureLikeStats(comments.take(80)));
    return KeyedSubtree(
      key: const Key('danmaku-pool-list'),
      child: ListView.builder(
        key: PageStorageKey('player-pool-${session.video?.bvid}'),
        padding: const EdgeInsets.symmetric(vertical: 4),
        itemCount: comments.length,
        itemBuilder: (context, index) {
          final comment = comments[index];
          return _DanmakuPoolRow(
            key: ValueKey(
              comment.dmid.isEmpty ? '${comment.time}-$index' : comment.dmid,
            ),
            session: session,
            comment: comment,
          );
        },
      ),
    );
  }
}

class _DanmakuPoolRow extends StatefulWidget {
  const _DanmakuPoolRow({
    super.key,
    required this.session,
    required this.comment,
  });

  final PlayerSession session;
  final DanmakuComment comment;

  @override
  State<_DanmakuPoolRow> createState() => _DanmakuPoolRowState();
}

class _DanmakuPoolRowState extends State<_DanmakuPoolRow> {
  bool _hovered = false;

  Future<void> _toggleLike() async {
    try {
      await widget.session.toggleDanmakuLike(widget.comment);
    } catch (error) {
      if (!mounted) return;
      PiliToast.show(
        context,
        error is StateError ? error.message : '弹幕点赞失败，请稍后重试',
      );
    }
  }

  void _blockUser() {
    widget.session.blockUser(widget.comment.uidHash);
    if (!mounted) return;
    PiliToast.show(context, '已屏蔽该弹幕发送者');
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final comment = widget.comment;
    final info = widget.session.likeInfoFor(comment.dmid);
    final likes = info?.likes ?? comment.likes;
    final liked = info?.liked ?? comment.liked;
    return MouseRegion(
      onEnter: (_) {
        setState(() => _hovered = true);
        unawaited(widget.session.ensureLikeStats([comment]));
      },
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.session.seek(comment.time),
        child: Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          decoration: BoxDecoration(
            color: _hovered ? cs.surfaceContainerHigh : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 43,
                child: Text(
                  _formatTime(comment.time),
                  style: TextStyle(
                    fontSize: 10,
                    color: cs.primary,
                    fontFamily: 'Consolas',
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: comment.color,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  comment.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: cs.onSurface),
                ),
              ),
              const SizedBox(width: 6),
              if (_hovered)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _PoolIconButton(
                      key: const Key('danmaku-pool-like'),
                      icon: liked
                          ? Icons.thumb_up_rounded
                          : Icons.thumb_up_outlined,
                      color: liked ? cs.primary : cs.onSurfaceVariant,
                      onTap: _toggleLike,
                      label: likes?.toString(),
                    ),
                    if (comment.uidHash.isNotEmpty)
                      _PoolIconButton(
                        key: const Key('danmaku-pool-block'),
                        icon: Icons.block_rounded,
                        color: cs.onSurfaceVariant,
                        onTap: _blockUser,
                      ),
                  ],
                )
              else
                Text(
                  _formatSentAt(comment.sentAt),
                  style: TextStyle(
                    fontSize: 9.5,
                    color: cs.onSurfaceVariant.withValues(alpha: 0.72),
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

class _PoolIconButton extends StatelessWidget {
  const _PoolIconButton({
    super.key,
    required this.icon,
    required this.color,
    required this.onTap,
    this.label,
  });

  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  final String? label;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    behavior: HitTestBehavior.opaque,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          if (label != null) ...[
            const SizedBox(width: 2),
            Text(
              label!,
              style: TextStyle(
                fontSize: 9,
                color: color,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ],
      ),
    ),
  );
}

String _formatTime(Duration value) {
  final hours = value.inHours;
  final minutes = value.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
}

String _formatSentAt(DateTime? value) {
  if (value == null) return '';
  final local = value.toLocal();
  return '${local.hour.toString().padLeft(2, '0')}:'
      '${local.minute.toString().padLeft(2, '0')}';
}
