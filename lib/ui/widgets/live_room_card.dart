import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/live_room.dart';
import '../../providers/ambient_glow_provider.dart';
import 'bili_network_image.dart';

String liveRoomParentName(LiveRoom room) {
  if (room.parentAreaName.isNotEmpty) return room.parentAreaName;
  return switch (room.parentAreaId) {
    1 => '娱乐',
    2 => '网游',
    3 => '手游',
    5 => '电台',
    6 => '单机游戏',
    9 => '虚拟主播',
    10 => '生活',
    11 => '知识',
    13 => '赛事',
    14 => '聊天',
    15 => '交友',
    16 => '其他',
    _ => '',
  };
}

String liveRoomAreaText(LiveRoom room) => [
  if (liveRoomParentName(room).isNotEmpty) liveRoomParentName(room),
  if (room.areaName.isNotEmpty) room.areaName,
].join(' · ');

class LiveRoomCard extends ConsumerStatefulWidget {
  const LiveRoomCard({super.key, required this.room, required this.onTap});

  final LiveRoom room;
  final VoidCallback onTap;

  @override
  ConsumerState<LiveRoomCard> createState() => _LiveRoomCardState();
}

class _LiveRoomCardState extends ConsumerState<LiveRoomCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _livePulse;
  bool _isHovered = false;

  @override
  void initState() {
    super.initState();
    _livePulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _livePulse.dispose();
    super.dispose();
  }

  void _onEnter(PointerEvent _) {
    setState(() => _isHovered = true);
    ref
        .read(ambientGlowProvider.notifier)
        .hover(
          coverUrl: widget.room.coverUrl,
          fallback: Theme.of(context).colorScheme.primary,
        );
  }

  void _onExit(PointerEvent _) {
    setState(() => _isHovered = false);
    ref.read(ambientGlowProvider.notifier).leave();
  }

  @override
  Widget build(BuildContext context) {
    final room = widget.room;
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return RepaintBoundary(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: _onEnter,
        onExit: _onExit,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: _isHovered
                  ? cs.surfaceContainer
                  : cs.surfaceContainer.withValues(alpha: 0),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                width: 1,
                color: _isHovered
                    ? cs.primary.withValues(alpha: 0.45)
                    : dark
                    ? Colors.white.withValues(alpha: 0.06)
                    : cs.outlineVariant,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: _isHovered ? 0.18 : 0),
                  blurRadius: 24,
                  offset: const Offset(0, 10),
                  blurStyle: BlurStyle.outer,
                ),
              ],
            ),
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
                          scale: _isHovered ? 1.03 : 1.0,
                          duration: const Duration(milliseconds: 180),
                          curve: Curves.easeOutCubic,
                          alignment: Alignment.center,
                          child: BiliNetworkImage(
                            url: room.coverUrl,
                            memCacheWidth: 420,
                            fallback: ColoredBox(
                              color: cs.surfaceContainerHigh,
                            ),
                          ),
                        ),
                        IgnorePointer(
                          child: Center(
                            child: AnimatedOpacity(
                              opacity: _isHovered ? 1 : 0,
                              duration: const Duration(milliseconds: 180),
                              curve: Curves.easeOutCubic,
                              child: Container(
                                key: const Key('live-play-badge'),
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.62),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.22),
                                  ),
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
                        Positioned(
                          left: 8,
                          top: 8,
                          child: IgnorePointer(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(5),
                              child: Container(
                                height: 22,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                ),
                                color: Colors.black.withValues(alpha: 0.68),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    AnimatedBuilder(
                                      animation: _livePulse,
                                      builder: (context, _) {
                                        final pulse = Curves.easeInOut
                                            .transform(_livePulse.value);
                                        return Transform.scale(
                                          scale: 0.9 + pulse * 0.35,
                                          child: Container(
                                            width: 6,
                                            height: 6,
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFFF5C8A)
                                                  .withValues(
                                                    alpha: 0.65 + pulse * 0.35,
                                                  ),
                                              shape: BoxShape.circle,
                                              boxShadow: [
                                                BoxShadow(
                                                  color: const Color(0xFFFF5C8A)
                                                      .withValues(
                                                        alpha: 0.55 * pulse,
                                                      ),
                                                  blurRadius: 6,
                                                ),
                                              ],
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                    const SizedBox(width: 5),
                                    const Text(
                                      'LIVE',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 9,
                                        height: 1,
                                        fontWeight: FontWeight.w500,
                                        letterSpacing: 0.6,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        IgnorePointer(
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: Container(
                              height: 32,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              decoration: const BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.bottomCenter,
                                  end: Alignment.topCenter,
                                  colors: [
                                    Color(0xE6000000),
                                    Color(0x00000000),
                                  ],
                                ),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Expanded(
                                    child: Text(
                                      liveRoomAreaText(room),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 10,
                                        height: 1.5,
                                      ),
                                    ),
                                  ),
                                  if (room.hasOnline) ...[
                                    const Icon(
                                      Icons.visibility_outlined,
                                      color: Colors.white70,
                                      size: 12,
                                    ),
                                    const SizedBox(width: 3),
                                    Text(
                                      room.onlineText,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 10.5,
                                        height: 1.5,
                                        fontFeatures: [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHigh,
                        shape: BoxShape.circle,
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: room.ownerFace.isEmpty
                          ? Center(
                              child: Text(
                                room.ownerName.isEmpty
                                    ? '?'
                                    : room.ownerName.substring(0, 1),
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w500,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            )
                          : BiliNetworkImage(
                              url: room.ownerFace,
                              width: 32,
                              height: 32,
                              memCacheWidth: 120,
                              preset: BiliImagePreset.avatar,
                              fallbackText: room.ownerName,
                            ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          AnimatedDefaultTextStyle(
                            duration: const Duration(milliseconds: 180),
                            curve: Curves.easeOutCubic,
                            style: TextStyle(
                              fontSize: 13.5,
                              height: 1.45,
                              fontWeight: FontWeight.w400,
                              color: _isHovered ? cs.primary : cs.onSurface,
                            ),
                            child: Text(
                              room.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            room.ownerName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
