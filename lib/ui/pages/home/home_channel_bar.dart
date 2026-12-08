import 'package:flutter/material.dart';

import '../../../models/home_channel.dart';
import '../../widgets/bili_filter_chip.dart';
import '../../widgets/bili_video_card.dart' show kCurveSpring;
import '../../widgets/kirami_refresh_button.dart';

class HomeChannelBar extends StatelessWidget {
  const HomeChannelBar({
    super.key,
    required this.channel,
    required this.sort,
    required this.bangumiFilter,
    required this.refreshing,
    required this.onSelectChannel,
    required this.onSort,
    required this.onBangumiFilter,
    required this.onRefresh,
  });

  final HomeChannel channel;
  final RegionSort sort;
  final BangumiFilter bangumiFilter;
  final bool refreshing;
  final ValueChanged<HomeChannel> onSelectChannel;
  final ValueChanged<RegionSort> onSort;
  final ValueChanged<BangumiFilter> onBangumiFilter;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final channelRail = SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (
                var index = 0;
                index < HomeChannel.values.length;
                index++
              ) ...[
                BiliFilterChip(
                  key: Key('home-channel-${HomeChannel.values[index].name}'),
                  label: HomeChannel.values[index].label,
                  selected: channel == HomeChannel.values[index],
                  onTap: () => onSelectChannel(HomeChannel.values[index]),
                ),
                if (index == 2)
                  Container(
                    width: 1,
                    height: 14,
                    margin: const EdgeInsets.symmetric(horizontal: 8),
                    color: cs.outlineVariant,
                  )
                else
                  const SizedBox(width: 4),
              ],
            ],
          ),
        );
        final tools = _tools(context);
        if (constraints.maxWidth >= 900) {
          return Row(
            children: [
              Expanded(child: channelRail),
              const SizedBox(width: 12),
              tools,
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            channelRail,
            const SizedBox(height: 8),
            Align(alignment: Alignment.centerRight, child: tools),
          ],
        );
      },
    );
  }

  Widget _tools(BuildContext context) {
    if (channel == HomeChannel.bangumi) {
      return _MiniSegmented<BangumiFilter>(
        values: BangumiFilter.values,
        selected: bangumiFilter,
        label: (value) => value.label,
        keyFor: (value) => Key('bangumi-filter-${value.name}'),
        onSelected: onBangumiFilter,
      );
    }
    if (channel.isRegion) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _MiniSegmented<RegionSort>(
            values: RegionSort.values,
            selected: sort,
            label: (value) => value.label,
            keyFor: (value) => Key('region-sort-${value.name}'),
            onSelected: onSort,
          ),
          const SizedBox(width: 8),
          KiramiRefreshButton(
            key: const Key('home-refresh'),
            loading: refreshing,
            onPressed: onRefresh,
          ),
        ],
      );
    }
    return KiramiRefreshButton(
      key: const Key('home-refresh'),
      loading: refreshing,
      onPressed: onRefresh,
    );
  }
}

class _MiniSegmented<T> extends StatelessWidget {
  const _MiniSegmented({
    required this.values,
    required this.selected,
    required this.label,
    required this.keyFor,
    required this.onSelected,
  });

  final List<T> values;
  final T selected;
  final String Function(T value) label;
  final Key Function(T value) keyFor;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final value in values)
            GestureDetector(
              key: keyFor(value),
              onTap: () => onSelected(value),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: kCurveSpring,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(
                  color: value == selected ? cs.surface : Colors.transparent,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  label(value),
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.1,
                    color: value == selected
                        ? cs.onSurface
                        : cs.onSurfaceVariant,
                    fontWeight: value == selected
                        ? FontWeight.w500
                        : FontWeight.w400,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
