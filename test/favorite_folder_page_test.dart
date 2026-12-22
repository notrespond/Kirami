import 'package:bilipure/core/content/profile_service.dart';
import 'package:bilipure/models/account.dart';
import 'package:bilipure/models/profile_info.dart';
import 'package:bilipure/models/profile_relation.dart';
import 'package:bilipure/models/video_summary.dart';
import 'package:dio/dio.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/profile_provider.dart';
import 'package:bilipure/ui/pages/profile/favorite_folder_page.dart';
import 'package:bilipure/ui/widgets/bili_video_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('favorite folder detail lists playable videos', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountProvider.overrideWith(_SignedOutAccount.new),
          profileServiceProvider.overrideWith((ref) async => _FakeService()),
        ],
        child: const MaterialApp(
          home: FavoriteFolderPage(mediaId: 11, title: '测试收藏'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('测试收藏'), findsOneWidget);
    expect(find.text('已加载 1 个内容'), findsOneWidget);
    expect(find.byType(BiliVideoCard), findsOneWidget);
    expect(find.text('收藏视频'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('favorite folder exposes invalid stats and management actions', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountProvider.overrideWith(_SignedInAccount.new),
          profileServiceProvider.overrideWith(
            (ref) async => _StatsService(),
          ),
        ],
        child: const MaterialApp(
          home: FavoriteFolderPage(mediaId: 11, title: '测试收藏'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('共 7 个内容，含 6 个已失效'), findsOneWidget);
    expect(find.byKey(const Key('favorite-clean-invalid')), findsOneWidget);
    expect(find.byKey(const Key('favorite-batch-manage')), findsOneWidget);
    expect(
      find.byKey(const Key('favorite-folder-detail-menu')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('favorite folder management fits a narrow window', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountProvider.overrideWith(_SignedInAccount.new),
          profileServiceProvider.overrideWith(
            (ref) async => _StatsService(),
          ),
        ],
        child: const MaterialApp(
          home: FavoriteFolderPage(mediaId: 11, title: '测试收藏'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('favorite-batch-manage')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _StatsService extends _FakeService {
  @override
  Future<ProfileFavoritePage> favoriteResources(
    int mediaId, {
    int page = 1,
  }) async => ProfileFavoritePage(
    items: const [
      VideoSummary(
        bvid: 'BV1xx411c7mD',
        title: '收藏视频',
        coverUrl: 'https://i0.hdslb.com/cover.jpg',
        ownerName: '测试 UP',
        durationText: '01:00',
        viewCount: 1,
        danmakuCount: 2,
        aid: 10,
      ),
    ],
    invalidItems: const [
      FavoriteMediaEntry(aid: 20, attr: 9, title: '已失效视频', bvid: ''),
    ],
    hasMore: false,
    totalCount: 7,
    title: '测试收藏',
    intro: '简介',
    attr: 2,
    ownerMid: 2,
    hasInfo: true,
  );
}

class _SignedInAccount extends AccountController {
  @override
  Future<Account?> build() async => const Account(
    mid: 2,
    name: '测试用户',
    avatarUrl: '',
    vip: VipInfo(type: 0, status: 0),
  );
}

class _SignedOutAccount extends AccountController {
  @override
  Future<Account?> build() async => null;
}

class _FakeService implements ProfileService {
  @override
  Future<ProfileInfo> info(int mid) => throw UnimplementedError();

  @override
  Future<ProfileVideoPage> videos(
    ProfileInfo info, {
    required String order,
    int page = 1,
  }) => throw UnimplementedError();

  @override
  Future<ProfileDynamicPage> dynamics(int mid, {String offset = ''}) =>
      throw UnimplementedError();

  @override
  Future<List<ProfileFavoriteFolder>> favorites(int mid) =>
      throw UnimplementedError();

  @override
  Future<ProfileFavoritePage> favoriteResources(
    int mediaId, {
    int page = 1,
  }) async => const ProfileFavoritePage(
    items: [
      VideoSummary(
        bvid: 'BV1xx411c7mD',
        title: '收藏视频',
        coverUrl: 'https://i0.hdslb.com/cover.jpg',
        ownerName: '测试 UP',
        durationText: '01:00',
        viewCount: 1,
        danmakuCount: 2,
      ),
    ],
    hasMore: false,
  );

  @override
  Future<ProfileBangumiPage> bangumi(
    int mid, {
    int type = 1,
    int followStatus = 0,
    int page = 1,
    int pageSize = 24,
    CancelToken? cancelToken,
  }) => throw UnimplementedError();

  @override
  Future<ProfileRelationPage> followings({
    required int vmid,
    int page = 1,
    int pageSize = 30,
    String orderType = '',
    int? tagId,
    CancelToken? cancelToken,
  }) => throw UnimplementedError();

  @override
  Future<ProfileRelationPage> followingsSearch({
    required int vmid,
    required String name,
    int page = 1,
    int pageSize = 30,
    String orderType = '',
    CancelToken? cancelToken,
  }) => throw UnimplementedError();

  @override
  Future<ProfileRelationPage> fans({
    required int vmid,
    int page = 1,
    int pageSize = 30,
    CancelToken? cancelToken,
  }) => throw UnimplementedError();

  @override
  Future<List<ProfileRelationTag>> relationTags({
    CancelToken? cancelToken,
  }) => throw UnimplementedError();

  @override
  Future<void> updateRelationTags({
    required int mid,
    required List<int> tagIds,
    CancelToken? cancelToken,
  }) => throw UnimplementedError();

  @override
  Future<void> modifyRelation({
    required int mid,
    required int act,
    CancelToken? cancelToken,
  }) => throw UnimplementedError();

  @override
  Future<void> followBangumi(
    int seasonId, {
    CancelToken? cancelToken,
  }) => throw UnimplementedError();

  @override
  Future<void> setBangumiStatus({
    required int seasonId,
    required int status,
    CancelToken? cancelToken,
  }) => throw UnimplementedError();

  @override
  Future<void> unfollowBangumi(
    int seasonId, {
    CancelToken? cancelToken,
  }) => throw UnimplementedError();

  @override
  Future<List<ProfileUserSearchItem>> searchUsers(
    String keyword, {
    int page = 1,
  }) => throw UnimplementedError();
}
