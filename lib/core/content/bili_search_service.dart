import 'dart:convert';

import 'package:dio/dio.dart';

import '../../models/live_room.dart';
import '../../models/search_items.dart';
import '../../models/video_summary.dart';
import '../constants/api_constants.dart';
import '../network/dio_client.dart';
import 'content_text.dart';

/// Word-wide search endpoints. Every request carries the search-site Referer
/// and uses the shared WBI/cookie client so 412 responses are not amplified by
/// missing buvid/header state.
class BiliSearchService {
  BiliSearchService(this.client);

  final BiliDioClient client;

  static const _searchHeaders = {
    'Referer': 'https://search.bilibili.com/',
    'Origin': 'https://search.bilibili.com',
    'Accept': 'application/json, text/plain, */*',
  };

  Future<SearchPageData> fetch(
    SearchRequest request,
    int page, {
    CancelToken? cancelToken,
  }) {
    return switch (request.tab) {
      SearchTab.all => _searchAll(request, page, cancelToken: cancelToken),
      SearchTab.video => _searchVideos(request, page, cancelToken: cancelToken),
      SearchTab.bangumi => _searchBangumi(
        request,
        page,
        cancelToken: cancelToken,
      ),
      SearchTab.live => _searchLive(request, page, cancelToken: cancelToken),
      SearchTab.user => _searchUsers(request, page, cancelToken: cancelToken),
    };
  }

  /// Fetches only `media_bangumi` results.
  Future<SearchPageData> fetchBangumiOnly(
    SearchRequest request,
    int page, {
    CancelToken? cancelToken,
  }) => _searchSingleMedia(
    request,
    page,
    'media_bangumi',
    cancelToken: cancelToken,
  );

  /// Fetches only `media_ft` results. Films may have null/empty `eps`; they
  /// stay as long as a season id or playable `ss…`/`ep…` URL exists.
  Future<SearchPageData> fetchFilmTv(
    SearchRequest request,
    int page, {
    CancelToken? cancelToken,
  }) => _searchSingleMedia(request, page, 'media_ft', cancelToken: cancelToken);

  Future<SearchPageData> _searchAll(
    SearchRequest request,
    int page, {
    CancelToken? cancelToken,
  }) async {
    final data = await client.getData(
      ApiConstants.searchAll,
      headers: _searchHeaders,
      wbi: true,
      cancelToken: cancelToken,
      parameters: {
        'keyword': request.keyword,
        'page': page,
        'page_size': 20,
        if (request.filters.order.value.isNotEmpty)
          'order': request.filters.order.value,
        if (request.filters.duration.value > 0)
          'duration': request.filters.duration.value,
        if (request.filters.tid > 0) 'tids': request.filters.tid,
      },
    );
    final groups = data['result'];
    final videos = <VideoSummary>[];
    final users = <SearchUserItem>[];
    final bangumi = <BangumiSearchItem>[];
    final films = <BangumiSearchItem>[];
    final live = <LiveSearchItem>[];
    final seenMedia = <String>{};
    if (groups is List) {
      for (final group in groups) {
        if (group is! Map) continue;
        final type = group['result_type']?.toString() ?? '';
        final raw = group['data'];
        switch (type) {
          case 'video':
            if (raw is List) {
              for (final entry in raw) {
                if (entry is Map<String, dynamic>) {
                  final item = VideoSummary.fromSearch(entry);
                  if (item.isPlayable) videos.add(item);
                }
              }
            }
          case 'bili_user':
            if (raw is List) {
              for (final entry in raw) {
                if (entry is Map<String, dynamic>) {
                  final item = SearchUserItem.fromJson(entry);
                  if (item.mid > 0) users.add(item);
                }
              }
            }
          case 'media_bangumi' || 'media_ft':
            if (raw is List) {
              for (final entry in raw) {
                if (entry is! Map<String, dynamic>) continue;
                final item = BangumiSearchItem.fromJson(entry);
                if (!item.hasPlayableTarget) continue;
                if (type == 'media_ft') films.add(item);
                // Keep the legacy combined list intact for the old UI.
                if (seenMedia.add(_mediaKey(item))) bangumi.add(item);
              }
            }
          case 'live_room':
            if (raw is List) {
              for (final entry in raw) {
                if (entry is Map<String, dynamic>) {
                  final item = LiveSearchItem.fromJson(entry);
                  if (item.roomId > 0) live.add(item);
                }
              }
            }
        }
      }
    }
    final focus = page == 1 && (users.isNotEmpty || bangumi.isNotEmpty)
        ? SearchFocus(
            user: users.isEmpty ? null : users.first,
            bangumi: bangumi.isEmpty ? null : bangumi.first,
          )
        : null;
    final total = asInt(data['numPages'] ?? data['num_pages']);
    return SearchPageData(
      tab: SearchTab.all,
      page: page,
      hasMore: total > 0
          ? page < total
          : videos.isNotEmpty || users.isNotEmpty || bangumi.isNotEmpty,
      videos: videos,
      users: users,
      bangumi: bangumi,
      films: films,
      live: live,
      focus: focus,
    );
  }

  Future<SearchPageData> _searchVideos(
    SearchRequest request,
    int page, {
    CancelToken? cancelToken,
  }) async {
    final data = await _typeData(
      request,
      page,
      'video',
      cancelToken: cancelToken,
    );
    final list = data['result'];
    final videos = <VideoSummary>[];
    if (list is List) {
      for (final entry in list) {
        if (entry is! Map<String, dynamic>) continue;
        final item = VideoSummary.fromSearch(entry);
        if (item.isPlayable) videos.add(item);
      }
    }
    return SearchPageData(
      tab: SearchTab.video,
      page: page,
      hasMore: _hasMore(list, page, data['numPages']),
      videos: videos,
    );
  }

  Future<SearchPageData> _searchBangumi(
    SearchRequest request,
    int page, {
    CancelToken? cancelToken,
  }) async {
    final results = await Future.wait([
      _typeData(request, page, 'media_bangumi', cancelToken: cancelToken),
      _typeData(request, page, 'media_ft', cancelToken: cancelToken),
    ]);
    final seen = <String>{};
    final items = <BangumiSearchItem>[];
    final films = <BangumiSearchItem>[];
    var hasMore = false;
    for (var group = 0; group < results.length; group++) {
      final data = results[group];
      final raw = data['result'];
      final media = _mediaItems(raw);
      if (group == 1) films.addAll(media);
      for (final item in media) {
        if (seen.add(_mediaKey(item))) items.add(item);
      }
      hasMore = hasMore || _hasMore(raw, page, data['numPages']);
    }
    return SearchPageData(
      tab: SearchTab.bangumi,
      page: page,
      hasMore: hasMore,
      bangumi: items,
      films: films,
    );
  }

  Future<SearchPageData> _searchSingleMedia(
    SearchRequest request,
    int page,
    String type, {
    CancelToken? cancelToken,
  }) async {
    final data = await _typeData(request, page, type, cancelToken: cancelToken);
    final raw = data['result'];
    final items = _mediaItems(raw);
    return SearchPageData(
      tab: SearchTab.bangumi,
      page: page,
      hasMore: _hasMore(raw, page, data['numPages']),
      bangumi: items,
      films: type == 'media_ft' ? items : const [],
    );
  }

  Future<SearchPageData> _searchLive(
    SearchRequest request,
    int page, {
    CancelToken? cancelToken,
  }) async {
    // The web endpoint uses `search_type=live` and nests the rooms under
    // `result.live_room`; `live_room` as a type returns a bare result list.
    final data = await _typeData(
      request,
      page,
      'live',
      cancelToken: cancelToken,
    );
    final result = data['result'];
    final raw = result is Map
        ? result['live_room']
        : result is List
        ? result
        : null;
    final items = <LiveSearchItem>[
      if (raw is List)
        for (final entry in raw)
          if (entry is Map<String, dynamic>)
            if (LiveSearchItem.fromJson(entry).roomId > 0)
              LiveSearchItem.fromJson(entry),
    ];
    return SearchPageData(
      tab: SearchTab.live,
      page: page,
      hasMore: _hasMore(raw, page, data['numPages']),
      live: items,
    );
  }

  Future<SearchPageData> _searchUsers(
    SearchRequest request,
    int page, {
    CancelToken? cancelToken,
  }) async {
    final data = await _typeData(
      request,
      page,
      'bili_user',
      cancelToken: cancelToken,
    );
    final list = data['result'];
    final items = <SearchUserItem>[
      if (list is List)
        for (final entry in list)
          if (entry is Map<String, dynamic>)
            if (SearchUserItem.fromJson(entry).mid > 0)
              SearchUserItem.fromJson(entry),
    ];
    return SearchPageData(
      tab: SearchTab.user,
      page: page,
      hasMore: _hasMore(list, page, data['numPages']),
      users: items,
    );
  }

  Future<Map<String, dynamic>> _typeData(
    SearchRequest request,
    int page,
    String type, {
    CancelToken? cancelToken,
  }) => client.getData(
    ApiConstants.searchType,
    headers: _searchHeaders,
    wbi: true,
    cancelToken: cancelToken,
    parameters: {
      'search_type': type,
      'keyword': request.keyword,
      'page': page,
      'page_size': 20,
      if (request.filters.order.value.isNotEmpty)
        'order': request.filters.order.value,
      if (request.filters.duration.value > 0)
        'duration': request.filters.duration.value,
      if (request.filters.tid > 0) 'tids': request.filters.tid,
    },
  );

  static List<BangumiSearchItem> _mediaItems(Object? raw) {
    if (raw is! List) return const [];
    final items = <BangumiSearchItem>[];
    for (final entry in raw) {
      if (entry is! Map<String, dynamic>) continue;
      final item = BangumiSearchItem.fromJson(entry);
      if (item.hasPlayableTarget) items.add(item);
    }
    return items;
  }

  static String _mediaKey(BangumiSearchItem item) =>
      item.seasonId > 0 ? 'season:${item.seasonId}' : 'url:${item.url.trim()}';

  bool _hasMore(Object? raw, int page, [Object? numPages]) {
    final total = asInt(numPages);
    if (total > 0) return page < total;
    if (raw is List && raw.isEmpty) return false;
    // Some type responses omit numPages; keep loading while the page is full.
    return raw is List && raw.length >= 20;
  }

  Future<List<SearchSuggestion>> suggest(
    String term, {
    CancelToken? cancelToken,
  }) async {
    final response = await client.dio.get<Object>(
      'https://s.search.bilibili.com/main/suggest',
      queryParameters: {'term': term, 'main_ver': 'v1'},
      cancelToken: cancelToken,
      options: Options(
        headers: _searchHeaders,
        responseType: ResponseType.plain,
      ),
    );
    final decoded = _decodeJsonBody(response.data);
    final result = decoded is Map ? decoded['result'] : null;
    final raw = result is Map ? result['tag'] : null;
    final seen = <String>{};
    final items = <SearchSuggestion>[];
    if (raw is List) {
      for (final entry in raw) {
        if (entry is! Map) continue;
        final item = SearchSuggestion.fromJson(
          entry.map((key, value) => MapEntry(key.toString(), value)),
        );
        if (item.term.isEmpty || !seen.add(item.term)) continue;
        items.add(item);
        if (items.length >= 8) break;
      }
    }
    return items;
  }

  /// The suggest/hotword endpoints often answer with `text/html` even though
  /// the body is JSON, so Dio's JSON transformer hands back a raw string.
  Object? _decodeJsonBody(Object? data) {
    if (data is Map || data is List) return data;
    if (data is! String) return null;
    var text = data.trim();
    if (text.isEmpty) return null;
    if (!text.startsWith('{') && !text.startsWith('[')) {
      final open = text.indexOf('(');
      if (open > 0 && text.endsWith(')')) {
        text = text.substring(open + 1, text.length - 1).trim();
      }
    }
    try {
      return jsonDecode(text);
    } catch (_) {
      return null;
    }
  }

  Future<List<SearchHotWord>> hotWords() async {
    try {
      final data = await client.getData(
        '/x/web-interface/wbi/search/square',
        headers: _searchHeaders,
        wbi: true,
        parameters: const {'limit': 10},
      );
      final trending = data['trending'];
      final raw = trending is Map ? trending['list'] : null;
      if (raw is List) {
        final items = <SearchHotWord>[
          for (final entry in raw)
            if (entry is Map<String, dynamic>)
              SearchHotWord.fromTrending(entry),
        ].where((item) => item.keyword.isNotEmpty).take(10).toList();
        if (items.isNotEmpty) return items;
      }
    } catch (_) {
      // Fall through to the legacy endpoint.
    }
    final response = await client.dio.get<Object>(
      'https://s.search.bilibili.com/main/hotword',
      options: Options(
        headers: _searchHeaders,
        responseType: ResponseType.plain,
      ),
    );
    final decoded = _decodeJsonBody(response.data);
    final raw = decoded is Map ? decoded['list'] : null;
    if (raw is! List) return const [];
    return [
      for (final entry in raw)
        if (entry is Map<String, dynamic>) SearchHotWord.fromHotword(entry),
    ].where((item) => item.keyword.isNotEmpty).take(10).toList();
  }

  Future<String?> userAvatar(int mid) async {
    if (mid <= 0) return null;
    final data = await client.getData(
      '/x/web-interface/card',
      parameters: {'mid': mid},
    );
    final card = data['card'];
    if (card is! Map) return null;
    final face = normalizeMediaUrl(card['face']?.toString() ?? '');
    return face.isEmpty ? null : face;
  }

  Future<bool> following(int mid) async {
    if (mid <= 0) return false;
    final data = await client.getData('/x/relation', parameters: {'fid': mid});
    return asInt(data['attribute']) != 0;
  }

  Future<void> follow(int mid, bool value) async {
    final csrf = await client.cookies.read('bili_jct');
    if (csrf == null || csrf.isEmpty) {
      throw StateError('请先登录后再关注');
    }
    await client.postForm(
      ApiConstants.relationModify,
      parameters: {
        'fid': mid,
        'act': value ? 1 : 2,
        're_src': 11,
        'csrf': csrf,
      },
    );
  }

  Future<String?> resolveAv(int aid) async {
    final data = await client.getData(
      ApiConstants.videoView,
      parameters: {'aid': aid},
    );
    final bvid = data['bvid']?.toString() ?? '';
    return bvid.isEmpty ? null : bvid;
  }

  Future<String?> resolveShortLink(String url) async {
    final response = await client.dio.get<String>(
      url,
      options: Options(
        responseType: ResponseType.plain,
        followRedirects: true,
        validateStatus: (status) => status != null && status < 400,
      ),
    );
    final resolved = response.realUri.toString();
    return resolved.isEmpty ? null : resolved;
  }

  LiveRoom liveRoomFromSearch(LiveSearchItem item) => LiveRoom(
    roomId: item.roomId,
    uid: 0,
    title: item.title,
    coverUrl: item.coverUrl,
    ownerName: item.ownerName,
    ownerFace: item.ownerFace,
    areaName: item.areaName,
    areaId: 0,
    parentAreaId: 0,
    online: item.online,
    live: true,
  );
}
