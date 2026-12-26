import 'package:bilipure/models/account.dart';
import 'package:bilipure/models/bangumi_channel.dart';
import 'package:bilipure/models/video_summary.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/home_channel_providers.dart';
import 'package:bilipure/ui/pages/home/home_page.dart';
import 'package:bilipure/ui/widgets/bangumi_follow_card.dart';
import 'package:bilipure/ui/widgets/bangumi_poster_card.dart';
import 'package:bilipure/ui/widgets/bili_network_image.dart';
import 'package:bilipure/ui/widgets/bili_video_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_home_service.dart';

void main() {
  Future<void> mount(
    WidgetTester tester,
    FakeHomeService service, {
    Account? account,
    Size size = const Size(1120, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          homeServiceProvider.overrideWith((ref) async => service),
          accountProvider.overrideWith(
            () => account == null ? _AnonymousAccount() : _SignedInAccount(),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: HomePage())),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('home feed uses uniform cards without a hero block', (
    tester,
  ) async {
    final videos = List<VideoSummary>.generate(
      6,
      (index) => VideoSummary(
        bvid: 'BV1GJ411x7h${index + 1}',
        title: 'Sample video $index',
        coverUrl: '',
        ownerName: 'UP $index',
        durationText: '0${index + 1}:20',
        viewCount: 1000 + index,
        danmakuCount: 10 + index,
      ),
    );
    final service = FakeHomeService(videos: videos);
    await mount(tester, service);
    expect(find.byKey(const Key('bento-hero')), findsNothing);
    expect(find.byType(BiliVideoCard), findsAtLeastNWidgets(4));
    expect(tester.takeException(), isNull);
  });

  testWidgets('channel tools request independent feeds', (tester) async {
    final service = FakeHomeService();
    await mount(tester, service);
    await tester.tap(find.byKey(const Key('home-channel-game')));
    await tester.pumpAndSettle();
    expect(service.regionPopularCalls, contains(4));
    await tester.tap(find.byKey(const Key('region-sort-latest')));
    await tester.pumpAndSettle();
    expect(service.regionLatestCalls, contains(4));
    expect(tester.takeException(), isNull);
  });

  testWidgets('换一换 advances to the next region page and wraps', (tester) async {
    final service = FakeHomeService();
    await mount(tester, service);
    await tester.tap(find.byKey(const Key('home-channel-game')));
    await tester.pumpAndSettle();
    expect(service.regionPopularPages, [1]);

    await tester.tap(find.byKey(const Key('home-refresh')));
    await tester.pumpAndSettle();
    expect(service.regionPopularPages, [1, 2]);

    // The fake reports no more pages, so the next refresh wraps to page 1.
    await tester.tap(find.byKey(const Key('home-refresh')));
    await tester.pumpAndSettle();
    expect(service.regionPopularPages, [1, 2, 1]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('bangumi channel renders followed shelf and poster grid', (
    tester,
  ) async {
    final service = FakeHomeService(
      posters: const [
        BangumiPosterItem(
          seasonId: 1,
          seasonType: 1,
          title: 'Poster',
          coverUrl: '',
          episodesText: '全12话',
          url: 'https://www.bilibili.com/bangumi/play/ss1',
          score: 9.6,
        ),
      ],
      followed: const [
        FollowedBangumi(
          seasonId: 2,
          seasonType: 4,
          title: 'Followed',
          coverUrl: '',
          url: 'https://www.bilibili.com/bangumi/play/ss2',
          progressText: '看到第 3 话 / 全 12 话',
          totalEpisodes: 12,
        ),
      ],
    );
    await mount(
      tester,
      service,
      account: const Account(
        mid: 2,
        name: 'Test',
        avatarUrl: '',
        vip: VipInfo(type: 0, status: 0),
      ),
    );
    await tester.tap(find.byKey(const Key('home-channel-bangumi')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('bangumi-follow-rail')), findsOneWidget);
    expect(find.byKey(const Key('bangumi-follow-view-all')), findsOneWidget);
    expect(find.byType(BangumiFollowCard), findsOneWidget);
    expect(find.byType(BangumiPosterCard), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(BangumiPosterCard),
        matching: find.text('番剧'),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(BangumiFollowCard),
        matching: find.textContaining('国创 · '),
      ),
      findsOneWidget,
    );
    final posterImage = tester.widget<BiliNetworkImage>(
      find
          .descendant(
            of: find.byType(BangumiPosterCard),
            matching: find.byType(BiliNetworkImage),
          )
          .first,
    );
    expect(posterImage.preset, BiliImagePreset.bangumiPoster);
    expect(posterImage.url, isNot(contains('@')));
    expect(find.byKey(const Key('bangumi-filter-all')), findsOneWidget);
    await tester.tap(find.byKey(const Key('bangumi-filter-guochuang')));
    await tester.pumpAndSettle();
    expect(service.seasonCalls, contains('guochuang'));
    await tester.tap(find.byKey(const Key('bangumi-schedule-monday')));
    await tester.pumpAndSettle();
    expect(service.timelineCalls, contains('guochuang'));
    expect(find.text('新番时间表 · 周一'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('bangumi channel fits a narrow desktop viewport', (tester) async {
    final service = FakeHomeService();
    await mount(
      tester,
      service,
      account: const Account(
        mid: 2,
        name: 'Test',
        avatarUrl: '',
        vip: VipInfo(type: 0, status: 0),
      ),
      size: const Size(360, 720),
    );
    await tester.tap(find.byKey(const Key('home-channel-bangumi')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('bangumi-filter-all')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _AnonymousAccount extends AccountController {
  @override
  Future<Never?> build() async => null;
}

class _SignedInAccount extends AccountController {
  @override
  Future<Account> build() async => const Account(
    mid: 2,
    name: 'Test',
    avatarUrl: '',
    vip: VipInfo(type: 0, status: 0),
  );
}
