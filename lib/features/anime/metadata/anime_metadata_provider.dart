import 'package:dio/dio.dart';

import '../../../core/content/bili_home_service.dart';
import '../../../core/constants/api_constants.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/network/dio_client.dart';
import '../../../models/bangumi_channel.dart';
import '../../../models/home_channel.dart';
import '../../../models/search_items.dart';
import '../models/anime_item.dart';
import '../models/anime_subject_detail.dart';
import '../models/bangumi_character_detail.dart';
import 'anime_detail_cache.dart';
import 'bili_detail_parser.dart';
import 'bili_season_service.dart';

abstract interface class AnimeMetadataProvider {
  Future<List<AnimeTimelineDay>> fetchTimeline();

  Future<AnimeIndexPage> fetchIndex({int page = 1});

  Future<List<AnimeItem>> searchCatalog(String keyword, {int page = 1});

  /// Unified library search used by the anime "搜番" page. Each provider
  /// implements its own backend (Bangumi v0 or Bilibili PGC) and returns only
  /// playable anime entries.
  Future<List<AnimeItem>> searchAnime(String keyword);

  Future<AnimeSubjectDetail> fetchDetail(
    AnimeItem item, {
    bool refresh = false,
  });
}

abstract interface class AnimeTrendingProvider {
  Future<AnimeIndexPage> fetchTrending({
    String? tag,
    int page = 1,
    CancelToken? cancelToken,
  });
}

abstract interface class BangumiCharacterProvider {
  Future<BangumiCharacterDetail> fetchCharacterDetail({
    int? characterId,
    AnimeCharacter? fallback,
    CancelToken? cancelToken,
  });
}

const animeTrendingTags = <String>[
  '全部',
  '奇幻',
  '日常',
  '校园',
  '科幻',
  '恋爱',
  '悬疑',
  '战斗',
  '治愈',
];

const biliTrendingStyleIds = <String, String>{
  '全部': '-1',
  '奇幻': '10018',
  '日常': '10022',
  '校园': '10026',
  '科幻': '10023',
  '恋爱': '10029',
  '悬疑': '10041',
  '战斗': '10020',
  '治愈': '10025',
};

class AnimeMetadataException implements Exception {
  const AnimeMetadataException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Direct Bilibili PGC metadata. No login or user cookies are required.
class BiliPgcMetadataProvider
    implements AnimeMetadataProvider, AnimeTrendingProvider {
  BiliPgcMetadataProvider(this.client) : _home = BiliHomeService(client);

  final BiliDioClient client;
  final BiliHomeService _home;

  static const _timelineTtl = Duration(minutes: 5);
  static const _indexTtl = Duration(minutes: 10);
  static const _searchTtl = Duration(minutes: 2);

  _CacheEntry<List<AnimeTimelineDay>>? _timelineCache;
  final _indexCache = <int, _CacheEntry<AnimeIndexPage>>{};
  final _searchCache = <String, _CacheEntry<List<AnimeItem>>>{};
  final _inflight = <String, Future<dynamic>>{};

  @override
  Future<List<AnimeTimelineDay>> fetchTimeline() {
    final cached = _timelineCache;
    if (cached != null && cached.isFresh) return Future.value(cached.value);
    return _singleFlight('timeline', () async {
      try {
        final days = await _home.bangumiTimeline(BangumiFilter.all);
        final result = [
          for (final day in days)
            AnimeTimelineDay(
              weekday: day.dayOfWeek,
              items: [for (final item in day.items) _fromPoster(item)],
            ),
        ];
        _timelineCache = _CacheEntry(result, _timelineTtl);
        return result;
      } catch (error) {
        throw _friendly('番剧放送表加载失败', error);
      }
    });
  }

  @override
  Future<AnimeIndexPage> fetchIndex({int page = 1}) {
    final cached = _indexCache[page];
    if (cached != null && cached.isFresh) return Future.value(cached.value);
    return _singleFlight('index:$page', () async {
      try {
        final shelf = await _home.bangumiSeason(BangumiFilter.all, page: page);
        final result = AnimeIndexPage(
          items: [for (final item in shelf.items) _fromPoster(item)],
          page: page,
          hasMore: shelf.hasMore,
        );
        _indexCache[page] = _CacheEntry(result, _indexTtl);
        return result;
      } catch (error) {
        throw _friendly('番剧索引加载失败', error);
      }
    });
  }

  @override
  Future<List<AnimeItem>> searchCatalog(String keyword, {int page = 1}) {
    final term = keyword.trim();
    if (term.isEmpty) return Future.value(const []);
    final key = '${term.toLowerCase()}:$page';
    final cached = _searchCache[key];
    if (cached != null && cached.isFresh) return Future.value(cached.value);
    return _singleFlight('search:$key', () async {
      try {
        final data = await client.getData(
          ApiConstants.searchType,
          parameters: {
            'search_type': 'media_bangumi',
            'keyword': term,
            'page': page,
            'page_size': 20,
          },
          wbi: true,
          headers: const {
            'Referer': 'https://search.bilibili.com',
            'Origin': 'https://search.bilibili.com',
          },
        );
        if (data['v_voucher'] != null) {
          throw const AnimeMetadataException('搜索触发风控，请稍后重试');
        }
        final raw = data['result'];
        final items = <AnimeItem>[];
        if (raw is List) {
          for (final entry in raw) {
            if (entry is! Map<String, dynamic>) continue;
            final item = BangumiSearchItem.fromJson(entry);
            if (item.seasonId > 0 && item.title.isNotEmpty) {
              items.add(_fromSearch(item));
            }
          }
        }
        _searchCache[key] = _CacheEntry(items, _searchTtl);
        return items;
      } on AnimeMetadataException {
        rethrow;
      } catch (error) {
        throw _friendly('番剧搜索失败', error);
      }
    });
  }

  @override
  Future<List<AnimeItem>> searchAnime(String keyword) => searchCatalog(keyword);

  @override
  Future<AnimeSubjectDetail> fetchDetail(
    AnimeItem item, {
    bool refresh = false,
  }) async {
    if (item.seasonId <= 0) {
      throw const AnimeMetadataException('B站详情缺少 season_id');
    }
    final cacheKey = AnimeDetailCache.key('bili_pgc', '${item.seasonId}');
    if (!refresh) {
      final cached = AnimeDetailCache.instance.get(cacheKey);
      if (cached != null) return cached;
    }
    try {
      final result = await BiliSeasonService(client).fetchSeason(item.seasonId);
      final detail = parseBiliDetail(item, result);
      AnimeDetailCache.instance.put(cacheKey, detail);
      return detail;
    } catch (error) {
      throw _friendly('B站详情加载失败', error);
    }
  }

  @override
  Future<AnimeIndexPage> fetchTrending({
    String? tag,
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    final safePage = page < 1 ? 1 : page;
    final cleanTag = tag?.trim();
    final styleId =
        (cleanTag == null || cleanTag.isEmpty)
            ? '-1'
            : (biliTrendingStyleIds[cleanTag] ?? '-1');
    final cacheKey = 'trending:$styleId:$safePage';
    final cached = _indexCache[cacheKey.hashCode];
    if (cached != null && cached.isFresh) return cached.value;
    try {
      final value = await client.getDataValue(
        ApiConstants.bangumiSeason,
        parameters: {
          'season_type': 1,
          'type': 1,
          'page': safePage,
          'pagesize': 20,
          'st': 1,
          'order': 2,
          'sort': 0,
          'style_id': styleId,
        },
        cancelToken: cancelToken,
      );
      final data = value is Map<String, dynamic> ? value : const {};
      final raw = data['list'];
      final items = <AnimeItem>[];
      if (raw is List) {
        for (final entry in raw) {
          if (entry is Map<String, dynamic>) {
            final poster = BangumiPosterItem.fromSeason(entry);
            if (poster.seasonId > 0 && poster.title.isNotEmpty) {
              items.add(_fromPoster(poster));
            }
          }
        }
      }
      final hasMore = data['has_next'] == 1 || data['has_next'] == true;
      final result = AnimeIndexPage(
        items: items,
        page: safePage,
        hasMore: hasMore,
      );
      _indexCache[cacheKey.hashCode] = _CacheEntry(result, _indexTtl);
      return result;
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) rethrow;
      throw _friendly('B站热门番剧加载失败', error);
    } catch (error) {
      throw _friendly('B站热门番剧加载失败', error);
    }
  }

  AnimeItem _fromPoster(BangumiPosterItem item) => AnimeItem(
    key: 'pgc:${item.seasonId}',
    title: item.title,
    coverUrl: item.thumbCoverUrl,
    score: item.score != null && item.score! > 0 ? item.score : null,
    popularityCount: item.playCount != null && item.playCount! > 0
        ? item.playCount
        : null,
    badge: item.episodesText.isNotEmpty
        ? item.episodesText
        : item.badge.isNotEmpty
        ? item.badge
        : null,
    detailUrl: item.url,
    seasonId: item.seasonId,
    source: AnimeCatalogSource.pgc,
  );

  AnimeItem _fromSearch(BangumiSearchItem item) => AnimeItem(
    key: 'pgc:${item.seasonId}',
    title: item.title,
    coverUrl: bangumiThumbnail(item.coverUrl, width: 480),
    score: item.score,
    badge: item.subtitle.isEmpty ? null : item.subtitle,
    seasonId: item.seasonId,
    source: AnimeCatalogSource.pgc,
  );

  Future<T> _singleFlight<T>(String key, Future<T> Function() action) {
    final existing = _inflight[key];
    if (existing != null) return existing.then((value) => value as T);
    late final Future<T> future;
    future = action().whenComplete(() {
      _inflight.remove(key);
    });
    _inflight[key] = future;
    return future;
  }

  AnimeMetadataException _friendly(String prefix, Object error) {
    final message = switch (error) {
      AnimeMetadataException() => error.message,
      BiliApiException() => error.message,
      DioException() => '网络请求失败，请稍后重试',
      FormatException() => '番剧数据解析失败',
      _ => '$error',
    };
    return AnimeMetadataException('$prefix：$message');
  }
}

class _CacheEntry<T> {
  _CacheEntry(this.value, Duration ttl) : expiresAt = DateTime.now().add(ttl);

  final T value;
  final DateTime expiresAt;

  bool get isFresh => DateTime.now().isBefore(expiresAt);
}
