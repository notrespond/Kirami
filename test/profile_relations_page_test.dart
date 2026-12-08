import 'package:bilipure/core/content/profile_service.dart';
import 'package:bilipure/models/account.dart';
import 'package:bilipure/models/profile_info.dart';
import 'package:bilipure/models/profile_relation.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/profile_provider.dart';
import 'package:bilipure/ui/pages/profile/profile_relations_page.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _SignedInAccount extends AccountController {
  @override
  Future<Account?> build() async => const Account(
    mid: 2,
    name: '测试用户',
    avatarUrl: '',
    vip: VipInfo(type: 0, status: 0),
  );
}

class _FakeRelationService implements ProfileService {
  _FakeRelationService({
    this.followingsHasMore = false,
    this.failFollowingPage,
  });

  final bool followingsHasMore;
  final int? failFollowingPage;
  int? lastTagId;
  int? lastModifiedMid;
  int? lastAct;

  @override
  Future<ProfileRelationPage> followings({
    required int vmid,
    int page = 1,
    int pageSize = 30,
    String orderType = '',
    int? tagId,
    CancelToken? cancelToken,
  }) async {
    lastTagId = tagId;
    if (failFollowingPage == page) {
      throw const FormatException('加载更多失败');
    }
    return ProfileRelationPage(
      total: 2,
      hasMore: followingsHasMore && page == 1,
      items: const [
        ProfileRelationUser(
          mid: 5,
          name: '关注 UP',
          face: '',
          sign: '关注签名',
          attribute: 2,
        ),
      ],
    );
  }

  @override
  Future<ProfileRelationPage> fans({
    required int vmid,
    int page = 1,
    int pageSize = 30,
    CancelToken? cancelToken,
  }) async => const ProfileRelationPage(
    total: 25,
    hasMore: false,
    items: [
      ProfileRelationUser(
        mid: 6,
        name: '互关粉丝',
        face: '',
        sign: '',
        attribute: 6,
      ),
      ProfileRelationUser(
        mid: 7,
        name: '待回关粉丝',
        face: '',
        sign: '',
        attribute: 0,
      ),
    ],
  );

  @override
  Future<List<ProfileRelationTag>> relationTags({
    CancelToken? cancelToken,
  }) async => const [
    ProfileRelationTag(tagId: -10, name: '特别关注', count: 20),
    ProfileRelationTag(tagId: 0, name: '默认分组', count: 2),
  ];

  @override
  Future<void> modifyRelation({
    required int mid,
    required int act,
    CancelToken? cancelToken,
  }) async {
    lastModifiedMid = mid;
    lastAct = act;
  }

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
  Future<ProfileFavoritePage> favoriteResources(int mediaId, {int page = 1}) =>
      throw UnimplementedError();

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
  Future<void> setBangumiStatus({
    required int seasonId,
    required int status,
    CancelToken? cancelToken,
  }) => throw UnimplementedError();

  @override
  Future<void> unfollowBangumi(int seasonId, {CancelToken? cancelToken}) =>
      throw UnimplementedError();

  @override
  Future<List<ProfileUserSearchItem>> searchUsers(
    String keyword, {
    int page = 1,
  }) => throw UnimplementedError();
}

Future<_FakeRelationService> _pump(
  WidgetTester tester, [
  _FakeRelationService? injected,
]) async {
  final service = injected ?? _FakeRelationService();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        accountProvider.overrideWith(_SignedInAccount.new),
        profileServiceProvider.overrideWith((ref) async => service),
      ],
      child: const MaterialApp(
        home: Scaffold(
          body: ProfileRelationsPage(
            ownerMid: 2,
            initialTab: 'following',
            initialFollowing: 2,
            initialFans: 25,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return service;
}

void main() {
  testWidgets('relations page renders followings, tags and group filters', (
    tester,
  ) async {
    await _pump(tester);
    expect(find.text('关注与粉丝'), findsOneWidget);
    expect(find.text('共 2 位'), findsOneWidget);
    expect(find.text('关注 UP'), findsOneWidget);
    expect(find.text('关注签名'), findsOneWidget);
    expect(find.text('特别关注 20'), findsOneWidget);
    expect(find.text('按关注时间'), findsOneWidget);
    expect(find.text('搜索已加载的关注 UP'), findsOneWidget);
    final groupFinder = find.byKey(const Key('profile-relations-group'));
    final group = tester.widget<DecoratedSliver>(groupFinder);
    final decoration = group.decoration as BoxDecoration;
    expect(decoration.borderRadius, BorderRadius.circular(16));
    expect(decoration.border, isNull);
    expect(
      decoration.color,
      Theme.of(tester.element(groupFinder)).colorScheme.surfaceContainerLow,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('short tag page ends pagination instead of leaving load-more', (
    tester,
  ) async {
    final service = _FakeRelationService(followingsHasMore: true);
    await _pump(tester, service);
    expect(find.text('加载更多'), findsOneWidget);
    await tester.tap(find.text('特别关注 20'));
    await tester.pumpAndSettle();
    expect(service.lastTagId, -10);
    expect(find.text('加载更多'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed load-more removes the load-more affordance', (
    tester,
  ) async {
    final service = _FakeRelationService(
      followingsHasMore: true,
      failFollowingPage: 2,
    );
    await _pump(tester, service);
    expect(find.text('加载更多'), findsOneWidget);
    await tester.tap(find.text('加载更多'));
    await tester.pumpAndSettle();
    expect(find.text('加载更多'), findsNothing);
    expect(find.text('加载更多失败'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fans tab follows back and updates the row', (tester) async {
    final service = await _pump(tester);
    await tester.tap(find.text('我的粉丝'));
    await tester.pumpAndSettle();
    expect(find.text('共 25 位'), findsOneWidget);
    expect(find.text('待回关粉丝'), findsOneWidget);
    expect(find.text('回关'), findsOneWidget);
    expect(find.text('互相关注'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('relation-action-7')));
    await tester.pumpAndSettle();
    expect(service.lastModifiedMid, 7);
    expect(service.lastAct, 1);
    expect(find.text('回关'), findsNothing);
    expect(find.text('互相关注'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });
}
