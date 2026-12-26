import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/player/player_session.dart';
import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/models/player_v2_meta.dart';
import 'package:bilipure/models/video_detail.dart';
import 'package:bilipure/ui/pages/player/player_sidebar.dart';
import 'package:bilipure/ui/widgets/floating_glass_player_dock.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('VideoChapter / PlayerV2Meta', () {
    test('parses real view_points schema, filters invalid entries and sorts', () {
      final meta = PlayerV2Meta.fromJson({
        'view_points': [
          {
            'type': 2,
            'from': 166,
            'to': 269,
            'content': 'GenMedia：从视频到图像',
            'imgUrl': 'http://i0.hdslb.com/bfs/vchapter/1_166.jpg',
          },
          {
            // Non-chapter type must be ignored.
            'type': 1,
            'from': 10,
            'to': 20,
            'content': '高能事件',
          },
          {
            // Empty title / reversed range must be ignored.
            'type': 2,
            'from': 50,
            'to': 50,
            'content': '无效段',
          },
          {
            'type': 2,
            'from': 42,
            'to': 166,
            'content': '  Seedance2.6升级  ',
          },
          {
            'type': 2,
            'from': 0,
            'to': 42,
            'content': '开场引言',
          },
        ],
      });

      expect(meta.chapters.map((c) => c.title).toList(), [
        '开场引言',
        'Seedance2.6升级',
        'GenMedia：从视频到图像',
      ]);
      expect(meta.chapters[0].from, Duration.zero);
      expect(meta.chapters[1].from, const Duration(seconds: 42));
      expect(meta.chapters[2].to, const Duration(seconds: 269));
    });

    test('drops single-segment view_points so no redundant UI appears', () {
      final meta = PlayerV2Meta.fromJson({
        'view_points': [
          {'type': 2, 'from': 0, 'to': 100, 'content': '整段'},
        ],
      });
      expect(meta.chapters, isEmpty);
    });
  });

  group('Chapters UI', () {
    PlayerSession buildSession(BiliDioClient client) {
      final session = PlayerSession(service: BiliPlaybackService(client));
      session.video = const VideoDetail(
        aid: 1,
        bvid: 'BV1C1SFzLEN3',
        title: '测试视频',
        tid: 1,
        cid: 100,
        duration: Duration(seconds: 300),
        pic: '',
        ownerName: 'UP',
        ownerFace: '',
        description: '',
        viewCount: 1,
        danmakuCount: 0,
        pages: [],
      );
      session.duration = const Duration(seconds: 300);
      session.chapters = const [
        VideoChapter(
          from: Duration.zero,
          to: Duration(seconds: 60),
          title: '开场引言',
        ),
        VideoChapter(
          from: Duration(seconds: 60),
          to: Duration(seconds: 180),
          title: '核心对比',
        ),
        VideoChapter(
          from: Duration(seconds: 180),
          to: Duration(seconds: 300),
          title: '总结',
        ),
      ];
      return session;
    }

    testWidgets(
      'StealthProgressBar draws dividers and FilmstripPreview prefers chapter title',
      (tester) async {
        final client = BiliDioClient(cookies: CookieService(CookieJar()));
        final session = buildSession(client);
        addTearDown(() {
          session.dispose();
          client.close();
        });

        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.build(Brightness.dark),
            home: Scaffold(
              body: SizedBox(
                width: 1000,
                height: 560,
                child: FloatingGlassPlayerDock(session: session),
              ),
            ),
          ),
        );
        await tester.pump();

        // 3 chapters => 2 internal dividers (start at 0 skipped).
        expect(
          find.byWidgetPredicate(
            (w) =>
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.startsWith(
                  'player-chapter-divider-',
                ),
          ),
          findsNWidgets(2),
        );

        final hitArea = find.byKey(const Key('player-progress-hit-area'));
        final rect = tester.getRect(hitArea);
        final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await gesture.addPointer(location: Offset.zero);
        addTearDown(gesture.removePointer);
        // Hover at 40% of 300s = 120s -> inside '核心对比'.
        await gesture.moveTo(Offset(rect.left + rect.width * 0.4, rect.center.dy));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('核心对比'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'PlayerSidebar lists chapters, tracks active position and seeks on tap',
      (tester) async {
        final client = BiliDioClient(cookies: CookieService(CookieJar()));
        final session = buildSession(client);
        session.sidebarTab = 2;
        session.positionNotifier.value = const Duration(seconds: 75);
        addTearDown(() {
          session.dispose();
          client.close();
        });

        Duration? sought;
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: AppTheme.build(Brightness.dark),
              home: Scaffold(
                body: SizedBox(
                  width: 360,
                  height: 640,
                  child: PlayerSidebar(
                    session: session,
                    onSeek: (target) => sought = target,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.byKey(const Key('player-chapters-section')), findsOneWidget);
        expect(find.text('分段章节'), findsOneWidget);
        expect(find.text('3 段'), findsOneWidget);
        expect(find.text('01:00'), findsOneWidget);
        expect(
          tester
              .widget<ListTile>(find.byKey(const Key('player-chapter-1')))
              .selected,
          isTrue,
        );

        // Position moves into chapter 2 without rebuilding the whole sidebar.
        session.positionNotifier.value = const Duration(seconds: 210);
        await tester.pump();
        expect(
          tester
              .widget<ListTile>(find.byKey(const Key('player-chapter-2')))
              .selected,
          isTrue,
        );

        await tester.tap(find.byKey(const Key('player-chapter-1')));
        await tester.pump();
        expect(sought, const Duration(seconds: 60));
        expect(tester.takeException(), isNull);
      },
    );
  });
}
