import 'dart:convert';
import 'dart:typed_data';

import 'package:bilipure/core/constants/api_constants.dart';
import 'package:bilipure/core/content/profile_service.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _ProfileAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  bool blockAcc = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final path = options.uri.path;
    final code = switch (path) {
      ApiConstants.profileAccInfo when blockAcc => -352,
      ApiConstants.profileVideos => -352,
      ApiConstants.bangumiFollow => 53013,
      _ => 0,
    };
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
      ApiConstants.profileAccInfo => {
        'mid': 2,
        'name': '碧诗',
        'face': '//i0.hdslb.com/face.jpg',
        'sign': '签名',
        'level': 6,
        'vip': {'status': 0, 'type': 0},
        'is_followed': false,
        'top_photo_v2': {'l_img': 'bfs/space/acc_banner.png'},
      },
      ApiConstants.profileCard => {
        'card': {
          'mid': '2',
          'name': '碧诗',
          'sign': '签名',
          'level_info': {'current_level': 6},
          'vip': {'vipStatus': 0, 'vipType': 0},
          'attention': 430,
        },
        'space': {
          's_img': 'https://i2.hdslb.com/bfs/space/card_small.png',
          'l_img': 'https://i0.hdslb.com/bfs/space/card_large.png',
        },
        'following': false,
        'follower': 1439000,
        'like_num': 5711000,
        'archive_count': 44,
        'ip_location': '上海',
      },
      ApiConstants.spaceDynamics => {
        'has_more': false,
        'items': [
          {
            'id_str': '1001',
            'type': 'DYNAMIC_TYPE_AV',
            'modules': {
              'module_author': {
                'mid': 2,
                'name': '碧诗',
                'face': '//i0.hdslb.com/face.jpg',
                'pub_time': '刚刚',
              },
              'module_dynamic': {
                'major': {
                  'archive': {
                    'bvid': 'BV1xx411c7mD',
                    'title': '动态投稿',
                    'cover': '//i0.hdslb.com/c.jpg',
                  },
                },
              },
            },
          },
          {
            'id_str': '1002',
            'type': 'DYNAMIC_TYPE_DRAW',
            'modules': {
              'module_author': {'mid': 2, 'name': '碧诗'},
            },
          },
        ],
      },
      ApiConstants.favoriteFolders => {
        'has_more': false,
        'list': [
          {
            'id': 11,
            'title': '默认收藏夹',
            'media_count': 2,
            'cover': '',
            'attr': 0,
          },
          {'id': 12, 'title': '空收藏夹', 'media_count': 0, 'cover': '', 'attr': 0},
        ],
      },
      ApiConstants.favoriteResources => {
        'info': {
          'id': 11,
          'attr': 0,
          'title': '默认收藏夹',
          'intro': '收藏简介',
          'media_count': 7,
          'upper': {'mid': 2, 'name': '碧诗'},
        },
        'has_more': false,
        'medias': [
          {
            'id': 1,
            'bvid': 'BV1deleted',
            'title': '已失效视频',
            'attr': 1,
            'cover': '',
            'upper': {'mid': 2, 'name': '碧诗'},
          },
          {
            'id': 9001,
            'bvid': 'BV1fav411c7mD',
            'title': '收藏视频',
            'cover': '//i0.hdslb.com/fav-cover.jpg',
            'duration': 125,
            'pubtime': 1700000000,
            'upper': {
              'mid': 2,
              'name': '碧诗',
              'face': '//i0.hdslb.com/face.jpg',
            },
            'cnt_info': {'play': 321, 'danmaku': 12},
          },
        ],
      },
      _ => <String, Object?>{},
    };
    return ResponseBody.fromString(
      jsonEncode({
        'code': code,
        'message': code == 0 ? '0' : '接口限制',
        'data': data,
      }),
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
  late _ProfileAdapter adapter;
  late BiliProfileService service;

  setUp(() {
    adapter = _ProfileAdapter();
    final client = BiliDioClient(
      cookies: CookieService(CookieJar()),
      adapter: adapter,
    );
    addTearDown(client.close);
    service = BiliProfileService(client);
  });

  test('loads card info and labels unconfigured VIP honestly', () async {
    final info = await service.info(2);
    expect(info.name, '碧诗');
    expect(info.mid, 2);
    expect(info.level, 6);
    expect(info.isVip, isFalse);
    expect(info.ipLocation, '上海');
    expect(info.followingCount, 430);
    expect(info.follower, 1439000);
    expect(info.topPhoto, 'https://i0.hdslb.com/bfs/space/acc_banner.png');
    final acc = adapter.requests.firstWhere(
      (request) => request.uri.path == ApiConstants.profileAccInfo,
    );
    expect(acc.uri.queryParameters['w_rid'], matches(r'^[a-f0-9]{32}$'));
    expect(acc.uri.queryParameters['platform'], 'web');
    expect(acc.headers['Referer'], 'https://space.bilibili.com/2/');
  });

  test(
    'falls back to filtered space dynamics when archive is blocked',
    () async {
      final info = await service.info(2);
      final page = await service.videos(info, order: 'pubdate');
      expect(page.fallback, isTrue);
      expect(page.items, hasLength(1));
      expect(page.items.single.bvid, 'BV1xx411c7mD');
      expect(page.items.single.ownerMid, 2);
      expect(page.hasMore, isFalse);
      expect(
        adapter.requests.map((request) => request.uri.path),
        containsAll([ApiConstants.profileVideos, ApiConstants.spaceDynamics]),
      );
      expect(
        adapter.requests
            .where((request) => request.uri.path == ApiConstants.profileVideos)
            .single
            .headers['Referer'],
        'https://space.bilibili.com/2/',
      );
    },
  );

  test('falls back to the card when acc/info is risk-controlled', () async {
    adapter.blockAcc = true;
    final info = await service.info(2);
    expect(info.name, '碧诗');
    expect(info.mid, 2);
    expect(info.follower, 1439000);
    expect(info.topPhoto, 'https://i0.hdslb.com/bfs/space/card_large.png');
    expect(
      adapter.requests.map((request) => request.uri.path),
      containsAll([ApiConstants.profileAccInfo, ApiConstants.profileCard]),
    );
  });

  test(
    'loads favorite folders with real covers and resource fallback',
    () async {
      final folders = await service.favorites(2);
      expect(folders, hasLength(2));
      expect(folders.first.title, '默认收藏夹');
      expect(folders.first.coverUrl, 'https://i0.hdslb.com/fav-cover.jpg');
      expect(folders.last.count, 0);
      expect(folders.last.coverUrl, isEmpty);
      final folderRequest = adapter.requests.firstWhere(
        (request) => request.uri.path == ApiConstants.favoriteFolders,
      );
      expect(folderRequest.uri.queryParameters['up_mid'], '2');
      expect(folderRequest.uri.queryParameters['pn'], '1');
      expect(folderRequest.uri.queryParameters['ps'], '20');
      final coverRequest = adapter.requests.firstWhere(
        (request) => request.uri.path == ApiConstants.favoriteResources,
      );
      expect(coverRequest.uri.queryParameters['media_id'], '11');
      expect(coverRequest.uri.queryParameters['ps'], '5');
    },
  );

  test('loads favorite resources for the folder detail view', () async {
    final page = await service.favoriteResources(11);
    expect(page.items, hasLength(1));
    final item = page.items.single;
    expect(item.bvid, 'BV1fav411c7mD');
    expect(item.ownerName, '碧诗');
    expect(item.ownerAvatarUrl, 'https://i0.hdslb.com/face.jpg');
    expect(item.viewCount, 321);
    expect(item.durationText, '02:05');
    expect(page.hasMore, isFalse);
    expect(page.hasInfo, isTrue);
    expect(page.totalCount, 7);
    expect(page.title, '默认收藏夹');
    expect(page.intro, '收藏简介');
    expect(page.ownerMid, 2);
    expect(page.isDefault, isTrue);
    expect(page.isPrivate, isFalse);
    expect(page.invalidItems, hasLength(1));
    expect(page.invalidItems.single.aid, 1);
    expect(page.invalidItems.single.isInvalid, isTrue);
    final request = adapter.requests.firstWhere(
      (request) =>
          request.uri.path == ApiConstants.favoriteResources &&
          request.uri.queryParameters['pn'] == '1',
    );
    expect(request.uri.queryParameters['platform'], 'web');
  });

  test('surfaces private bangumi as a friendly empty page', () async {
    final page = await service.bangumi(2);
    expect(page.items, isEmpty);
    expect(page.error, '接口限制');
  });
}
