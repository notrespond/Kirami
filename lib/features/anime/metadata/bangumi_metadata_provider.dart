import 'dart:io' show HttpClient;

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import '../models/anime_item.dart';
import '../models/anime_subject_detail.dart';
import '../models/bangumi_character_detail.dart';
import 'anime_detail_cache.dart';
import 'anime_metadata_provider.dart';
import '../../../core/content/bangumi_image_helper.dart';
import 'bangumi_character_parser.dart';
import 'bangumi_detail_parser.dart';

const bangumiDefaultApiBaseUrl = 'https://api.bgm.tv';
const bangumiDefaultImageBaseUrl = 'https://lain.bgm.tv';

const _pageSize = 20;
const _userAgent = 'PiliPala/0.1.0 (Flutter; Windows)';

/// Rewrites a `lain.bgm.tv` cover prefix to the configured image host and
/// normalizes the low-resolution cover variants to `/pic/cover/l/`.
///
/// Width selection is a rendering concern (`BangumiImageHelper.formatCoverUrl`
/// with 400/600); the metadata layer keeps a canonical base URL without `/r/`
/// so each surface can request the right size for its card.
String rewriteBangumiImageUrl(String url, String imageBaseUrl) =>
    BangumiImageHelper.formatCoverUrl(
      url,
      width: 0,
      imageBaseUrl: imageBaseUrl,
    );

String rewriteBangumiAssetUrl(String url, String imageBaseUrl) =>
    BangumiImageHelper.formatAssetUrl(url, imageBaseUrl: imageBaseUrl);

/// Optional Bangumi metadata source for the timeline and catalog.
///
/// Bangumi's v0 search endpoints are documented as experimental, so parsing
/// tolerates missing fields and skips entries without an id or title. Any
/// request/parse failure is surfaced as [AnimeMetadataException]; callers keep
/// their existing error UI.
class BangumiMetadataProvider
    implements
        AnimeMetadataProvider,
        AnimeTrendingProvider,
        BangumiCharacterProvider {
  BangumiMetadataProvider({
    Dio? dio,
    String apiBaseUrl = bangumiDefaultApiBaseUrl,
    String imageBaseUrl = bangumiDefaultImageBaseUrl,
    String proxy = '',
  }) : _imageBaseUrl = _trimTrailingSlash(
         imageBaseUrl.trim().isEmpty
             ? bangumiDefaultImageBaseUrl
             : imageBaseUrl.trim(),
       ),
       _apiBaseUrl = _trimTrailingSlash(
         apiBaseUrl.trim().isEmpty
             ? bangumiDefaultApiBaseUrl
             : apiBaseUrl.trim(),
       ) {
    _dio = dio ?? _buildDio('$_apiBaseUrl/', proxy.trim());
  }

  final String _apiBaseUrl;
  final String _imageBaseUrl;
  late final Dio _dio;

  /// Releases the HTTP client created for this provider. The injected Dio in
  /// tests is closed too; callers that share a client should not call this.
  void close({bool force = false}) => _dio.close(force: force);

  static const _timelineTtl = Duration(minutes: 5);
  static const _indexTtl = Duration(minutes: 10);
  static const _trendingTtl = Duration(minutes: 5);
  static const _searchTtl = Duration(minutes: 2);
  static const _characterTtl = Duration(minutes: 15);
  static const _maxCharacterCache = 60;

  _CacheEntry<List<AnimeTimelineDay>>? _timelineCache;
  final _indexCache = <int, _CacheEntry<AnimeIndexPage>>{};
  final _trendingCache = <String, _CacheEntry<AnimeIndexPage>>{};
  final _searchCache = <String, _CacheEntry<List<AnimeItem>>>{};
  final _characterCache = <int, _CacheEntry<BangumiCharacterDetail>>{};
  final _inflight = <String, Future<dynamic>>{};

  static Dio _buildDio(String baseUrl, String proxy) {
    final dio = Dio(
      BaseOptions(
        baseUrl: baseUrl,
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 15),
        responseType: ResponseType.json,
        headers: const {'Accept': 'application/json', 'User-Agent': _userAgent},
      ),
    );
    if (proxy.isNotEmpty) {
      dio.httpClientAdapter = IOHttpClientAdapter(
        createHttpClient: () {
          final client = HttpClient();
          client.findProxy = (uri) => proxy;
          return client;
        },
      );
    }
    return dio;
  }

  @override
  Future<List<AnimeTimelineDay>> fetchTimeline() {
    final cached = _timelineCache;
    if (cached != null && cached.isFresh) return Future.value(cached.value);
    return _singleFlight('timeline', () async {
      try {
        final response = await _dio.get<Object?>('calendar');
        final raw = response.data;
        if (raw is! List) {
          throw const FormatException('日历响应不是数组');
        }
        final days = <AnimeTimelineDay>[];
        for (final entry in raw) {
          final day = _asMap(entry);
          final weekday = _int(_asMap(day['weekday'])['id']);
          if (weekday < 1 || weekday > 7) continue;
          final items = <AnimeItem>[];
          final rawItems = day['items'];
          if (rawItems is List) {
            for (final item in rawItems) {
              final map = _asMap(item);
              // `/calendar` is the anime calendar; keep the guard for safety.
              if (_int(map['type']) != 2) continue;
              final anime = _fromSubject(map, legacy: true);
              if (anime != null) items.add(anime);
            }
          }
          days.add(AnimeTimelineDay(weekday: weekday, items: items));
        }
        days.sort((a, b) => a.weekday.compareTo(b.weekday));
        _timelineCache = _CacheEntry(days, _timelineTtl);
        return days;
      } on AnimeMetadataException {
        rethrow;
      } catch (error) {
        throw _friendly('Bangumi 放送表加载失败', error);
      }
    });
  }

  @override
  Future<AnimeIndexPage> fetchIndex({int page = 1}) {
    final safePage = page < 1 ? 1 : page;
    final cached = _indexCache[safePage];
    if (cached != null && cached.isFresh) return Future.value(cached.value);
    return _singleFlight('index:$safePage', () async {
      try {
        final offset = (safePage - 1) * _pageSize;
        final response = await _dio.get<Object?>(
          'v0/subjects',
          queryParameters: {
            'type': 2,
            'sort': 'rank',
            'limit': _pageSize,
            'offset': offset,
          },
        );
        final body = _asMap(response.data);
        final items = _items(body['data']);
        final total = _int(body['total']);
        final hasMore = total > 0
            ? offset + items.length < total
            : items.length >= _pageSize;
        final result = AnimeIndexPage(
          items: items,
          page: safePage,
          hasMore: hasMore,
        );
        _indexCache[safePage] = _CacheEntry(result, _indexTtl);
        return result;
      } on AnimeMetadataException {
        rethrow;
      } catch (error) {
        throw _friendly('Bangumi 索引加载失败', error);
      }
    });
  }

  @override
  Future<AnimeIndexPage> fetchTrending({
    String? tag,
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    final safePage = page < 1 ? 1 : page;
    final rawTag = tag?.trim();
    final cleanTag = (rawTag == null || rawTag.isEmpty || rawTag == '全部')
        ? null
        : rawTag;
    final key = '${cleanTag ?? ''}:$safePage';
    final cached = _trendingCache[key];
    if (cached != null && cached.isFresh) return cached.value;

    try {
      final offset = (safePage - 1) * _pageSize;
      final filter = <String, Object?>{
        'type': const [2],
        'nsfw': false,
        if (cleanTag != null) 'tag': [cleanTag],
      };
      final response = await _dio.post<Object?>(
        'v0/search/subjects',
        queryParameters: {'limit': _pageSize, 'offset': offset},
        data: {'sort': 'heat', 'filter': filter},
        cancelToken: cancelToken,
      );
      final body = _asMap(response.data);
      final items = _items(body['data']);
      final total = _int(body['total']);
      final hasMore = total > 0
          ? offset + items.length < total
          : items.length >= _pageSize;
      final result = AnimeIndexPage(
        items: items,
        page: safePage,
        hasMore: hasMore,
      );
      _trendingCache[key] = _CacheEntry(result, _trendingTtl);
      return result;
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) rethrow;
      throw _friendly('Bangumi 热门加载失败', error);
    } on AnimeMetadataException {
      rethrow;
    } catch (error) {
      throw _friendly('Bangumi 热门加载失败', error);
    }
  }

  @override
  Future<BangumiCharacterDetail> fetchCharacterDetail({
    int? characterId,
    AnimeCharacter? fallback,
    CancelToken? cancelToken,
  }) async {
    var resolvedId = (characterId ?? fallback?.id ?? 0);
    if (resolvedId <= 0) {
      final name = fallback?.name.trim() ?? '';
      if (name.isNotEmpty) {
        resolvedId = await _resolveCharacterIdByName(
          name,
          cancelToken: cancelToken,
        );
      }
    }
    if (resolvedId <= 0) {
      return _fallbackCharacterDetail(fallback);
    }

    final cached = _characterCache[resolvedId];
    if (cached != null && cached.isFresh) return cached.value;

    try {
      final responses = await Future.wait<Object?>([
        _dio
            .get<Object?>(
              'v0/characters/$resolvedId',
              cancelToken: cancelToken,
            )
            .then((response) => response.data),
        _safeGet('v0/characters/$resolvedId/persons', cancelToken: cancelToken),
        _safeGet('v0/characters/$resolvedId/subjects', cancelToken: cancelToken),
      ]);
      final rawChar = _asMap(responses[0]);
      if (rawChar.isEmpty) {
        throw const FormatException('角色详情响应为空');
      }
      final detail = parseBangumiCharacterDetail(
        character: rawChar,
        persons: responses[1],
        subjects: responses[2],
        fallback: fallback,
        rewriteCover: (url) => rewriteBangumiImageUrl(url, _imageBaseUrl),
        rewriteAsset: (url) => rewriteBangumiAssetUrl(url, _imageBaseUrl),
      );
      if (_characterCache.length >= _maxCharacterCache) {
        _characterCache.remove(_characterCache.keys.first);
      }
      _characterCache[resolvedId] = _CacheEntry(detail, _characterTtl);
      return detail;
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) rethrow;
      throw _friendly('角色详情加载失败', error);
    } on AnimeMetadataException {
      rethrow;
    } catch (error) {
      throw _friendly('角色详情加载失败', error);
    }
  }

  Future<int> _resolveCharacterIdByName(
    String name, {
    CancelToken? cancelToken,
  }) async {
    try {
      final response = await _dio.post<Object?>(
        'v0/search/characters',
        queryParameters: const {'limit': 5, 'offset': 0},
        data: {'keyword': name},
        cancelToken: cancelToken,
      );
      final list = _asMap(response.data)['data'];
      if (list is! List) return 0;
      final normalized = name.toLowerCase();
      for (final raw in list) {
        final map = _asMap(raw);
        final id = _int(map['id']);
        if (id <= 0) continue;
        final charName = _text(map['name']).toLowerCase();
        if (charName == normalized) return id;
        final infobox = map['infobox'];
        if (infobox is List) {
          for (final item in infobox) {
            final kv = _asMap(item);
            if (_text(kv['key']) == '简体中文名' &&
                _text(kv['value']).toLowerCase() == normalized) {
              return id;
            }
          }
        }
      }
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) rethrow;
    } catch (_) {}
    return 0;
  }

  BangumiCharacterDetail _fallbackCharacterDetail(AnimeCharacter? fallback) {
    final name = fallback?.name.trim() ?? '';
    final avatar = fallback?.avatarUrl?.trim() ?? '';
    final rewrittenAvatar = avatar.isEmpty
        ? null
        : rewriteBangumiAssetUrl(avatar, _imageBaseUrl);
    final cv = fallback?.cvName?.trim() ?? '';
    return BangumiCharacterDetail(
      id: fallback?.id ?? 0,
      name: name.isEmpty ? '未知角色' : name,
      role: fallback?.role,
      portraitUrl: rewrittenAvatar,
      avatarUrl: rewrittenAvatar,
      actors: [
        if (cv.isNotEmpty)
          for (final part in cv.split(RegExp(r'[/、,，]+')))
            if (part.trim().isNotEmpty)
              BangumiCharacterPerson(id: 0, name: part.trim()),
      ],
      enriched: false,
    );
  }

  @override
  Future<List<AnimeItem>> searchCatalog(String keyword, {int page = 1}) {
    final term = keyword.trim();
    if (term.isEmpty) return Future.value(const []);
    final safePage = page < 1 ? 1 : page;
    final key = '${term.toLowerCase()}:$safePage';
    final cached = _searchCache[key];
    if (cached != null && cached.isFresh) return Future.value(cached.value);
    return _singleFlight('search:$key', () async {
      try {
        final offset = (safePage - 1) * _pageSize;
        final response = await _dio.post<Object?>(
          'v0/search/subjects',
          queryParameters: {'limit': _pageSize, 'offset': offset},
          data: {
            'keyword': term,
            'sort': 'match',
            'filter': {
              'type': [2],
              'nsfw': false,
            },
          },
        );
        final items = _items(_asMap(response.data)['data']);
        _searchCache[key] = _CacheEntry(items, _searchTtl);
        return items;
      } on AnimeMetadataException {
        rethrow;
      } catch (error) {
        throw _friendly('Bangumi 搜索失败', error);
      }
    });
  }

  /// Library search for the anime "搜番" page.
  ///
  /// Uses the v0 subject search (anime-only) and falls back to the legacy
  /// `/search/subject/{keyword}` endpoint when the v0 request fails.
  @override
  Future<List<AnimeItem>> searchAnime(String keyword) {
    final term = keyword.trim();
    if (term.isEmpty) return Future.value(const []);
    final key = 'anime:${term.toLowerCase()}';
    final cached = _searchCache[key];
    if (cached != null && cached.isFresh) return Future.value(cached.value);
    return _singleFlight('anime:$key', () async {
      Object? primaryError;
      try {
        final response = await _dio.post<Object?>(
          'v0/search/subjects',
          queryParameters: const {'limit': 30, 'offset': 0},
          data: {
            'keyword': term,
            'sort': 'match',
            'filter': {
              'type': [2],
            },
          },
        );
        final items = _items(_asMap(response.data)['data']);
        _searchCache[key] = _CacheEntry(items, _searchTtl);
        return items;
      } catch (error) {
        primaryError = error;
      }
      try {
        final response = await _dio.get<Object?>(
          'search/subject/${Uri.encodeComponent(term)}',
          queryParameters: const {
            'type': 2,
            'responseGroup': 'large',
            'max_results': 25,
          },
        );
        final body = _asMap(response.data);
        final items = _items(body['list'], legacy: true);
        _searchCache[key] = _CacheEntry(items, _searchTtl);
        return items;
      } catch (error) {
        throw _friendly('Bangumi 搜索失败', '$primaryError；回退：$error');
      }
    });
  }

  @override
  Future<AnimeSubjectDetail> fetchDetail(
    AnimeItem item, {
    bool refresh = false,
  }) async {
    final id = _subjectId(item);
    if (id <= 0) {
      throw const AnimeMetadataException('Bangumi 详情缺少条目 ID');
    }
    final cacheKey = AnimeDetailCache.key('bangumi', '$id');
    if (!refresh) {
      final cached = AnimeDetailCache.instance.get(cacheKey);
      if (cached != null) return cached;
    }
    try {
      final responses = await Future.wait<Object?>([
        _dio.get<Object?>('v0/subjects/$id').then((response) => response.data),
        _safeGet('v0/subjects/$id/characters'),
        _safeGet('v0/subjects/$id/persons'),
        _safeGet('v0/subjects/$id/subjects'),
      ]);
      final subject = _asMap(responses[0]);
      if (subject.isEmpty) {
        throw const FormatException('详情响应为空');
      }
      final detail = parseBangumiDetail(
        item: item,
        subject: subject,
        characters: responses[1],
        persons: responses[2],
        relations: responses[3],
        rewriteImage: (url) =>
            BangumiImageHelper.isBangumiCover(url, imageBaseUrl: _imageBaseUrl)
            ? rewriteBangumiImageUrl(url, _imageBaseUrl)
            : rewriteBangumiAssetUrl(url, _imageBaseUrl),
      );
      AnimeDetailCache.instance.put(cacheKey, detail);
      return detail;
    } on AnimeMetadataException {
      rethrow;
    } catch (error) {
      throw _friendly('Bangumi 详情加载失败', error);
    }
  }

  Future<Object?> _safeGet(String path, {CancelToken? cancelToken}) async {
    try {
      final response = await _dio.get<Object?>(path, cancelToken: cancelToken);
      return response.data;
    } catch (_) {
      return null;
    }
  }

  int _subjectId(AnimeItem item) {
    if (item.key.startsWith('bangumi:')) {
      return int.tryParse(item.key.substring('bangumi:'.length)) ?? 0;
    }
    final match = RegExp(r'/subject/(\d+)').firstMatch(item.detailUrl ?? '');
    return int.tryParse(match?.group(1) ?? '') ?? 0;
  }

  List<AnimeItem> _items(Object? value, {bool legacy = false}) {
    if (value is! List) return const [];
    final items = <AnimeItem>[];
    for (final entry in value) {
      final item = _fromSubject(_asMap(entry), legacy: legacy);
      if (item != null) items.add(item);
    }
    return items;
  }

  AnimeItem? _fromSubject(Map<String, dynamic> raw, {bool legacy = false}) {
    final id = _int(raw['id']);
    if (id <= 0) return null;
    final title = _title(raw);
    if (title.isEmpty) return null;
    final type = _int(raw['type']);
    // Bangumi subject types: 1 book, 2 anime, 3 music, 4 game, 6 real.
    if (type != 0 && type != 2) return null;
    final name = _text(raw['name']);
    final nameCn = _text(raw['name_cn']);

    final images = _asMap(raw['images']);
    final cover = _firstText([
      images['common'],
      images['medium'],
      images['large'],
      images['small'],
      images['grid'],
      // The legacy search endpoint and some v0 payloads expose a single URL.
      raw['image'],
    ]);
    final rating = _asMap(raw['rating']);
    final score = _double(rating['score']);
    final collection = _asMap(raw['collection']);
    final doing = _int(collection['doing']);
    final episodes = legacy
        ? _firstPositive([_int(raw['eps_count']), _int(raw['eps'])])
        : _firstPositive([_int(raw['eps']), _int(raw['total_episodes'])]);
    final date = _text(raw['date'] ?? raw['air_date']);
    final url = _text(raw['url']);

    return AnimeItem(
      key: 'bangumi:$id',
      title: title,
      originalTitle: nameCn.isNotEmpty && name.isNotEmpty && name != nameCn
          ? name
          : null,
      coverUrl: rewriteBangumiImageUrl(cover, _imageBaseUrl),
      score: score > 0 ? score : null,
      popularityCount: doing > 0 ? doing : null,
      badge: episodes > 0
          ? '$episodes 话'
          : date.length >= 4
          ? date.substring(0, 4)
          : null,
      detailUrl: url.isNotEmpty ? url : 'https://bgm.tv/subject/$id',
      episodeCount: episodes > 0 ? episodes : null,
      source: AnimeCatalogSource.bangumi,
    );
  }

  String _title(Map<String, dynamic> raw) {
    final cn = _text(raw['name_cn']);
    if (cn.isNotEmpty) return cn;
    return _text(raw['name']);
  }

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
      DioException() => _dioMessage(error),
      FormatException() => '数据格式异常：${error.message}',
      _ => '$error',
    };
    return AnimeMetadataException('$prefix：$message');
  }

  String _dioMessage(DioException error) {
    final status = error.response?.statusCode;
    if (status != null) return 'HTTP $status';
    return switch (error.type) {
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout => '网络超时',
      DioExceptionType.connectionError => '网络连接失败',
      _ => '网络请求失败',
    };
  }
}

class _CacheEntry<T> {
  _CacheEntry(this.value, Duration ttl) : expiresAt = DateTime.now().add(ttl);

  final T value;
  final DateTime expiresAt;

  bool get isFresh => DateTime.now().isBefore(expiresAt);
}

String _trimTrailingSlash(String value) {
  var result = value;
  while (result.endsWith('/')) {
    result = result.substring(0, result.length - 1);
  }
  return result;
}

Map<String, dynamic> _asMap(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) {
    return {
      for (final entry in value.entries) entry.key.toString(): entry.value,
    };
  }
  return const {};
}

String _text(Object? value) => value?.toString().trim() ?? '';

String _firstText(List<Object?> values) {
  for (final value in values) {
    final text = _text(value);
    if (text.isNotEmpty) return text;
  }
  return '';
}

int _int(Object? value) => switch (value) {
  int() => value,
  num() => value.toInt(),
  String() => int.tryParse(value) ?? 0,
  _ => 0,
};

double _double(Object? value) => switch (value) {
  num() => value.toDouble(),
  String() => double.tryParse(value) ?? 0,
  _ => 0,
};

int _firstPositive(List<int> values) {
  for (final value in values) {
    if (value > 0) return value;
  }
  return 0;
}
