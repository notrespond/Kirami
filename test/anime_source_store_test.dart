import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bilipure/features/anime/engine/anime_http_client.dart';
import 'package:bilipure/features/anime/engine/anime_source_store.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const _primaryUrl = 'https://primary.example.com/pilipala/sources.json';
const _fallbackUrl = 'https://fallback.example.com/pilipala/sources.json';
const _etag = '"sources-v1"';

String _payload(String id, String name) => jsonEncode({
  'schemaVersion': 1,
  'updatedAt': '2026-11-24 12:00:00',
  'count': 1,
  'sources': [
    {
      'id': id,
      'name': name,
      'type': 'maccms_json',
      'apiUrl': 'https://api.example.com/api.php/provide/vod/',
      'latencyMs': 120,
      'status': 'ok',
    },
  ],
});

Map<String, dynamic> _localSourceJson() => {
  'id': 'local-html',
  'name': '本地 HTML 源',
  'type': 'html_css',
  'baseUrl': 'https://anime.example.com',
  'search': {
    'url': '/search?wd={keyword}',
    'method': 'GET',
    'list': '.video-list .item',
    'title': 'a.title@text',
    'detailUrl': 'a.title@href',
  },
  'detail': {'episodeLists': '.play-lists ul', 'episodeItem': 'li a'},
};

class _Adapter implements HttpClientAdapter {
  _Adapter({this.primaryFails = false});

  final bool primaryFails;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final uri = options.uri;
    if (uri.host == 'primary.example.com') {
      if (primaryFails) return ResponseBody.fromString('', 500);
      if (options.headers['If-None-Match'] == _etag) {
        return ResponseBody.fromString(
          '',
          304,
          headers: {
            Headers.contentTypeHeader: ['application/json; charset=utf-8'],
          },
        );
      }
      return _json(_payload('cloud-a', '云端源 A'), etag: _etag);
    }
    if (uri.host == 'fallback.example.com') {
      return _json(_payload('fallback-b', '兜底源 B'), etag: '"fallback-v1"');
    }
    return ResponseBody.fromString('', 404);
  }

  ResponseBody _json(String value, {String? etag}) => ResponseBody.fromString(
    value,
    200,
    headers: {
      Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      if (etag != null) 'ETag': [etag],
    },
  );

  @override
  void close({bool force = false}) {}
}

Future<Directory> _tempDirectory() async {
  final directory = await Directory.systemTemp.createTemp('anime-sources-');
  addTearDown(() => directory.delete(recursive: true));
  return directory;
}

AnimeSourceStore _store(Directory directory, _Adapter adapter) {
  final dio = Dio();
  dio.httpClientAdapter = adapter;
  return AnimeSourceStore(
    directory: directory,
    client: AnimeHttpClient(dio: dio),
  );
}

void main() {
  test(
    'sync stores remote sources and the ETag in cached_remote_sources.json',
    () async {
      final directory = await _tempDirectory();
      final adapter = _Adapter();
      final store = _store(directory, adapter);

      final result = await store.sync(
        primaryUrl: _primaryUrl,
        fallbackUrl: _fallbackUrl,
        current: const AnimeSourceCache(),
      );

      expect(adapter.requests, hasLength(1));
      expect(adapter.requests.single.uri.host, 'primary.example.com');
      expect(
        adapter.requests.single.headers.containsKey('If-None-Match'),
        isFalse,
      );

      expect(result.notModified, isFalse);
      expect(result.fromFallback, isFalse);
      expect(result.sources, hasLength(1));
      expect(result.sources.single.id, 'cloud-a');
      expect(result.sources.single.name, '云端源 A');
      expect(result.sources.single.latencyMs, 120);
      expect(result.etag, _etag);
      expect(result.updatedAt, DateTime.parse('2026-11-24 12:00:00'));

      final cacheFile = File(
        p.join(directory.path, 'cached_remote_sources.json'),
      );
      expect(await cacheFile.exists(), isTrue);

      final cache = await store.loadCache();
      expect(cache.sources, hasLength(1));
      expect(cache.sources.single.id, 'cloud-a');
      // The server-provided latency must survive the cache round-trip.
      expect(cache.sources.single.latencyMs, 120);
      expect(cache.etag, _etag);
      expect(cache.updatedAt, DateTime.parse('2026-11-24 12:00:00'));
      expect(cache.lastCheckedAt, isNotNull);
    },
  );

  test('sync sends If-None-Match and keeps cached sources on 304', () async {
    final directory = await _tempDirectory();
    final adapter = _Adapter();
    final store = _store(directory, adapter);

    await store.sync(
      primaryUrl: _primaryUrl,
      fallbackUrl: _fallbackUrl,
      current: const AnimeSourceCache(),
    );
    final cached = await store.loadCache();
    expect(cached.sources, hasLength(1));

    final staleCheckedAt = DateTime(2000, 1, 1);
    final current = AnimeSourceCache(
      sources: cached.sources,
      etag: cached.etag,
      updatedAt: cached.updatedAt,
      lastCheckedAt: staleCheckedAt,
    );

    final requestsBefore = adapter.requests.length;
    final result = await store.sync(
      primaryUrl: _primaryUrl,
      fallbackUrl: _fallbackUrl,
      current: current,
    );

    expect(adapter.requests.length, requestsBefore + 1);
    expect(adapter.requests.last.headers['If-None-Match'], _etag);
    expect(result.notModified, isTrue);
    expect(result.fromFallback, isFalse);
    expect(result.sources.map((source) => source.id), ['cloud-a']);
    expect(result.etag, _etag);
    expect(result.updatedAt, cached.updatedAt);
    expect(result.checkedAt.isAfter(staleCheckedAt), isTrue);

    final reloaded = await store.loadCache();
    expect(reloaded.sources.map((source) => source.id), ['cloud-a']);
    expect(reloaded.etag, _etag);
    expect(reloaded.updatedAt, cached.updatedAt);
    expect(reloaded.lastCheckedAt, isNotNull);
    expect(reloaded.lastCheckedAt!.isAfter(staleCheckedAt), isTrue);
  });

  test(
    'sync falls back to the secondary url when the primary returns 500',
    () async {
      final directory = await _tempDirectory();
      final adapter = _Adapter(primaryFails: true);
      final store = _store(directory, adapter);

      final result = await store.sync(
        primaryUrl: _primaryUrl,
        fallbackUrl: _fallbackUrl,
        current: const AnimeSourceCache(),
      );

      expect(adapter.requests.map((request) => request.uri.host), [
        'primary.example.com',
        'fallback.example.com',
      ]);
      expect(
        adapter.requests.last.headers.containsKey('If-None-Match'),
        isFalse,
      );
      expect(result.notModified, isFalse);
      expect(result.fromFallback, isTrue);
      expect(result.sources, hasLength(1));
      expect(result.sources.single.id, 'fallback-b');
      expect(result.sources.single.name, '兜底源 B');
      expect(result.etag, '"fallback-v1"');

      final cache = await store.loadCache();
      expect(cache.sources.single.id, 'fallback-b');
      expect(cache.etag, '"fallback-v1"');
    },
  );

  test('local custom sources and disabled ids persist independently', () async {
    final directory = await _tempDirectory();
    final store = AnimeSourceStore(directory: directory);
    final imported = AnimeSourceStore.parseImport(
      jsonEncode(_localSourceJson()),
    );
    expect(imported.single.isLocalCustom, isTrue);

    await store.saveLocalCustom(imported);
    await store.saveDisabledIds({'cloud-a', 'cloud-c'});

    final fresh = AnimeSourceStore(directory: directory);
    final local = await fresh.loadLocalCustom();
    expect(local, hasLength(1));
    expect(local.single.id, 'local-html');
    expect(local.single.name, '本地 HTML 源');
    expect(local.single.isLocalCustom, isTrue);
    expect(local.single.baseUrl, 'https://anime.example.com');
    expect(local.single.search!.list, '.video-list .item');
    expect(local.single.detail!.episodeLists, '.play-lists ul');

    expect(await fresh.loadDisabledIds(), {'cloud-a', 'cloud-c'});

    expect(
      File(p.join(directory.path, 'local_custom_sources.json')).existsSync(),
      isTrue,
    );
    expect(
      File(p.join(directory.path, 'disabled_source_ids.json')).existsSync(),
      isTrue,
    );

    await fresh.saveDisabledIds({'only-one'});
    expect(await store.loadDisabledIds(), {'only-one'});
  });

  test('loadCache tolerates corrupt and non-map cache files', () async {
    final directory = await _tempDirectory();
    final store = AnimeSourceStore(directory: directory);
    final file = File(p.join(directory.path, 'cached_remote_sources.json'));

    await file.writeAsString('{not valid json');
    final corrupt = await store.loadCache();
    expect(corrupt.sources, isEmpty);
    expect(corrupt.etag, isEmpty);
    expect(corrupt.updatedAt, isNull);
    expect(corrupt.lastCheckedAt, isNull);

    await file.writeAsString('42');
    expect((await store.loadCache()).sources, isEmpty);

    await file.writeAsString('');
    expect((await store.loadCache()).sources, isEmpty);
  });
}
