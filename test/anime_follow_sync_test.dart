import 'package:bilipure/core/content/bili_home_service.dart';
import 'package:bilipure/core/content/profile_service.dart';
import 'package:bilipure/core/network/api_exception.dart';
import 'package:bilipure/core/widgets/pili_toast.dart';
import 'package:bilipure/features/anime/models/anime_item.dart';
import 'package:bilipure/features/anime/models/anime_watch_progress.dart';
import 'package:bilipure/features/anime/state/anime_follow_actions.dart';
import 'package:bilipure/features/anime/state/anime_progress_store.dart';
import 'package:bilipure/features/anime/state/anime_providers.dart';
import 'package:bilipure/models/account.dart';
import 'package:bilipure/models/bangumi_channel.dart';
import 'package:bilipure/models/home_channel.dart';
import 'package:bilipure/models/profile_info.dart';
import 'package:bilipure/models/profile_relation.dart';
import 'package:bilipure/models/search_items.dart';
import 'package:bilipure/models/video_summary.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/home_channel_providers.dart';
import 'package:bilipure/providers/profile_provider.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _SignedInAccount extends AccountController {
  @override
  Future<Account?> build() async => const Account(
    mid: 7,
    name: '测试用户',
    avatarUrl: '',
    vip: VipInfo(type: 0, status: 0),
  );
}

class _SignedOutAccount extends AccountController {
  @override
  Future<Account?> build() async => null;
}

class _TestProgressController extends AnimeProgressController {
  _TestProgressController(this._seed);

  final List<AnimeWatchProgress> _seed;

  @override
  Future<List<AnimeWatchProgress>> build() async {
    final records = await super.build();
    return [...records, ..._seed];
  }
}

class _MemoryProgressStore extends AnimeProgressStore {
  @override
  Future<List<AnimeWatchProgress>> load() async => const [];

  @override
  Future<void> save(List<AnimeWatchProgress> records) async {}
}

class _FakeHomeService implements HomeService {
  int followedCalls = 0;
  List<FollowedBangumi> items = const [];

  @override
  Future<PagedItems<FollowedBangumi>> followedBangumi({
    required int mid,
    int page = 1,
  }) async {
    followedCalls++;
    return PagedItems(items: items, page: page, hasMore: false);
  }

  @override
  Future<PagedItems<VideoSummary>> recommend({int freshIndex = 1}) =>
      throw UnimplementedError();

  @override
  Future<PagedItems<VideoSummary>> popular({int page = 1}) =>
      throw UnimplementedError();

  @override
  Future<PagedItems<VideoSummary>> regionPopular(int rid, {int page = 1}) =>
      throw UnimplementedError();

  @override
  Future<PagedItems<VideoSummary>> regionLatest(int rid, {int page = 1}) =>
      throw UnimplementedError();

  @override
  Future<BangumiShelfData> bangumiSeason(
    BangumiFilter filter, {
    int page = 1,
  }) => throw UnimplementedError();

  @override
  Future<List<BangumiTimelineDay>> bangumiTimeline(BangumiFilter filter) =>
      throw UnimplementedError();
}

class _RecordingProfileService implements ProfileService {
  final followedSeasonIds = <int>[];
  final unfollowedSeasonIds = <int>[];
  int bangumiCalls = 0;
  List<FollowedBangumi> bangumiItems = const [];
  Object? followError;

  @override
  Future<void> followBangumi(int seasonId, {CancelToken? cancelToken}) async {
    final error = followError;
    if (error != null) throw error;
    followedSeasonIds.add(seasonId);
  }

  @override
  Future<void> unfollowBangumi(int seasonId, {CancelToken? cancelToken}) async {
    unfollowedSeasonIds.add(seasonId);
  }

  @override
  Future<ProfileBangumiPage> bangumi(
    int mid, {
    int type = 1,
    int followStatus = 0,
    int page = 1,
    int pageSize = 24,
    CancelToken? cancelToken,
  }) async {
    bangumiCalls++;
    return ProfileBangumiPage(
      items: bangumiItems,
      error: null,
      total: bangumiItems.length,
      hasMore: false,
      type: type,
      followStatus: followStatus,
    );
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
  Future<ProfileFavoritePage> favoriteResources(
    int mediaId, {
    int page = 1,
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
  Future<void> setBangumiStatus({
    required int seasonId,
    required int status,
    CancelToken? cancelToken,
  }) => throw UnimplementedError();

  @override
  Future<List<ProfileUserSearchItem>> searchUsers(
    String keyword, {
    int page = 1,
  }) => throw UnimplementedError();
}

const _pgcItem = AnimeItem(
  key: 'pgc:400602',
  title: '葬送的芙莉莲',
  coverUrl: 'https://i0.hdslb.com/cover.jpg',
  seasonId: 400602,
  source: AnimeCatalogSource.pgc,
);

const _followedEntry = FollowedBangumi(
  seasonId: 400602,
  seasonType: 1,
  title: '葬送的芙莉莲',
  coverUrl: 'https://i0.hdslb.com/cover.jpg',
  url: 'https://www.bilibili.com/bangumi/play/ss400602',
  progressText: '',
  totalEpisodes: 28,
);

Future<ProviderContainer> _pumpFollowButton(
  WidgetTester tester, {
  required bool signedIn,
  required _RecordingProfileService profileService,
  required _FakeHomeService homeService,
  List<AnimeWatchProgress> initialProgress = const [],
}) async {
  final container = ProviderContainer(
    overrides: [
      accountProvider.overrideWith(
        signedIn ? _SignedInAccount.new : _SignedOutAccount.new,
      ),
      profileServiceProvider.overrideWith((ref) async => profileService),
      homeServiceProvider.overrideWith((ref) async => homeService),
      animeProgressStoreProvider.overrideWithValue(_MemoryProgressStore()),
      animeProgressProvider.overrideWith(
        () => _TestProgressController(initialProgress),
      ),
    ],
  );
  addTearDown(container.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(
          body: Consumer(
            builder: (context, ref, _) {
              final records =
                  ref.watch(animeProgressProvider).asData?.value ??
                  const <AnimeWatchProgress>[];
              final accountFollowed =
                  ref.watch(bangumiFollowProvider).asData?.value.items ??
                  const <FollowedBangumi>[];
              final followed = isAnimeFollowed(
                records,
                _pgcItem,
                accountFollowed: accountFollowed,
              );
              return ElevatedButton(
                key: const Key('follow-btn'),
                onPressed: () => toggleAnimeFollow(
                  context,
                  ref,
                  _pgcItem,
                  accountFollowed: accountFollowed,
                ),
                child: Text(followed ? '已追番' : '加入追番'),
              );
            },
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

void main() {
  testWidgets(
    'signed-in PGC follow syncs to account API and invalidates follow providers',
    (tester) async {
      final profileService = _RecordingProfileService();
      final homeService = _FakeHomeService();
      final container = await _pumpFollowButton(
        tester,
        signedIn: true,
        profileService: profileService,
        homeService: homeService,
      );

      final query = (mid: 7, type: 1, status: 0);
      final bangumiSub = container.listen(
        profileBangumiProvider(query),
        (_, _) {},
      );
      final countSub = container.listen(
        profileBangumiCountProvider(7),
        (_, _) {},
      );
      addTearDown(bangumiSub.close);
      addTearDown(countSub.close);
      await tester.pumpAndSettle();

      final initialFollowCalls = homeService.followedCalls;
      final initialBangumiCalls = profileService.bangumiCalls;

      await tester.tap(find.byKey(const Key('follow-btn')));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(profileService.followedSeasonIds, [400602]);
      expect(find.text('已追番'), findsOneWidget);
      expect(find.text('已追番「葬送的芙莉莲」'), findsOneWidget);
      expect(
        container.read(animeProgressProvider).asData?.value.any(
          (r) => r.key == 'catalog:pgc:400602' && r.followed,
        ),
        isTrue,
      );
      expect(homeService.followedCalls, greaterThan(initialFollowCalls));
      expect(profileService.bangumiCalls, greaterThan(initialBangumiCalls));

      await container.read(animeProgressProvider.notifier).flush();
      PiliToast.dismiss();
      await tester.pump();
    },
  );

  testWidgets(
    'signed-in PGC unfollow works even when item is only in account follow list',
    (tester) async {
      final profileService = _RecordingProfileService()
        ..bangumiItems = const [_followedEntry];
      final homeService = _FakeHomeService()..items = const [_followedEntry];
      final container = await _pumpFollowButton(
        tester,
        signedIn: true,
        profileService: profileService,
        homeService: homeService,
      );

      final query = (mid: 7, type: 1, status: 0);
      final bangumiSub = container.listen(
        profileBangumiProvider(query),
        (_, _) {},
      );
      final countSub = container.listen(
        profileBangumiCountProvider(7),
        (_, _) {},
      );
      addTearDown(bangumiSub.close);
      addTearDown(countSub.close);
      await tester.pumpAndSettle();

      expect(find.text('已追番'), findsOneWidget);
      final initialFollowCalls = homeService.followedCalls;
      final initialBangumiCalls = profileService.bangumiCalls;

      homeService.items = const [];
      profileService.bangumiItems = const [];

      await tester.tap(find.byKey(const Key('follow-btn')));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(profileService.unfollowedSeasonIds, [400602]);
      expect(find.text('加入追番'), findsOneWidget);
      expect(find.text('已取消追番'), findsOneWidget);
      expect(homeService.followedCalls, greaterThan(initialFollowCalls));
      expect(profileService.bangumiCalls, greaterThan(initialBangumiCalls));

      await container.read(animeProgressProvider.notifier).flush();
      PiliToast.dismiss();
      await tester.pump();
    },
  );

  testWidgets(
    'signed-in PGC follow error keeps local state clean and shows failure toast',
    (tester) async {
      final profileService = _RecordingProfileService()
        ..followError = BiliApiException(-101, '账号未登录');
      final homeService = _FakeHomeService();
      final container = await _pumpFollowButton(
        tester,
        signedIn: true,
        profileService: profileService,
        homeService: homeService,
      );

      await tester.tap(find.byKey(const Key('follow-btn')));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(profileService.followedSeasonIds, isEmpty);
      expect(find.text('加入追番'), findsOneWidget);
      expect(find.text('追番失败：账号未登录'), findsOneWidget);
      expect(
        container.read(animeProgressProvider).asData?.value ?? const [],
        isEmpty,
      );

      PiliToast.dismiss();
      await tester.pump();
    },
  );

  testWidgets(
    'signed-out PGC follow keeps local record only and shows guest hint toast',
    (tester) async {
      final profileService = _RecordingProfileService();
      final homeService = _FakeHomeService();
      final container = await _pumpFollowButton(
        tester,
        signedIn: false,
        profileService: profileService,
        homeService: homeService,
      );

      await tester.tap(find.byKey(const Key('follow-btn')));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(profileService.followedSeasonIds, isEmpty);
      expect(find.text('已追番'), findsOneWidget);
      expect(find.text('已加入本地追番（登录 B 站后可同步至账号）'), findsOneWidget);

      await container.read(animeProgressProvider.notifier).flush();
      PiliToast.dismiss();
      await tester.pump();
    },
  );

  test(
    'ProfileBangumiController.unfollow invalidates bangumiFollowProvider and removes local follow',
    () async {
      final profileService = _RecordingProfileService()
        ..bangumiItems = const [_followedEntry];
      final homeService = _FakeHomeService()..items = const [_followedEntry];
      final seed = AnimeWatchProgress(
        key: 'catalog:pgc:400602',
        kind: 'catalog',
        title: '葬送的芙莉莲',
        coverUrl: '',
        seasonId: 400602,
        followed: true,
        updatedAt: DateTime(2026, 12, 9),
      );
      final container = ProviderContainer(
        overrides: [
          accountProvider.overrideWith(_SignedInAccount.new),
          profileServiceProvider.overrideWith((ref) async => profileService),
          homeServiceProvider.overrideWith((ref) async => homeService),
          animeProgressStoreProvider.overrideWithValue(_MemoryProgressStore()),
          animeProgressProvider.overrideWith(
            () => _TestProgressController([seed]),
          ),
        ],
      );
      addTearDown(container.dispose);

      final query = (mid: 7, type: 1, status: 0);
      await container.read(accountProvider.future);
      await container.read(animeProgressProvider.future);
      final followSub = container.listen(bangumiFollowProvider, (_, _) {});
      final profileSub = container.listen(
        profileBangumiProvider(query),
        (_, _) {},
      );
      addTearDown(followSub.close);
      addTearDown(profileSub.close);
      await container.read(bangumiFollowProvider.future);
      await container.read(profileBangumiProvider(query).future);

      final callsBefore = homeService.followedCalls;
      homeService.items = const [];

      await container
          .read(profileBangumiProvider(query).notifier)
          .unfollow(_followedEntry);
      await container.read(bangumiFollowProvider.future);

      expect(profileService.unfollowedSeasonIds, [400602]);
      expect(homeService.followedCalls, greaterThan(callsBefore));
      expect(
        container.read(animeProgressProvider).asData?.value ?? const [],
        isEmpty,
      );

      await container.read(animeProgressProvider.notifier).flush();
    },
  );
}
