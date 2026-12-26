import 'package:bilipure/core/content/bili_home_service.dart';
import 'package:bilipure/models/account.dart';
import 'package:bilipure/models/bangumi_channel.dart';
import 'package:bilipure/models/home_channel.dart';
import 'package:bilipure/models/search_items.dart';
import 'package:bilipure/models/video_summary.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/home_channel_providers.dart';
import 'package:bilipure/ui/pages/home/home_page.dart';
import 'package:bilipure/ui/widgets/bili_video_sliver_grid.dart';
import 'package:bilipure/ui/widgets/skeleton/bili_skeleton_templates.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_content_service.dart';
import 'support/fake_home_service.dart';

class _FailingHomeService implements HomeService {
  @override
  Future<PagedItems<VideoSummary>> recommend({int freshIndex = 1}) async =>
      throw StateError('boom');

  @override
  Future<PagedItems<VideoSummary>> popular({int page = 1}) async =>
      throw StateError('boom');

  @override
  Future<PagedItems<VideoSummary>> regionPopular(
    int rid, {
    int page = 1,
  }) async => throw StateError('boom');

  @override
  Future<PagedItems<VideoSummary>> regionLatest(
    int rid, {
    int page = 1,
  }) async => throw StateError('boom');

  @override
  Future<BangumiShelfData> bangumiSeason(
    BangumiFilter filter, {
    int page = 1,
  }) async => throw StateError('boom');

  @override
  Future<List<BangumiTimelineDay>> bangumiTimeline(
    BangumiFilter filter,
  ) async => throw StateError('boom');

  @override
  Future<PagedItems<FollowedBangumi>> followedBangumi({
    required int mid,
    int page = 1,
  }) async => throw StateError('boom');
}

class _AnonymousAccount extends AccountController {
  @override
  Future<Account?> build() async => null;
}

void main() {
  testWidgets('video skeleton reuses the real grid geometry', (tester) async {
    tester.view.physicalSize = const Size(1000, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: HomeVideoSkeletonGrid())),
    );
    await tester.pump();

    final grid = tester.widget<GridView>(find.byType(GridView));
    final delegate =
        grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
    final expected = BiliVideoSliverGrid.metrics(
      1000,
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
      crossAxisSpacing: 20,
      mainAxisSpacing: 24,
    );
    expect(delegate.crossAxisCount, expected.columns);
    expect(delegate.crossAxisSpacing, expected.crossAxisSpacing);
    expect(delegate.mainAxisSpacing, expected.mainAxisSpacing);
    expect(delegate.mainAxisExtent, expected.mainAxisExtent);
    expect(grid.padding, expected.padding);
    // The grid now reserves 12px above the first card for the hover glow.
    expect(find.byType(AspectRatio), findsNWidgets(10));
    final skeletonTop = tester
        .getRect(find.byKey(const Key('home-video-skeleton')))
        .top;
    final firstCardTop = tester.getRect(find.byType(AspectRatio).first).top;
    expect(firstCardTop, closeTo(skeletonTop + 12, 0.5));
  });

  testWidgets('bangumi skeleton mirrors the follow + poster two-zone layout', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: HomeBangumiSkeleton()),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(BangumiFollowSkeletonGrid), findsOneWidget);
    final followRail = find.descendant(
      of: find.byType(BangumiFollowSkeletonGrid),
      matching: find.byType(ListView),
    );
    expect(followRail, findsOneWidget);
    final rail = tester.widget<ListView>(followRail);
    expect(rail.scrollDirection, Axis.horizontal);
    final grids = tester.widgetList<GridView>(find.byType(GridView)).toList();
    expect(grids, hasLength(1));
    final posters =
        grids[0].gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
    expect(posters.crossAxisCount, 6);
  });

  testWidgets('error unmounts the skeleton and shows a retry view', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountProvider.overrideWith(_AnonymousAccount.new),
          homeServiceProvider.overrideWith(
            (ref) async => _FailingHomeService(),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: HomePage())),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const Key('home-video-skeleton')), findsNothing);
    expect(find.textContaining('加载失败'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('loaded feed replaces the skeleton with cards', (tester) async {
    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountProvider.overrideWith(_AnonymousAccount.new),
          homeServiceProvider.overrideWith(
            (ref) async => FakeHomeService(videos: [sampleFeedVideo]),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: HomePage())),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const Key('home-video-skeleton')), findsNothing);
    expect(find.text(sampleFeedVideo.title), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
