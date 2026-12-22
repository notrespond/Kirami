import 'dart:async';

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
    this.tags = const [
      ProfileRelationTag(tagId: -10, name: '特别关注', count: 20),
      ProfileRelationTag(tagId: 0, name: '默认分组', count: 2),
    ],
    this.regularItems = const [
      ProfileRelationUser(
        mid: 5,
        name: '关注 UP',
        face: '',
        sign: '关注签名',
        attribute: 2,
      ),
    ],
    this.searchPage,
  });

  final bool followingsHasMore;
  final int? failFollowingPage;
  final List<ProfileRelationTag> tags;
  final List<ProfileRelationUser> regularItems;
  final Future<ProfileRelationPage> Function(
    String name,
    int page,
    String orderType,
  )?
  searchPage;
  int? lastTagId;
  int? lastModifiedMid;
  int? lastAct;
  final followingPages = <int>[];
  final searchRequests =
      <({int vmid, String name, int page, int pageSize, String orderType})>[];
  final tagUpdates = <({int mid, List<int> tagIds})>[];

  @override
  Future<ProfileRelationPage> followings({
    required int vmid,
    int page = 1,
    int pageSize = 30,
    String orderType = '',
    int? tagId,
    CancelToken? cancelToken,
  }) async {
    followingPages.add(page);
    lastTagId = tagId;
    if (failFollowingPage == page) {
      throw const FormatException('加载更多失败');
    }
    return ProfileRelationPage(
      total: 2,
      hasMore: followingsHasMore && page == 1,
      items: regularItems,
    );
  }

  @override
  Future<ProfileRelationPage> followingsSearch({
    required int vmid,
    required String name,
    int page = 1,
    int pageSize = 30,
    String orderType = '',
    CancelToken? cancelToken,
  }) async {
    searchRequests.add((
      vmid: vmid,
      name: name,
      page: page,
      pageSize: pageSize,
      orderType: orderType,
    ));
    final handler = searchPage;
    if (handler != null) return handler(name, page, orderType);
    return const ProfileRelationPage(
      items: <ProfileRelationUser>[],
      total: 0,
      hasMore: false,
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
  }) async => tags;

  @override
  Future<void> updateRelationTags({
    required int mid,
    required List<int> tagIds,
    CancelToken? cancelToken,
  }) async {
    tagUpdates.add((mid: mid, tagIds: List<int>.of(tagIds)));
  }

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
  Future<void> followBangumi(int seasonId, {CancelToken? cancelToken}) =>
      throw UnimplementedError();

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
    expect(find.text('搜索全部关注 UP'), findsOneWidget);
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

  testWidgets(
    'server search finds unloaded UP, shows group and clear restores list',
    (tester) async {
      final service = _FakeRelationService(
        searchPage: (name, page, orderType) async =>
            const ProfileRelationPage(
              total: 1,
              hasMore: false,
              items: [
                ProfileRelationUser(
                  mid: 99,
                  name: '末尾 UP',
                  face: '',
                  sign: '末尾简介',
                  attribute: 2,
                ),
              ],
            ),
      );
      await _pump(tester, service);
      expect(find.text('关注 UP'), findsOneWidget);
      final regularCalls = service.followingPages.length;
      await tester.enterText(
        find.byKey(const Key('profile-relations-search-input')),
        '末尾',
      );
      await tester.pump(const Duration(milliseconds: 299));
      expect(service.searchRequests, isEmpty);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 170));
      await tester.pump();

      expect(service.searchRequests, hasLength(1));
      expect(service.searchRequests.single.name, '末尾');
      expect(find.text('末尾 UP'), findsOneWidget);
      expect(find.text('末尾简介'), findsOneWidget);
      expect(find.text('默认分组'), findsOneWidget);
      expect(find.text('已关注'), findsOneWidget);
      expect(find.text('找到 1 位'), findsOneWidget);
      expect(find.byKey(const ValueKey('relation-action-99')), findsOneWidget);
      expect(find.text('关注 UP'), findsNothing);
      expect(service.followingPages.length, regularCalls);

      await tester.tap(find.byKey(const Key('profile-search-clear')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 170));
      expect(find.text('关注 UP'), findsOneWidget);
      expect(find.text('末尾 UP'), findsNothing);
      expect(find.text('共 2 位'), findsOneWidget);
      expect(service.followingPages.length, regularCalls);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'debounced search drops stale responses and Enter skips debounce',
    (tester) async {
      final completers = <String, Completer<ProfileRelationPage>>{};
      final service = _FakeRelationService(
        searchPage: (name, page, orderType) =>
            (completers[name] ??= Completer<ProfileRelationPage>()).future,
      );
      await _pump(tester, service);
      final input = find.byKey(const Key('profile-relations-search-input'));
      await tester.enterText(input, '旧');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(service.searchRequests.map((item) => item.name), ['旧']);

      await tester.enterText(input, '新');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(service.searchRequests.map((item) => item.name), ['旧', '新']);
      await tester.pump(const Duration(milliseconds: 320));
      expect(service.searchRequests, hasLength(2));

      completers['新']!.complete(
        const ProfileRelationPage(
          total: 1,
          hasMore: false,
          items: [
            ProfileRelationUser(
              mid: 2,
              name: '新 UP',
              face: '',
              sign: '',
              attribute: 2,
            ),
          ],
        ),
      );
      await tester.pump();
      completers['旧']!.complete(
        const ProfileRelationPage(
          total: 1,
          hasMore: false,
          items: [
            ProfileRelationUser(
              mid: 1,
              name: '旧 UP',
              face: '',
              sign: '',
              attribute: 2,
            ),
          ],
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 170));
      expect(find.text('新 UP'), findsOneWidget);
      expect(find.text('旧 UP'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'group search auto-pulls more server pages until a match is found',
    (tester) async {
      final service = _FakeRelationService(
        searchPage: (name, page, orderType) async {
          if (page == 1) {
            return const ProfileRelationPage(
              total: 61,
              hasMore: true,
              items: [
                ProfileRelationUser(
                  mid: 50,
                  name: '普通 UP',
                  face: '',
                  sign: '',
                  attribute: 2,
                  tag: '123',
                ),
              ],
            );
          }
          return const ProfileRelationPage(
            total: 61,
            hasMore: false,
            items: [
              ProfileRelationUser(
                mid: 51,
                name: '特别 UP',
                face: '',
                sign: '',
                attribute: 2,
                special: true,
              ),
            ],
          );
        },
      );
      await _pump(tester, service);
      await tester.tap(find.text('特别关注 20'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('profile-relations-search-input')),
        'UP',
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(
        service.searchRequests.map((item) => item.page).toList(),
        [1, 2],
      );
      expect(find.text('特别 UP'), findsOneWidget);
      expect(find.text('普通 UP'), findsNothing);
      expect(find.text('特别关注'), findsOneWidget);
      expect(find.text('找到 1 位'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'search requeries on order/group changes without touching regular list',
    (tester) async {
      final service = _FakeRelationService(
        searchPage: (name, page, orderType) async => ProfileRelationPage(
          total: 1,
          hasMore: false,
          items: [
            ProfileRelationUser(
              mid: 90,
              name: '结果 ${orderType.isEmpty ? '时间' : '常访'}',
              face: '',
              sign: '',
              attribute: 2,
              special: true,
            ),
          ],
        ),
      );
      await _pump(tester, service);
      final regularCalls = service.followingPages.length;
      await tester.enterText(
        find.byKey(const Key('profile-relations-search-input')),
        'UP',
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(service.searchRequests.single.orderType, '');
      expect(find.text('结果 时间'), findsOneWidget);

      await tester.tap(find.text('最常访问'));
      await tester.pumpAndSettle();
      expect(service.searchRequests.last.orderType, 'attention');
      expect(service.searchRequests.last.page, 1);
      expect(find.text('结果 常访'), findsOneWidget);

      await tester.tap(find.text('特别关注 20'));
      await tester.pumpAndSettle();
      expect(service.searchRequests.last.page, 1);
      expect(service.searchRequests.last.orderType, '');
      expect(service.followingPages.length, regularCalls);
      expect(find.text('结果 时间'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'empty server result falls back to exact local UID/sign and shows empty state',
    (tester) async {
      final service = _FakeRelationService(
        regularItems: const [
          ProfileRelationUser(
            mid: 42,
            name: '本地 UP',
            face: '',
            sign: '精确签名 ABC',
            attribute: 2,
            special: true,
          ),
          ProfileRelationUser(
            mid: 43,
            name: '其他 UP',
            face: '',
            sign: 'other',
            attribute: 2,
          ),
        ],
      );
      await _pump(tester, service);
      final input = find.byKey(const Key('profile-relations-search-input'));
      await tester.enterText(input, '42');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('本地 UP'), findsOneWidget);
      expect(find.text('找到 1 位'), findsOneWidget);

      await tester.enterText(input, '精确签名 abc');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('本地 UP'), findsOneWidget);

      await tester.enterText(input, '不存在');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('未找到与「不存在」相关的关注 UP'), findsOneWidget);
      expect(find.byKey(const Key('profile-search-empty-clear')), findsOneWidget);
      await tester.tap(find.byKey(const Key('profile-search-empty-clear')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 170));
      expect(find.text('本地 UP'), findsOneWidget);
      expect(find.text('其他 UP'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'special/group edits and unfollow in search sync back to regular list',
    (tester) async {
      const target = ProfileRelationUser(
        mid: 99,
        name: '目标 UP',
        face: '',
        sign: '目标简介',
        attribute: 2,
      );
      final service = _FakeRelationService(
        tags: const [
          ProfileRelationTag(tagId: -10, name: '特别关注', count: 20),
          ProfileRelationTag(tagId: 0, name: '默认分组', count: 2),
          ProfileRelationTag(tagId: 123, name: '好友', count: 5),
        ],
        regularItems: const [target],
        searchPage: (name, page, orderType) async =>
            const ProfileRelationPage(
              total: 1,
              hasMore: false,
              items: [target],
            ),
      );
      await _pump(tester, service);
      await tester.enterText(
        find.byKey(const Key('profile-relations-search-input')),
        '目标',
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('目标 UP'), findsOneWidget);
      expect(find.text('默认分组'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('relation-menu-99')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));
      expect(find.text('设为特别关注'), findsOneWidget);
      await tester.tap(find.text('设为特别关注'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));
      expect(service.tagUpdates.single.mid, 99);
      expect(service.tagUpdates.single.tagIds, [-10]);
      expect(find.text('特别关注'), findsOneWidget);
      expect(find.byIcon(Icons.star_rounded), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('relation-menu-99')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));
      await tester.tap(find.text('好友'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));
      expect(service.tagUpdates.last.tagIds, [-10, 123]);
      expect(find.text('特别关注 / 好友'), findsOneWidget);

      await tester.tap(find.byKey(const Key('profile-search-clear')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 170));
      expect(find.text('目标 UP'), findsOneWidget);
      expect(find.byIcon(Icons.star_rounded), findsOneWidget);
      expect(find.text('特别关注 / 好友'), findsNothing);

      await tester.enterText(
        find.byKey(const Key('profile-relations-search-input')),
        '目标',
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('relation-action-99')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byKey(const Key('favorite-confirm-action')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(service.lastAct, 2);
      expect(find.text('目标 UP'), findsNothing);

      await tester.tap(find.byKey(const Key('profile-search-clear')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 170));
      expect(find.text('目标 UP'), findsNothing);
      expect(find.text('暂无关注'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('clearing search restores the regular list scroll offset', (
    tester,
  ) async {
    final items = List.generate(
      20,
      (index) => ProfileRelationUser(
        mid: index + 1,
        name: 'UP $index',
        face: '',
        sign: '',
        attribute: 2,
      ),
    );
    final service = _FakeRelationService(
      regularItems: items,
      searchPage: (name, page, orderType) async =>
          const ProfileRelationPage(
            total: 1,
            hasMore: false,
            items: [
              ProfileRelationUser(
                mid: 99,
                name: '搜索结果',
                face: '',
                sign: '',
                attribute: 2,
              ),
            ],
          ),
    );
    await _pump(tester, service);
    final regularList = find.byKey(const Key('profile-relations-list'));
    await tester.drag(regularList, const Offset(0, -600));
    await tester.pumpAndSettle();
    final scrollable = tester.state<ScrollableState>(
      find.descendant(of: regularList, matching: find.byType(Scrollable)),
    );
    final offsetBefore = scrollable.position.pixels;
    expect(offsetBefore, greaterThan(100));

    await tester.enterText(
      find.byKey(const Key('profile-relations-search-input')),
      '搜索',
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('搜索结果'), findsOneWidget);
    expect(find.text('UP 0'), findsNothing);

    await tester.tap(find.byKey(const Key('profile-search-clear')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 170));
    await tester.pump();
    final restoredList = find.byKey(const Key('profile-relations-list'));
    final restoredScroll = tester.state<ScrollableState>(
      find.descendant(of: restoredList, matching: find.byType(Scrollable)),
    );
    expect(restoredScroll.position.pixels, closeTo(offsetBefore, 1.0));
    expect(restoredScroll.position.pixels, greaterThan(100));
    expect(tester.takeException(), isNull);
  });

  testWidgets('search results load more when scrolled near the bottom', (
    tester,
  ) async {
    final firstPage = List.generate(
      30,
      (index) => ProfileRelationUser(
        mid: 100 + index,
        name: '结果 UP $index',
        face: '',
        sign: '',
        attribute: 2,
      ),
    );
    final service = _FakeRelationService(
      searchPage: (name, page, orderType) async {
        if (page == 1) {
          return ProfileRelationPage(
            total: 31,
            hasMore: true,
            items: firstPage,
          );
        }
        return const ProfileRelationPage(
          total: 31,
          hasMore: false,
          items: [
            ProfileRelationUser(
              mid: 130,
              name: '第二页 UP',
              face: '',
              sign: '',
              attribute: 2,
            ),
          ],
        );
      },
    );
    await _pump(tester, service);
    await tester.enterText(
      find.byKey(const Key('profile-relations-search-input')),
      'UP',
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(service.searchRequests.map((item) => item.page), [1]);
    expect(find.text('第二页 UP'), findsNothing);

    await tester.drag(
      find.byKey(const Key('profile-relations-search-list')),
      const Offset(0, -2500),
    );
    await tester.pumpAndSettle();
    expect(service.searchRequests.map((item) => item.page), [1, 2]);
    expect(find.text('第二页 UP'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('default and custom group filters apply to search results', (
    tester,
  ) async {
    final service = _FakeRelationService(
      tags: const [
        ProfileRelationTag(tagId: -10, name: '特别关注', count: 20),
        ProfileRelationTag(tagId: 0, name: '默认分组', count: 2),
        ProfileRelationTag(tagId: 123, name: '好友', count: 5),
      ],
      searchPage: (name, page, orderType) async =>
          const ProfileRelationPage(
            total: 3,
            hasMore: false,
            items: [
              ProfileRelationUser(
                mid: 1,
                name: '默认 UP',
                face: '',
                sign: '',
                attribute: 2,
              ),
              ProfileRelationUser(
                mid: 2,
                name: '好友 UP',
                face: '',
                sign: '',
                attribute: 2,
                tag: '123',
              ),
              ProfileRelationUser(
                mid: 3,
                name: '特别 UP',
                face: '',
                sign: '',
                attribute: 2,
                special: true,
                tag: '-10',
              ),
            ],
          ),
    );
    await _pump(tester, service);
    await tester.tap(find.text('默认分组 2'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('profile-relations-search-input')),
      'UP',
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('默认 UP'), findsOneWidget);
    expect(find.text('好友 UP'), findsNothing);
    expect(find.text('特别 UP'), findsNothing);
    expect(find.text('默认分组'), findsOneWidget);

    await tester.tap(find.text('好友 5'));
    await tester.pumpAndSettle();
    expect(find.text('默认 UP'), findsNothing);
    expect(find.text('好友 UP'), findsOneWidget);
    expect(find.text('特别 UP'), findsNothing);
    expect(find.text('好友'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
