import 'dart:convert';
import 'dart:io';

import 'package:bilipure/features/anime/metadata/anime_metadata_provider.dart';
import 'package:bilipure/features/anime/metadata/bangumi_metadata_provider.dart';
import 'package:bilipure/features/anime/models/anime_item.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late HttpServer server;
  late String base;
  var indexCalls = 0;
  var lastIndexQuery = '';
  var lastSearchBody = '';
  var lastSearchQuery = '';
  var failIndex = false;
  var failSearchPost = false;

  setUp(() async {
    indexCalls = 0;
    lastIndexQuery = '';
    lastSearchBody = '';
    lastSearchQuery = '';
    failIndex = false;
    failSearchPost = false;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}';
    server.listen((request) async {
      final path = request.uri.path;
      final response = request.response;
      if (path == '/calendar') {
        await _json(response, [
          {
            'weekday': {'id': 1, 'cn': '星期一'},
            'items': [
              {
                'id': 12,
                'type': 2,
                'url': 'https://bgm.tv/subject/12',
                'name': 'ちょびっツ',
                'name_cn': '人形电脑天使心',
                'images': {
                  'large': 'https://lain.bgm.tv/pic/cover/l/c2/0a/12.jpg',
                },
                'eps_count': 27,
                'rating': {'score': 8.2},
                'air_date': '2002-04-02',
              },
              {
                'id': 99,
                'type': 1,
                'name': 'Book',
                'name_cn': '书',
                'images': <String, Object?>{},
                'eps': 1,
              },
            ],
          },
          {
            'weekday': {'id': 7, 'cn': '星期日'},
            'items': [
              {
                'id': 13,
                'type': 2,
                'name': 'Only Japanese',
                'name_cn': '',
                'images': {
                  'common': 'https://lain.bgm.tv/pic/cover/c/13.jpg?r=1',
                },
                'eps': 12,
                'rating': {'score': 0},
                'date': '2024-01-07',
              },
            ],
          },
        ]);
      } else if (path == '/v0/subjects') {
        indexCalls++;
        lastIndexQuery = request.uri.query;
        if (failIndex) {
          response.statusCode = HttpStatus.internalServerError;
          await response.close();
          return;
        }
        await _json(response, {
          'total': 45,
          'limit': 20,
          'offset': 20,
          'data': [
            {
              'id': 400602,
              'type': 2,
              'name': '葬送のフリーレン',
              'name_cn': '葬送的芙莉莲',
              'images': {
                'large': 'https://lain.bgm.tv/pic/cover/l/40/06/400602.jpg',
              },
              'eps': 28,
              'rating': {'score': 9.1},
              'date': '2023-09-29',
            },
          ],
        });
      } else if (path == '/v0/search/subjects') {
        lastSearchQuery = request.uri.query;
        lastSearchBody = await utf8.decoder.bind(request).join();
        if (failSearchPost) {
          response.statusCode = HttpStatus.internalServerError;
          await response.close();
          return;
        }
        await _json(response, {
          'total': 1,
          'limit': 20,
          'offset': 0,
          'data': [
            {
              'id': 400602,
              'type': 2,
              'name': '葬送のフリーレン',
              'name_cn': '葬送的芙莉莲',
              'images': {
                'common': 'https://lain.bgm.tv/pic/cover/c/400602.jpg',
              },
              'eps': 28,
              'rating': {'score': 9.1},
              'date': '2023-09-29',
            },
          ],
        });
      } else if (path.startsWith('/search/subject/')) {
        await _json(response, {
          'results': 1,
          'list': [
            {
              'id': 400602,
              'type': 2,
              'name': '葬送のフリーレン',
              'name_cn': '葬送的芙莉莲',
              'image': 'https://lain.bgm.tv/pic/cover/l/40/06/400602.jpg',
              'eps': 28,
              'rating': {'score': 9.1},
              'air_date': '2023-09-29',
            },
          ],
        });
      } else {
        response.statusCode = HttpStatus.notFound;
        await response.close();
      }
    });
  });

  tearDown(() => server.close(force: true));

  BangumiMetadataProvider provider() => BangumiMetadataProvider(
    apiBaseUrl: base,
    imageBaseUrl: 'https://img.example/bgm',
  );

  test('parses the calendar, filters non-anime and rewrites covers', () async {
    final days = await provider().fetchTimeline();
    expect(days.map((day) => day.weekday), [1, 7]);
    expect(days.first.items, hasLength(1));
    final first = days.first.items.single;
    expect(first.title, '人形电脑天使心');
    expect(first.originalTitle, 'ちょびっツ');
    expect(first.coverUrl, 'https://img.example/bgm/pic/cover/l/c2/0a/12.jpg');
    expect(first.badge, '27 话');
    expect(first.score, 8.2);
    expect(first.detailUrl, 'https://bgm.tv/subject/12');
    expect(first.source, AnimeCatalogSource.bangumi);
    final second = days.last.items.single;
    expect(second.title, 'Only Japanese');
    expect(second.originalTitle, isNull);
    // `/c/` is the 400px common variant and is already suitable for cards;
    // only `g|s|m` thumbnails are upgraded.
    expect(second.coverUrl, 'https://img.example/bgm/pic/cover/l/13.jpg?r=1');
  });

  test('parses index pages and reports hasMore from total', () async {
    final page = await provider().fetchIndex(page: 2);
    expect(page.page, 2);
    expect(page.hasMore, isTrue);
    expect(lastIndexQuery, contains('offset=20'));
    expect(lastIndexQuery, contains('type=2'));
    expect(lastIndexQuery, contains('sort=rank'));
    expect(page.items.single.title, '葬送的芙莉莲');
    expect(page.items.single.score, 9.1);
  });

  test('caches index pages between calls', () async {
    final instance = provider();
    await instance.fetchIndex(page: 1);
    await instance.fetchIndex(page: 1);
    expect(indexCalls, 1);
  });

  test('posts a conservative anime search and parses results', () async {
    final items = await provider().searchCatalog('芙莉莲');
    expect(items, hasLength(1));
    expect(items.single.key, 'bangumi:400602');
    final body = jsonDecode(lastSearchBody) as Map<String, dynamic>;
    expect(body['keyword'], '芙莉莲');
    expect((body['filter'] as Map)['type'], [2]);
    expect((body['filter'] as Map)['nsfw'], isFalse);
    expect(lastSearchQuery, contains('limit=20'));
  });

  test(
    'searchAnime posts an anime-only v0 query with thirty results',
    () async {
      final items = await provider().searchAnime('从零开始');
      expect(items, hasLength(1));
      expect(items.single.title, '葬送的芙莉莲');
      expect(
        items.single.coverUrl,
        'https://img.example/bgm/pic/cover/l/400602.jpg',
      );
      final body = jsonDecode(lastSearchBody) as Map<String, dynamic>;
      expect(body['keyword'], '从零开始');
      expect(body['sort'], 'match');
      expect(body['filter'], {
        'type': [2],
      });
      expect(lastSearchQuery, contains('limit=30'));
    },
  );

  test('searchAnime falls back to the legacy subject endpoint', () async {
    failSearchPost = true;
    final items = await provider().searchAnime('从零开始');
    expect(items, hasLength(1));
    expect(items.single.title, '葬送的芙莉莲');
    expect(items.single.originalTitle, '葬送のフリーレン');
    expect(
      items.single.coverUrl,
      'https://img.example/bgm/pic/cover/l/40/06/400602.jpg',
    );
    expect(items.single.badge, '28 话');
    expect(items.single.score, 9.1);
  });

  test('surfaces HTTP errors as AnimeMetadataException', () async {
    failIndex = true;
    await expectLater(
      provider().fetchIndex(page: 1),
      throwsA(
        isA<AnimeMetadataException>().having(
          (error) => error.message,
          'message',
          contains('HTTP 500'),
        ),
      ),
    );
  });

  test('rewriteBangumiImageUrl preserves path and query', () {
    expect(
      rewriteBangumiImageUrl(
        'https://lain.bgm.tv/pic/cover/l/a.jpg?r=1',
        'https://img.example/bgm',
      ),
      'https://img.example/bgm/pic/cover/l/a.jpg?r=1',
    );
    expect(
      rewriteBangumiImageUrl(
        'http://lain.bgm.tv/pic/cover/l/a.jpg',
        'https://img.example/bgm/',
      ),
      'https://img.example/bgm/pic/cover/l/a.jpg',
    );
    expect(
      rewriteBangumiImageUrl(
        'https://cdn.example/a.jpg',
        'https://img.example',
      ),
      'https://cdn.example/a.jpg',
    );
    expect(
      rewriteBangumiImageUrl('https://lain.bgm.tv/a.jpg', ''),
      'https://lain.bgm.tv/a.jpg',
    );
    expect(rewriteBangumiImageUrl('', 'https://img.example'), '');
  });

  test('rewriteBangumiImageUrl handles protocol-relative covers', () {
    expect(
      rewriteBangumiImageUrl(
        '//lain.bgm.tv/pic/cover/l/a.jpg',
        'http://198.51.100.10/pilipala/bgm-img',
      ),
      'http://198.51.100.10/pilipala/bgm-img/pic/cover/l/a.jpg',
    );
  });

  test('rewriteBangumiImageUrl upgrades low-resolution cover paths', () {
    for (final size in ['g', 's', 'm', 'c']) {
      expect(
        rewriteBangumiImageUrl(
          'https://lain.bgm.tv/pic/cover/$size/a.jpg',
          'https://img.example/bgm',
        ),
        'https://img.example/bgm/pic/cover/l/a.jpg',
      );
    }
    expect(
      rewriteBangumiImageUrl(
        'https://lain.bgm.tv/r/400/pic/cover/l/a.jpg',
        'https://img.example/bgm',
      ),
      'https://img.example/bgm/r/400/pic/cover/l/a.jpg',
    );
  });
}

Future<void> _json(HttpResponse response, Object body) async {
  response.headers.contentType = ContentType.json;
  response.write(jsonEncode(body));
  await response.close();
}
