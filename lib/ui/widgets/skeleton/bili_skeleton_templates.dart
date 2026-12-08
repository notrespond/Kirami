import 'package:flutter/material.dart';

import '../bili_video_sliver_grid.dart';
import 'bili_shimmer_skeleton.dart';

int _columnsForWidth(
  double width, {
  int wide = 6,
  int medium = 4,
  int small = 3,
  int compact = 2,
}) {
  if (width >= 960) return wide;
  if (width >= 720) return medium;
  if (width >= 500) return small;
  return compact;
}

class HomeVideoSkeletonGrid extends StatelessWidget {
  const HomeVideoSkeletonGrid({super.key});

  /// Must stay identical to the real home grid: same delegate, column count,
  /// spacing and card extent. Only the card internals are placeholder bones.
  static const _padding = EdgeInsets.fromLTRB(24, 12, 24, 24);
  static const _crossAxisSpacing = 20.0;
  static const _mainAxisSpacing = 24.0;

  @override
  Widget build(BuildContext context) {
    return BiliShimmerScope(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : 1120.0;
          final metrics = BiliVideoSliverGrid.metrics(
            width,
            padding: _padding,
            crossAxisSpacing: _crossAxisSpacing,
            mainAxisSpacing: _mainAxisSpacing,
          );
          return GridView.builder(
            key: const Key('home-video-skeleton'),
            padding: metrics.padding,
            physics: const NeverScrollableScrollPhysics(),
            shrinkWrap: true,
            itemCount: 10,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: metrics.columns,
              crossAxisSpacing: metrics.crossAxisSpacing,
              mainAxisSpacing: metrics.mainAxisSpacing,
              mainAxisExtent: metrics.mainAxisExtent,
            ),
            itemBuilder: (context, index) => const _VideoCardSkeleton(),
          );
        },
      ),
    );
  }
}

class _VideoCardSkeleton extends StatelessWidget {
  const _VideoCardSkeleton();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const AspectRatio(
          aspectRatio: 16 / 9,
          child: BiliSkeletonBone(borderRadius: 10),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const BiliSkeletonBone(width: 32, height: 32, borderRadius: 999),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const [
                    BiliSkeletonBone(height: 13, borderRadius: 4),
                    SizedBox(height: 8),
                    FractionallySizedBox(
                      widthFactor: 0.68,
                      child: BiliSkeletonBone(height: 13, borderRadius: 4),
                    ),
                    SizedBox(height: 8),
                    Row(
                      children: [
                        BiliSkeletonBone(
                          width: 84,
                          height: 11,
                          borderRadius: 4,
                        ),
                        Spacer(),
                        BiliSkeletonBone(
                          width: 42,
                          height: 11,
                          borderRadius: 4,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Full-page skeleton for the bangumi channel: followed shelf on top, seasonal
/// poster wall below, matching the real two-section layout.
class HomeBangumiSkeleton extends StatelessWidget {
  const HomeBangumiSkeleton({super.key});

  static const _horizontalPadding = 24.0;

  @override
  Widget build(BuildContext context) {
    return BiliShimmerScope(
      child: SingleChildScrollView(
        key: const Key('home-bangumi-skeleton'),
        padding: const EdgeInsets.only(bottom: 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(
                _horizontalPadding,
                12,
                _horizontalPadding,
                10,
              ),
              child: BiliSkeletonBone(width: 96, height: 15, borderRadius: 5),
            ),
            const BangumiFollowSkeletonGrid(),
            const Padding(
              padding: EdgeInsets.fromLTRB(
                _horizontalPadding,
                22,
                _horizontalPadding,
                10,
              ),
              child: BiliSkeletonBone(width: 150, height: 15, borderRadius: 5),
            ),
            const _BangumiPosterSkeletonGrid(),
          ],
        ),
      ),
    );
  }
}

/// 3-column "正在追番" placeholder used both by the full bangumi skeleton and by
/// the follow section while it refreshes.
class BangumiFollowSkeletonGrid extends StatelessWidget {
  const BangumiFollowSkeletonGrid({super.key});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 1120.0;
        final columns = width >= 900
            ? 3
            : width >= 620
            ? 2
            : 1;
        return GridView.builder(
          padding: const EdgeInsets.fromLTRB(
            HomeBangumiSkeleton._horizontalPadding,
            0,
            HomeBangumiSkeleton._horizontalPadding,
            6,
          ),
          physics: const NeverScrollableScrollPhysics(),
          shrinkWrap: true,
          itemCount: columns * 2,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: 12,
            mainAxisSpacing: 10,
            mainAxisExtent: 104,
          ),
          itemBuilder: (context, index) => const _FollowCardSkeleton(),
        );
      },
    );
  }
}

class _FollowCardSkeleton extends StatelessWidget {
  const _FollowCardSkeleton();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          const SizedBox(
            height: 85,
            child: AspectRatio(
              aspectRatio: 3 / 4,
              child: BiliSkeletonBone(borderRadius: 7),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const [
                BiliSkeletonBone(width: 36, height: 15, borderRadius: 3),
                SizedBox(height: 5),
                BiliSkeletonBone(height: 12, borderRadius: 4),
                SizedBox(height: 5),
                BiliSkeletonBone(width: 70, height: 10, borderRadius: 4),
              ],
            ),
          ),
          const SizedBox(width: 8),
          const BiliSkeletonBone(width: 32, height: 32, borderRadius: 999),
        ],
      ),
    );
  }
}

class _BangumiPosterSkeletonGrid extends StatelessWidget {
  const _BangumiPosterSkeletonGrid();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 1120.0;
        final columns = width >= 960
            ? 6
            : width >= 720
            ? 4
            : width >= 500
            ? 3
            : 2;
        final cellWidth =
            (width -
                HomeBangumiSkeleton._horizontalPadding * 2 -
                (columns - 1) * 14) /
            columns;
        return GridView.builder(
          padding: const EdgeInsets.fromLTRB(
            HomeBangumiSkeleton._horizontalPadding,
            0,
            HomeBangumiSkeleton._horizontalPadding,
            8,
          ),
          physics: const NeverScrollableScrollPhysics(),
          shrinkWrap: true,
          itemCount: columns * 2,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: 14,
            mainAxisSpacing: 18,
            mainAxisExtent: cellWidth * 4 / 3 + 46,
          ),
          itemBuilder: (context, index) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: const [
              Expanded(
                child: AspectRatio(
                  aspectRatio: 3 / 4,
                  child: BiliSkeletonBone(borderRadius: 10),
                ),
              ),
              SizedBox(height: 8),
              FractionallySizedBox(
                widthFactor: 0.86,
                child: BiliSkeletonBone(height: 11, borderRadius: 4),
              ),
              SizedBox(height: 4),
              FractionallySizedBox(
                widthFactor: 0.54,
                child: BiliSkeletonBone(height: 9, borderRadius: 4),
              ),
            ],
          ),
        );
      },
    );
  }
}

class BangumiSkeletonGrid extends StatelessWidget {
  const BangumiSkeletonGrid({super.key});

  @override
  Widget build(BuildContext context) {
    return BiliShimmerScope(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : 1120.0;
          final columns = _columnsForWidth(width);
          const horizontalPadding = 24.0;
          const spacing = 14.0;
          final cellWidth =
              ((width - horizontalPadding * 2 - spacing * (columns - 1)) /
                      columns)
                  .clamp(1.0, double.infinity);
          return GridView.builder(
            key: const Key('bangumi-skeleton'),
            padding: const EdgeInsets.fromLTRB(
              horizontalPadding,
              8,
              horizontalPadding,
              24,
            ),
            physics: const NeverScrollableScrollPhysics(),
            shrinkWrap: true,
            itemCount: columns * 2,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: spacing,
              mainAxisSpacing: 18,
              mainAxisExtent: cellWidth * 4 / 3 + 38,
            ),
            itemBuilder: (context, index) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: BiliSkeletonBone(borderRadius: 10)),
                const SizedBox(height: 8),
                const FractionallySizedBox(
                  widthFactor: 0.86,
                  child: BiliSkeletonBone(height: 11, borderRadius: 4),
                ),
                const SizedBox(height: 4),
                const FractionallySizedBox(
                  widthFactor: 0.54,
                  child: BiliSkeletonBone(height: 9, borderRadius: 4),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class SearchSkeletonView extends StatelessWidget {
  const SearchSkeletonView({super.key});

  @override
  Widget build(BuildContext context) {
    return BiliShimmerScope(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : 1120.0;
          final columns = width < 560
              ? 1
              : width < 760
              ? 2
              : width < 1000
              ? 3
              : width < 1360
              ? 4
              : 5;
          const padding = EdgeInsets.fromLTRB(16, 12, 16, 24);
          const spacing = 20.0;
          final cellWidth =
              ((width - padding.horizontal - spacing * (columns - 1)) / columns)
                  .clamp(1.0, double.infinity);
          return GridView.builder(
            key: const Key('search-skeleton'),
            padding: padding,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: 10,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: spacing,
              mainAxisSpacing: 28,
              mainAxisExtent: cellWidth * 9 / 16 + 88,
            ),
            itemBuilder: (context, index) => const _VideoCardSkeleton(),
          );
        },
      ),
    );
  }
}

class CommentSkeletonList extends StatelessWidget {
  const CommentSkeletonList({super.key});

  @override
  Widget build(BuildContext context) {
    return const BiliShimmerScope(child: CommentSkeletonRows());
  }
}

class CommentSkeletonRows extends StatelessWidget {
  const CommentSkeletonRows({super.key});

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      key: const Key('comment-list-skeleton'),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
      itemCount: 4,
      itemBuilder: (context, index) => Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const BiliSkeletonBone(width: 32, height: 32, borderRadius: 999),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: const [
                      BiliSkeletonBone(width: 82, height: 9),
                      SizedBox(width: 8),
                      BiliSkeletonBone(width: 40, height: 9),
                    ],
                  ),
                  const SizedBox(height: 9),
                  const BiliSkeletonBone(width: 210, height: 9),
                  const SizedBox(height: 6),
                  const Padding(
                    padding: EdgeInsets.only(left: 40),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        BiliSkeletonBone(height: 9),
                        SizedBox(height: 6),
                        FractionallySizedBox(
                          widthFactor: 0.72,
                          child: BiliSkeletonBone(height: 9),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class DanmakuPoolSkeleton extends StatelessWidget {
  const DanmakuPoolSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return BiliShimmerScope(
      child: ListView.builder(
        key: const Key('danmaku-pool-skeleton'),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        itemCount: 8,
        itemBuilder: (context, index) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(
            children: const [
              BiliSkeletonBone(width: 40, height: 12),
              SizedBox(width: 10),
              Expanded(child: BiliSkeletonBone(height: 12)),
              SizedBox(width: 10),
              BiliSkeletonBone(width: 48, height: 12),
            ],
          ),
        ),
      ),
    );
  }
}
