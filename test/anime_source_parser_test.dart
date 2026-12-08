import 'dart:typed_data';

import 'package:bilipure/features/anime/engine/anime_http_client.dart';
import 'package:bilipure/features/anime/engine/anime_source_parser.dart';
import 'package:bilipure/features/anime/models/anime_item.dart';
import 'package:bilipure/features/anime/models/anime_source.dart';
import 'package:bilipure/features/anime/models/anime_stream_models.dart';
import 'package:dio/dio.dart';
import 'package:enough_convert/enough_convert.dart';
import 'package:flutter_test/flutter_test.dart';

const _maccmsSearchJson = r'''
{
  "code": 1,
  "list": [
    {
      "vod_id": 101,
      "vod_name": "番剧一",
      "vod_pic": "https://img.example.com/1.jpg",
      "vod_remarks": "更新至第 2 集",
      "vod_play_from": "线路一$$$直链线",
      "vod_play_url": "第1集$https://cdn.example.com/page/1#第2集$https://cdn.example.com/page/2$$$第1集$https://cdn.example.com/direct/1.m3u8?token=a$b#第2集$https://cdn.example.com/direct/2.mp4"
    },
    {
      "vod_id": 202,
      "vod_name": "番剧二",
      "vod_pic": "https://img.example.com/2.jpg",
      "vod_remarks": "全 12 集"
    }
  ]
}
''';

const _maccmsDetailJson = r'''
{
  "code": 1,
  "list": [
    {
      "vod_id": 202,
      "vod_name": "番剧二",
      "vod_play_from": "线路甲$$$线路乙",
      "vod_play_url": "第1集$https://cdn.example.com/202/1.m3u8#第2集$https://cdn.example.com/202/2.m3u8$$$第1集$https://cdn.example.com/202/page/1"
    }
  ]
}
''';

const _searchHtml = r'''
<html><body>
<div class="video-list">
  <div class="item">
    <a class="title" href="/detail/1"><h2>番剧一</h2></a>
    <img class="cover" data-original="/img/1.jpg" src="/img/fallback-1.jpg">
  </div>
  <div class="item">
    <a class="title" href="https://anime.example.com/detail/2"><h2>番剧二</h2></a>
    <img class="cover" src="/img/2.jpg">
  </div>
</div>
</body></html>
''';

const _searchNodeCoverHtml = r'''
<html><body>
<div class="card">
  <a class="thumb" href="/detail/3" data-original="/upload/3.jpg"></a>
  <h3><a class="title" href="/detail/3">番剧三</a></h3>
</div>
<div class="card">
  <div class="cover"><img data-original="/upload/4.jpg" src="/img/load.gif"></div>
  <div class="info"><a class="title" href="/detail/4">番剧四</a></div>
</div>
</body></html>
''';

const _detailHtml = r'''
<html><body>
<div class="play-tabs"><li>线路一</li></div>
<div class="play-lists">
  <ul>
    <li><a href="/play/1">第1集</a></li>
    <li><a href="/play/2">第2集</a></li>
  </ul>
  <ul>
    <li><a href="/play/3">第3集</a></li>
  </ul>
</div>
</body></html>
''';

// A dirty rule points `episodeLists` at the outer wrapper; both lines' items
// are concatenated into one container and their numbering restarts at 1.
const _mergedOuterDetailHtml = r'''
<html><body>
<div class="play-tabs"><li>线路一</li><li>线路二</li></div>
<div class="play-lists">
  <ul>
    <li><a href="/merged/a1">第1集</a></li>
    <li><a href="/merged/a2">第2集</a></li>
    <li><a href="/merged/a3">第3集</a></li>
    <li><a href="/merged/a4">第4集</a></li>
    <li><a href="/merged/a5">第5集</a></li>
    <li><a href="/merged/a6">第6集</a></li>
    <li><a href="/merged/a7">第7集</a></li>
    <li><a href="/merged/a8">第8集</a></li>
  </ul>
  <ul>
    <li><a href="/merged/b1">第1集</a></li>
    <li><a href="/merged/b2">第2集</a></li>
    <li><a href="/merged/b3">第3集</a></li>
    <li><a href="/merged/b4">第4集</a></li>
    <li><a href="/merged/b5">第5集</a></li>
    <li><a href="/merged/b6">第6集</a></li>
    <li><a href="/merged/b7">第7集</a></li>
    <li><a href="/merged/b8">第8集</a></li>
  </ul>
</div>
</body></html>
''';

// The selector matches both the outer wrapper and the two inner line lists.
const _nestedListDetailHtml = r'''
<html><body>
<div class="play-tabs"><li>线路一</li><li>线路二</li></div>
<div class="play-lists">
  <ul class="play-lists">
    <li><a href="/nested/a1">第1集</a></li>
    <li><a href="/nested/a2">第2集</a></li>
    <li><a href="/nested/a3">第3集</a></li>
  </ul>
  <ul class="play-lists">
    <li><a href="/nested/b4">第4集</a></li>
    <li><a href="/nested/b5">第5集</a></li>
    <li><a href="/nested/b6">第6集</a></li>
  </ul>
  <ul class="play-lists">
    <li><a href="/nested/a1">第1集</a></li>
    <li><a href="/nested/a2">第2集</a></li>
    <li><a href="/nested/a3">第3集</a></li>
  </ul>
</div>
</body></html>
''';

// encrypt=2 keeps the media URL as base64 so only the inline player JSON path
// (not the generic URL regex) can resolve it.
const _playerHtml = r'''
<html><body><script>
var player_aaaa={"url":"aHR0cHM6Ly9jZG4uZXhhbXBsZS5jb20vc2hvdy5tM3U4","encrypt":2};
</script></body></html>
''';

Map<String, dynamic> _maccmsSourceJson() => {
  'id': 'maccms-a',
  'name': 'MacCMS 源',
  'type': 'maccms_json',
  'apiUrl': 'https://api.example.com/api.php/provide/vod/',
  'headers': {'Referer': 'https://api.example.com/'},
};

Map<String, dynamic> _htmlSourceJson() => {
  'id': 'html-b',
  'name': 'HTML 源',
  'type': 'html_css',
  'baseUrl': 'https://anime.example.com',
  'headers': {'Referer': 'https://anime.example.com/'},
  'search': {
    'url': '/search?wd={keyword}',
    'method': 'GET',
    'list': '.video-list .item',
    'title': 'a.title@text',
    'detailUrl': 'a.title@href',
    'cover': 'img@data-original|src',
  },
  'detail': {
    'roadTabs': '.play-tabs li@text',
    'episodeLists': '.play-lists ul',
    'episodeItem': 'li a',
    'episodeTitle': '@text',
    'episodeUrl': '@href',
  },
};

Map<String, dynamic> _htmlNodeCoverSourceJson() {
  final json = _htmlSourceJson();
  json['search'] = {
    ...(json['search']! as Map<String, dynamic>),
    'url': '/node-search?wd={keyword}',
    'list': '.card a.title',
    'title': '@text',
    'detailUrl': '@href',
    'cover': 'img@data-original|src',
  };
  return json;
}

AnimeSource _htmlSourceWithLists(String selector) {
  final json = _htmlSourceJson();
  final detail = Map<String, dynamic>.from(json['detail']! as Map);
  detail['episodeLists'] = selector;
  json['detail'] = detail;
  return AnimeSource.fromJson(json);
}

class _Adapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final uri = options.uri;
    if (uri.host == 'api.example.com' && uri.path == '/api.php/provide/vod/') {
      if (uri.queryParameters['ids'] == '202') return _json(_maccmsDetailJson);
      return _json(_maccmsSearchJson);
    }
    if (uri.host == 'anime.example.com') {
      switch (uri.path) {
        case '/search':
          return _text(_searchHtml);
        case '/node-search':
          return _text(_searchNodeCoverHtml);
        case '/detail/1':
          return _text(_detailHtml);
        case '/detail/merged-outer':
          return _text(_mergedOuterDetailHtml);
        case '/detail/nested-list':
          return _text(_nestedListDetailHtml);
        case '/play/1':
        case '/play/2':
        case '/play/3':
          return _text(_playerHtml);
      }
    }
    return ResponseBody.fromString('', 404);
  }

  ResponseBody _text(String value) => ResponseBody.fromString(
    value,
    200,
    headers: {
      Headers.contentTypeHeader: ['text/html; charset=utf-8'],
    },
  );

  ResponseBody _json(String value) => ResponseBody.fromString(
    value,
    200,
    headers: {
      Headers.contentTypeHeader: ['application/json; charset=utf-8'],
    },
  );

  @override
  void close({bool force = false}) {}
}

void main() {
  late Dio dio;
  late _Adapter adapter;
  late AnimeSourceParser parser;

  setUp(() {
    dio = Dio();
    adapter = _Adapter();
    dio.httpClientAdapter = adapter;
    parser = AnimeSourceParser(AnimeHttpClient(dio: dio));
  });

  test(
    'maccms_json searches and reuses cached play data without refetching',
    () async {
      final source = AnimeSource.fromJson(_maccmsSourceJson());

      final hits = await parser.search(source, '番剧');
      expect(hits, hasLength(2));
      expect(adapter.requests, hasLength(1));
      expect(adapter.requests.single.uri.queryParameters['ac'], 'detail');
      expect(adapter.requests.single.uri.queryParameters['wd'], '番剧');
      expect(
        adapter.requests.single.headers['Referer'],
        'https://api.example.com/',
      );

      final hit = hits.first;
      expect(hit.sourceId, 'maccms-a');
      expect(hit.sourceName, 'MacCMS 源');
      expect(hit.title, '番剧一');
      expect(hit.coverUrl, 'https://img.example.com/1.jpg');
      expect(hit.latestEpisode, '更新至第 2 集');
      expect(hit.vodId, '101');
      expect(hit.playFrom, r'线路一$$$直链线');
      expect(hit.playUrl, contains('direct/1.m3u8'));
      expect(hit.detailUrl, contains('ac=detail'));
      expect(hit.detailUrl, contains('ids=101'));

      final cachedRequests = adapter.requests.length;
      final detail = await parser.detail(source, hit);
      expect(adapter.requests.length, cachedRequests);
      expect(
        adapter.requests.where(
          (request) => request.uri.queryParameters['ids'] == '101',
        ),
        isEmpty,
      );

      // Direct .m3u8/.mp4 lines are moved to the front.
      expect(detail.routes.map((route) => route.name), ['直链线', '线路一']);
      final direct = detail.routes.first;
      expect(direct.episodes.map((episode) => episode.title), ['第1集', '第2集']);
      expect(
        direct.episodes.first.url,
        r'https://cdn.example.com/direct/1.m3u8?token=a$b',
      );
      expect(direct.episodes.last.url, 'https://cdn.example.com/direct/2.mp4');
      expect(detail.routes.last.episodes.map((episode) => episode.url), [
        'https://cdn.example.com/page/1',
        'https://cdn.example.com/page/2',
      ]);
    },
  );

  test(
    'maccms_json fetches detail by ids only when search data is missing',
    () async {
      final source = AnimeSource.fromJson(_maccmsSourceJson());
      final hits = await parser.search(source, '番剧');
      final hit = hits.last;
      expect(hit.title, '番剧二');
      expect(hit.vodId, '202');
      expect(hit.playFrom, isEmpty);
      expect(hit.playUrl, isEmpty);

      final requestsBefore = adapter.requests.length;
      final detail = await parser.detail(source, hit);
      expect(adapter.requests.length, requestsBefore + 1);
      final request = adapter.requests.last;
      expect(request.uri.queryParameters['ac'], 'detail');
      expect(request.uri.queryParameters['ids'], '202');

      expect(detail.title, '番剧二');
      expect(detail.routes.map((route) => route.name), ['线路甲', '线路乙']);
      expect(detail.routes.first.episodes.map((episode) => episode.url), [
        'https://cdn.example.com/202/1.m3u8',
        'https://cdn.example.com/202/2.m3u8',
      ]);
      expect(
        detail.routes.last.episodes.single.url,
        'https://cdn.example.com/202/page/1',
      );
    },
  );

  test('html_css searches with CSS selectors, attribute fallback and absolute '
      'links', () async {
    final source = AnimeSource.fromJson(_htmlSourceJson());

    final hits = await parser.search(source, '番剧');
    expect(hits, hasLength(2));
    expect(adapter.requests, hasLength(1));
    expect(adapter.requests.single.uri.path, '/search');
    expect(adapter.requests.single.uri.queryParameters['wd'], '番剧');

    expect(hits.first.sourceId, 'html-b');
    expect(hits.first.sourceName, 'HTML 源');
    expect(hits.first.title, '番剧一');
    expect(hits.first.detailUrl, 'https://anime.example.com/detail/1');
    // `img@data-original|src` prefers data-original and resolves it absolutely.
    expect(hits.first.coverUrl, 'https://anime.example.com/img/1.jpg');

    expect(hits.last.title, '番剧二');
    // Absolute detail links are kept as-is.
    expect(hits.last.detailUrl, 'https://anime.example.com/detail/2');
    // The first attribute is absent, so src is used as the fallback.
    expect(hits.last.coverUrl, 'https://anime.example.com/img/2.jpg');
  });

  test(
    'html_css finds lazy covers on title-only list nodes and ancestors',
    () async {
      final source = AnimeSource.fromJson(_htmlNodeCoverSourceJson());
      final hits = await parser.search(source, '番剧');
      expect(hits, hasLength(2));
      expect(hits.first.title, '番剧三');
      expect(hits.first.coverUrl, 'https://anime.example.com/upload/3.jpg');
      expect(hits.last.title, '番剧四');
      expect(hits.last.coverUrl, 'https://anime.example.com/upload/4.jpg');
    },
  );

  test('html_css parses episodes, fills missing road tabs and extracts player '
      'json', () async {
    final source = AnimeSource.fromJson(_htmlSourceJson());
    final hits = await parser.search(source, '番剧');

    final detail = await parser.detail(source, hits.first);
    expect(adapter.requests.last.uri.path, '/detail/1');
    expect(detail.title, '番剧一');
    expect(detail.detailUrl, 'https://anime.example.com/detail/1');
    expect(detail.routes, hasLength(2));
    // Only one road tab exists, so the second list gets an automatic label.
    expect(detail.routes.map((route) => route.name), ['线路一', '线路 2']);
    expect(detail.routes.first.episodes.map((episode) => episode.title), [
      '第1集',
      '第2集',
    ]);
    expect(detail.routes.first.episodes.map((episode) => episode.url), [
      'https://anime.example.com/play/1',
      'https://anime.example.com/play/2',
    ]);
    expect(detail.routes.last.episodes.single.title, '第3集');
    expect(
      detail.routes.last.episodes.single.url,
      'https://anime.example.com/play/3',
    );

    final requestsBefore = adapter.requests.length;
    final stream = await parser.resolveStream(
      source,
      detail.routes.first.episodes.first,
    );
    expect(adapter.requests.length, requestsBefore + 1);
    expect(adapter.requests.last.uri.path, '/play/1');
    expect(stream.url, 'https://cdn.example.com/show.m3u8');
    expect(stream.kind, AnimeStreamKind.hls);
  });

  test(
    'html_css splits a merged line container at episode-number wrap',
    () async {
      final source = _htmlSourceWithLists('.play-lists');
      const hit = AnimeSearchHit(
        sourceId: 'html-b',
        sourceName: 'HTML 源',
        title: '合并番',
        detailUrl: 'https://anime.example.com/detail/merged-outer',
      );

      final detail = await parser.detail(source, hit);
      expect(detail.routes, hasLength(2));
      expect(detail.routes.map((route) => route.name), ['线路一', '线路二']);
      expect(detail.routes.map((route) => route.episodes.length), [8, 8]);
      expect(
        detail.routes.first.episodes.map((episode) => episode.url),
        [for (var index = 1; index <= 8; index++) '/merged/a$index']
            .map((path) => 'https://anime.example.com$path'),
      );
      expect(
        detail.routes.last.episodes.map((episode) => episode.url),
        [for (var index = 1; index <= 8; index++) '/merged/b$index']
            .map((path) => 'https://anime.example.com$path'),
      );
      expect(detail.routes.last.episodes.map((episode) => episode.title), [
        for (var index = 1; index <= 8; index++) '第$index集',
      ]);
      expect(
        [
          for (final route in detail.routes)
            ...route.episodes.map((e) => e.index),
        ],
        [for (var index = 0; index < 16; index++) index],
      );
    },
  );

  test('html_css keeps only leaf list containers for nested matches', () async {
    final source = _htmlSourceWithLists('.play-lists');
    const hit = AnimeSearchHit(
      sourceId: 'html-b',
      sourceName: 'HTML 源',
      title: '嵌套番',
      detailUrl: 'https://anime.example.com/detail/nested-list',
    );

    final detail = await parser.detail(source, hit);
    expect(detail.routes, hasLength(2));
    expect(detail.routes.map((route) => route.name), ['线路一', '线路二']);
    expect(detail.routes.map((route) => route.episodes.length), [3, 3]);
    expect(detail.routes.first.episodes.map((episode) => episode.url), [
      'https://anime.example.com/nested/a1',
      'https://anime.example.com/nested/a2',
      'https://anime.example.com/nested/a3',
    ]);
    expect(detail.routes.last.episodes.map((episode) => episode.url), [
      'https://anime.example.com/nested/b4',
      'https://anime.example.com/nested/b5',
      'https://anime.example.com/nested/b6',
    ]);
  });

  test(
    'resolveStream short-circuits direct media urls without HTTP requests',
    () async {
      final source = AnimeSource.fromJson(_htmlSourceJson());
      final requestsBefore = adapter.requests.length;

      final stream = await parser.resolveStream(
        source,
        const AnimeEpisode(
          title: '第1集',
          url: 'https://cdn.example.com/show.m3u8?token=1',
          index: 0,
        ),
      );

      expect(adapter.requests.length, requestsBefore);
      expect(adapter.requests, isEmpty);
      expect(stream.url, 'https://cdn.example.com/show.m3u8?token=1');
      expect(stream.kind, AnimeStreamKind.hls);
      expect(stream.headers['Referer'], 'https://anime.example.com/');
    },
  );

  test('cleans PGC suffixes from titles', () {
    expect(cleanAnimeTitle('某番（僅限港澳台地區）第二季'), '某番');
    expect(cleanAnimeTitle('某番 第2季'), '某番');
    expect(cleanAnimeTitle('某番 Season 2'), '某番');
    expect(cleanAnimeTitle('某番（中配）'), '某番');
    expect(cleanAnimeTitle('某番（粤语）'), '某番');
    expect(cleanAnimeTitle('某番【4K修复】'), '某番');
    expect(cleanAnimeTitle('某番 4K修复'), '某番');
  });

  test('decodes GBK responses declared only in HTML meta', () {
    final bytes = const GbkCodec(allowInvalid: true).encode('番剧');
    final decoded = decodeResponseBytes(
      Uint8List.fromList(bytes),
      contentTypeHeader: 'text/html',
      htmlHint: '<meta charset="gbk"><title>番剧</title>',
    );
    expect(decoded, contains('番剧'));
  });
}
