import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'bili_video_card.dart';

class BiliVideoSliverGrid extends StatelessWidget {
  const BiliVideoSliverGrid({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.padding = const EdgeInsets.fromLTRB(16, 12, 16, 24),
    this.crossAxisSpacing = 20,
    this.mainAxisSpacing = 28,
    this.maxColumns = 4,
    this.compact = false,
    this.maxCrossAxisExtent,
  });

  final int itemCount;
  final Widget Function(BuildContext context, int index) itemBuilder;
  final EdgeInsets padding;
  final double crossAxisSpacing;
  final double mainAxisSpacing;
  final int maxColumns;

  /// Denser profile grids: one extra column in wide windows and tighter gaps.
  final bool compact;

  /// When set, columns are derived from a maximum cell width instead of the
  /// fixed breakpoints. Used by the unified search grid (≈268px).
  final double? maxCrossAxisExtent;

  /// Single source of truth for the video grid geometry. The loading skeleton
  /// consumes this too, so it can never drift from the real cards.
  static BiliVideoGridMetrics metrics(
    double width, {
    EdgeInsets padding = const EdgeInsets.fromLTRB(16, 12, 16, 24),
    double crossAxisSpacing = 20,
    double mainAxisSpacing = 28,
    int maxColumns = 4,
    bool compact = false,
    double? maxCrossAxisExtent,
  }) {
    final contentWidth = width - padding.horizontal;
    final columns = maxCrossAxisExtent != null
        ? math.max(
            1,
            (contentWidth / (maxCrossAxisExtent + crossAxisSpacing)).ceil(),
          )
        : compact
        ? width < 480
              ? 1
              : width < 640
              ? 2
              : width < 860
              ? 3
              : width < 1180
              ? 4
              : math.min(6, maxColumns + 1)
        : width < 560
        ? 1
        : width < 760
        ? 2
        : width < 1000
        ? 3
        : width < 1360
        ? 4
        : maxColumns;
    final effectiveCross = compact ? 12.0 : crossAxisSpacing;
    final effectiveMain = compact ? 16.0 : mainAxisSpacing;
    final available =
        width - padding.horizontal - effectiveCross * (columns - 1);
    final cellWidth = available <= 0 ? 0.0 : available / columns;
    return BiliVideoGridMetrics(
      columns: columns,
      padding: padding,
      crossAxisSpacing: effectiveCross,
      mainAxisSpacing: effectiveMain,
      cellWidth: cellWidth,
      mainAxisExtent: BiliVideoCard.estimatedHeight(cellWidth),
    );
  }

  @override
  Widget build(BuildContext context) => SliverLayoutBuilder(
    builder: (context, constraints) {
      final m = metrics(
        constraints.crossAxisExtent,
        padding: padding,
        crossAxisSpacing: crossAxisSpacing,
        mainAxisSpacing: mainAxisSpacing,
        maxColumns: maxColumns,
        compact: compact,
        maxCrossAxisExtent: maxCrossAxisExtent,
      );
      return SliverPadding(
        padding: m.padding,
        sliver: SliverGrid(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: m.columns,
            crossAxisSpacing: m.crossAxisSpacing,
            mainAxisSpacing: m.mainAxisSpacing,
            mainAxisExtent: m.mainAxisExtent,
          ),
          delegate: SliverChildBuilderDelegate(
            itemBuilder,
            childCount: itemCount,
          ),
        ),
      );
    },
  );
}

class BiliVideoGridMetrics {
  const BiliVideoGridMetrics({
    required this.columns,
    required this.padding,
    required this.crossAxisSpacing,
    required this.mainAxisSpacing,
    required this.cellWidth,
    required this.mainAxisExtent,
  });

  final int columns;
  final EdgeInsets padding;
  final double crossAxisSpacing;
  final double mainAxisSpacing;
  final double cellWidth;
  final double mainAxisExtent;
}
