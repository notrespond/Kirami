import 'package:flutter/material.dart';

import 'crisp_danmaku_icon.dart';

const Color _statForeground = Colors.white;
const double _statFontSize = 10.5;
const List<FontFeature> _tabularFigures = [FontFeature.tabularFigures()];
const Offset _statOpticalOffset = Offset(0, 0.5);

const TextStyle _statTextStyle = TextStyle(
  color: _statForeground,
  fontSize: _statFontSize,
  height: 1.0,
  leadingDistribution: TextLeadingDistribution.even,
  fontFeatures: _tabularFigures,
);

const StrutStyle _statStrutStyle = StrutStyle(
  fontSize: _statFontSize,
  height: 1.0,
  leadingDistribution: TextLeadingDistribution.even,
  forceStrutHeight: true,
);

const TextHeightBehavior _statHeightBehavior = TextHeightBehavior(
  applyHeightToFirstAscent: false,
  applyHeightToLastDescent: false,
  leadingDistribution: TextLeadingDistribution.even,
);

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

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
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
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        if (viewsText.isNotEmpty)
                          Flexible(
                            fit: FlexFit.loose,
                            child: _StatMetricItem(
                              icon: const Icon(
                                Icons.play_arrow_rounded,
                                size: 14,
                                color: _statForeground,
                              ),
                              label: viewsText,
                            ),
                          ),
                        if (viewsText.isNotEmpty && danmakuText.isNotEmpty)
                          const SizedBox(width: 12),
                        if (danmakuText.isNotEmpty)
                          Flexible(
                            fit: FlexFit.loose,
                            child: _StatMetricItem(
                              icon: const CrispDanmakuIcon(
                                size: 12,
                                color: _statForeground,
                              ),
                              label: danmakuText,
                            ),
                          ),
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
                    textHeightBehavior: _statHeightBehavior,
                    strutStyle: _statStrutStyle,
                    style: _statTextStyle,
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

class _StatMetricItem extends StatelessWidget {
  const _StatMetricItem({required this.icon, required this.label});

  final Widget icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        icon,
        const SizedBox(width: 3),
        Flexible(
          fit: FlexFit.loose,
          child: Transform.translate(
            offset: _statOpticalOffset,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.clip,
              textHeightBehavior: _statHeightBehavior,
              strutStyle: _statStrutStyle,
              style: _statTextStyle,
            ),
          ),
        ),
      ],
    );
  }
}
