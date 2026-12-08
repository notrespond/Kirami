import 'dart:convert';
import 'dart:typed_data';

import 'package:bilipure/core/constants/api_constants.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/video_action_service.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _AttentionRelationAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      jsonEncode({
        'code': 0,
        'data': {
          'attention': true,
          'favorite': false,
          'like': true,
          'coin': 1,
        },
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _ActionAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  int relationLike = 1;
  int relationCoin = 2;
  bool relationFavorite = true;
  bool relationFollow = true;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final data = switch (options.path) {
      ApiConstants.archiveRelation => {
        'like': relationLike,
        'coin': relationCoin,
        'favorite': relationFavorite,
        'follow': relationFollow,
      },
      ApiConstants.favoriteFoldersAll => {
        'count': 2,
        'list': [
          {
            'id': 42,
            'mid': 9,
            'title': '默认收藏夹',
            'media_count': 7,
            'fav_state': 1,
            'attr': 0,
          },
          {
            'id': 43,
            'mid': 9,
            'title': '私密夹',
            'media_count': 3,
            'fav_state': 0,
            'attr': 3,
          },
        ],
      },
      ApiConstants.favoriteFolderAdd => {
        'id': 88,
        'fid': 88,
        'title': '新夹',
        'media_count': 0,
        'attr': 0,
        'intro': '简介',
      },
      ApiConstants.favoriteFolderInfo => {
        'id': 88,
        'title': '新夹',
        'media_count': 2,
        'attr': 3,
        'intro': '简介',
        'upper': {'mid': 9},
      },
      _ => <String, Object?>{},
    };
    return ResponseBody.fromString(
      jsonEncode({'code': 0, 'message': 'OK', 'data': data}),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<BiliDioClient> _client(
  HttpClientAdapter adapter, {
  bool withCsrf = true,
}) async {
  final jar = CookieJar();
  if (withCsrf) {
    await jar.saveFromResponse(Uri.https('api.bilibili.com'), [
      Cookie('bili_jct', 'csrf-token')
        ..domain = '.bilibili.com'
        ..path = '/',
    ]);
  }
  return BiliDioClient(cookies: CookieService(jar), adapter: adapter);
}

void main() {
  test('parses relation and favorite folder state', () async {
    final adapter = _ActionAdapter();
    final client = await _client(adapter);
    addTearDown(client.close);
    final service = BiliVideoActionService(client);

    final relation = await service.relationState(123);
    expect(relation.liked, isTrue);
    expect(relation.coinCount, 2);
    expect(relation.favorited, isTrue);
    expect(relation.following, isTrue);

    final folders = await service.folders(9, rid: 123);
    expect(folders.first.id, 42);
    expect(folders.first.title, '默认收藏夹');
    expect(folders.first.count, 7);
    expect(folders.first.selected, isTrue);
    expect(folders.first.isDefault, isTrue);
    expect(folders.first.isPrivate, isFalse);
    expect(folders.last.isPrivate, isTrue);
    expect(folders.last.isDefault, isFalse);
    final folderRequest = adapter.requests.firstWhere(
      (request) => request.uri.path == ApiConstants.favoriteFoldersAll,
    );
    expect(folderRequest.uri.queryParameters['up_mid'], '9');
    expect(folderRequest.uri.queryParameters['rid'], '123');
    expect(folderRequest.uri.queryParameters['type'], '2');
  });

  test('parses Bilibili archive/relation attention and boolean like fields', () async {
    final adapter = _AttentionRelationAdapter();
    final client = await _client(adapter);
    addTearDown(client.close);
    final service = BiliVideoActionService(client);

    final relation = await service.relationState(456);
    expect(relation.liked, isTrue);
    expect(relation.following, isTrue);
    expect(relation.favorited, isFalse);
    expect(relation.coinCount, 1);
  });

  test(
    'sends like, coin, favorite, follow and dynamic forms with CSRF',
    () async {
      final adapter = _ActionAdapter();
      final client = await _client(adapter);
      addTearDown(client.close);
      final service = BiliVideoActionService(client);

      await service.like(aid: 123, liked: true);
      await service.triple(123);
      await service.coin(aid: 123, count: 2, selectLike: true);
      await service.favorite(aid: 123, addIds: [1, 2], delIds: [3]);
      await service.follow(mid: 55, follow: true);
      await service.createDynamic(
        '视频分享 https://www.bilibili.com/video/BV1xx?t=12',
      );

      final byPath = {
        for (final request in adapter.requests) request.path: request,
      };
      expect(byPath[ApiConstants.archiveLike]?.data['like'], 1);
      expect(byPath[ApiConstants.archiveLike]?.data['csrf'], 'csrf-token');
      expect(byPath[ApiConstants.archiveTriple]?.data['csrf'], 'csrf-token');
      expect(byPath[ApiConstants.coinAdd]?.data['multiply'], 2);
      expect(byPath[ApiConstants.coinAdd]?.data['select_like'], 1);
      expect(byPath[ApiConstants.favoriteDeal]?.data['add_media_ids'], '1,2');
      expect(byPath[ApiConstants.favoriteDeal]?.data['del_media_ids'], '3');
      expect(byPath[ApiConstants.relationModify]?.data['act'], 1);
      final dynReq =
          byPath[ApiConstants.dynamicCreate]?.data['dyn_req'] as String;
      expect(dynReq, contains('BV1xx?t=12'));
    },
  );

  test('manages favorite folders with CSRF and form payloads', () async {
    final adapter = _ActionAdapter();
    final client = await _client(adapter);
    addTearDown(client.close);
    final service = BiliVideoActionService(client);

    final created = await service.createFolder(
      title: ' 新夹 ',
      intro: ' 简介 ',
      isPrivate: true,
    );
    expect(created.id, 88);
    expect(created.title, '新夹');
    expect(created.attr, 3);
    expect(created.isPrivate, isTrue);
    expect(created.isDefault, isFalse);

    final info = await service.folderInfo(88);
    expect(info?.intro, '简介');
    expect(info?.count, 2);
    expect(info?.isPrivate, isTrue);

    await service.editFolder(
      mediaId: 88,
      title: '改名',
      intro: '新简介',
      isPrivate: false,
    );
    await service.deleteFolder(88);
    await service.removeFromFolder(mediaId: 88, aids: [1, 2]);
    await service.cleanInvalid(88);

    final byPath = {
      for (final request in adapter.requests)
        if (request.method == 'POST') request.path: request,
    };
    final add = byPath[ApiConstants.favoriteFolderAdd];
    expect(add?.data['title'], '新夹');
    expect(add?.data['intro'], '简介');
    expect(add?.data['privacy'], 1);
    expect(add?.data['csrf'], 'csrf-token');

    final edit = byPath[ApiConstants.favoriteFolderEdit];
    expect(edit?.data['media_id'], 88);
    expect(edit?.data['title'], '改名');
    expect(edit?.data['intro'], '新简介');
    expect(edit?.data['privacy'], 0);
    expect(edit?.data['csrf'], 'csrf-token');

    final deleted = byPath[ApiConstants.favoriteFolderDel];
    expect(deleted?.data['media_ids'], 88);
    expect(deleted?.data['csrf'], 'csrf-token');

    final removed = byPath[ApiConstants.favoriteResourceBatchDel];
    expect(removed?.data['resources'], '1:2,2:2');
    expect(removed?.data['media_id'], 88);
    expect(removed?.data['csrf'], 'csrf-token');

    final cleaned = byPath[ApiConstants.favoriteResourceClean];
    expect(cleaned?.data['media_id'], 88);
    expect(cleaned?.data['csrf'], 'csrf-token');
  });

  test('requires bili_jct before any write request', () async {
    final adapter = _ActionAdapter();
    final client = await _client(adapter, withCsrf: false);
    addTearDown(client.close);
    final service = BiliVideoActionService(client);
    await expectLater(
      service.like(aid: 123, liked: true),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('请先登录'),
        ),
      ),
    );
    expect(adapter.requests, isEmpty);
  });
}
