import 'dart:math' as math;

import '../../models/bangumi_channel.dart';
import '../../models/home_channel.dart';
import '../../models/search_items.dart';
import '../../models/video_summary.dart';
import '../constants/api_constants.dart';
import '../network/dio_client.dart';
import 'content_text.dart';

abstract interface class HomeService {
  Future<PagedItems<VideoSummary>> recommend({int freshIndex = 1});

  Future<PagedItems<VideoSummary>> popular({int page = 1});

  Future<PagedItems<VideoSummary>> regionPopular(int rid, {int page = 1});

  Future<PagedItems<VideoSummary>> regionLatest(int rid, {int page = 1});

  Future<BangumiShelfData> bangumiSeason(BangumiFilter filter, {int page = 1});

  Future<List<BangumiTimelineDay>> bangumiTimeline(BangumiFilter filter);

  Future<PagedItems<FollowedBangumi>> followedBangumi({
    required int mid,
    int page = 1,
  });
}

class BiliHomeService implements HomeService {
  BiliHomeService(this.client);

  final BiliDioClient client;

  @override
  Future<PagedItems<VideoSummary>> recommend({int freshIndex = 1}) async {
    final data = await client.getData(
      ApiConstants.recommendedFeed,
      parameters: {
        'ps': 20,
        'fresh_idx': freshIndex,
        'fresh_type': 4,
        'feed_version': 'V8',
      },
      wbi: true,
    );
    final items = _videoItems(data['item']);
    return PagedItems(
      items: items,
      page: freshIndex,
      hasMore: items.isNotEmpty,
    );
  }

  @override
  Future<PagedItems<VideoSummary>> popular({int page = 1}) async {
    final value = await client.getDataValue(
      ApiConstants.popular,
      parameters: {'pn': page, 'ps': 20},
    );
    final data = value is Map<String, dynamic> ? value : const {};
    final items = _videoItems(data['list']);
    return PagedItems(
      items: items,
      page: page,
      hasMore: data['no_more'] != true && items.isNotEmpty,
    );
  }

  @override
  Future<PagedItems<VideoSummary>> regionPopular(
    int rid, {
    int page = 1,
  }) async {
    // ranking/v2 returns the whole region ranking (usually 90-100 cards) with a
    // full `owner` block. The dedicated `dynamic/region` and
    // `region/feed/rcmd` feeds both reject anonymous/signed desktop requests
    // (-404 / -400), so paginate the ranking locally instead of dropping the
    // 换一换 capability.
    final all = await _regionRanking(rid);
    const pageSize = 20;
    final start = (page - 1) * pageSize;
    if (start >= all.length) {
      return PagedItems(items: const [], page: page, hasMore: false);
    }
    final end = math.min(start + pageSize, all.length);
    return PagedItems(
      items: all.sublist(start, end),
      page: page,
      hasMore: end < all.length,
    );
  }

  final _regionRankingCache =
      <int, ({DateTime at, List<VideoSummary> items})>{};
  static const _regionRankingTtl = Duration(minutes: 5);

  Future<List<VideoSummary>> _regionRanking(int rid) async {
    final cached = _regionRankingCache[rid];
    final now = DateTime.now();
    if (cached != null && now.difference(cached.at) < _regionRankingTtl) {
      return cached.items;
    }
    final data = await client.getData(
      ApiConstants.regionRankingV2,
      parameters: {'rid': rid, 'type': 'all'},
    );
    final items = _videoItems(data['list']);
    _regionRankingCache[rid] = (at: now, items: items);
    return items;
  }

  @override
  Future<PagedItems<VideoSummary>> regionLatest(int rid, {int page = 1}) async {
    // `newlist` is the only region feed here that pages real "latest uploads"
    // and still carries `owner.face`.
    try {
      final data = await client.getData(
        ApiConstants.regionNewest,
        parameters: {'rid': rid, 'pn': page, 'ps': 20, 'type': 0},
      );
      final items = _videoItems(data['archives']);
      return PagedItems(items: items, page: page, hasMore: items.length >= 20);
    } catch (_) {
      if (page > 1) {
        return PagedItems(items: const [], page: page, hasMore: false);
      }
      // Degrade to the region ranking on the first page instead of an empty
      // channel when newlist is temporarily unavailable.
      final fallback = await regionPopular(rid);
      return PagedItems(items: fallback.items, page: 1, hasMore: false);
    }
  }

  @override
  Future<BangumiShelfData> bangumiSeason(
    BangumiFilter filter, {
    int page = 1,
  }) async {
    final pages = await Future.wait(
      filter.seasonTypes.map((type) => _seasonPage(type, page)),
    );
    final items = <BangumiPosterItem>[];
    final seen = <int>{};
    for (final result in pages) {
      for (final item in result.items) {
        if (item.seasonId > 0 && seen.add(item.seasonId)) items.add(item);
      }
    }
    return BangumiShelfData(
      items: items,
      page: page,
      hasMore: pages.any((result) => result.hasMore),
    );
  }

  Future<({List<BangumiPosterItem> items, bool hasMore})> _seasonPage(
    int seasonType,
    int page,
  ) async {
    final value = await client.getDataValue(
      ApiConstants.bangumiSeason,
      parameters: {
        'season_type': seasonType,
        'type': 1,
        'page': page,
        'pagesize': 20,
        'st': 1,
        'sort': 0,
      },
    );
    final data = value is Map<String, dynamic> ? value : const {};
    final raw = data['list'];
    final items = <BangumiPosterItem>[];
    if (raw is List) {
      for (final entry in raw) {
        if (entry is Map<String, dynamic>) {
          final item = BangumiPosterItem.fromSeason(entry);
          if (item.seasonId > 0 && item.title.isNotEmpty) items.add(item);
        }
      }
    }
    // The endpoint returns has_next as 1/0 ints, not booleans.
    return (items: items, hasMore: asInt(data['has_next']) == 1);
  }

  @override
  Future<List<BangumiTimelineDay>> bangumiTimeline(BangumiFilter filter) async {
    final types = filter.seasonTypes;
    final results = await Future.wait(types.map(_timelineForType));
    final byDay = <int, List<BangumiPosterItem>>{};
    for (var index = 0; index < results.length; index++) {
      for (final entry in results[index]) {
        final day = asInt(entry['day_of_week']);
        if (day <= 0) continue;
        final raw = entry['episodes'];
        if (raw is! List) continue;
        final target = byDay.putIfAbsent(day, () => <BangumiPosterItem>[]);
        for (final episode in raw) {
          if (episode is Map<String, dynamic>) {
            final item = BangumiPosterItem.fromTimeline(
              episode,
              seasonType: types[index],
            );
            if (item.seasonId > 0 && item.title.isNotEmpty) target.add(item);
          }
        }
      }
    }
    final days = byDay.keys.toList()..sort();
    return [
      for (final day in days)
        BangumiTimelineDay(
          dayOfWeek: day,
          label: _weekdayLabel(day),
          items: byDay[day]!,
        ),
    ];
  }

  Future<List<Map<String, dynamic>>> _timelineForType(int type) async {
    final body = await client.getEnvelope(
      ApiConstants.bangumiTimeline,
      parameters: {'types': '$type'},
    );
    final raw = body['result'];
    if (raw is! List) return const [];
    return [
      for (final entry in raw)
        if (entry is Map<String, dynamic>) entry,
    ];
  }

  @override
  Future<PagedItems<FollowedBangumi>> followedBangumi({
    required int mid,
    int page = 1,
  }) async {
    if (mid <= 0) {
      return const PagedItems(items: [], page: 1, hasMore: false);
    }
    final value = await client.getDataValue(
      ApiConstants.bangumiFollow,
      parameters: {'type': 1, 'vmid': mid, 'pn': page, 'ps': 20},
    );
    final data = value is Map<String, dynamic> ? value : const {};
    final raw = data['list'];
    final items = <FollowedBangumi>[];
    if (raw is List) {
      for (final entry in raw) {
        if (entry is Map<String, dynamic>) {
          final item = FollowedBangumi.fromJson(entry);
          if (item.seasonId > 0 && item.title.isNotEmpty) items.add(item);
        }
      }
    }
    final total = asInt(data['total']);
    return PagedItems(
      items: items,
      page: page,
      hasMore: items.isNotEmpty && (total == 0 || page * 20 < total),
    );
  }

  List<VideoSummary> _videoItems(Object? raw) {
    final items = <VideoSummary>[];
    if (raw is! List) return items;
    for (final entry in raw) {
      if (entry is Map<String, dynamic>) {
        final item = VideoSummary.fromFeed(entry);
        if (item.isPlayable) items.add(item);
      }
    }
    return items;
  }

  String _weekdayLabel(int day) => switch (day) {
    1 => '周一',
    2 => '周二',
    3 => '周三',
    4 => '周四',
    5 => '周五',
    6 => '周六',
    7 => '周日',
    _ => '',
  };
}
