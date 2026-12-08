import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/network/api_exception.dart';
import '../../providers/account_provider.dart';
import '../../providers/ambient_glow_provider.dart';
import '../../providers/player_providers.dart';
import '../../utils/first_frame_profiler.dart';
import '../../providers/preview_playback_provider.dart';
import '../../providers/search_providers.dart';
import '../../providers/watch_later_provider.dart';
import '../../utils/cover_color_extractor.dart';
import 'bili_highlight_text.dart';
import 'bili_network_image.dart';

import 'package:bilipure/core/widgets/pili_toast.dart';

import 'cover_stats_scrim.dart';
import 'transient_overlays.dart';
import 'up_badge.dart';

const Cubic kCurveM3 = Cubic(0.2, 0.0, 0.0, 1.0);
const Cubic kCurveSpring = Cubic(0.34, 1.56, 0.64, 1.0);

const _tabular = [FontFeature.tabularFigures()];
const Duration _hoverFadeDuration = Duration(milliseconds: 180);
const Duration _hoverScaleDuration = Duration(milliseconds: 240);

class BiliVideoItemData {
  final String id;
  final String bvid;
  final int aid;
  final int cid;
  final int ownerMid;
  final String title;
  final String upName;
  final String viewsText;
  final String duration;
  final String badge;
  final String? coverUrl;
  final String? avatarUrl;
  final String danmakuText;
  final String publishedText;
  final String category;
  final String titleHtml;
  final String upNameHtml;

  const BiliVideoItemData({
    required this.id,
    required this.bvid,
    this.aid = 0,
    this.cid = 0,
    this.ownerMid = 0,
    required this.title,
    required this.upName,
    required this.viewsText,
    required this.duration,
    required this.badge,
    this.coverUrl,
    this.avatarUrl,
    this.danmakuText = '',
    this.publishedText = '',
    this.category = '',
    this.titleHtml = '',
    this.upNameHtml = '',
  });
}

class BiliVideoCard extends ConsumerStatefulWidget {
  final BiliVideoItemData video;
  final VoidCallback onTap;
  final VoidCallback? onOwnerTap;
  final bool enablePreview;
  final bool watchLaterAdded;
  final bool showAuthor;

  const BiliVideoCard({
    super.key,
    required this.video,
    required this.onTap,
    this.onOwnerTap,
    this.enablePreview = false,
    this.watchLaterAdded = false,
    this.showAuthor = true,
  });

  static double estimatedHeight(double width) {
    // Include the full 16:9 cover plus the metadata row. The small extra
    // margin absorbs fractional line-height rounding at 4-column widths.
    final coverHeight = width * 9 / 16;
    return 16 + coverHeight + 10 + 62;
  }

  @override
  ConsumerState<BiliVideoCard> createState() => _BiliVideoCardState();
}

class _BiliVideoCardState extends ConsumerState<BiliVideoCard>
    with SingleTickerProviderStateMixin {
  bool _isHovered = false;
  bool _avatarHovered = false;
  bool _nameHovered = false;
  bool _pressed = false;
  bool _watchLaterBusy = false;
  Color? _accentColor;
  int _extractGeneration = 0;
  Timer? _previewTimer;
  late final AnimationController _hoverController;
  late final Animation<double> _hoverOpacity;
  late final Animation<double> _hoverScale;

  @override
  void initState() {
    super.initState();
    _hoverController = AnimationController(
      vsync: this,
      duration: _hoverScaleDuration,
      reverseDuration: _hoverFadeDuration,
    );
    final fadeFraction =
        _hoverFadeDuration.inMilliseconds / _hoverScaleDuration.inMilliseconds;
    _hoverOpacity = CurvedAnimation(
      parent: _hoverController,
      curve: Interval(0, fadeFraction),
      reverseCurve: Interval(1 - fadeFraction, 1),
    );
    _hoverScale = Tween<double>(begin: 0.72, end: 1).animate(
      CurvedAnimation(
        parent: _hoverController,
        curve: kCurveSpring,
        reverseCurve: Curves.easeOutCubic,
      ),
    );
  }

  @override
  void didUpdateWidget(covariant BiliVideoCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.video.coverUrl != widget.video.coverUrl) {
      _accentColor = null;
      _extractGeneration++;
    }
  }

  @override
  void dispose() {
    _previewTimer?.cancel();
    _hoverController.dispose();
    super.dispose();
  }

  void _onEnter(PointerEvent _) {
    final cover = widget.video.coverUrl;
    Color? cached;
    if (cover != null && cover.isNotEmpty) {
      cached = CoverColorExtractor.cachedColor(cover);
      if (cached == null) {
        final generation = ++_extractGeneration;
        unawaited(
          CoverColorExtractor.extract(
            cover,
            fallbackColor: Theme.of(context).colorScheme.primary,
          ).then((color) {
            if (!mounted || generation != _extractGeneration) return;
            setState(() => _accentColor = color);
          }),
        );
      }
    }
    setState(() {
      _isHovered = true;
      if (cached != null) _accentColor = cached;
    });
    unawaited(_hoverController.forward());
    ref
        .read(ambientGlowProvider.notifier)
        .hover(
          coverUrl: widget.video.coverUrl,
          fallback: Theme.of(context).colorScheme.primary,
        );
    _previewTimer?.cancel();
    if (widget.enablePreview && widget.video.bvid.isNotEmpty) {
      _previewTimer = Timer(const Duration(milliseconds: 650), () {
        if (mounted && _isHovered) unawaited(_startPreview());
      });
    }
  }

  void _onExit(PointerEvent _) {
    _previewTimer?.cancel();
    setState(() {
      _isHovered = false;
      _avatarHovered = false;
      _nameHovered = false;
    });
    unawaited(_hoverController.reverse());
    ref.read(ambientGlowProvider.notifier).leave();
    if (widget.enablePreview) {
      ref.read(previewPlaybackProvider).stop(widget.video.bvid);
    }
  }

  Future<void> _startPreview() async {
    try {
      final service = await ref.read(playbackServiceProvider.future);
      if (!mounted || !_isHovered) return;
      await ref.read(previewPlaybackProvider).open(service, widget.video.bvid);
    } catch (_) {
      // The card keeps its cover; errors are surfaced by the preview state.
    }
  }

  Future<void> _toggleWatchLater(BiliVideoItemData video) async {
    if (_watchLaterBusy) return;
    final account = ref.read(accountProvider).asData?.value;
    if (account == null) {
      _toast('请先登录账号');
      return;
    }
    setState(() => _watchLaterBusy = true);
    try {
      final controller = ref.read(watchLaterProvider.notifier);
      if (controller.containsVideo(video.aid, video.bvid)) {
        await controller.remove(video.aid, bvid: video.bvid);
        _toast('已移出稍后再看');
      } else {
        await controller.add(
          video.aid,
          bvid: video.bvid,
          title: video.title,
          coverUrl: video.coverUrl ?? '',
          ownerName: video.upName,
          duration: _durationOf(video.duration),
          viewCount: _viewCountOf(video.viewsText),
        );
        _toast('已加入稍后再看');
      }
    } catch (error) {
      final message = switch (error) {
        final BiliApiException e when e.message.isNotEmpty => e.message,
        final StateError e => e.message,
        final DioException _ => '网络连接波动，请稍后重试',
        _ => '$error',
      };
      _toast('稍后再看操作失败：$message');
    } finally {
      if (mounted) setState(() => _watchLaterBusy = false);
    }
  }

  static Duration _durationOf(String value) {
    final parts = value.split(':');
    if (parts.length < 2) return Duration.zero;
    final numbers = [for (final part in parts) int.tryParse(part.trim()) ?? 0];
    return Duration(
      hours: numbers.length > 2 ? numbers[0] : 0,
      minutes: numbers.length > 2 ? numbers[1] : numbers[0],
      seconds: numbers.last,
    );
  }

  static int _viewCountOf(String value) {
    final match = RegExp(r'[\d.]+').firstMatch(value);
    final parsed = double.tryParse(match?.group(0) ?? '');
    if (parsed == null) return 0;
    if (value.contains('亿')) return (parsed * 100000000).round();
    if (value.contains('万')) return (parsed * 10000).round();
    return parsed.round();
  }

  void _toast(String message) {
    if (!mounted) return;
    PiliToast.show(context, message);
  }

  void _openOwner(BiliVideoItemData video) {
    final onOwnerTap = widget.onOwnerTap;
    if (onOwnerTap != null) {
      onOwnerTap();
      return;
    }
    if (video.ownerMid <= 0) return;
    TransientOverlays.closeAll();
    context.go(
      Uri(
        path: '/profile',
        queryParameters: {
          'mid': '${video.ownerMid}',
          if (video.upName.isNotEmpty) 'name': video.upName,
          if ((video.avatarUrl ?? '').isNotEmpty) 'face': video.avatarUrl!,
        },
      ).toString(),
    );
  }

  void _setAvatarHovered(bool hovered) {
    if (_avatarHovered == hovered || !mounted) return;
    setState(() => _avatarHovered = hovered);
  }

  void _setNameHovered(bool hovered) {
    if (_nameHovered == hovered || !mounted) return;
    setState(() => _nameHovered = hovered);
  }

  Widget _wrapOwnerTarget({
    required BiliVideoItemData video,
    required bool enabled,
    required ValueChanged<bool> onHoverChanged,
    required Widget child,
  }) {
    if (!enabled) return child;
    final interactive = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => onHoverChanged(true),
      onExit: (_) => onHoverChanged(false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _openOwner(video),
        child: child,
      ),
    );
    if (video.upName.isEmpty) return interactive;
    return Tooltip(
      message: '进入 ${video.upName} 主页',
      waitDuration: const Duration(milliseconds: 450),
      child: interactive,
    );
  }

  Widget _title(BiliVideoItemData v, ColorScheme cs, Color hoverColor) =>
      SizedBox(
        height: 38,
        child: AnimatedDefaultTextStyle(
          duration: const Duration(milliseconds: 220),
          curve: kCurveM3,
          style: TextStyle(
            fontSize: 13.5,
            height: 1.38,
            fontWeight: FontWeight.w400,
            color: _isHovered && !_avatarHovered && !_nameHovered
                ? hoverColor
                : cs.onSurface,
          ),
          child: BiliHighlightText(
            v.titleHtml.isNotEmpty ? v.titleHtml : v.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: _isHovered ? hoverColor : null),
            highlightStyle: TextStyle(
              color: _isHovered
                  ? hoverColor
                  : Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      );

  void _onCardTap() {
    final preview = ref.read(previewPlaybackProvider);
    final previewActive =
        preview.bvid == widget.video.bvid && (preview.ready || preview.loading);
    FirstFrameProfiler.instance.start(label: 'card-tap:${widget.video.bvid}');
    FirstFrameProfiler.instance.mark(
      'card_preview_state',
      detail:
          'active=$previewActive ready=${preview.ready} '
          'loading=${preview.loading} pinned=${preview.pinned}',
    );
    ref.read(previewPlaybackProvider).stop(widget.video.bvid, force: true);
    widget.onTap();
  }

  void _setPressed(bool pressed) {
    if (_pressed == pressed) return;
    setState(() => _pressed = pressed);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final v = widget.video;
    final previewController = widget.enablePreview
        ? ref.watch(
            previewPlaybackProvider.select(
              (preview) =>
                  preview.bvid == v.bvid && preview.ready && !preview.pinned
                  ? preview.videoController
                  : null,
            ),
          )
        : null;
    final showPreview = previewController != null;
    final watchLater = ref.watch(watchLaterProvider).asData?.value;
    final watchLaterAdded =
        widget.watchLaterAdded ||
        (watchLater?.any(
              (item) =>
                  (v.aid > 0 && item.aid == v.aid) ||
                  (v.bvid.isNotEmpty && item.bvid == v.bvid),
            ) ??
            false);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = CoverColorExtractor.paletteFor(
      _accentColor ?? cs.primary,
      isDark: isDark,
    );
    final neutralBorder = isDark
        ? Colors.white.withValues(alpha: 0.04)
        : cs.outlineVariant.withValues(alpha: 0.45);
    final hoverBorder = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : palette.hoverBorder;
    final hoverBgStart = isDark
        ? const Color(0xff242429)
        : palette.hoverBgStart;
    final hoverBgEnd = isDark ? const Color(0xff242429) : palette.hoverBgEnd;
    final hoverGlow = isDark ? Colors.transparent : palette.hoverGlow;
    return RepaintBoundary(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: _onEnter,
        onExit: _onExit,
        child: Listener(
          onPointerDown: (_) => _setPressed(true),
          onPointerUp: (_) => _setPressed(false),
          onPointerCancel: (_) => _setPressed(false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _onCardTap,
            child: AnimatedScale(
              key: const Key('video-card-press-scale'),
              scale: _pressed ? 0.985 : 1.0,
              duration: const Duration(milliseconds: 90),
              curve: Curves.easeOutCubic,
              alignment: Alignment.center,
              filterQuality: FilterQuality.medium,
              child: AnimatedBuilder(
                animation: _hoverController,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AspectRatio(
                      aspectRatio: 16 / 9,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            AnimatedScale(
                              key: const Key('cover-scale'),
                              scale: _isHovered ? (isDark ? 1.02 : 1.035) : 1.0,
                              duration: const Duration(milliseconds: 240),
                              curve: Curves.easeOutCubic,
                              alignment: Alignment.center,
                              filterQuality: FilterQuality.medium,
                              child: showPreview
                                  ? Video(
                                      controller: previewController,
                                      controls: NoVideoControls,
                                      fit: BoxFit.cover,
                                    )
                                  : _buildCoverImage(v, cs),
                            ),
                            IgnorePointer(
                              child: Align(
                                alignment: Alignment.bottomCenter,
                                child: CoverStatsScrim(
                                  viewsText: v.viewsText,
                                  danmakuText: v.danmakuText,
                                  duration: v.duration,
                                ),
                              ),
                            ),
                            IgnorePointer(
                              child: Center(
                                child: FadeTransition(
                                  key: const Key('cover-play-opacity'),
                                  opacity: _hoverOpacity,
                                  child: ScaleTransition(
                                    key: const Key('cover-play-scale'),
                                    scale: _hoverScale,
                                    alignment: Alignment.center,
                                    child: Container(
                                      key: const Key('cover-play-badge'),
                                      width: 44,
                                      height: 44,
                                      decoration: BoxDecoration(
                                        color: Colors.black.withValues(
                                          alpha: 0.62,
                                        ),
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: _isHovered
                                              ? hoverBorder
                                              : Colors.white.withValues(
                                                  alpha: 0.22,
                                                ),
                                        ),
                                        boxShadow: [
                                          BoxShadow(
                                            color: Colors.black.withValues(
                                              alpha: 0.35,
                                            ),
                                            blurRadius: 10,
                                            offset: const Offset(0, 4),
                                          ),
                                        ],
                                      ),
                                      child: const Icon(
                                        Icons.play_arrow_rounded,
                                        color: Colors.white,
                                        size: 26,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            if (v.bvid.isNotEmpty)
                              Positioned(
                                top: 7,
                                right: 7,
                                child: _QuickActions(
                                  isHovered: _isHovered,
                                  opacity: _hoverOpacity,
                                  scale: _hoverScale,
                                  onWatchLater: v.aid > 0 || v.bvid.isNotEmpty
                                      ? () => unawaited(_toggleWatchLater(v))
                                      : null,
                                  watchLaterAdded: watchLaterAdded,
                                ),
                              ),
                            if (widget.enablePreview && _isHovered)
                              Positioned(
                                key: const Key('preview-progress-line'),
                                left: 0,
                                right: 0,
                                bottom: 0,
                                height: 2.5,
                                child: IgnorePointer(
                                  child: TweenAnimationBuilder<double>(
                                    key: ValueKey('preview-line-${v.bvid}'),
                                    tween: Tween(begin: 0, end: 1),
                                    duration: const Duration(milliseconds: 650),
                                    builder: (context, value, _) => Align(
                                      alignment: Alignment.centerLeft,
                                      child: FractionallySizedBox(
                                        widthFactor: value,
                                        child: ColoredBox(color: cs.primary),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (widget.showAuthor)
                      Builder(
                        builder: (context) {
                          final canOpenOwner =
                              v.ownerMid > 0 || widget.onOwnerTap != null;
                          final avatarActive = canOpenOwner && _avatarHovered;
                          final nameActive = canOpenOwner && _nameHovered;
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _wrapOwnerTarget(
                                video: v,
                                enabled: canOpenOwner,
                                onHoverChanged: _setAvatarHovered,
                                child: _Avatar(
                                  v: v,
                                  cs: cs,
                                  highlighted: avatarActive,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _title(
                                      v,
                                      cs,
                                      isDark
                                          ? cs.onSurface
                                          : palette.hoverTitleColor,
                                    ),
                                    const SizedBox(height: 3),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Align(
                                            alignment: Alignment.centerLeft,
                                            child: _wrapOwnerTarget(
                                              video: v,
                                              enabled: canOpenOwner,
                                              onHoverChanged: _setNameHovered,
                                              child: AnimatedContainer(
                                                key: const Key(
                                                  'video-card-owner',
                                                ),
                                                duration: const Duration(
                                                  milliseconds: 180,
                                                ),
                                                curve: kCurveM3,
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 4,
                                                      vertical: 1.5,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: nameActive
                                                      ? cs.primaryContainer
                                                            .withValues(
                                                              alpha: isDark
                                                                  ? 0.55
                                                                  : 0.72,
                                                            )
                                                      : Colors.transparent,
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                  border: Border.all(
                                                    color: nameActive
                                                        ? cs.primary.withValues(
                                                            alpha: 0.34,
                                                          )
                                                        : Colors.transparent,
                                                    width: 1,
                                                    strokeAlign: BorderSide
                                                        .strokeAlignInside,
                                                  ),
                                                ),
                                                child: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    UpBadge(
                                                      highlighted: nameActive,
                                                    ),
                                                    const SizedBox(width: 5),
                                                    Flexible(
                                                      child: AnimatedDefaultTextStyle(
                                                        duration:
                                                            const Duration(
                                                              milliseconds: 180,
                                                            ),
                                                        curve: kCurveM3,
                                                        style: TextStyle(
                                                          fontSize: 11.5,
                                                          color: nameActive
                                                              ? cs.primary
                                                              : cs.onSurfaceVariant,
                                                        ),
                                                        child: BiliHighlightText(
                                                          v
                                                                  .upNameHtml
                                                                  .isNotEmpty
                                                              ? v.upNameHtml
                                                              : v.upName,
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: TextStyle(
                                                            fontSize: 11.5,
                                                            color: nameActive
                                                                ? cs.primary
                                                                : cs.onSurfaceVariant,
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                    if (canOpenOwner) ...[
                                                      const SizedBox(width: 1),
                                                      AnimatedSlide(
                                                        offset: nameActive
                                                            ? const Offset(
                                                                0.16,
                                                                0,
                                                              )
                                                            : Offset.zero,
                                                        duration:
                                                            const Duration(
                                                              milliseconds: 220,
                                                            ),
                                                        curve: nameActive
                                                            ? kCurveSpring
                                                            : Curves
                                                                  .easeOutCubic,
                                                        child: AnimatedOpacity(
                                                          opacity: nameActive
                                                              ? 1.0
                                                              : 0.55,
                                                          duration:
                                                              const Duration(
                                                                milliseconds:
                                                                    180,
                                                              ),
                                                          child: Icon(
                                                            Icons
                                                                .chevron_right_rounded,
                                                            key: const Key(
                                                              'video-card-owner-arrow',
                                                            ),
                                                            size: 13,
                                                            color: nameActive
                                                                ? cs.primary
                                                                : cs.onSurfaceVariant,
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                        if (v.publishedText.isNotEmpty) ...[
                                          const SizedBox(width: 8),
                                          Text(
                                            v.publishedText,
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: cs.onSurfaceVariant
                                                  .withValues(alpha: 0.82),
                                              fontFeatures: _tabular,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          );
                        },
                      )
                    else
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _title(
                            v,
                            cs,
                            isDark ? cs.onSurface : palette.hoverTitleColor,
                          ),
                          const SizedBox(height: 3),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  v.publishedText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: cs.onSurfaceVariant.withValues(
                                      alpha: 0.82,
                                    ),
                                    fontFeatures: _tabular,
                                  ),
                                ),
                              ),
                              if (v.badge.isNotEmpty) ...[
                                const SizedBox(width: 8),
                                Container(
                                  height: 16,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                  ),
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: cs.surfaceContainerHigh,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    v.badge,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: cs.onSurfaceVariant,
                                      fontSize: 9.5,
                                      height: 1,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                  ],
                ),
                builder: (context, child) {
                  return AnimatedContainer(
                    duration: const Duration(milliseconds: 240),
                    curve: Curves.easeOutCubic,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          _isHovered
                              ? hoverBgStart
                              : hoverBgStart.withValues(alpha: 0),
                          _isHovered
                              ? hoverBgEnd
                              : hoverBgEnd.withValues(alpha: 0),
                        ],
                      ),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: _isHovered ? hoverBorder : neutralBorder,
                        width: isDark ? 1 : 1.5,
                        strokeAlign: BorderSide.strokeAlignInside,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: _isHovered
                              ? hoverGlow
                              : hoverGlow.withValues(alpha: 0),
                          blurRadius: 24,
                          offset: const Offset(0, 10),
                          blurStyle: BlurStyle.outer,
                        ),
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: _isHovered ? 0.20 : 0,
                          ),
                          blurRadius: 24,
                          offset: const Offset(0, 10),
                          blurStyle: BlurStyle.outer,
                        ),
                      ],
                    ),
                    child: child,
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCoverImage(BiliVideoItemData v, ColorScheme cs) {
    if (v.coverUrl != null && v.coverUrl!.isNotEmpty) {
      return BiliNetworkImage(
        url: v.coverUrl!,
        memCacheWidth: 420,
        fallback: _buildFallbackCover(cs),
      );
    }
    return _buildFallbackCover(cs);
  }

  Widget _buildFallbackCover(ColorScheme cs) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF263747), Color(0xFF526879)],
        ),
      ),
    );
  }
}

class _QuickActions extends StatelessWidget {
  const _QuickActions({
    required this.isHovered,
    required this.opacity,
    required this.scale,
    required this.onWatchLater,
    required this.watchLaterAdded,
  });

  final bool isHovered;
  final Animation<double> opacity;
  final Animation<double> scale;
  final VoidCallback? onWatchLater;
  final bool watchLaterAdded;

  @override
  Widget build(BuildContext context) {
    return _QuickAction(
      key: const Key('quick-watch-later'),
      isHovered: isHovered,
      opacity: opacity,
      scale: scale,
      label: '稍后再看',
      icon: watchLaterAdded ? Icons.check_rounded : Icons.schedule_rounded,
      active: watchLaterAdded,
      onTap: onWatchLater,
    );
  }
}

class _QuickAction extends StatelessWidget {
  const _QuickAction({
    super.key,
    required this.isHovered,
    required this.opacity,
    required this.scale,
    required this.label,
    required this.icon,
    this.onTap,
    this.active = false,
  });

  final bool isHovered;
  final Animation<double> opacity;
  final Animation<double> scale;
  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final actionOpacity = active
        ? const AlwaysStoppedAnimation<double>(1)
        : opacity;
    final actionScale = active
        ? const AlwaysStoppedAnimation<double>(1)
        : scale;
    final button = Semantics(
      label: label,
      button: true,
      child: FadeTransition(
        opacity: actionOpacity,
        child: ScaleTransition(
          scale: actionScale,
          alignment: Alignment.center,
          child: Container(
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: active ? cs.primary : const Color(0xC70F1216),
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: active ? cs.primary : Colors.white12),
            ),
            child: Icon(
              active ? Icons.check_rounded : icon,
              size: 15,
              color: active ? cs.onPrimary : Colors.white,
            ),
          ),
        ),
      ),
    );
    if ((!isHovered && !active) || onTap == null) {
      return IgnorePointer(child: button);
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: button,
    );
  }
}

class _Avatar extends ConsumerWidget {
  const _Avatar({
    required this.v,
    required this.cs,
    this.highlighted = false,
  });

  final BiliVideoItemData v;
  final ColorScheme cs;
  final bool highlighted;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final inline = v.avatarUrl;
    final resolved = inline != null && inline.isNotEmpty
        ? inline
        : ref.watch(upAvatarProvider(v.ownerMid)).asData?.value;
    return AnimatedContainer(
      key: const Key('video-card-avatar'),
      duration: const Duration(milliseconds: 180),
      curve: kCurveM3,
      width: 32,
      height: 32,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: cs.primary.withValues(alpha: highlighted ? 0.28 : 0.0),
            blurRadius: 8,
            spreadRadius: 1,
          ),
        ],
      ),
      foregroundDecoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: highlighted ? cs.primary : Colors.transparent,
          width: 1.5,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: resolved != null && resolved.isNotEmpty
          ? BiliNetworkImage(
              url: resolved,
              width: 32,
              height: 32,
              memCacheWidth: 80,
              preset: BiliImagePreset.avatar,
              fallback: _initialText(),
            )
          : _initialText(),
    );
  }

  Widget _initialText() => Text(
    v.upName.isEmpty ? '?' : v.upName.substring(0, 1),
    style: TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w500,
      color: cs.onSurfaceVariant,
    ),
  );
}
