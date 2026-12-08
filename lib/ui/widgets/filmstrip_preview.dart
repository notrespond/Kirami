import 'package:flutter/material.dart';

import '../../models/danmaku_shot.dart';

class FilmstripPreview extends StatelessWidget {
  const FilmstripPreview({
    super.key,
    required this.frame,
    required this.timeText,
    required this.title,
    this.highEnergy = false,
  });

  final ShotFrame? frame;
  final String timeText;
  final String title;
  final bool highEnergy;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return IgnorePointer(
      child: Container(
        width: 164,
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.35),
              blurRadius: 20,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(7),
              child: SizedBox(
                width: 152,
                height: 86,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _FrameImage(frame: frame),
                    if (highEnergy)
                      Positioned(
                        left: 5,
                        top: 5,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFB7299)
                                .withValues(alpha: 0.90),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: const Text(
                            '高能名场面',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 9,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                    Positioned(
                      right: 5,
                      bottom: 5,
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
                          timeText,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 9.5,
                            fontFamily: 'Consolas',
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 5),
            Text(
              title.isEmpty ? '视频预览' : title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 10),
            ),
          ],
        ),
      ),
    );
  }
}

class _FrameImage extends StatelessWidget {
  const _FrameImage({required this.frame});

  final ShotFrame? frame;

  @override
  Widget build(BuildContext context) {
    final frame = this.frame;
    if (frame == null) {
      return ColoredBox(
        color: Colors.black.withValues(alpha: 0.35),
        child: const Center(
          child: Icon(
            Icons.image_not_supported_outlined,
            size: 18,
            color: Colors.white54,
          ),
        ),
      );
    }
    final scale = 152 / frame.frameWidth;
    return ClipRect(
      child: Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          Positioned(
            left: -frame.column * frame.frameWidth * scale,
            top: -frame.row * frame.frameHeight * scale,
            width: frame.spriteWidth * scale,
            height: frame.spriteHeight * scale,
            child: Image.memory(
              frame.imageBytes,
              fit: BoxFit.fill,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => ColoredBox(
                color: Colors.black.withValues(alpha: 0.35),
                child: const Center(
                  child: Icon(
                    Icons.broken_image_outlined,
                    size: 18,
                    color: Colors.white54,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
