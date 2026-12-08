import 'package:flutter/material.dart';

class CoverStatsScrim extends StatelessWidget {
  const CoverStatsScrim({
    super.key,
    required this.viewsText,
    required this.danmakuText,
    required this.duration,
  });

  final String viewsText;
  final String danmakuText;
  final String duration;

  static const _tabular = [FontFeature.tabularFigures()];

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 36,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [Color(0xE0080A0E), Color(0x00080A0E)],
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    // Very narrow search cells only have room for the duration
                    // pill; hiding the two fixed icons here avoids a hard
                    // overflow at 360px windows.
                    if (constraints.maxWidth < 72) {
                      return const SizedBox.shrink();
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (viewsText.isNotEmpty) ...[
                          const Icon(
                            Icons.play_arrow_rounded,
                            size: 14,
                            color: Colors.white,
                          ),
                          const SizedBox(width: 3),
                          Flexible(
                            child: Text(
                              viewsText,
                              maxLines: 1,
                              overflow: TextOverflow.clip,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10.5,
                                height: 1,
                                fontFeatures: _tabular,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                        ],
                        if (danmakuText.isNotEmpty) ...[
                          const Icon(
                            Icons.subtitles_outlined,
                            size: 13,
                            color: Colors.white70,
                          ),
                          const SizedBox(width: 3),
                          Flexible(
                            child: Text(
                              danmakuText,
                              maxLines: 1,
                              overflow: TextOverflow.clip,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 10.5,
                                height: 1,
                                fontFeatures: _tabular,
                              ),
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ),
              if (duration.isNotEmpty) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.74),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    duration,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10.5,
                      height: 1,
                      fontFeatures: _tabular,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
