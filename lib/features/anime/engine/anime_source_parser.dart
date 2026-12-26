import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../models/anime_item.dart';
import '../models/anime_source.dart';
import '../models/anime_stream_models.dart';
import '../models/vod_search_scope.dart';
import 'anime_http_client.dart';
import 'anime_playlist_snapshot.dart';
import 'anime_source_health.dart';
import 'anime_ttl_cache.dart';
import 'hls_ad_filter_proxy.dart';
import 'http_stream_resolver.dart';
import 'stream_resolver.dart';
import 'webview_sniff_resolver.dart';

class AnimeSourceParseException implements Exception {
  const AnimeSourceParseException(this.message);

  final String message;

  @override
  String toString() => message;
}

class _InflightStreamResolve {
  _InflightStreamResolve({required this.cancelToken, required this.future});

  final CancelToken cancelToken;
  final Future<AnimeResolvedStream> future;
  int activeCallers = 0;
}

/// Searches and resolves chapters for PiliPala sources.
///
/// `maccms_json` uses the standard MacCMS JSON API; `html_css` uses the small
/// `selector@attr1|attr2` protocol shared with the server's probe script.
class AnimeSourceParser {
  AnimeSourceParser(
    this.client, {
    VideoStreamResolver? resolver,
    this.health,
    AnimeCacheClock? clock,
  }) : resolver = resolver ?? HttpStreamResolver(client),
       _searchCache = AnimeTtlCache<String, List<AnimeSearchHit>>(
         ttl: const Duration(minutes: 3),
         maxEntries: 64,
         clock: clock ?? DateTime.now,
       ),
       _detailCache = AnimeTtlCache<String, AnimeDetail>(
         ttl: const Duration(minutes: 10),
         maxEntries: 32,
         clock: clock ?? DateTime.now,
       ),
       _streamCache = AnimeTtlCache<String, AnimeResolvedStream>(
         // A resolved sniff is reused for 10 minutes; a stale/CDN-expired URL
         // is invalidated by the player's early-failure retry instead of
         // forcing a fresh WebView load on every episode re-entry.
         ttl: const Duration(minutes: 10),
         maxEntries: 32,
         clock: clock ?? DateTime.now,
       ),
       playlistCache = AnimePlaylistSnapshotCache(clock: clock);

  final AnimeHttpClient client;
  final VideoStreamResolver resolver;
  final AnimeSourceHealthSink? health;

  final AnimeTtlCache<String, List<AnimeSearchHit>> _searchCache;
  final AnimeTtlCache<String, AnimeDetail> _detailCache;
  final AnimeTtlCache<String, AnimeResolvedStream> _streamCache;
  final Map<String, _InflightStreamResolve> _streamInflight = {};
  final AnimePlaylistSnapshotCache playlistCache;

  @visibleForTesting
  int get debugSearchCacheLength => _searchCache.length;

  @visibleForTesting
  int get debugDetailCacheLength => _detailCache.length;

  @visibleForTesting
  int get debugStreamCacheLength => _streamCache.length;

  @visibleForTesting
  int get debugStreamInflightLength => _streamInflight.length;

  Future<List<AnimeSearchHit>> search(
    AnimeSource source,
    String keyword, {
    CancelToken? cancelToken,
    VodSearchScope? scope,
  }) async {
    if (scope != null && vodEffectiveKeywordLength(keyword) < 2) {
      return const [];
    }
    final key = _searchKey(source, keyword, scope: scope);
    final cached = _searchCache.get(key);
    if (cached != null) return cached;
    try {
      final result = await _searchUncached(
        source,
        keyword,
        cancelToken: cancelToken,
        scope: scope,
      );
      if (!(cancelToken?.isCancelled ?? false)) {
        _searchCache.put(key, List<AnimeSearchHit>.unmodifiable(result));
        health?.recordSuccess(source.id);
      }
      return result;
    } catch (_) {
      if (!(cancelToken?.isCancelled ?? false)) {
        health?.recordFailure(source.id);
      }
      rethrow;
    }
  }

  Future<List<AnimeSearchHit>> _searchUncached(
    AnimeSource source,
    String keyword, {
    CancelToken? cancelToken,
    VodSearchScope? scope,
  }) async {
    try {
      return source.isMaccms
          ? await _searchMaccms(
              source,
              keyword,
              cancelToken: cancelToken,
              scope: scope,
            )
          : await _searchHtml(
              source,
              keyword,
              cancelToken: cancelToken,
              scope: scope,
            );
    } on AnimeSourceParseException {
      rethrow;
    } on AnimeHttpException catch (error) {
      throw AnimeSourceParseException('${source.name}：${error.message}');
    } on FormatException catch (error) {
      throw AnimeSourceParseException('${source.name}：${error.message}');
    }
  }

  Future<AnimeDetail> detail(
    AnimeSource source,
    AnimeSearchHit hit, {
    CancelToken? cancelToken,
  }) async {
    final key = _detailKey(source, hit);
    final cached = _detailCache.get(key);
    if (cached != null) return cached;
    try {
      final detail = await _detailUncached(
        source,
        hit,
        cancelToken: cancelToken,
      );
      if (!(cancelToken?.isCancelled ?? false)) {
        _detailCache.put(key, detail);
        health?.recordSuccess(source.id);
      }
      return detail;
    } catch (_) {
      if (!(cancelToken?.isCancelled ?? false)) {
        health?.recordFailure(source.id);
      }
      rethrow;
    }
  }

  Future<AnimeDetail> _detailUncached(
    AnimeSource source,
    AnimeSearchHit hit, {
    CancelToken? cancelToken,
  }) async {
    try {
      return source.isMaccms
          ? await _detailMaccms(source, hit, cancelToken: cancelToken)
          : await _detailHtml(source, hit, cancelToken: cancelToken);
    } on AnimeSourceParseException {
      rethrow;
    } on AnimeHttpException catch (error) {
      throw AnimeSourceParseException('${source.name}：${error.message}');
    } on FormatException catch (error) {
      throw AnimeSourceParseException('${source.name}：${error.message}');
    }
  }

  /// Resolves an episode to a playable URL, sharing in-flight work between the
  /// next-episode prefetcher and the actual play action.
  ///
  /// The shared request is deliberately not cancelled by one caller: another
  /// caller may have joined the same resolution. Each caller can still stop
  /// waiting on its own [cancelToken]; the shared request stays bounded by the
  /// resolver's 8s timeout + one retry and its result is cached for the next
  /// action.
  Future<AnimeResolvedStream> resolveStream(
    AnimeSource source,
    AnimeEpisode episode, {
    CancelToken? cancelToken,
  }) {
    if (cancelToken?.isCancelled ?? false) {
      return Future<AnimeResolvedStream>.error(
        const AnimeStreamException('请求已取消'),
      );
    }
    final key = _streamKey(source, episode);
    final cached = _streamCache.get(key);
    if (cached != null) {
      return Future<AnimeResolvedStream>.value(cached);
    }
    var entry = _streamInflight[key];
    if (entry == null) {
      final sharedCancel = CancelToken();
      late final _InflightStreamResolve created;
      final future = _resolveStreamUncached(
        source,
        episode,
        key: key,
        cancelToken: sharedCancel,
      ).whenComplete(() {
        if (identical(_streamInflight[key], created)) {
          _streamInflight.remove(key);
        }
      });
      created = _InflightStreamResolve(
        cancelToken: sharedCancel,
        future: future,
      );
      _streamInflight[key] = created;
      entry = created;
    }
    return _joinInflight(key, entry, cancelToken);
  }

  /// Joins an in-flight resolve with caller ref-counting.
  ///
  /// Cancelling one [cancelToken] fails only that caller when another caller
  /// (for instance a prefetcher or uncancelled request) is still waiting; once
  /// all callers cancel, the shared resolve's [CancelToken] is cancelled too.
  Future<AnimeResolvedStream> _joinInflight(
    String key,
    _InflightStreamResolve entry,
    CancelToken? cancelToken,
  ) {
    entry.activeCallers++;
    if (cancelToken == null) return entry.future;
    final completer = Completer<AnimeResolvedStream>();
    void onCallerCancel() {
      if (completer.isCompleted) return;
      completer.completeError(const AnimeStreamException('请求已取消'));
      entry.activeCallers--;
      if (entry.activeCallers <= 0 && !entry.cancelToken.isCancelled) {
        entry.cancelToken.cancel('all_callers_cancelled');
        if (identical(_streamInflight[key], entry)) {
          _streamInflight.remove(key);
        }
      }
    }

    if (cancelToken.isCancelled) {
      onCallerCancel();
      return completer.future;
    }
    cancelToken.whenCancel.then((_) => onCallerCancel());
    entry.future.then(
      (value) {
        if (!completer.isCompleted) {
          entry.activeCallers--;
          completer.complete(value);
        }
      },
      onError: (Object error, StackTrace stack) {
        if (!completer.isCompleted) {
          entry.activeCallers--;
          completer.completeError(error, stack);
        }
      },
    );
    return completer.future;
  }

  Future<AnimeResolvedStream> _resolveStreamUncached(
    AnimeSource source,
    AnimeEpisode episode, {
    required String key,
    required CancelToken cancelToken,
  }) async {
    debugPrint(
      '[anime-resolve] source=${source.name} start episode=${episode.url}',
    );
    try {
      final stream = await resolver.resolve(
        episode.url,
        source,
        cancelToken: cancelToken,
      );
      if (!cancelToken.isCancelled) {
        _streamCache.put(key, stream);
        health?.recordSuccess(source.id);
        debugPrint(
          '[anime-resolve] source=${source.name} resolved '
          'kind=${stream.kind.name} url=${stream.url}',
        );
      }
      return stream;
    } catch (error) {
      if (!cancelToken.isCancelled) {
        health?.recordFailure(source.id);
        debugPrint(
          '[anime-resolve] source=${source.name} failed '
          'episode=${episode.url} error=${error.runtimeType}: $error',
        );
      }
      rethrow;
    }
  }

  /// Adds a URL to the current sniffer session's temporary blocklist.
  void blockStreamUrl(String url) {
    final current = resolver;
    if (current is TieredStreamResolver) current.blockUrl(url);
  }

  /// Warms the episode resolver and, for HLS, fetches/validates the master +
  /// highest-bandwidth variant playlist. It never downloads media segments.
  Future<AnimeResolvedStream> prefetchStream(
    AnimeSource source,
    AnimeEpisode episode, {
    CancelToken? cancelToken,
  }) async {
    final stream = await resolveStream(
      source,
      episode,
      cancelToken: cancelToken,
    );
    if (cancelToken?.isCancelled ?? false) return stream;
    if (stream.kind == AnimeStreamKind.hls) {
      try {
        final snapshot = await AnimePlaylistPrefetcher.fetch(
          stream: stream,
          client: client,
          cancelToken: cancelToken,
          verifySsl: source.verifySsl,
        );
        if (snapshot != null && !(cancelToken?.isCancelled ?? false)) {
          playlistCache.put(snapshot);
          debugPrint(
            '[anime] playlist prefetched ${stream.url} '
            '(${snapshot.byteLength} chars)',
          );
        }
      } catch (error) {
        debugPrint('[anime] playlist prefetch failed: $error');
      }
    }
    return stream;
  }

  AnimePlaylistSnapshot? playlistSnapshotFor(AnimeResolvedStream stream) =>
      playlistCache.get(stream.url);

  void invalidateStream(AnimeSource source, AnimeEpisode episode) {
    final key = _streamKey(source, episode);
    final removed = _streamCache.remove(key);
    if (removed != null) playlistCache.remove(removed.url);
    _streamInflight.remove(key);
  }

  void invalidateDetail(AnimeSource source, AnimeSearchHit hit) {
    _detailCache.remove(_detailKey(source, hit));
  }

  /// Drops all cached results for a source when it is disabled, removed or
  /// replaced by a local import.
  void clearSource(String sourceId) {
    final prefix = '$sourceId|';
    _searchCache.removeWhere((key, _) => key.startsWith(prefix));
    _detailCache.removeWhere((key, _) => key.startsWith(prefix));
    _streamCache.removeWhere((key, _) => key.startsWith(prefix));
    _streamInflight.removeWhere((key, _) => key.startsWith(prefix));
  }

  String _searchKey(
    AnimeSource source,
    String keyword, {
    VodSearchScope? scope,
  }) {
    final endpoint = source.isMaccms ? source.apiUrl : source.baseUrl;
    final scopeKey = scope == null ? '' : '|${scope.name}';
    return '${source.id}|$endpoint|${keyword.trim()}$scopeKey';
  }

  String _detailKey(AnimeSource source, AnimeSearchHit hit) {
    final vodId = hit.vodId.isNotEmpty
        ? hit.vodId
        : Uri.tryParse(hit.detailUrl)?.queryParameters['ids'] ?? '';
    return '${source.id}|${hit.detailUrl}|$vodId';
  }

  String _streamKey(AnimeSource source, AnimeEpisode episode) =>
      '${source.id}|${episode.url}';

  // ---------------------------------------------------------------------------
  // maccms_json
  // ---------------------------------------------------------------------------

  Future<List<AnimeSearchHit>> _searchMaccms(
    AnimeSource source,
    String keyword, {
    CancelToken? cancelToken,
    VodSearchScope? scope,
  }) async {
    final uri = _withQuery(source.apiUrl, {'ac': 'detail', 'wd': keyword});
    final response = await client.get(
      uri.toString(),
      headers: _headers(source, referer: source.apiUrl),
      cancelToken: cancelToken,
      timeout: const Duration(seconds: 12),
      verifySsl: source.verifySsl,
    );
    final json = jsonDecode(response.text);
    final list = json is Map ? json['list'] : null;
    if (list is! List) {
      throw const AnimeSourceParseException('接口返回中没有 list 字段');
    }
    final hits = <AnimeSearchHit>[];
    for (final item in list) {
      if (item is! Map) continue;
      final name = _text(item['vod_name']);
      if (name.isEmpty) continue;
      if (scope != null) {
        final category = [
          _text(item['type_name']),
          _text(item['vod_class']),
        ].where((value) => value.isNotEmpty).join(',');
        if (!vodCategoryMatchesScope(category, scope)) continue;
        if (!isVodRelevant(name: name, keyword: keyword)) continue;
      }
      hits.add(_maccmsHit(source, Map<String, dynamic>.from(item)));
      if (hits.length >= 80) break;
    }
    return hits;
  }

  AnimeSearchHit _maccmsHit(
    AnimeSource source,
    Map<String, dynamic> item, {
    AnimeSearchHit? fallback,
  }) {
    final name = _text(item['vod_name']);
    final vodId = _text(item['vod_id']);
    final cover = _text(item['vod_pic']);
    final remarks = _text(item['vod_remarks']);
    final detailUrl = vodId.isEmpty
        ? (fallback?.detailUrl ?? source.apiUrl)
        : _withQuery(source.apiUrl, {'ac': 'detail', 'ids': vodId}).toString();
    final score = double.tryParse(_text(item['vod_score']));
    final tags = _maccmsTags(_text(item['vod_class']));
    final summary = _cleanMaccmsHtml(_text(item['vod_content']));
    return AnimeSearchHit(
      sourceId: source.id,
      sourceName: source.name,
      title: name.isEmpty ? (fallback?.title ?? '') : name,
      detailUrl: detailUrl,
      coverUrl: cover.isEmpty ? (fallback?.coverUrl ?? '') : cover,
      latestEpisode: remarks.isEmpty ? fallback?.latestEpisode : remarks,
      vodId: vodId.isEmpty ? (fallback?.vodId ?? '') : vodId,
      playFrom: _text(item['vod_play_from']).isEmpty
          ? (fallback?.playFrom ?? '')
          : _text(item['vod_play_from']),
      playUrl: _text(item['vod_play_url']).isEmpty
          ? (fallback?.playUrl ?? '')
          : _text(item['vod_play_url']),
      summary: summary.isEmpty ? (fallback?.summary ?? '') : summary,
      score: score != null && score > 0 ? score : fallback?.score,
      tags: tags.isEmpty ? (fallback?.tags ?? const []) : tags,
      actors: _text(item['vod_actor']).isEmpty
          ? (fallback?.actors ?? '')
          : _text(item['vod_actor']),
      director: _text(item['vod_director']).isEmpty
          ? (fallback?.director ?? '')
          : _text(item['vod_director']),
      year: _text(item['vod_year']).isEmpty
          ? (fallback?.year ?? '')
          : _text(item['vod_year']),
    );
  }

  /// Fetches the full MacCMS detail and merges its metadata into [hit].
  /// Failures return the original hit; the detail page then hides missing
  /// sections instead of failing the whole page.
  Future<AnimeSearchHit> enrichHit(
    AnimeSource source,
    AnimeSearchHit hit, {
    CancelToken? cancelToken,
  }) async {
    if (!source.isMaccms) return hit;
    final vodId = hit.vodId.isNotEmpty
        ? hit.vodId
        : Uri.tryParse(hit.detailUrl)?.queryParameters['ids'] ?? '';
    if (vodId.isEmpty) return hit;
    try {
      final response = await client.get(
        _withQuery(source.apiUrl, {'ac': 'detail', 'ids': vodId}).toString(),
        headers: _headers(source, referer: source.apiUrl),
        cancelToken: cancelToken,
        timeout: const Duration(seconds: 5),
        verifySsl: source.verifySsl,
      );
      final item = _firstMaccmsItem(response.text);
      return _maccmsHit(source, item, fallback: hit);
    } catch (_) {
      return hit;
    }
  }

  Future<AnimeDetail> _detailMaccms(
    AnimeSource source,
    AnimeSearchHit hit, {
    CancelToken? cancelToken,
  }) async {
    var playFrom = hit.playFrom;
    var playUrl = hit.playUrl;
    var routes = _parseMaccmsRoutes(source, playFrom, playUrl);
    if (routes.isEmpty) {
      final vodId = hit.vodId.isNotEmpty
          ? hit.vodId
          : Uri.tryParse(hit.detailUrl)?.queryParameters['ids'] ?? '';
      if (vodId.isEmpty) {
        throw const AnimeSourceParseException('搜索结果没有可用的剧集数据');
      }
      final response = await client.get(
        _withQuery(source.apiUrl, {'ac': 'detail', 'ids': vodId}).toString(),
        headers: _headers(source, referer: source.apiUrl),
        cancelToken: cancelToken,
        timeout: const Duration(seconds: 8),
        retries: 1,
        verifySsl: source.verifySsl,
      );
      final item = _firstMaccmsItem(response.text);
      playFrom = _text(item['vod_play_from']);
      playUrl = _text(item['vod_play_url']);
      routes = _parseMaccmsRoutes(source, playFrom, playUrl);
    }
    if (routes.isEmpty) {
      throw const AnimeSourceParseException('未解析到剧集，接口数据可能已失效');
    }
    return AnimeDetail(
      title: hit.title,
      detailUrl: hit.detailUrl,
      routes: routes,
      coverUrl: hit.coverUrl,
    );
  }

  Map<String, dynamic> _firstMaccmsItem(String raw) {
    final json = jsonDecode(raw);
    final list = json is Map ? json['list'] : null;
    if (list is! List || list.isEmpty || list.first is! Map) {
      throw const AnimeSourceParseException('接口返回中没有剧集数据');
    }
    return Map<String, dynamic>.from(list.first as Map);
  }

  List<AnimeRoute> _parseMaccmsRoutes(
    AnimeSource source,
    String playFrom,
    String playUrl,
  ) {
    if (playUrl.trim().isEmpty) return const [];
    final roadNames = playFrom.split(r'$$$');
    final roadSegments = playUrl.split(r'$$$');
    final routes = <AnimeRoute>[];
    var globalIndex = 0;
    for (var roadIndex = 0; roadIndex < roadSegments.length; roadIndex++) {
      final episodes = <AnimeEpisode>[];
      final seen = <String>{};
      for (final segment in roadSegments[roadIndex].split('#')) {
        final trimmed = segment.trim();
        if (trimmed.isEmpty) continue;
        final separator = trimmed.indexOf(r'$');
        var title = separator >= 0
            ? trimmed.substring(0, separator).trim()
            : '';
        var pageUrl = separator >= 0
            ? trimmed.substring(separator + 1).trim()
            : trimmed;
        if (pageUrl.isEmpty) continue;
        final resolved = _absoluteHttp(source.apiUrl, pageUrl);
        if (resolved == null) continue;
        if (!seen.add(resolved)) continue;
        if (title.isEmpty) title = '第 ${episodes.length + 1} 集';
        episodes.add(
          AnimeEpisode(title: title, url: resolved, index: globalIndex++),
        );
      }
      if (episodes.isEmpty) continue;
      var name = roadIndex < roadNames.length
          ? roadNames[roadIndex].trim()
          : '';
      name = name.replaceAll(RegExp(r'\s+'), ' ');
      if (name.isEmpty || name.length > 24) {
        name = '线路 ${roadIndex + 1}';
      }
      routes.add(AnimeRoute(name: name, episodes: episodes));
    }
    // Lines that expose a direct .m3u8/.mp4 URL start playing fastest.
    final indexed = routes.asMap().entries.toList()
      ..sort((a, b) {
        final priorityA = _routeHasDirectLink(a.value) ? 0 : 1;
        final priorityB = _routeHasDirectLink(b.value) ? 0 : 1;
        if (priorityA != priorityB) return priorityA.compareTo(priorityB);
        return a.key.compareTo(b.key);
      });
    return [for (final entry in indexed) entry.value];
  }

  bool _routeHasDirectLink(AnimeRoute route) =>
      route.episodes.any((episode) => isDirectMediaUrl(episode.url));

  // ---------------------------------------------------------------------------
  // html_css
  // ---------------------------------------------------------------------------

  Future<List<AnimeSearchHit>> _searchHtml(
    AnimeSource source,
    String keyword, {
    CancelToken? cancelToken,
    VodSearchScope? scope,
  }) async {
    final search = source.search!;
    final filled = search.url.replaceAll(
      '{keyword}',
      Uri.encodeComponent(keyword),
    );
    final resolvedSearch = _absoluteHttp(source.baseUrl, filled);
    if (resolvedSearch == null) {
      throw const AnimeSourceParseException('搜索地址必须是 http/https 地址');
    }
    final uri = Uri.parse(resolvedSearch);
    final headers = _headers(source, referer: source.baseUrl);
    final AnimeHttpResponse response;
    if (search.method == 'POST') {
      final data = <String, Object?>{
        for (final entry in search.postBody.entries)
          entry.key: entry.value.replaceAll('{keyword}', keyword),
      };
      if (data.isEmpty) data['wd'] = keyword;
      response = await client.postForm(
        uri.toString(),
        data: data,
        headers: headers,
        cancelToken: cancelToken,
        timeout: const Duration(seconds: 12),
        verifySsl: source.verifySsl,
      );
    } else {
      response = await client.get(
        uri.toString(),
        headers: headers,
        cancelToken: cancelToken,
        timeout: const Duration(seconds: 12),
        verifySsl: source.verifySsl,
      );
    }
    final document = html_parser.parse(response.text);
    final nodes = document.querySelectorAll(search.list);
    final hits = <AnimeSearchHit>[];
    for (final node in nodes) {
      final title = extractCssField(node, search.title);
      if (title.isEmpty) continue;
      if (scope != null && !isVodRelevant(name: title, keyword: keyword)) {
        continue;
      }
      final rawLink = extractCssField(node, search.detailUrl);
      final detailUrl = _absoluteHttp(source.baseUrl, rawLink);
      if (detailUrl == null) continue;
      final cover = search.cover.isEmpty
          ? ''
          : _searchCover(
              node,
              (value) => _absoluteHttp(source.baseUrl, value) ?? '',
              search.cover,
            );
      hits.add(
        AnimeSearchHit(
          sourceId: source.id,
          sourceName: source.name,
          title: title,
          detailUrl: detailUrl,
          coverUrl: cover,
        ),
      );
      if (hits.length >= 80) break;
    }
    return hits;
  }

  Future<AnimeDetail> _detailHtml(
    AnimeSource source,
    AnimeSearchHit hit, {
    CancelToken? cancelToken,
  }) async {
    final config = source.detail!;
    final response = await client.get(
      hit.detailUrl,
      headers: _headers(source, referer: hit.detailUrl),
      cancelToken: cancelToken,
      timeout: const Duration(seconds: 8),
      retries: 1,
      verifySsl: source.verifySsl,
    );
    final document = html_parser.parse(response.text);
    final roadSelector = _selectorPart(config.roadTabs);
    final roadTabs = roadSelector.isEmpty
        ? const <dom.Element>[]
        : document.querySelectorAll(roadSelector).toList();
    // Some rules point at a wrapper that contains every line list, or match
    // both the wrapper and its children. Keep only the innermost matches so
    // one line's items can never bleed into another line.
    final matchedLists = document
        .querySelectorAll(config.episodeLists)
        .toList();
    final lists = _leafListContainers(matchedLists);
    if (lists.isEmpty) {
      throw const AnimeSourceParseException('未找到剧集列表，页面结构可能已变化');
    }
    final routes = <AnimeRoute>[];
    final routeSignatures = <String>{};
    var globalIndex = 0;
    var routeNumber = 0;
    for (final list in lists) {
      final episodes = <AnimeEpisode>[];
      final seen = <String>{};
      // Query strictly inside this line's container; never the whole document.
      for (final node in list.querySelectorAll(config.episodeItem)) {
        final rawUrl = extractCssField(node, config.episodeUrl);
        final url = _absoluteHttp(source.baseUrl, rawUrl);
        if (url == null || !seen.add(url)) continue;
        final title = extractCssField(node, config.episodeTitle);
        episodes.add(
          AnimeEpisode(
            title: title.isEmpty ? '第 ${episodes.length + 1} 集' : title,
            url: url,
            index: globalIndex++,
          ),
        );
      }
      if (episodes.isEmpty) continue;
      // Dirty rules sometimes concatenate several lines into one container.
      // Split whenever the episode number falls back from >1 to 1.
      for (final segment in _splitEpisodeSegments(episodes)) {
        if (segment.isEmpty) continue;
        // Mirrored line lists can expose the exact same URL sequence; keep the
        // first one instead of rendering two identical lines.
        final signature = segment.map((episode) => episode.url).join('\u0000');
        if (!routeSignatures.add(signature)) continue;
        var name = routeNumber < roadTabs.length
            ? _nodeText(roadTabs[routeNumber])
            : '';
        name = name.replaceAll(RegExp(r'\s+'), ' ');
        if (name.isEmpty || name.length > 24) {
          name = '线路 ${routeNumber + 1}';
        }
        final baseName = name;
        var unique = baseName;
        var suffix = 2;
        while (routes.any((route) => route.name == unique)) {
          unique = '$baseName ($suffix)';
          suffix++;
        }
        routes.add(AnimeRoute(name: unique, episodes: segment));
        routeNumber++;
      }
    }
    if (routes.isEmpty) {
      throw const AnimeSourceParseException('未解析到剧集，CSS 选择器可能已失效');
    }
    return AnimeDetail(
      title: hit.title,
      detailUrl: hit.detailUrl,
      routes: routes,
      coverUrl: hit.coverUrl,
    );
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  Map<String, String> _headers(AnimeSource source, {required String referer}) {
    final headers = Map<String, String>.from(source.headers);
    final hasReferer = headers.keys.any(
      (key) => key.toLowerCase() == 'referer',
    );
    if (!hasReferer && referer.isNotEmpty) headers['Referer'] = referer;
    return headers;
  }

  Uri _withQuery(String url, Map<String, String> extra) {
    final uri = Uri.parse(url);
    return uri.replace(queryParameters: {...uri.queryParameters, ...extra});
  }

  String? _absoluteHttp(String baseUrl, String raw) {
    if (raw.trim().isEmpty) return null;
    final base = Uri.tryParse(baseUrl);
    if (base == null) return null;
    return resolveHttpUrl(base, raw);
  }

  /// Keeps only containers that do not wrap another matched container.
  static List<dom.Element> _leafListContainers(List<dom.Element> elements) {
    final unique = <dom.Element>[];
    for (final element in elements) {
      if (!unique.any((existing) => identical(existing, element))) {
        unique.add(element);
      }
    }
    return [
      for (final element in unique)
        if (!unique.any(
          (other) => !identical(other, element) && _isAncestor(element, other),
        ))
          element,
    ];
  }

  static bool _isAncestor(dom.Element ancestor, dom.Element node) {
    dom.Node? current = node.parent;
    while (current != null) {
      if (identical(current, ancestor)) return true;
      current = current.parent;
    }
    return false;
  }

  /// Splits a dirty merged list at every point where the parsed episode number
  /// drops back to 1 after a higher number (1..8, 1..8, ...).
  static List<List<AnimeEpisode>> _splitEpisodeSegments(
    List<AnimeEpisode> episodes,
  ) {
    final segments = <List<AnimeEpisode>>[];
    var current = <AnimeEpisode>[];
    int? previous;
    for (final episode in episodes) {
      final number = _episodeNumber(episode.title);
      if (number == 1 && previous != null && previous > 1) {
        if (current.isNotEmpty) segments.add(current);
        current = <AnimeEpisode>[];
      }
      current.add(episode);
      if (number != null) previous = number;
    }
    if (current.isNotEmpty) segments.add(current);
    return segments;
  }

  static int? _episodeNumber(String title) {
    if (title.trim().isEmpty) return null;
    const patterns = [
      r'第\s*(\d{1,4})\s*[集话話期]',
      r'(?:EP|E|Episode)\s*\.?\s*(\d{1,4})',
      r'^\s*(\d{1,4})\s*$',
      r'(\d{1,4})',
    ];
    for (final pattern in patterns) {
      final match = RegExp(pattern, caseSensitive: false).firstMatch(title);
      if (match == null) continue;
      final value = int.tryParse(match.group(1) ?? '');
      if (value != null) return value;
    }
    return null;
  }

  static String _text(Object? value) => value?.toString().trim() ?? '';
}

/// Finds a search-result cover even when the configured list node is only the
/// title and the lazy-loaded image lives on an ancestor/sibling element.
String _searchCover(
  dom.Element node,
  String Function(String value) resolve,
  String expression,
) {
  dom.Element? current = node;
  for (var depth = 0; depth < 5 && current != null; depth++) {
    final direct = extractCssField(current, expression);
    if (_isUsableCover(direct)) return resolve(direct.trim());
    for (final element in [
      current.querySelector('[data-original]'),
      current.querySelector('[data-src]'),
      current.querySelector('[data-lazy-src]'),
      current,
    ]) {
      if (element == null) continue;
      for (final attribute in const [
        'data-original',
        'data-src',
        'data-lazy-src',
      ]) {
        final value = (element.attributes[attribute] ?? '').trim();
        if (_isUsableCover(value)) return resolve(value.trim());
      }
    }
    final image = current.querySelector('img');
    for (final attribute in const [
      'data-original',
      'data-src',
      'data-lazy-src',
      'src',
    ]) {
      final value = (image?.attributes[attribute] ?? '').trim();
      if (_isUsableCover(value)) return resolve(value.trim());
    }
    current = current.parent;
  }
  return '';
}

bool _isUsableCover(String value) {
  if (value.isEmpty || value.startsWith('data:')) return false;
  final lower = value.toLowerCase();
  return !RegExp(
    r'(?:load|loading|lazy|placeholder|errorpic|blank|spacer|default)'
    r'\.(?:gif|png|jpe?g|svg)',
  ).hasMatch(lower);
}

/// Extracts a value using the shared `selector@attr1|attr2` syntax.
///
/// - `a.title@text` reads the trimmed text of the matched element.
/// - `img@data-original|src` tries attributes in order.
/// - `@href` without a selector operates on the current node.
/// - An expression without `@` is treated as a selector plus `@text`.
String extractCssField(dom.Element node, String expression) {
  final expr = expression.trim();
  if (expr.isEmpty) return '';
  final at = expr.indexOf('@');
  final selector = at < 0 ? expr : expr.substring(0, at).trim();
  final attributes = at < 0 ? 'text' : expr.substring(at + 1).trim();
  final target = selector.isEmpty ? node : node.querySelector(selector);
  if (target == null) return '';
  for (final attribute in attributes.split('|')) {
    final name = attribute.trim();
    if (name.isEmpty) continue;
    final value = name == 'text'
        ? _nodeText(target)
        : (target.attributes[name] ?? '').trim();
    if (value.isNotEmpty) return value;
  }
  return '';
}

String _nodeText(dom.Element element) =>
    element.text.replaceAll(RegExp(r'\s+'), ' ').trim();

/// Strips an optional `@text` style suffix before using a value as a CSS
/// selector (for example `roadTabs`).
String _selectorPart(String expression) {
  final expr = expression.trim();
  final at = expr.indexOf('@');
  return at < 0 ? expr : expr.substring(0, at).trim();
}

String _cleanMaccmsHtml(String value) {
  var text = value.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
  text = text.replaceAll(RegExp(r'<[^>]*>'), ' ');
  text = text
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'");
  return text
      .split('\n')
      .map((line) => line.replaceAll(RegExp(r'[ \t]+'), ' ').trim())
      .where((line) => line.isNotEmpty)
      .join('\n');
}

List<String> _maccmsTags(String value) => value
    .split(RegExp(r'[,，、/|]+'))
    .map((tag) => tag.trim())
    .where((tag) => tag.isNotEmpty)
    .toSet()
    .toList();

String cleanAnimeTitle(String title) {
  var value = title.trim();
  value = value.replaceAll(RegExp(r'【[^】]*】'), '');
  value = value.replaceAll(RegExp(r'\[[^\]]*\]'), '');
  value = value.replaceAll(
    RegExp(r'\s*[（(][^（）()]*(?:港澳台|中配|粤语|日语|国语|仅限|地區|地区)[^（）()]*[）)]'),
    '',
  );
  value = value.replaceAll(
    RegExp(r'\s*4K\s*(?:修复|重制|版)?', caseSensitive: false),
    '',
  );
  value = value.replaceAll(RegExp(r'\s*(?:粤语|中配|国语)\s*$'), '');
  value = value.replaceAll(RegExp(r'\s*第[一二三四五六七八九十0-9]+季\s*$'), '');
  value = value.replaceAll(
    RegExp(r'\s*Season\s*\d+\s*$', caseSensitive: false),
    '',
  );
  return value.trim();
}
