import 'package:bilipure/models/live_room.dart';
import 'package:bilipure/ui/widgets/bili_video_card.dart';
import 'package:bilipure/ui/widgets/live_room_card.dart';
import 'package:bilipure/ui/widgets/media_card_hover.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _videoCard({
  double width = 300,
  bool showAuthor = true,
  String title = '这是一个测试视频标题',
  double? height,
}) {
  return ProviderScope(
    child: MaterialApp(
      theme: ThemeData(
        brightness: Brightness.light,
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF4A7DFF)),
      ),
      home: Scaffold(
        backgroundColor: const Color(0xFFF1F5F9),
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            height: height,
            child: BiliVideoCard(
              video: BiliVideoItemData(
                id: title,
                bvid: '',
                title: title,
                upName: '测试UP主',
                viewsText: '1.2万',
                duration: '01:30',
                badge: '动画',
                publishedText: '3天前',
              ),
              showAuthor: showAuthor,
              onTap: () {},
            ),
          ),
        ),
      ),
    ),
  );
}

Widget _liveCard({double width = 300, double? height, String title = '直播标题'}) {
  return ProviderScope(
    child: MaterialApp(
      theme: ThemeData(
        brightness: Brightness.light,
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF4A7DFF)),
      ),
      home: Scaffold(
        backgroundColor: const Color(0xFFF1F5F9),
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            height: height,
            child: LiveRoomCard(
              room: LiveRoom(
                roomId: 1,
                uid: 1,
                title: title,
                coverUrl: '',
                ownerName: '主播',
                ownerFace: '',
                areaName: 'CS2',
                parentAreaName: '网游',
                areaId: 86,
                parentAreaId: 2,
                online: 1234,
                live: true,
              ),
              onTap: () {},
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets(
    'video card owns one opaque surface for background, border, shadow and radius',
    (tester) async {
      tester.view.physicalSize = const Size(700, 500);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final estimated = BiliVideoCard.estimatedHeight(300);
      await tester.pumpWidget(_videoCard(height: estimated));
      await tester.pumpAndSettle();

      final surfaceFinder = find.byType(MediaCardSurface);
      expect(surfaceFinder, findsOneWidget);
      final frameFinder = find.byKey(const Key('video-card-hover-frame'));
      expect(frameFinder, findsOneWidget);
      final rectBefore = tester.getRect(frameFinder);
      expect(rectBefore.height, closeTo(estimated, 0.01));
      expect(tester.getRect(find.byType(BiliVideoCard)), rectBefore);

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
      await tester.pump();
      await gesture.moveTo(tester.getCenter(frameFinder));
      await tester.pumpAndSettle();

      final frame = tester.widget<AnimatedContainer>(frameFinder);
      expect(frame.foregroundDecoration, isNull);
      expect(frame.clipBehavior, Clip.antiAlias);
      expect(frame.transform, isNull);
      expect(frame.duration, kMediaCardHoverDuration);
      expect(frame.curve, kMediaCardHoverCurve);
      expect(tester.getRect(frameFinder), rectBefore);
      final decoration = frame.decoration! as BoxDecoration;
      expect(decoration.border, isNotNull);
      expect((decoration.border! as Border).top.width, 1);
      final gradient = decoration.gradient! as LinearGradient;
      expect(gradient.colors.every((color) => color.a == 1.0), isTrue);
      expect(decoration.boxShadow, isNotEmpty);
      for (final shadow in decoration.boxShadow!) {
        expect(shadow.offset, Offset.zero);
      }
      expect(
        find.descendant(
          of: find.byType(BiliVideoCard),
          matching: find.byType(Material),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('grid height estimates match intrinsic card heights without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(700, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const longTitle = '这是一个非常非常非常非常非常非常长的视频标题会换行两行';

    // Measure natural height in an unbounded vertical viewport.
    Future<double> intrinsic(Widget Function() builder) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: ThemeData(
              brightness: Brightness.light,
              useMaterial3: true,
              colorScheme: ColorScheme.fromSeed(
                seedColor: const Color(0xFF4A7DFF),
              ),
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                child: Align(alignment: Alignment.topLeft, child: builder()),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return tester.getSize(find.byKey(const Key('video-card-hover-frame'))).height;
    }

    final videoIntrinsicAuthor = await intrinsic(
      () => SizedBox(
        width: 300,
        child: BiliVideoCard(
          video: const BiliVideoItemData(
            id: 'long',
            bvid: '',
            title: longTitle,
            upName: '测试UP主',
            viewsText: '1.2万',
            duration: '01:30',
            badge: '动画',
            publishedText: '3天前',
          ),
          onTap: () {},
        ),
      ),
    );
    expect(
      BiliVideoCard.estimatedHeight(300),
      greaterThanOrEqualTo(videoIntrinsicAuthor),
    );
    expect(
      BiliVideoCard.estimatedHeight(300) - videoIntrinsicAuthor,
      lessThan(2.0),
    );

    // Filling the grid extent must not overflow at any tested width.
    for (final width in [228.0, 300.0, 360.0]) {
      await tester.pumpWidget(
        _videoCard(
          width: width,
          title: longTitle,
          height: BiliVideoCard.estimatedHeight(width),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    // LiveRoomCard reserves a fixed two-line title block, so short and long
    // titles share one intrinsic height that matches estimatedHeight().
    Future<double> liveNaturalHeight(String title) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: ThemeData(
              brightness: Brightness.light,
              useMaterial3: true,
              colorScheme: ColorScheme.fromSeed(
                seedColor: const Color(0xFF4A7DFF),
              ),
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                child: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: 300,
                    child: LiveRoomCard(
                      room: LiveRoom(
                        roomId: 1,
                        uid: 1,
                        title: title,
                        coverUrl: '',
                        ownerName: '主播',
                        ownerFace: '',
                        areaName: 'CS2',
                        parentAreaName: '网游',
                        areaId: 86,
                        parentAreaId: 2,
                        online: 1234,
                        live: true,
                      ),
                      onTap: () {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return tester.getSize(find.byKey(const Key('live-card-hover-frame'))).height;
    }

    final shortHeight = await liveNaturalHeight('短标题');
    final longHeight = await liveNaturalHeight(longTitle);
    expect(longHeight, closeTo(shortHeight, 0.01));
    expect(LiveRoomCard.estimatedHeight(300), greaterThanOrEqualTo(longHeight));
    expect(LiveRoomCard.estimatedHeight(300) - longHeight, lessThan(2.0));
    for (final width in [228.0, 300.0, 360.0]) {
      await tester.pumpWidget(
        _liveCard(
          width: width,
          title: longTitle,
          height: LiveRoomCard.estimatedHeight(width),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });
}
