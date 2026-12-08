import 'dart:convert';
import 'dart:typed_data';

import 'package:bilipure/core/constants/api_constants.dart';
import 'package:bilipure/core/content/bili_home_service.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _HomeAdapter implements HttpClientAdapter {
  final paths = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    paths.add(path);
    final data = switch (path) {
      ApiConstants.fingerprint => {
        'b_3': 'test-device-buvid',
        'b_4': 'test-device-buvid4',
      },
      ApiConstants.navigation => {
        'wbi_img': {
          'img_url': 'https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png',
          'sub_url': 'https://i0.hdslb.com/bfs/wbi/4932caff0ff746eab6f01bf08b70ac45.png',
        },
      },
      ApiConstants.regionRankingV2 => {
        'list': [
          for (var i = 0; i < 45; i++)
            {
              'bvid': 'BVrank$i',
              'aid': 100 + i,
              'title': '分区排行$i',
              'pic': 'http://i0.hdslb.com/rank-cover-$i.jpg',
              'owner': {
                'mid': 21 + i,
                'name': '排行UP$i',
                'face': i == 0
                    ? 'http://i0.hdslb.com/rank-face.jpg'
                    : '//i0.hdslb.com/rank-face-$i.jpg',
              },
              'stat': {'view': 12000 + i, 'danmaku': 88},
              'duration': 92,
            },
        ],
      },
      ApiConstants.regionNewest => {
        'archives': [
          {
            'bvid': 'BV1new',
            'aid': 12,
            'title': '最新投稿',
            'pic': '//i0.hdslb.com/new-cover.jpg',
            'owner': {
              'mid': 22,
              'name': '新稿UP',
              'face': '//i0.hdslb.com/new-face.jpg',
            },
            'stat': {'view': 300, 'danmaku': 4},
            'duration': 61,
            'pubdate': 1700000000,
          },
        ],
      },
      _ => <String, Object?>{},
    };
    return ResponseBody.fromString(
      jsonEncode({'code': 0, 'message': '0', 'data': data}),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late _HomeAdapter adapter;
  late BiliHomeService service;

  setUp(() {
    adapter = _HomeAdapter();
    final client = BiliDioClient(
      cookies: CookieService(CookieJar()),
      adapter: adapter,
    );
    service = BiliHomeService(client);
  });

  test('region popular paginates the full ranking locally', () async {
    final first = await service.regionPopular(4);
    expect(
      adapter.paths.where((p) => p == ApiConstants.regionRankingV2),
      hasLength(1),
    );
    expect(first.items, hasLength(20));
    expect(first.hasMore, isTrue);
    expect(first.items.first.bvid, 'BVrank0');
    expect(
      first.items.first.ownerAvatarUrl,
      'https://i0.hdslb.com/rank-face.jpg',
    );
    expect(first.items.first.ownerName, '排行UP0');
    expect(first.items.first.ownerMid, 21);

    final second = await service.regionPopular(4, page: 2);
    expect(second.items, hasLength(20));
    expect(second.items.first.bvid, 'BVrank20');
    expect(second.hasMore, isTrue);

    final third = await service.regionPopular(4, page: 3);
    expect(third.items, hasLength(5));
    expect(third.items.first.bvid, 'BVrank40');
    expect(third.hasMore, isFalse);

    final beyond = await service.regionPopular(4, page: 4);
    expect(beyond.items, isEmpty);
    expect(beyond.hasMore, isFalse);

    // Every page came from one cached ranking request.
    expect(
      adapter.paths.where((p) => p == ApiConstants.regionRankingV2),
      hasLength(1),
    );
  });

  test('region latest uses newlist and keeps owner.face', () async {
    final page = await service.regionLatest(4);
    expect(adapter.paths, contains(ApiConstants.regionNewest));
    final item = page.items.single;
    expect(item.ownerAvatarUrl, 'https://i0.hdslb.com/new-face.jpg');
    expect(item.ownerName, '新稿UP');
    expect(item.ownerMid, 22);
    expect(item.bvid, 'BV1new');
  });
}
