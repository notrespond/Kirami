import 'package:bilipure/ui/widgets/bili_video_card.dart';
import 'package:bilipure/ui/widgets/bili_video_grid.dart';
import 'package:bilipure/ui/widgets/up_badge.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

BiliVideoCard _card(String title) => BiliVideoCard(
  video: BiliVideoItemData(
    id: title,
    bvid: 'BV1GJ411x7h7',
    title: title,
    upName: '作者',
    viewsText: '1.2万',
    duration: '01:30',
    badge: '动画',
  ),
  onTap: () {},
);

void main() {
  testWidgets('video card shows cover metadata and hover play badge', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                height: BiliVideoCard.estimatedHeight(300),
                child: _card('暂停的视频'),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('暂停的视频'), findsOneWidget);
    expect(find.text('01:30'), findsOneWidget);
    expect(find.text('1.2万'), findsOneWidget);
    FadeTransition opacityOf(String key) => tester.widget<FadeTransition>(
      find.descendant(
        of: find.byKey(Key(key)),
        matching: find.byType(FadeTransition),
      ),
    );
    ScaleTransition scaleOf(String key) => tester.widget<ScaleTransition>(
      find.descendant(
        of: find.byKey(Key(key)),
        matching: find.byType(ScaleTransition),
      ),
    );
    final playOpacity = tester.widget<FadeTransition>(
      find.byKey(const Key('cover-play-opacity')),
    );
    final playScale = tester.widget<ScaleTransition>(
      find.byKey(const Key('cover-play-scale')),
    );
    double coverScale() => tester
        .widget<AnimatedScale>(find.byKey(const Key('cover-scale')))
        .scale;
    expect(playOpacity.opacity.value, 0);
    expect(find.byKey(const Key('quick-peek')), findsNothing);
    expect(opacityOf('quick-watch-later').opacity.value, 0);
    expect(coverScale(), 1);
    expect(playScale.scale.value, 0.72);
    expect(scaleOf('quick-watch-later').scale.value, 0.72);
    expect(
      identical(opacityOf('quick-watch-later').opacity, playOpacity.opacity),
      isTrue,
    );
    expect(
      identical(scaleOf('quick-watch-later').scale, playScale.scale),
      isTrue,
    );

    final watchLater = find.byKey(const Key('quick-watch-later'));
    expect(tester.getSize(watchLater), const Size(28, 28));
    expect(
      find.descendant(
        of: watchLater,
        matching: find.byIcon(Icons.schedule_rounded),
      ),
      findsOneWidget,
    );

    final cardRectBefore = tester.getRect(find.byType(BiliVideoCard));
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await tester.pump();
    await gesture.moveTo(tester.getCenter(find.byType(BiliVideoCard)));
    await tester.pump(const Duration(milliseconds: 80));
    expect(
      playOpacity.opacity.value,
      closeTo(opacityOf('quick-watch-later').opacity.value, 1e-8),
    );
    expect(
      playScale.scale.value,
      closeTo(scaleOf('quick-watch-later').scale.value, 1e-8),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      playOpacity.opacity.value,
      closeTo(opacityOf('quick-watch-later').opacity.value, 1e-8),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FadeTransition>(find.byKey(const Key('cover-play-opacity')))
          .opacity
          .value,
      1,
    );
    expect(opacityOf('quick-watch-later').opacity.value, 1);
    expect(coverScale(), 1.035);
    expect(tester.getRect(find.byType(BiliVideoCard)), cardRectBefore);
    expect(
      tester
          .widget<ScaleTransition>(find.byKey(const Key('cover-play-scale')))
          .scale
          .value,
      1,
    );
    expect(scaleOf('quick-watch-later').scale.value, 1);

    await gesture.moveTo(const Offset(1, 1));
    await tester.pump(const Duration(milliseconds: 80));
    expect(
      playOpacity.opacity.value,
      closeTo(opacityOf('quick-watch-later').opacity.value, 1e-8),
    );
    expect(
      playScale.scale.value,
      closeTo(scaleOf('quick-watch-later').scale.value, 1e-8),
    );
    await gesture.moveTo(tester.getCenter(find.byType(BiliVideoCard)));
    await tester.pump(const Duration(milliseconds: 40));
    expect(
      playOpacity.opacity.value,
      closeTo(opacityOf('quick-watch-later').opacity.value, 1e-8),
    );
    expect(
      playScale.scale.value,
      closeTo(scaleOf('quick-watch-later').scale.value, 1e-8),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FadeTransition>(find.byKey(const Key('cover-play-opacity')))
          .opacity
          .value,
      1,
    );
    expect(opacityOf('quick-watch-later').opacity.value, 1);
    expect(coverScale(), 1.035);
    expect(
      tester
          .widget<ScaleTransition>(find.byKey(const Key('cover-play-scale')))
          .scale
          .value,
      1,
    );
    expect(scaleOf('quick-watch-later').scale.value, 1);
    await gesture.moveTo(const Offset(1, 1));
    await tester.pumpAndSettle();
    expect(playOpacity.opacity.value, 0);
    expect(opacityOf('quick-watch-later').opacity.value, 0);
    expect(playScale.scale.value, 0.72);
    expect(scaleOf('quick-watch-later').scale.value, 0.72);
    expect(tester.takeException(), isNull);
  });

  testWidgets('added watch later action stays visible and highlighted', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                height: BiliVideoCard.estimatedHeight(300),
                child: BiliVideoCard(
                  video: const BiliVideoItemData(
                    id: 'added',
                    bvid: 'BV1GJ411x7h7',
                    title: '稍后再看',
                    upName: '作者',
                    viewsText: '1.2万',
                    duration: '01:30',
                    badge: '动画',
                  ),
                  onTap: () {},
                  watchLaterAdded: true,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final watchLater = find.byKey(const Key('quick-watch-later'));
    final opacity = tester.widget<FadeTransition>(
      find.descendant(of: watchLater, matching: find.byType(FadeTransition)),
    );
    final scale = tester.widget<ScaleTransition>(
      find.descendant(of: watchLater, matching: find.byType(ScaleTransition)),
    );
    expect(opacity.opacity.value, 1);
    expect(scale.scale.value, 1);
    expect(
      find.descendant(
        of: watchLater,
        matching: find.byIcon(Icons.check_rounded),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: watchLater,
        matching: find.byIcon(Icons.schedule_rounded),
      ),
      findsNothing,
    );
    final decoration =
        tester
                .widget<Container>(
                  find.descendant(
                    of: watchLater,
                    matching: find.byType(Container),
                  ),
                )
                .decoration
            as BoxDecoration;
    expect(
      decoration.color,
      Theme.of(tester.element(watchLater)).colorScheme.primary,
    );
  });

  testWidgets('card grid fits narrow and wide viewports without overflow', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: BiliVideoGrid(
              itemCount: 2,
              itemBuilder: (_, index) => _card('视频 $index'),
            ),
          ),
        ),
      ),
    );
    for (final width in [360.0, 640.0, 1024.0, 1280.0, 1536.0]) {
      tester.view.physicalSize = Size(width, 720);
      await tester.pump();
      final delegate =
          tester.widget<GridView>(find.byType(GridView)).gridDelegate
              as SliverGridDelegateWithFixedCrossAxisCount;
      final expected = width < 640
          ? 1
          : width < 1024
          ? 2
          : width < 1280
          ? 3
          : width < 1536
          ? 4
          : 5;
      expect(delegate.crossAxisCount, expected);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('video card shows UP space hover indicator and separates owner tap', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var videoTapped = 0;
    var ownerTapped = 0;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                height: BiliVideoCard.estimatedHeight(300),
                child: BiliVideoCard(
                  video: const BiliVideoItemData(
                    id: 'owner-test',
                    bvid: 'BV1GJ411x7h7',
                    ownerMid: 42,
                    title: '视频标题',
                    upName: '测试UP主',
                    viewsText: '1.2万',
                    duration: '01:30',
                    badge: '动画',
                  ),
                  onTap: () => videoTapped++,
                  onOwnerTap: () => ownerTapped++,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('video-card-owner')), findsOneWidget);
    expect(find.byKey(const Key('video-card-owner-arrow')), findsOneWidget);
    expect(tester.widget<UpBadge>(find.byType(UpBadge)).highlighted, isFalse);

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await tester.pump();

    // Hovering avatar highlights only the avatar ring/halo without resizing.
    final avatarBefore = tester.getSize(find.byKey(const Key('video-card-avatar')));
    await gesture.moveTo(
      tester.getCenter(find.byKey(const Key('video-card-avatar'))),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byKey(const Key('video-card-avatar'))),
      avatarBefore,
    );
    expect(tester.widget<UpBadge>(find.byType(UpBadge)).highlighted, isFalse);
    final avatarBoxHovered = tester
        .widget<AnimatedContainer>(find.byKey(const Key('video-card-avatar')))
        .foregroundDecoration! as BoxDecoration;
    expect(
      (avatarBoxHovered.border! as Border).top.color,
      Theme.of(
        tester.element(find.byKey(const Key('video-card-avatar'))),
      ).colorScheme.primary,
    );

    // Hovering UP name pill highlights only the name pill & badge, leaving avatar idle.
    await gesture.moveTo(
      tester.getCenter(find.byKey(const Key('video-card-owner'))),
    );
    await tester.pumpAndSettle();
    final avatarBoxIdle = tester
        .widget<AnimatedContainer>(find.byKey(const Key('video-card-avatar')))
        .foregroundDecoration! as BoxDecoration;
    expect((avatarBoxIdle.border! as Border).top.color, Colors.transparent);
    expect(tester.widget<UpBadge>(find.byType(UpBadge)).highlighted, isTrue);

    await tester.tap(find.byKey(const Key('video-card-owner')));
    await tester.pump();
    expect(ownerTapped, 1);
    expect(videoTapped, 0);

    await tester.tap(find.byKey(const Key('video-card-avatar')));
    await tester.pump();
    expect(ownerTapped, 2);
    expect(videoTapped, 0);
  });
}
