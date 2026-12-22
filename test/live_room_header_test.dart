import 'package:bilipure/core/live/bili_live_service.dart';
import 'package:bilipure/core/live/live_session.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/models/live_room.dart';
import 'package:bilipure/ui/pages/live/live_player_page.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'live room header aligns owner, area pill and isolated viewer counters',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      final session = LiveSession(service: BiliLiveService(client));
      addTearDown(() {
        session.dispose();
        client.close();
      });
      const room = LiveRoom(
        roomId: 123,
        uid: 456,
        title: '测试直播',
        coverUrl: '',
        ownerName: 'CS-advent',
        ownerFace: '',
        areaName: 'CS2',
        parentAreaName: '网游',
        areaId: 86,
        parentAreaId: 2,
        online: 672000,
        onlineLabel: '67.2万',
        live: true,
      );
      // `online`/`onlineLabel` on the list room are the cumulative watched
      // value, never real-time online viewers. Online comes from the live
      // session state only after a real online-viewer update arrives.
      session
        ..room = room
        ..roomNotifier.value = room
        ..roomStatsNotifier.value = const LiveRoomStats(
          onlineCount: 20001,
          onlineCountText: '2万+',
          watchedNum: 164000,
          watchedText: '16.4万',
          likeCount: 286000,
          live: true,
        );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true, brightness: Brightness.dark),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 560,
                child: LiveRoomInfoCard(session: session),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('CS-advent'), findsOneWidget);
      expect(find.text('网游 · CS2'), findsOneWidget);
      expect(find.text('2万+'), findsOneWidget);
      expect(find.text('在线'), findsOneWidget);
      expect(find.text('16.4万'), findsOneWidget);
      expect(find.text('看过'), findsOneWidget);
      expect(find.text('28.6万'), findsOneWidget);
      expect(find.text('赞'), findsOneWidget);
      expect(find.textContaining('人在看'), findsNothing);
      expect(find.text('67.2万'), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);

      final cs = Theme.of(tester.element(find.text('网游 · CS2'))).colorScheme;
      final pillFinder = find.byWidgetPredicate(
        (widget) =>
            widget is DecoratedBox &&
            widget.decoration is BoxDecoration &&
            (widget.decoration as BoxDecoration).borderRadius ==
                BorderRadius.circular(6),
      );
      expect(pillFinder, findsOneWidget);
      final pillDecoration =
          tester.widget<DecoratedBox>(pillFinder).decoration as BoxDecoration;
      expect(pillDecoration.color, cs.surfaceContainerHighest);

      final pillSize = tester.getSize(pillFinder);
      final areaSize = tester.getSize(find.text('网游 · CS2'));
      expect(pillSize.width, closeTo(areaSize.width + 14, 0.1));
      expect(pillSize.height, closeTo(areaSize.height + 4, 0.1));
      expect(pillSize.width, lessThan(120));

      final ownerFinder = find.text('CS-advent');
      final headerRow = tester
          .widgetList<Row>(
            find.ancestor(of: ownerFinder, matching: find.byType(Row)),
          )
          .firstWhere(
            (row) =>
                row.mainAxisAlignment == MainAxisAlignment.start &&
                row.crossAxisAlignment == CrossAxisAlignment.center,
          );
      expect(headerRow.mainAxisAlignment, MainAxisAlignment.start);
      expect(headerRow.crossAxisAlignment, CrossAxisAlignment.center);
      expect(
        tester.getTopRight(ownerFinder).dx,
        lessThan(tester.getTopLeft(pillFinder).dx),
      );
      final ownerPillGap =
          tester.getTopLeft(pillFinder).dx - tester.getTopRight(ownerFinder).dx;
      expect(ownerPillGap, closeTo(8, 0.2));

      final dotFinder = find.byKey(const Key('live-room-online-dot'));
      expect(dotFinder, findsOneWidget);
      final dot = tester.widget<Container>(dotFinder);
      expect((dot.decoration as BoxDecoration).shape, BoxShape.circle);
      expect((dot.decoration as BoxDecoration).color, const Color(0xFFFF6B6B));
      final onlineTextFinder = find.byKey(const Key('live-room-online-count'));
      expect(
        tester.getTopLeft(dotFinder).dx - tester.getTopRight(pillFinder).dx,
        closeTo(10, 0.2),
      );
      expect(
        tester.getTopLeft(onlineTextFinder).dx,
        greaterThan(tester.getTopRight(dotFinder).dx),
      );

      final onlineText = tester.widget<Text>(onlineTextFinder);
      expect(onlineText.style?.fontSize, 12.5);
      expect(onlineText.style?.fontWeight, FontWeight.w600);
      expect(onlineText.style?.color, cs.onSurface);
      expect(onlineText.style?.fontFeatures?.single.feature, 'tnum');
      expect(onlineText.strutStyle?.forceStrutHeight, isTrue);

      final watchedText = tester.widget<Text>(
        find.byKey(const Key('live-room-watched-count')),
      );
      expect(watchedText.style?.fontFeatures?.single.feature, 'tnum');
      expect(watchedText.style?.color, cs.onSurface.withValues(alpha: 0.86));
      final likesText = tester.widget<Text>(
        find.byKey(const Key('live-room-like-count')),
      );
      expect(likesText.style?.fontFeatures?.single.feature, 'tnum');

      final suffixText = tester.widget<Text>(
        find.byKey(const Key('live-room-online-suffix')),
      );
      expect(suffixText.style?.fontSize, 11.5);
      expect(suffixText.style?.color, cs.onSurfaceVariant);

      final areaText = tester.widget<Text>(find.text('网游 · CS2'));
      expect(areaText.style?.fontSize, 11.5);
      expect(areaText.style?.fontWeight, FontWeight.w500);
      expect(areaText.style?.color, cs.onSurface.withValues(alpha: 0.85));

      final centers = [
        ownerFinder,
        find.text('网游 · CS2'),
        onlineTextFinder,
        find.byKey(const Key('live-room-online-suffix')),
        find.byKey(const Key('live-room-watched-count')),
        find.byKey(const Key('live-room-watched-suffix')),
        find.byKey(const Key('live-room-like-count')),
        find.byKey(const Key('live-room-like-suffix')),
      ].map((finder) => tester.getCenter(finder).dy).toList();
      for (final dy in centers) {
        expect((dy - centers.first).abs(), lessThan(0.8));
      }

      var notifications = 0;
      void listener() => notifications++;
      session.addListener(listener);
      addTearDown(() => session.removeListener(listener));

      session.roomStatsNotifier.value = session.roomStatsNotifier.value
          .copyWith(
            onlineCount: 25000,
            onlineCountText: '2.5万',
            watchedNum: 168000,
            watchedText: '16.8万',
            likeCount: 290000,
          );
      await tester.pump();
      expect(find.text('2.5万'), findsOneWidget);
      expect(find.text('16.8万'), findsOneWidget);
      expect(find.text('29.0万'), findsOneWidget);
      expect(notifications, 0);

      session.roomNotifier.value = room.copyWith(
        title: '新标题',
        parentAreaName: '网游',
        areaName: 'Dota2',
      );
      await tester.pump();
      expect(find.text('新标题'), findsOneWidget);
      expect(find.text('网游 · Dota2'), findsOneWidget);
      expect(notifications, 0);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true, brightness: Brightness.dark),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                child: LiveRoomInfoCard(session: session),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('2.5万'), findsOneWidget);
    },
  );
}
