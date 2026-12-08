import 'package:flutter/material.dart';

import 'bili_video_card.dart';

/// Shared by dynamic-video and live lists when their real content sources are
/// connected.
class BiliVideoGrid extends StatelessWidget {
  const BiliVideoGrid({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.controller,
  });

  final int itemCount;
  final Widget Function(BuildContext context, int index) itemBuilder;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final viewportWidth = MediaQuery.sizeOf(context).width;
      final width = constraints.maxWidth;
      final columns = viewportWidth < 640
          ? 1
          : viewportWidth < 1024
          ? 2
          : viewportWidth < 1280
          ? 3
          : viewportWidth < 1536
          ? 4
          : 5;
      const gridPadding = EdgeInsets.fromLTRB(18, 12, 18, 24);
      const spacing = 18.0;
      final available =
          width - gridPadding.horizontal - spacing * (columns - 1);
      final cellWidth = available / columns;
      return GridView.builder(
        controller: controller,
        padding: gridPadding,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: spacing,
          mainAxisSpacing: spacing,
          mainAxisExtent: BiliVideoCard.estimatedHeight(cellWidth),
        ),
        itemCount: itemCount,
        itemBuilder: itemBuilder,
      );
    },
  );
}
