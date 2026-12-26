import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/content/content_text.dart';
import '../../core/player/video_action_service.dart';
import '../../core/network/api_exception.dart';
import '../../models/video_detail.dart';
import '../../providers/account_provider.dart';
import '../../providers/content_providers.dart';
import '../../providers/player_providers.dart';
import 'bili_network_image.dart';

import 'package:bilipure/core/widgets/pili_toast.dart';

import 'video_action_modals.dart';

class VideoDetailActions extends ConsumerStatefulWidget {
  const VideoDetailActions({
    super.key,
    required this.video,
    required this.position,
    this.onCache,
  });

  final VideoDetail video;
  final Duration position;
  final VoidCallback? onCache;

  @override
  ConsumerState<VideoDetailActions> createState() => _VideoDetailActionsState();
}

class _VideoDetailActionsState extends ConsumerState<VideoDetailActions> {
  bool _liked = false;
  bool _favorited = false;
  bool _following = false;
  int _coinsGiven = 0;
  late int _likeCount;
  late int _coinCount;
  late int _favoriteCount;
  int? _coinBalance;
  bool _relationLoading = false;
  bool _relationLoaded = false;
  bool _relationScheduled = false;
  int _actionGeneration = 0;

  bool _isCurrentTarget(int aid, int ownerMid, int? accountMid, int gen) =>
      mounted &&
      gen == _actionGeneration &&
      widget.video.aid == aid &&
      widget.video.ownerMid == ownerMid &&
      ref.read(accountProvider).asData?.value?.mid == accountMid;

  @override
  void initState() {
    super.initState();
    _likeCount = widget.video.likeCount;
    _coinCount = widget.video.coinCount;
    _favoriteCount = widget.video.favoriteCount;
  }

  @override
  void didUpdateWidget(covariant VideoDetailActions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.video.aid != widget.video.aid ||
        oldWidget.video.ownerMid != widget.video.ownerMid) {
      _liked = false;
      _favorited = false;
      _following = false;
      _coinsGiven = 0;
      _likeCount = widget.video.likeCount;
      _coinCount = widget.video.coinCount;
      _favoriteCount = widget.video.favoriteCount;
      _relationLoading = false;
      _relationLoaded = false;
      _relationScheduled = false;
      _actionGeneration++;
    }
  }

  Future<void> _loadRelation() async {
    if (_relationLoading) return;
    final account = ref.read(accountProvider).asData?.value;
    if (account == null) return;
    final aid = widget.video.aid;
    final ownerMid = widget.video.ownerMid;
    final accountMid = account.mid;
    final gen = _actionGeneration;
    _relationLoading = true;
    try {
      final service = await ref.read(videoActionServiceProvider.future);
      final relation = await service.relationState(aid);
      if (!_isCurrentTarget(aid, ownerMid, accountMid, gen)) return;
      setState(() {
        _liked = relation.liked;
        _favorited = relation.favorited;
        _following = relation.following;
        _coinsGiven = relation.coinCount;
        _relationLoaded = true;
      });
    } catch (error) {
      if (!_isCurrentTarget(aid, ownerMid, accountMid, gen)) return;
      setState(() => _relationLoaded = true);
      _toast(_errorText(error), error: true);
    } finally {
      if (gen == _actionGeneration) {
        _relationLoading = false;
      }
    }
  }

  bool _requireLogin() {
    final account = ref.read(accountProvider).asData?.value;
    if (account == null) {
      _toast('请先登录后再操作');
      return false;
    }
    return true;
  }

  Future<void> _toggleLike() async {
    if (!_requireLogin()) return;
    final aid = widget.video.aid;
    final ownerMid = widget.video.ownerMid;
    final accountMid = ref.read(accountProvider).asData?.value?.mid;
    final gen = _actionGeneration;
    final next = !_liked;
    try {
      final service = await ref.read(videoActionServiceProvider.future);
      await service.like(aid: aid, liked: next);
      if (!_isCurrentTarget(aid, ownerMid, accountMid, gen)) return;
      setState(() {
        _liked = next;
        _likeCount = math.max(0, _likeCount + (next ? 1 : -1));
      });
    } catch (error) {
      if (!_isCurrentTarget(aid, ownerMid, accountMid, gen)) return;
      _toast(_errorText(error), error: true);
    }
  }

  Future<void> _triple() async {
    if (!_requireLogin()) return;
    final aid = widget.video.aid;
    final ownerMid = widget.video.ownerMid;
    final accountMid = ref.read(accountProvider).asData?.value?.mid;
    final gen = _actionGeneration;
    try {
      final service = await ref.read(videoActionServiceProvider.future);
      await service.triple(aid);
      if (!_isCurrentTarget(aid, ownerMid, accountMid, gen)) return;
      setState(() {
        if (!_liked) _likeCount += 1;
        _liked = true;
        final addCoins = math.max(0, 2 - _coinsGiven);
        if (addCoins > 0) _coinCount += addCoins;
        _coinsGiven = math.max(_coinsGiven, 2);
        if (!_favorited) _favoriteCount += 1;
        _favorited = true;
      });
      _toast('三连成功');
    } catch (error) {
      if (!_isCurrentTarget(aid, ownerMid, accountMid, gen)) return;
      _toast(_errorText(error), error: true);
    }
  }

  Future<void> _toggleFollow() async {
    if (!_requireLogin() || widget.video.ownerMid <= 0) return;
    final aid = widget.video.aid;
    final ownerMid = widget.video.ownerMid;
    final accountMid = ref.read(accountProvider).asData?.value?.mid;
    final gen = _actionGeneration;
    final next = !_following;
    try {
      final service = await ref.read(videoActionServiceProvider.future);
      await service.follow(mid: ownerMid, follow: next);
      if (!_isCurrentTarget(aid, ownerMid, accountMid, gen)) return;
      setState(() => _following = next);
    } catch (error) {
      if (!_isCurrentTarget(aid, ownerMid, accountMid, gen)) return;
      _toast(_errorText(error), error: true);
    }
  }

  Future<void> _openCoin() async {
    if (!_requireLogin()) return;
    final account = ref.read(accountProvider).asData?.value;
    final aid = widget.video.aid;
    final ownerMid = widget.video.ownerMid;
    final accountMid = account?.mid;
    final gen = _actionGeneration;
    final balance = _coinBalance ?? account?.coins;
    final choice = await showCoinModal(
      context,
      balance: balance,
      coinGiven: _coinsGiven,
      liked: _liked,
    );
    if (choice == null || !_isCurrentTarget(aid, ownerMid, accountMid, gen)) {
      return;
    }
    try {
      final service = await ref.read(videoActionServiceProvider.future);
      await service.coin(
        aid: aid,
        count: choice.count,
        selectLike: choice.selectLike,
      );
      if (!_isCurrentTarget(aid, ownerMid, accountMid, gen)) return;
      setState(() {
        final addCoins = math.max(0, choice.count - _coinsGiven);
        if (addCoins > 0) _coinCount += addCoins;
        _coinsGiven = math.max(_coinsGiven, choice.count);
        if (choice.selectLike && !_liked) {
          _liked = true;
          _likeCount += 1;
        }
        if (balance != null) {
          _coinBalance = math.max(0, balance - choice.count);
        }
      });
      if (_coinBalance != null) {
        ref.read(accountProvider.notifier).updateCoins(_coinBalance!);
      }
      unawaited(ref.read(accountProvider.notifier).refresh());
      _toast('投币成功');
    } catch (error) {
      if (!_isCurrentTarget(aid, ownerMid, accountMid, gen)) return;
      _toast(_errorText(error), error: true);
    }
  }

  Future<void> _openFavorite() async {
    if (!_requireLogin()) return;
    if (widget.video.aid <= 0) {
      _toast('视频信息不完整，无法收藏');
      return;
    }
    final account = ref.read(accountProvider).asData?.value;
    if (account == null) return;
    final aid = widget.video.aid;
    final ownerMid = widget.video.ownerMid;
    final accountMid = account.mid;
    final gen = _actionGeneration;
    List<FavoriteFolder> folders;
    try {
      final service = await ref.read(videoActionServiceProvider.future);
      folders = await service.folders(accountMid, rid: aid);
    } catch (error) {
      if (!_isCurrentTarget(aid, ownerMid, accountMid, gen)) return;
      _toast(_errorText(error), error: true);
      return;
    }
    if (!mounted || !_isCurrentTarget(aid, ownerMid, accountMid, gen)) return;
    final known = !_favorited || folders.any((folder) => folder.selected);
    final choice = await showFavoriteModal(
      context,
      folders: folders,
      stateKnown: known,
      onCreateFolder: (title, intro, isPrivate) async {
        final service = await ref.read(videoActionServiceProvider.future);
        return service.createFolder(
          title: title,
          intro: intro,
          isPrivate: isPrivate,
        );
      },
    );
    if (choice == null || !_isCurrentTarget(aid, ownerMid, accountMid, gen)) {
      return;
    }
    final initial = {
      for (final folder in folders)
        if (folder.selected) folder.id,
    };
    final add = known
        ? choice.selectedIds.difference(initial)
        : choice.selectedIds;
    final remove = known ? initial.difference(choice.selectedIds) : <int>{};
    if (add.isEmpty && remove.isEmpty) {
      _toast('未修改收藏夹');
      return;
    }
    try {
      final service = await ref.read(videoActionServiceProvider.future);
      await service.favorite(
        aid: aid,
        addIds: add.toList(),
        delIds: remove.toList(),
      );
      if (!_isCurrentTarget(aid, ownerMid, accountMid, gen)) return;
      final was = _favorited;
      final next = known ? choice.selectedIds.isNotEmpty : true;
      setState(() {
        _favorited = next;
        if (was != next) {
          _favoriteCount = math.max(0, _favoriteCount + (next ? 1 : -1));
        }
      });
      _toast(was == next ? '收藏夹已更新' : (next ? '收藏成功' : '已取消收藏'));
    } catch (error) {
      if (!mounted) return;
      _toast(_errorText(error), error: true);
    }
  }

  Future<void> _openShare() => showShareModal(
    context,
    title: widget.video.title,
    bvid: widget.video.bvid,
    position: widget.position,
    onDynamic: (text) async {
      final service = await ref.read(videoActionServiceProvider.future);
      await service.createDynamic(text);
    },
  );

  void _toast(String message, {bool error = false}) {
    if (!mounted) return;
    PiliToast.show(
      context,
      message,
      icon: error ? Icons.error_outline_rounded : null,
    );
  }

  String _errorText(Object error) {
    if (error is BiliApiException) return error.message;
    if (error is StateError) return error.message;
    if (error is FormatException) return error.message;
    return '$error';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final account = ref.watch(accountProvider).asData?.value;
    ref.listen(accountProvider, (previous, next) {
      final value = next.asData?.value;
      if (!mounted) return;
      final previousMid = previous?.asData?.value?.mid;
      if (value == null) {
        setState(() {
          _liked = false;
          _favorited = false;
          _following = false;
          _coinsGiven = 0;
          _coinBalance = null;
          _relationLoaded = false;
          _relationScheduled = false;
          _relationLoading = false;
          _actionGeneration++;
        });
        return;
      }
      if (previousMid != value.mid) {
        setState(() {
          _liked = false;
          _favorited = false;
          _following = false;
          _coinsGiven = 0;
          _coinBalance = value.coins;
          _relationLoaded = false;
          _relationScheduled = false;
          _relationLoading = false;
          _actionGeneration++;
        });
        return;
      }
      setState(() => _coinBalance = value.coins);
    });
    if (account != null && !_relationLoaded && !_relationScheduled) {
      _relationScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_loadRelation());
      });
    }
    final fans = widget.video.ownerMid > 0
        ? ref.watch(ownerFansProvider(widget.video.ownerMid))
        : null;
    final owner = Row(
      children: [
        Flexible(
          child: OwnerProfileButton(
            ownerMid: widget.video.ownerMid,
            ownerName: widget.video.ownerName,
            ownerFace: widget.video.ownerFace,
            avatarSize: 36,
            subtitle: _FansText(fans: fans),
          ),
        ),
        const SizedBox(width: 8),
        _BouncyAction(
          key: const Key('video-follow'),
          onTap: _toggleFollow,
          child: _FollowPill(following: _following),
        ),
      ],
    );
    final actions = LayoutBuilder(
      builder: (context, constraints) {
        final compactCache = constraints.maxWidth < 360;
        return Row(
          key: const Key('video-detail-actions'),
          children: [
            _BouncyAction(
              key: const Key('video-like'),
              tooltip: '点赞 · 双击或长按三连',
              onTap: _toggleLike,
              onDoubleTap: _triple,
              onLongPress: _triple,
              child: _ActionChip(
                icon: _liked
                    ? Icons.thumb_up_alt_rounded
                    : Icons.thumb_up_alt_outlined,
                label: formatCount(_likeCount),
                active: _liked,
                accentHover: true,
              ),
            ),
            const SizedBox(width: 5),
            _BouncyAction(
              key: const Key('video-coin'),
              tooltip: '投币',
              onTap: _openCoin,
              child: _ActionChip(
                icon: _coinsGiven > 0
                    ? Icons.monetization_on_rounded
                    : Icons.monetization_on_outlined,
                label: formatCount(_coinCount),
                active: _coinsGiven > 0,
                accentHover: true,
              ),
            ),
            const SizedBox(width: 5),
            _BouncyAction(
              key: const Key('video-favorite'),
              tooltip: '收藏',
              onTap: _openFavorite,
              child: _ActionChip(
                icon: _favorited
                    ? Icons.bookmark_rounded
                    : Icons.bookmark_border_rounded,
                label: formatCount(_favoriteCount),
                active: _favorited,
                accentHover: true,
              ),
            ),
            const SizedBox(width: 5),
            _BouncyAction(
              key: const Key('video-share'),
              tooltip: '分享',
              onTap: _openShare,
              child: _ActionChip(
                icon: Icons.share_rounded,
                label: formatCount(widget.video.shareCount),
              ),
            ),
            const Spacer(),
            _BouncyAction(
              key: const Key('video-cache'),
              tooltip: compactCache ? '缓存' : null,
              onTap: widget.onCache ?? () => _toast('当前视频暂不支持缓存'),
              child: _ActionChip(
                icon: Icons.download_rounded,
                label: compactCache ? '' : '缓存',
              ),
            ),
          ],
        );
      },
    );
    return Container(
      key: const Key('video-detail-owner'),
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: cs.outlineVariant),
          bottom: BorderSide(color: cs.outlineVariant),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 760) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [owner, const SizedBox(height: 10), actions],
            );
          }
          return Row(
            children: [
              Expanded(child: owner),
              const SizedBox(width: 12),
              Flexible(child: actions),
            ],
          );
        },
      ),
    );
  }
}

class _FollowPill extends StatefulWidget {
  const _FollowPill({required this.following});

  final bool following;

  @override
  State<_FollowPill> createState() => _FollowPillState();
}

class _FollowPillState extends State<_FollowPill> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final following = widget.following;
    final hovered = _hovered;
    final fill = following
        ? (hovered
              ? Color.lerp(
                  cs.surfaceContainerHigh,
                  cs.primary,
                  dark ? 0.14 : 0.10,
                )!
              : cs.surfaceContainerHigh)
        : (hovered
              ? Color.lerp(cs.primary, Colors.white, dark ? 0.14 : 0.10)!
              : cs.primary);
    final borderColor = following
        ? (hovered ? cs.primary.withValues(alpha: 0.40) : cs.outlineVariant)
        : fill;
    final fg = following
        ? (hovered ? cs.primary : cs.onSurface)
        : cs.onPrimary;
    return MouseRegion(
      onEnter: (_) {
        if (!_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        height: 26,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: borderColor),
          boxShadow: [
            BoxShadow(
              color: cs.primary.withValues(
                alpha: !following && hovered ? 0.26 : 0.0,
              ),
              blurRadius: 10,
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              following ? Icons.check_rounded : Icons.person_add_alt_1_rounded,
              size: 13,
              color: fg,
            ),
            const SizedBox(width: 4),
            Text(
              following ? '已关注' : '关注',
              style: TextStyle(
                color: fg,
                fontSize: 10.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Interactive UP author profile row with Kirami M3E hover ring and tonal pill.
class OwnerProfileButton extends StatefulWidget {
  const OwnerProfileButton({
    super.key,
    required this.ownerMid,
    required this.ownerName,
    required this.ownerFace,
    this.avatarSize = 36,
    this.subtitle,
  });

  final int ownerMid;
  final String ownerName;
  final String ownerFace;
  final double avatarSize;
  final Widget? subtitle;

  @override
  State<OwnerProfileButton> createState() => _OwnerProfileButtonState();
}

class _OwnerProfileButtonState extends State<OwnerProfileButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final canOpen = widget.ownerMid > 0;
    final active = canOpen && _hovered;
    final radius = widget.avatarSize / 2;

    Widget content = AnimatedContainer(
      key: const Key('owner-profile-hover'),
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      padding: const EdgeInsets.fromLTRB(4, 4, 10, 4),
      decoration: BoxDecoration(
        color: active
            ? cs.primaryContainer.withValues(alpha: dark ? 0.38 : 0.56)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: active
              ? cs.primary.withValues(alpha: 0.34)
              : Colors.transparent,
          width: 1,
          strokeAlign: BorderSide.strokeAlignInside,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            key: const Key('owner-profile-avatar'),
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            width: widget.avatarSize,
            height: widget.avatarSize,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: cs.primary.withValues(alpha: active ? 0.28 : 0.0),
                  blurRadius: 8,
                  spreadRadius: 1,
                ),
              ],
            ),
            foregroundDecoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: active ? cs.primary : Colors.transparent,
                width: 1.5,
              ),
            ),
            child: BiliNetworkImage(
              url: widget.ownerFace,
              memCacheWidth: 120,
              preset: BiliImagePreset.avatar,
              fallbackText: widget.ownerName,
              borderRadius: BorderRadius.circular(radius),
              fallback: CircleAvatar(
                backgroundColor: cs.surfaceContainerHigh,
                child: Text(
                  widget.ownerName.isEmpty
                      ? 'U'
                      : widget.ownerName.characters.first,
                  style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  style: (theme.textTheme.bodyMedium ?? const TextStyle())
                      .copyWith(
                        fontWeight: FontWeight.w500,
                        color: active ? cs.primary : cs.onSurface,
                      ),
                  child: Text(
                    widget.ownerName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (widget.subtitle != null) ...[
                  const SizedBox(height: 2),
                  widget.subtitle!,
                ],
              ],
            ),
          ),
        ],
      ),
    );

    if (!canOpen) return content;
    final interactive = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        if (!_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => context.go(
          Uri(
            path: '/profile',
            queryParameters: {
              'mid': '${widget.ownerMid}',
              if (widget.ownerName.isNotEmpty) 'name': widget.ownerName,
              if (widget.ownerFace.isNotEmpty) 'face': widget.ownerFace,
            },
          ).toString(),
        ),
        child: content,
      ),
    );
    return interactive;
  }
}

class _FansText extends StatelessWidget {
  const _FansText({required this.fans});

  final AsyncValue<int?>? fans;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final value = fans;
    if (value == null) return const SizedBox.shrink();
    return value.when(
      data: (count) => count == null
          ? const SizedBox.shrink()
          : Text(
              '${formatCount(count)} 粉丝',
              style: TextStyle(
                fontSize: 10.5,
                height: 1.2,
                color: cs.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
      loading: () => const SizedBox.shrink(),
      error: (_, _) => Tooltip(
        message: '粉丝数暂不可用',
        child: Icon(
          Icons.info_outline_rounded,
          size: 11,
          color: cs.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _ActionChip extends StatefulWidget {
  const _ActionChip({
    required this.icon,
    required this.label,
    this.active = false,
    this.accentHover = false,
  });

  final IconData icon;
  final String label;
  final bool active;

  /// Like / coin / favorite get a subtle primary tint while hovered.
  final bool accentHover;

  @override
  State<_ActionChip> createState() => _ActionChipState();
}

class _ActionChipState extends State<_ActionChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final active = widget.active;
    final hovered = _hovered;
    final idleFill = dark
        ? Colors.white.withValues(alpha: 0.035)
        : cs.onSurface.withValues(alpha: 0.035);
    final idleBorder = dark
        ? Colors.white.withValues(alpha: 0.06)
        : cs.outlineVariant.withValues(alpha: 0.45);
    final hoverFill = dark
        ? Colors.white.withValues(alpha: 0.11)
        : cs.onSurface.withValues(alpha: 0.075);
    final hoverBorder = dark
        ? Colors.white.withValues(alpha: 0.16)
        : cs.outlineVariant.withValues(alpha: 0.70);
    final foreground = active
        ? cs.primary
        : (hovered
              ? (widget.accentHover
                    ? Color.lerp(cs.onSurface, cs.primary, 0.35)!
                    : cs.onSurface)
              : cs.onSurface.withValues(alpha: 0.82));
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOutCubic,
        height: 30,
        padding: EdgeInsets.symmetric(horizontal: widget.label.isEmpty ? 7 : 9),
        decoration: BoxDecoration(
          color: active
              ? cs.primary.withValues(alpha: hovered ? 0.20 : 0.14)
              : (hovered ? hoverFill : idleFill),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: active
                ? cs.primary.withValues(alpha: 0.32)
                : (hovered ? hoverBorder : idleBorder),
            width: 1,
            strokeAlign: BorderSide.strokeAlignInside,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(widget.icon, size: 14.5, color: foreground),
            if (widget.label.isNotEmpty) ...[
              const SizedBox(width: 6),
              Text(
                widget.label,
                style: TextStyle(
                  color: foreground,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BouncyAction extends StatefulWidget {
  const _BouncyAction({
    super.key,
    required this.child,
    this.tooltip,
    this.onTap,
    this.onDoubleTap,
    this.onLongPress,
  });

  final Widget child;
  final String? tooltip;
  final VoidCallback? onTap;
  final VoidCallback? onDoubleTap;
  final VoidCallback? onLongPress;

  @override
  State<_BouncyAction> createState() => _BouncyActionState();
}

class _BouncyActionState extends State<_BouncyAction> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final content = MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _setPressed(true),
        onTapUp: (_) => _setPressed(false),
        onTapCancel: () => _setPressed(false),
        onTap: widget.onTap,
        onDoubleTap: widget.onDoubleTap,
        onLongPress: widget.onLongPress,
        child: AnimatedScale(
          scale: _pressed ? 0.96 : 1.0,
          duration: const Duration(milliseconds: 80),
          curve: Curves.easeOutCubic,
          child: widget.child,
        ),
      ),
    );
    final tooltip = widget.tooltip;
    if (tooltip == null || tooltip.isEmpty) return content;
    return Tooltip(message: tooltip, child: content);
  }
}
