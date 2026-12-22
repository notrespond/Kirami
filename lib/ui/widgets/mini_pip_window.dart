import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/content/content_text.dart';
import '../../core/player/playback_session_controller.dart';
import '../../providers/app_providers.dart';
import '../../providers/mini_pip_provider.dart';
import 'bili_network_image.dart';

const Color _liveIndicatorColor = Color(0xFFFF6B6B);
const Duration _pipFadeDuration = Duration(milliseconds: 150);
const Duration _pipSnapDuration = Duration(milliseconds: 180);

/// Floating in-app mini-PiP overlay. It is placed inside the main content
/// stage so corner snapping naturally avoids the nav rail and title bar.
class MiniPipWindow extends ConsumerStatefulWidget {
  const MiniPipWindow({super.key});

  @override
  ConsumerState<MiniPipWindow> createState() => _MiniPipWindowState();
}

class _MiniPipWindowState extends ConsumerState<MiniPipWindow> {
  Rect _lastRect = Rect.zero;
  Size _lastArea = Size.zero;

  Offset? _dragTopLeft;
  bool _dragging = false;
  double? _resizeWidth;
  bool _resizing = false;
  MiniPipCorner _resizeCorner = MiniPipCorner.topLeft;

  Rect _computeCornerRect({
    required Size area,
    required MiniPipState state,
    required double width,
  }) {
    const margin = MiniPipState.safeMargin;
    final effectiveWidth = state.capsule
        ? math
              .min(
                MiniPipState.capsuleWidth,
                math.max(80.0, area.width - margin * 2),
              )
              .toDouble()
        : width;
    final effectiveHeight = state.capsule
        ? MiniPipState.capsuleHeight
        : effectiveWidth * 9 / 16;
    final left = switch (state.corner) {
      MiniPipCorner.topLeft || MiniPipCorner.bottomLeft => margin,
      MiniPipCorner.topRight ||
      MiniPipCorner.bottomRight => area.width - margin - effectiveWidth,
    };
    final top = switch (state.corner) {
      MiniPipCorner.topLeft || MiniPipCorner.topRight => margin,
      MiniPipCorner.bottomLeft ||
      MiniPipCorner.bottomRight => area.height - margin - effectiveHeight,
    };
    return Rect.fromLTWH(
      left.clamp(0.0, math.max(0.0, area.width - effectiveWidth)).toDouble(),
      top.clamp(0.0, math.max(0.0, area.height - effectiveHeight)).toDouble(),
      effectiveWidth,
      effectiveHeight,
    );
  }

  double _fitWidth(Size area, double requested) {
    const margin = MiniPipState.safeMargin;
    final maxByArea = math.max(80.0, area.width - margin * 2);
    final maxByHeight = math.max(80.0, (area.height - margin * 2) * 16 / 9);
    final maxAllowed = math.min(
      MiniPipState.maxWidth,
      math.min(maxByArea, maxByHeight),
    );
    final minAllowed = math.min(MiniPipState.minWidth, maxAllowed);
    return requested.clamp(minAllowed, maxAllowed).toDouble();
  }

  MiniPipCorner _handleForCorner(MiniPipCorner corner) => switch (corner) {
    MiniPipCorner.topLeft => MiniPipCorner.bottomRight,
    MiniPipCorner.bottomLeft => MiniPipCorner.topRight,
    MiniPipCorner.topRight => MiniPipCorner.bottomLeft,
    MiniPipCorner.bottomRight => MiniPipCorner.topLeft,
  };

  void _startDrag() {
    if (_resizing || _lastRect.isEmpty) return;
    setState(() {
      _dragTopLeft = _lastRect.topLeft;
      _dragging = true;
    });
  }

  void _updateDrag(Offset delta) {
    if (!_dragging || _dragTopLeft == null || _lastArea.isEmpty) return;
    final width = _lastRect.width;
    final height = _lastRect.height;
    final maxLeft = math.max(0.0, _lastArea.width - width);
    final maxTop = math.max(0.0, _lastArea.height - height);
    final next = _dragTopLeft! + delta;
    setState(() {
      _dragTopLeft = Offset(
        next.dx.clamp(0.0, maxLeft),
        next.dy.clamp(0.0, maxTop),
      );
    });
  }

  void _endDrag() {
    if (!_dragging) return;
    final origin = _dragTopLeft ?? _lastRect.topLeft;
    final rect = Rect.fromLTWH(
      origin.dx,
      origin.dy,
      _lastRect.width,
      _lastRect.height,
    );
    final area = _lastArea;
    final isLeft = rect.center.dx < area.width / 2;
    final isTop = rect.center.dy < area.height / 2;
    final corner = isTop
        ? (isLeft ? MiniPipCorner.topLeft : MiniPipCorner.topRight)
        : (isLeft ? MiniPipCorner.bottomLeft : MiniPipCorner.bottomRight);
    ref.read(miniPipProvider.notifier).setCorner(corner);
    setState(() {
      _dragging = false;
      _dragTopLeft = null;
    });
  }

  void _startResize() {
    setState(() {
      _resizing = true;
      _resizeWidth = _lastRect.width;
    });
  }

  void _updateResize(double width) {
    setState(() => _resizeWidth = width);
  }

  void _commitResize(double width) {
    ref.read(miniPipProvider.notifier).setWidth(width);
    setState(() {
      _resizing = false;
      _resizeWidth = null;
    });
  }

  void _returnToPlayer(PlaybackSessionController playback) {
    final route = playback.restoreLocation;
    if (route == null) return;
    playback.leavePipForPlayer();
    context.go(route);
  }

  @override
  Widget build(BuildContext context) {
    final mini = ref.watch(miniPipProvider);
    final playback = ref.watch(playbackSessionProvider);
    if (!mini.visible || !playback.hasSession) {
      return const SizedBox.shrink();
    }
    final canPin = ref.read(desktopWindowProvider).enabled;
    return LayoutBuilder(
      builder: (context, constraints) {
        final area = constraints.biggest;
        if (area.isEmpty) return const SizedBox.shrink();
        final state = mini;
        final baseWidth = state.capsule
            ? MiniPipState.capsuleWidth
            : _fitWidth(area, _resizeWidth ?? state.width);
        final rect = _dragTopLeft != null && !state.capsule
            ? Rect.fromLTWH(
                _dragTopLeft!.dx.clamp(
                  0.0,
                  math.max(0.0, area.width - _lastRect.width),
                ),
                _dragTopLeft!.dy.clamp(
                  0.0,
                  math.max(0.0, area.height - _lastRect.height),
                ),
                _lastRect.width,
                _lastRect.height,
              )
            : _computeCornerRect(area: area, state: state, width: baseWidth);
        _lastRect = rect;
        _lastArea = area;
        _resizeCorner = _handleForCorner(state.corner);
        final duration = _dragging || _resizing
            ? Duration.zero
            : _pipSnapDuration;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            AnimatedPositioned(
              duration: duration,
              curve: Curves.easeOutCubic,
              left: rect.left,
              top: rect.top,
              width: rect.width,
              height: rect.height,
              child: _MiniPipPanel(
                key: const Key('mini-pip-window'),
                playback: playback,
                capsule: state.capsule,
                pinned: false,
                canPin: canPin,
                resizeInProgress: _resizing,
                resizeCorner: _resizeCorner,
                currentWidth: rect.width,
                borderRadius: state.capsule ? 22 : 12,
                onTogglePlay: () => unawaited(playback.togglePlayPause()),
                onToggleMute: () => unawaited(playback.toggleMute()),
                onCollapse: () {
                  unawaited(playback.setAudioOnly(true));
                  ref.read(miniPipProvider.notifier).collapse();
                },
                onExpand: () {
                  unawaited(playback.setAudioOnly(false));
                  ref.read(miniPipProvider.notifier).expandWindow();
                },
                onReturn: () => _returnToPlayer(playback),
                onClose: () => unawaited(playback.closeActiveSession()),
                onPin: () {
                  ref.read(miniPipProvider.notifier).enterPinnedDesktop();
                },
                onDragStart: _startDrag,
                onDragUpdate: _updateDrag,
                onDragEnd: _endDrag,
                onResizeStart: _startResize,
                onResizeUpdate: _updateResize,
                onResizeEnd: _commitResize,
                forceHover: _dragging || _resizing,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Full-window surface used while the whole app window is shrunk into a
/// frameless always-on-top desktop mini window.
class MiniPipPinnedWindow extends ConsumerStatefulWidget {
  const MiniPipPinnedWindow({super.key});

  @override
  ConsumerState<MiniPipPinnedWindow> createState() =>
      _MiniPipPinnedWindowState();
}

class _MiniPipPinnedWindowState extends ConsumerState<MiniPipPinnedWindow> {
  bool _resizing = false;

  @override
  Widget build(BuildContext context) {
    final mini = ref.watch(miniPipProvider);
    final playback = ref.watch(playbackSessionProvider);
    if (!mini.visible || !mini.pinned || !playback.hasSession) {
      return const SizedBox.shrink();
    }
    final route = playback.restoreLocation;
    return ColoredBox(
      key: const Key('mini-pip-pinned'),
      color: const Color(0xFF0B0B0E),
      child: _MiniPipPanel(
        playback: playback,
        capsule: mini.capsule,
        pinned: true,
        canPin: true,
        resizeInProgress: _resizing,
        resizeCorner: MiniPipCorner.bottomRight,
        currentWidth: mini.width,
        borderRadius: 0,
        onTogglePlay: () => unawaited(playback.togglePlayPause()),
        onToggleMute: () => unawaited(playback.toggleMute()),
        onCollapse: () {
          unawaited(playback.setAudioOnly(true));
          ref.read(miniPipProvider.notifier).collapse();
        },
        onExpand: () {
          unawaited(playback.setAudioOnly(false));
          ref.read(miniPipProvider.notifier).expandWindow();
        },
        onReturn: () {
          if (route == null) return;
          playback.leavePipForPlayer();
          context.go(route);
        },
        onClose: () => unawaited(playback.closeActiveSession()),
        onPin: () {
          ref.read(miniPipProvider.notifier).exitPinnedDesktop();
        },
        onDragStart: () {
          ref.read(desktopWindowProvider).drag();
        },
        onDragUpdate: (_) {},
        onDragEnd: () {},
        onResizeStart: () => setState(() => _resizing = true),
        onResizeUpdate: (width) {
          ref.read(miniPipProvider.notifier).resizePinnedWindowForDrag(width);
        },
        onResizeEnd: (width) {
          ref.read(miniPipProvider.notifier).setWidth(width);
          setState(() => _resizing = false);
        },
        forceHover: _resizing,
      ),
    );
  }
}

class _MiniPipPanel extends StatefulWidget {
  const _MiniPipPanel({
    super.key,
    required this.playback,
    required this.capsule,
    required this.pinned,
    required this.canPin,
    required this.resizeInProgress,
    required this.resizeCorner,
    required this.currentWidth,
    required this.borderRadius,
    required this.onTogglePlay,
    required this.onToggleMute,
    required this.onCollapse,
    required this.onExpand,
    required this.onReturn,
    required this.onClose,
    required this.onPin,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.onResizeStart,
    required this.onResizeUpdate,
    required this.onResizeEnd,
    required this.forceHover,
  });

  final PlaybackSessionController playback;
  final bool capsule;
  final bool pinned;
  final bool canPin;
  final bool resizeInProgress;
  final MiniPipCorner resizeCorner;
  final double currentWidth;
  final double borderRadius;
  final VoidCallback onTogglePlay;
  final VoidCallback onToggleMute;
  final VoidCallback onCollapse;
  final VoidCallback onExpand;
  final VoidCallback onReturn;
  final VoidCallback onClose;
  final VoidCallback onPin;
  final VoidCallback onDragStart;
  final ValueChanged<Offset> onDragUpdate;
  final VoidCallback onDragEnd;
  final VoidCallback onResizeStart;
  final ValueChanged<double> onResizeUpdate;
  final ValueChanged<double> onResizeEnd;
  final bool forceHover;

  @override
  State<_MiniPipPanel> createState() => _MiniPipPanelState();
}

class _MiniPipPanelState extends State<_MiniPipPanel> {
  bool _hovered = false;
  double _resizeStartWidth = 0;
  Offset _resizeDelta = Offset.zero;
  bool _resizing = false;
  double _lastResizeWidth = 0;

  bool get _showControls => _hovered || widget.forceHover || _resizing;

  double _projectedWidth(Offset totalDelta) {
    final left =
        widget.resizeCorner == MiniPipCorner.topLeft ||
        widget.resizeCorner == MiniPipCorner.bottomLeft;
    final sx = left ? -1.0 : 1.0;
    final next = _resizeStartWidth + totalDelta.dx * sx;
    return next.clamp(MiniPipState.minWidth, MiniPipState.maxWidth).toDouble();
  }

  void _handleResizeStart(DragStartDetails details) {
    _resizing = true;
    _resizeStartWidth = widget.currentWidth;
    _lastResizeWidth = widget.currentWidth;
    _resizeDelta = Offset.zero;
    widget.onResizeStart();
    setState(() {});
  }

  void _handleResizeUpdate(DragUpdateDetails details) {
    if (!_resizing) return;
    _resizeDelta += details.delta;
    final next = _projectedWidth(_resizeDelta);
    _lastResizeWidth = next;
    widget.onResizeUpdate(next);
  }

  void _handleResizeEnd(DragEndDetails details) {
    if (!_resizing) return;
    _resizing = false;
    widget.onResizeEnd(_lastResizeWidth);
    if (mounted) setState(() {});
  }

  void _cancelResize() {
    if (!_resizing) return;
    _resizing = false;
    widget.onResizeEnd(_lastResizeWidth);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final playback = widget.playback;
    final activeSession = playback.activeListenable;
    return MouseRegion(
      onEnter: (_) {
        if (!_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered && !_resizing) setState(() => _hovered = false);
      },
      child: ListenableBuilder(
        listenable: activeSession ?? const _NeverListenable(),
        builder: (context, _) {
          final isLive = playback.isLive;
          final title = playback.title;
          final playing = playback.isPlaying;
          final muted = playback.muted;
          return Container(
            key: widget.capsule
                ? const Key('mini-pip-capsule')
                : const Key('mini-pip-surface'),
            decoration: BoxDecoration(
              color: widget.capsule
                  ? cs.surfaceContainerHigh
                  : const Color(0xFF15161A),
              borderRadius: BorderRadius.circular(widget.borderRadius),
              border: widget.pinned
                  ? null
                  : Border.all(
                      color: cs.outlineVariant.withValues(alpha: 0.42),
                      width: 1,
                    ),
              boxShadow: widget.pinned
                  ? null
                  : [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: widget.capsule ? 0.18 : 0.30,
                        ),
                        blurRadius: widget.capsule ? 14 : 22,
                        offset: const Offset(0, 8),
                      ),
                    ],
            ),
            clipBehavior: Clip.antiAlias,
            child: widget.capsule
                ? _buildCapsuleContent(context, playback, title, playing, muted)
                : _buildWindowContent(
                    context,
                    playback,
                    title,
                    playing,
                    muted,
                    isLive,
                  ),
          );
        },
      ),
    );
  }

  Widget _buildWindowContent(
    BuildContext context,
    PlaybackSessionController playback,
    String title,
    bool playing,
    bool muted,
    bool isLive,
  ) {
    final topLeftHandle = widget.resizeCorner == MiniPipCorner.topLeft;
    final bottomRightHandle = widget.resizeCorner == MiniPipCorner.bottomRight;
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTogglePlay,
            onPanStart: (_) => widget.onDragStart(),
            onPanUpdate: (details) => widget.onDragUpdate(details.delta),
            onPanEnd: (_) => widget.onDragEnd(),
            onPanCancel: widget.onDragEnd,
            child: _MiniPipVideoLayer(
              playback: playback,
              deferSizeUpdate: widget.resizeInProgress,
            ),
          ),
        ),
        if (!isLive)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 2,
            child: IgnorePointer(
              child: _MiniPipProgressBar(playback: playback),
            ),
          )
        else
          Positioned(
            left: 8,
            bottom: 8,
            child: IgnorePointer(
              child: Container(
                key: const Key('mini-pip-live-dot'),
                width: 5,
                height: 5,
                decoration: BoxDecoration(
                  color: playback.isLiveEnded
                      ? Colors.white.withValues(alpha: 0.45)
                      : _liveIndicatorColor,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ),
        IgnorePointer(
          ignoring: !_showControls,
          child: AnimatedOpacity(
            opacity: _showControls ? 1 : 0,
            duration: _pipFadeDuration,
            curve: Curves.easeOutCubic,
            child: _MiniPipHoverControls(
              playback: playback,
              pinned: widget.pinned,
              canPin: widget.canPin,
              title: title,
              playing: playing,
              muted: muted,
              isLive: isLive,
              resizeCorner: widget.resizeCorner,
              topLeftHandle: topLeftHandle,
              bottomRightHandle: bottomRightHandle,
              onTogglePlay: widget.onTogglePlay,
              onToggleMute: widget.onToggleMute,
              onCollapse: widget.onCollapse,
              onReturn: widget.onReturn,
              onClose: widget.onClose,
              onPin: widget.onPin,
              onResizeStart: _handleResizeStart,
              onResizeUpdate: _handleResizeUpdate,
              onResizeEnd: _handleResizeEnd,
              onResizeCancel: _cancelResize,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCapsuleContent(
    BuildContext context,
    PlaybackSessionController playback,
    String title,
    bool playing,
    bool muted,
  ) {
    final cs = Theme.of(context).colorScheme;
    final cover = playback.coverUrl;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTogglePlay,
      onPanStart: (_) => widget.onDragStart(),
      onPanUpdate: (details) => widget.onDragUpdate(details.delta),
      onPanEnd: (_) => widget.onDragEnd(),
      onPanCancel: widget.onDragEnd,
      child: Row(
        children: [
          const SizedBox(width: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 32,
              height: 32,
              child: cover.isEmpty
                  ? ColoredBox(
                      color: cs.surfaceContainerHighest,
                      child: Icon(
                        playback.isLive
                            ? Icons.live_tv_rounded
                            : Icons.movie_rounded,
                        size: 16,
                        color: cs.onSurfaceVariant,
                      ),
                    )
                  : BiliNetworkImage(
                      url: cover,
                      fit: BoxFit.cover,
                      memCacheWidth: 96,
                      fadeInDuration: Duration.zero,
                      fadeOutDuration: Duration.zero,
                      loadingPlaceholder: const SizedBox.shrink(),
                      fallback: ColoredBox(
                        color: cs.surfaceContainerHighest,
                        child: Icon(
                          Icons.movie_rounded,
                          size: 15,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                height: 1.2,
                fontWeight: FontWeight.w500,
                color: cs.onSurface,
              ),
            ),
          ),
          const SizedBox(width: 2),
          _MiniPipIconButton(
            key: const Key('mini-pip-capsule-play'),
            icon: playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
            tooltip: playing ? '暂停' : '播放',
            onTap: widget.onTogglePlay,
            foreground: cs.onSurface,
            hoverBackground: cs.onSurface.withValues(alpha: 0.08),
            size: 26,
            iconSize: 17,
          ),
          _MiniPipIconButton(
            key: const Key('mini-pip-capsule-expand'),
            icon: Icons.picture_in_picture_alt_rounded,
            tooltip: '还原小窗',
            onTap: widget.onExpand,
            foreground: cs.onSurfaceVariant,
            hoverBackground: cs.onSurface.withValues(alpha: 0.08),
            size: 26,
            iconSize: 16,
          ),
          _MiniPipIconButton(
            key: const Key('mini-pip-capsule-close'),
            icon: Icons.close_rounded,
            tooltip: '关闭小窗',
            onTap: widget.onClose,
            foreground: cs.onSurfaceVariant,
            hoverBackground: cs.onSurface.withValues(alpha: 0.08),
            size: 26,
            iconSize: 16,
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }
}

class _MiniPipVideoLayer extends StatelessWidget {
  const _MiniPipVideoLayer({
    required this.playback,
    this.deferSizeUpdate = false,
  });

  final PlaybackSessionController playback;
  final bool deferSizeUpdate;

  @override
  Widget build(BuildContext context) {
    final cover = playback.coverUrl;
    final controller = playback.videoController;
    final showVideo = playback.hasValidFrame && controller != null;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final pipSize = constraints.biggest;
        if (playback.pipActive && !deferSizeUpdate && !pipSize.isEmpty) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!pipSize.isEmpty) {
              unawaited(playback.setPipTextureSize(pipSize, dpr));
            }
          });
        }
        return Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Color(0xFF15161A)),
            // Cover/fallback stays until the current texture has actually
            // rendered a frame; showVideo is tied to the live texture ID, not
            // a stale first-frame flag from a previous output.
            if (!showVideo)
              if (cover.isNotEmpty)
                Positioned.fill(
                  child: BiliNetworkImage(
                    key: const Key('mini-pip-cover'),
                    url: cover,
                    fit: BoxFit.cover,
                    memCacheWidth: 640,
                    fadeInDuration: Duration.zero,
                    fadeOutDuration: Duration.zero,
                    loadingPlaceholder: const SizedBox.shrink(),
                    fallback: const SizedBox.shrink(),
                  ),
                )
              else
                const Center(
                  child: Icon(
                    Icons.movie_rounded,
                    size: 28,
                    color: Colors.white24,
                  ),
                ),
            if (showVideo)
              Positioned.fill(
                child: RepaintBoundary(
                  child: Video(
                    key: const Key('mini-pip-video'),
                    controller: controller,
                    controls: NoVideoControls,
                    fit: BoxFit.cover,
                    fill: Colors.transparent,
                    wakelock: false,
                    pauseUponEnteringBackgroundMode: false,
                    subtitleViewConfiguration: const SubtitleViewConfiguration(
                      visible: false,
                    ),
                  ),
                ),
              ),
            if (!showVideo && cover.isEmpty)
              const Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _MiniPipProgressBar extends StatelessWidget {
  const _MiniPipProgressBar({required this.playback});

  final PlaybackSessionController playback;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final position = playback.positionListenable;
    Widget buildBar(Duration current) {
      final total = playback.duration.inMilliseconds;
      final ratio = total <= 0
          ? 0.0
          : (current.inMilliseconds / total).clamp(0.0, 1.0);
      return ColoredBox(
        key: const Key('mini-pip-progress'),
        color: Colors.black.withValues(alpha: 0.28),
        child: Align(
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: ratio,
            heightFactor: 1,
            child: ColoredBox(color: primary.withValues(alpha: 0.92)),
          ),
        ),
      );
    }

    if (position == null) return buildBar(Duration.zero);
    return ValueListenableBuilder<Duration>(
      valueListenable: position,
      builder: (context, current, _) => buildBar(current),
    );
  }
}

class _MiniPipHoverControls extends StatelessWidget {
  const _MiniPipHoverControls({
    required this.playback,
    required this.pinned,
    required this.canPin,
    required this.title,
    required this.playing,
    required this.muted,
    required this.isLive,
    required this.resizeCorner,
    required this.topLeftHandle,
    required this.bottomRightHandle,
    required this.onTogglePlay,
    required this.onToggleMute,
    required this.onCollapse,
    required this.onReturn,
    required this.onClose,
    required this.onPin,
    required this.onResizeStart,
    required this.onResizeUpdate,
    required this.onResizeEnd,
    required this.onResizeCancel,
  });

  final PlaybackSessionController playback;
  final bool pinned;
  final bool canPin;
  final String title;
  final bool playing;
  final bool muted;
  final bool isLive;
  final MiniPipCorner resizeCorner;
  final bool topLeftHandle;
  final bool bottomRightHandle;
  final VoidCallback onTogglePlay;
  final VoidCallback onToggleMute;
  final VoidCallback onCollapse;
  final VoidCallback onReturn;
  final VoidCallback onClose;
  final VoidCallback onPin;
  final GestureDragStartCallback onResizeStart;
  final GestureDragUpdateCallback onResizeUpdate;
  final GestureDragEndCallback onResizeEnd;
  final VoidCallback onResizeCancel;

  @override
  Widget build(BuildContext context) {
    final isTopHandle =
        resizeCorner == MiniPipCorner.topLeft ||
        resizeCorner == MiniPipCorner.topRight;
    final isLeftHandle =
        resizeCorner == MiniPipCorner.topLeft ||
        resizeCorner == MiniPipCorner.bottomLeft;
    final handleAlignment = switch (resizeCorner) {
      MiniPipCorner.topLeft => Alignment.topLeft,
      MiniPipCorner.topRight => Alignment.topRight,
      MiniPipCorner.bottomLeft => Alignment.bottomLeft,
      MiniPipCorner.bottomRight => Alignment.bottomRight,
    };
    final topLeftHandle = resizeCorner == MiniPipCorner.topLeft;
    final topRightHandle = resizeCorner == MiniPipCorner.topRight;
    final bottomLeftHandle = resizeCorner == MiniPipCorner.bottomLeft;
    final bottomRightHandle = resizeCorner == MiniPipCorner.bottomRight;
    final handleCursor = isTopHandle == isLeftHandle
        ? SystemMouseCursors.resizeUpLeftDownRight
        : SystemMouseCursors.resizeUpRightDownLeft;
    return Stack(
      fit: StackFit.expand,
      children: [
        const Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: 70,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xA8000000), Color(0x00000000)],
                ),
              ),
            ),
          ),
        ),
        const Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: 54,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x00000000), Color(0x99000000)],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              topLeftHandle ? 26 : 9,
              4,
              topRightHandle ? 26 : 4,
              0,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title.isEmpty ? '小窗播放' : title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      height: 1.2,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                _MiniPipIconButton(
                  key: const Key('mini-pip-collapse'),
                  icon: Icons.graphic_eq_rounded,
                  tooltip: '折叠为音频胶囊',
                  onTap: onCollapse,
                  foreground: Colors.white,
                  hoverBackground: Colors.white.withValues(alpha: 0.16),
                  size: 24,
                  iconSize: 15,
                ),
                if (canPin)
                  _MiniPipIconButton(
                    key: const Key('mini-pip-pin'),
                    icon: pinned
                        ? Icons.push_pin_rounded
                        : Icons.push_pin_outlined,
                    tooltip: pinned ? '还原应用窗口' : '独立置顶小窗',
                    onTap: onPin,
                    foreground: Colors.white,
                    hoverBackground: Colors.white.withValues(alpha: 0.16),
                    size: 24,
                    iconSize: 14,
                  ),
                _MiniPipIconButton(
                  key: const Key('mini-pip-return'),
                  icon: Icons.open_in_full_rounded,
                  tooltip: '回到视频页',
                  onTap: onReturn,
                  foreground: Colors.white,
                  hoverBackground: Colors.white.withValues(alpha: 0.16),
                  size: 24,
                  iconSize: 14,
                ),
                _MiniPipIconButton(
                  key: const Key('mini-pip-close'),
                  icon: Icons.close_rounded,
                  tooltip: '关闭小窗',
                  onTap: onClose,
                  foreground: Colors.white,
                  hoverBackground: Colors.white.withValues(alpha: 0.16),
                  size: 24,
                  iconSize: 16,
                ),
              ],
            ),
          ),
        ),
        Center(
          child: _MiniPipCenterButton(playing: playing, onTap: onTogglePlay),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              bottomLeftHandle ? 26 : 7,
              0,
              bottomRightHandle ? 26 : 8,
              5,
            ),
            child: Row(
              children: [
                _MiniPipIconButton(
                  key: const Key('mini-pip-mute'),
                  icon: muted
                      ? Icons.volume_off_rounded
                      : (playback.volume < 50
                            ? Icons.volume_down_rounded
                            : Icons.volume_up_rounded),
                  tooltip: muted ? '恢复音量' : '静音',
                  onTap: onToggleMute,
                  foreground: Colors.white,
                  hoverBackground: Colors.white.withValues(alpha: 0.16),
                  size: 24,
                  iconSize: 15,
                ),
                const Spacer(),
                if (!isLive) _MiniPipTimeText(playback: playback),
              ],
            ),
          ),
        ),
        Align(
          alignment: handleAlignment,
          child: Padding(
            padding: const EdgeInsets.all(2),
            child: MouseRegion(
              cursor: handleCursor,
              child: GestureDetector(
                key: const Key('mini-pip-resize'),
                behavior: HitTestBehavior.opaque,
                onPanStart: onResizeStart,
                onPanUpdate: onResizeUpdate,
                onPanEnd: onResizeEnd,
                onPanCancel: onResizeCancel,
                child: Container(
                  width: 22,
                  height: 22,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.26),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: RotatedBox(
                    quarterTurns:
                        handleCursor == SystemMouseCursors.resizeUpRightDownLeft
                        ? 1
                        : 0,
                    child: const Icon(
                      Icons.open_in_full_rounded,
                      size: 13,
                      color: Colors.white70,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _MiniPipTimeText extends StatelessWidget {
  const _MiniPipTimeText({required this.playback});

  final PlaybackSessionController playback;

  @override
  Widget build(BuildContext context) {
    final listener = playback.positionListenable;
    Widget buildText(Duration position) {
      final total = playback.duration;
      final current = position > total && total > Duration.zero
          ? total
          : position;
      return Text(
        '${formatSeconds(current.inSeconds)} / '
        '${formatSeconds(total.inSeconds)}',
        key: const Key('mini-pip-time'),
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          height: 1.1,
          fontWeight: FontWeight.w500,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      );
    }

    if (listener == null) return buildText(Duration.zero);
    return ValueListenableBuilder<Duration>(
      valueListenable: listener,
      builder: (context, position, _) => buildText(position),
    );
  }
}

class _MiniPipCenterButton extends StatefulWidget {
  const _MiniPipCenterButton({required this.playing, required this.onTap});

  final bool playing;
  final VoidCallback onTap;

  @override
  State<_MiniPipCenterButton> createState() => _MiniPipCenterButtonState();
}

class _MiniPipCenterButtonState extends State<_MiniPipCenterButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        key: const Key('mini-pip-play'),
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOutCubic,
          width: 38,
          height: 38,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: _hover ? 0.62 : 0.46),
            borderRadius: BorderRadius.circular(19),
            border: Border.all(
              color: Colors.white.withValues(alpha: _hover ? 0.28 : 0.18),
              width: 1,
            ),
          ),
          child: Icon(
            widget.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
            size: 23,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}

class _MiniPipIconButton extends StatefulWidget {
  const _MiniPipIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    required this.foreground,
    required this.hoverBackground,
    this.size = 24,
    this.iconSize = 15,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final Color foreground;
  final Color hoverBackground;
  final double size;
  final double iconSize;

  @override
  State<_MiniPipIconButton> createState() => _MiniPipIconButtonState();
}

class _MiniPipIconButtonState extends State<_MiniPipIconButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 450),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 110),
            curve: Curves.easeOutCubic,
            width: widget.size,
            height: widget.size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _hover ? widget.hoverBackground : Colors.transparent,
              borderRadius: BorderRadius.circular(7),
            ),
            child: Icon(
              widget.icon,
              size: widget.iconSize,
              color: widget.foreground,
            ),
          ),
        ),
      ),
    );
  }
}

class _NeverListenable implements Listenable {
  const _NeverListenable();

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
