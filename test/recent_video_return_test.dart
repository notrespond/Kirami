import 'package:bilipure/models/account.dart';
import 'package:bilipure/models/message_models.dart';
import 'package:bilipure/models/player_route_preview.dart';
import 'package:bilipure/models/watch_later_item.dart';
import 'package:bilipure/providers/account_provider.dart';
import 'package:bilipure/providers/message_provider.dart';
import 'package:bilipure/providers/recent_video_provider.dart';
import 'package:bilipure/providers/watch_later_provider.dart';
import 'package:bilipure/ui/shell/window_title_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

class _AnonymousAccountController extends AccountController {
  @override
  Future<Account?> build() async => null;
}

class _EmptyWatchLaterController extends WatchLaterController {
  @override
  Future<List<WatchLaterItem>> build() async => const [];
}

class _EmptyUnreadController extends MessageUnreadController {
  @override
  Future<MessageUnreadSummary> build() async => const MessageUnreadSummary();
}

void main() {
  const bvidA = 'BV100000000A';
  const bvidB = 'BV100000000B';
  const bvidC = 'BV100000000C';

  group('RecentVideoEntry & RecentVideoController', () {
    test('resumeSeconds and routeUri enforce progress thresholds and omit playlist', () {
      const tooEarly = RecentVideoEntry(
        bvid: bvidA,
        cid: 222,
        position: Duration(seconds: 2),
        duration: Duration(seconds: 120),
      );
      expect(tooEarly.resumeSeconds, isNull);
      expect(tooEarly.routeUri, '/player?bvid=$bvidA&cid=222');

      const mid = RecentVideoEntry(
        bvid: bvidA,
        cid: 222,
        position: Duration(seconds: 85),
        duration: Duration(seconds: 120),
      );
      expect(mid.resumeSeconds, 85);
      expect(mid.routeUri, '/player?bvid=$bvidA&cid=222&t=85');
      expect(mid.routeUri, isNot(contains('playlist=')));

      const nearEnd = RecentVideoEntry(
        bvid: bvidA,
        position: Duration(seconds: 118),
        duration: Duration(seconds: 120),
      );
      expect(nearEnd.resumeSeconds, isNull);

      const completed = RecentVideoEntry(
        bvid: bvidA,
        position: Duration(seconds: 85),
        duration: Duration(seconds: 120),
        completed: true,
      );
      expect(completed.resumeSeconds, isNull);
      expect(completed.routeUri, '/player?bvid=$bvidA');

      const noDuration = RecentVideoEntry(
        bvid: bvidA,
        position: Duration(seconds: 40),
      );
      expect(noDuration.resumeSeconds, 40);
      expect(noDuration.routeUri, '/player?bvid=$bvidA&t=40');
    });

    test('outside player keeps stack intact on return', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(recentVideoProvider.notifier);

      notifier.recordOpen(bvid: bvidA, title: '视频A', ownerName: 'UP主A');
      notifier.updateSnapshot(
        bvid: bvidA,
        aid: 101,
        cid: 222,
        position: const Duration(seconds: 85),
        duration: const Duration(seconds: 240),
      );

      final target = container
          .read(recentVideoProvider)
          .returnTarget(currentPlayerBvid: null);
      expect(target?.bvid, bvidA);
      expect(target?.cid, 222);
      expect(target?.resumeSeconds, 85);

      final consumed = notifier.consumeReturnTarget(currentPlayerBvid: null);
      expect(consumed?.bvid, bvidA);
      expect(container.read(recentVideoProvider).entries.map((e) => e.bvid), [
        bvidA,
      ]);
    });

    test('inside player pops current video and updateSnapshot never re-pushes it', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(recentVideoProvider.notifier);

      notifier.recordOpen(bvid: bvidA, title: '视频A');
      notifier.updateSnapshot(
        bvid: bvidA,
        cid: 111,
        position: const Duration(seconds: 42),
        duration: const Duration(seconds: 300),
      );
      notifier.recordOpen(bvid: bvidB, title: '视频B');

      expect(
        container
            .read(recentVideoProvider)
            .returnTarget(currentPlayerBvid: bvidB)
            ?.bvid,
        bvidA,
      );

      final consumed = notifier.consumeReturnTarget(currentPlayerBvid: bvidB);
      expect(consumed?.bvid, bvidA);
      expect(container.read(recentVideoProvider).entries.map((e) => e.bvid), [
        bvidA,
      ]);

      // Simulated late dispose snapshot from popped video B must be a no-op.
      notifier.updateSnapshot(
        bvid: bvidB,
        cid: 333,
        position: const Duration(seconds: 99),
        duration: const Duration(seconds: 500),
      );
      expect(container.read(recentVideoProvider).entries.map((e) => e.bvid), [
        bvidA,
      ]);
      expect(
        container
            .read(recentVideoProvider)
            .returnTarget(currentPlayerBvid: bvidA),
        isNull,
      );
    });

    test('supports multi-step stack, deduplication, and maxEntries cap', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(recentVideoProvider.notifier);

      notifier.recordOpen(bvid: bvidA, title: '视频A', aid: 1);
      notifier.recordOpen(bvid: bvidB, title: '视频B');
      notifier.recordOpen(bvid: bvidC, title: '视频C');

      // Stepping back from C -> B -> A -> null.
      expect(notifier.consumeReturnTarget(currentPlayerBvid: bvidC)?.bvid, bvidB);
      expect(notifier.consumeReturnTarget(currentPlayerBvid: bvidB)?.bvid, bvidA);
      expect(notifier.consumeReturnTarget(currentPlayerBvid: bvidA), isNull);

      // Re-opening A moves it to the top and keeps previous metadata.
      notifier.recordOpen(bvid: bvidB, title: '视频B');
      notifier.recordOpen(bvid: bvidA);
      final entries = container.read(recentVideoProvider).entries;
      expect(entries.map((e) => e.bvid), [bvidB, bvidA]);
      expect(entries.last.title, '视频A');
      expect(entries.last.aid, 1);

      // Capping at maxEntries keeps the most recent 20 videos.
      notifier.clear();
      for (var i = 0; i < 25; i++) {
        final suffix = i.toString().padLeft(10, '0');
        notifier.recordOpen(bvid: 'BV$suffix', title: '视频$i');
      }
      final capped = container.read(recentVideoProvider).entries;
      expect(capped.length, RecentVideoController.maxEntries);
      expect(capped.first.bvid, 'BV0000000005');
      expect(capped.last.bvid, 'BV0000000024');
    });

    test('skips redundant state emissions on identical recordOpen and updateSnapshot', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      var notifications = 0;
      container.listen<RecentVideoState>(recentVideoProvider, (_, _) {
        notifications++;
      });

      final notifier = container.read(recentVideoProvider.notifier);
      notifier.recordOpen(bvid: bvidA, aid: 10, cid: 20, title: '视频A');
      expect(notifications, 1);

      notifier.recordOpen(bvid: bvidA, aid: 10, cid: 20, title: '视频A');
      expect(notifications, 1);

      notifier.updateSnapshot(
        bvid: bvidA,
        aid: 10,
        cid: 20,
        title: '视频A',
        position: Duration.zero,
        duration: Duration.zero,
        completed: false,
      );
      expect(notifications, 1);

      notifier.updateSnapshot(
        bvid: bvidA,
        position: const Duration(seconds: 15),
      );
      expect(notifications, 2);

      notifier.updateSnapshot(
        bvid: bvidA,
        position: const Duration(seconds: 15),
      );
      expect(notifications, 2);
    });
  });

  group('WindowTitleBar return-previous-video button', () {
    Future<({GoRouter router, ProviderContainer container, List<({String uri, Object? extra})> visits})>
    pumpTitleBarApp(
      WidgetTester tester, {
      required Size size,
      String initialLocation = '/',
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final visits = <({String uri, Object? extra})>[];
      final router = GoRouter(
        initialLocation: initialLocation,
        routes: [
          ShellRoute(
            builder: (context, state, child) {
              visits.add((uri: state.uri.toString(), extra: state.extra));
              final bvid = state.uri.path == '/player'
                  ? state.uri.queryParameters['bvid']
                  : null;
              return Scaffold(
                body: Column(
                  children: [
                    WindowTitleBar(
                      compact: size.width < 768,
                      currentPlayerBvid: bvid,
                      onSearch: (_) {},
                      onDirect: (_) {},
                      onVodSearch: (_) {},
                    ),
                    Expanded(child: child),
                  ],
                ),
              );
            },
            routes: [
              GoRoute(path: '/', builder: (_, _) => const SizedBox.shrink()),
              GoRoute(
                path: '/watch-later',
                builder: (_, _) => const SizedBox.shrink(),
              ),
              GoRoute(
                path: '/player',
                builder: (_, _) => const SizedBox.shrink(),
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);

      final container = ProviderContainer(
        overrides: [
          accountProvider.overrideWith(_AnonymousAccountController.new),
          watchLaterProvider.overrideWith(_EmptyWatchLaterController.new),
          messageUnreadProvider.overrideWith(_EmptyUnreadController.new),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      return (router: router, container: container, visits: visits);
    }

    testWidgets('hidden on cold start', (tester) async {
      await pumpTitleBarApp(tester, size: const Size(1120, 720));
      expect(find.byKey(const Key('top-return-previous-video')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('watch-later return restores cid, position, and preview then hides', (tester) async {
      final env = await pumpTitleBarApp(
        tester,
        size: const Size(1120, 720),
        initialLocation: '/watch-later',
      );
      final notifier = env.container.read(recentVideoProvider.notifier);
      notifier.recordOpen(bvid: bvidA);
      notifier.updateSnapshot(
        bvid: bvidA,
        aid: 42,
        cid: 222,
        title: '测试视频A',
        ownerName: 'UP主A',
        ownerMid: 7,
        position: const Duration(seconds: 85),
        duration: const Duration(seconds: 240),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final button = find.byKey(const Key('top-return-previous-video'));
      expect(button, findsOneWidget);
      expect(find.text('上个视频'), findsOneWidget);
      expect(find.byTooltip('返回上个视频：测试视频A · 01:25'), findsOneWidget);

      await tester.tap(button);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      final lastVisit = env.visits.last;
      expect(lastVisit.uri, '/player?bvid=$bvidA&cid=222&t=85');
      expect(lastVisit.extra, isA<PlayerRoutePreview>());
      final preview = lastVisit.extra! as PlayerRoutePreview;
      expect(preview.bvid, bvidA);
      expect(preview.title, '测试视频A');
      expect(preview.upName, 'UP主A');
      expect(preview.cid, 222);

      // Once back on video A with no earlier video, button hides.
      expect(button, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('inside player steps back from B to A and hides on A', (tester) async {
      final env = await pumpTitleBarApp(
        tester,
        size: const Size(1120, 720),
        initialLocation: '/player?bvid=$bvidB',
      );
      final notifier = env.container.read(recentVideoProvider.notifier);
      notifier.recordOpen(bvid: bvidA, title: '视频A');
      notifier.updateSnapshot(
        bvid: bvidA,
        cid: 111,
        position: const Duration(seconds: 30),
        duration: const Duration(seconds: 180),
      );
      notifier.recordOpen(bvid: bvidB, title: '视频B');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final button = find.byKey(const Key('top-return-previous-video'));
      expect(button, findsOneWidget);
      await tester.tap(button);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(env.visits.last.uri, '/player?bvid=$bvidA&cid=111&t=30');
      expect(env.container.read(recentVideoProvider).entries.map((e) => e.bvid), [
        bvidA,
      ]);
      expect(button, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('switches to icon-only below 960px and compact without overflow', (tester) async {
      for (final width in [800.0, 640.0]) {
        final env = await pumpTitleBarApp(
          tester,
          size: Size(width, 720),
          initialLocation: '/watch-later',
        );
        env.container.read(recentVideoProvider.notifier).recordOpen(
          bvid: bvidA,
          title: '窄屏测试',
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        final button = find.byKey(const Key('top-return-previous-video'));
        expect(button, findsOneWidget);
        expect(find.text('上个视频'), findsNothing);
        expect(tester.getSize(button), const Size(34, 34));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }
    });
  });
}
