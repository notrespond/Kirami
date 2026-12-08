import 'package:bilipure/core/widgets/pili_loader.dart';
import 'package:bilipure/models/player_route_preview.dart';
import 'package:bilipure/models/video_summary.dart';
import 'package:bilipure/ui/widgets/bili_video_card.dart';
import 'package:bilipure/ui/widgets/player_stage_overlays.dart';
import 'package:bilipure/ui/widgets/skeleton/delayed_skeleton_switcher.dart';
import 'package:bilipure/ui/widgets/video_buffering_pill.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  testWidgets('video loader and status pill render without errors', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const Column(
          children: [
            PiliLoader.video(),
            BiliStatusPill(text: '正在切换至 4K...'),
          ],
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('正在切换至 4K...'), findsOneWidget);
    final pillLoader = tester.widget<PiliLoader>(
      find.descendant(
        of: find.byType(BiliStatusPill),
        matching: find.byType(PiliLoader),
      ),
    );
    expect(pillLoader.variant, PiliLoaderVariant.switchStream);
    expect(tester.takeException(), isNull);
  });

  testWidgets('stage overlay stays silent when the first frame is fast', (
    tester,
  ) async {
    final firstFrame = ValueNotifier(false);
    addTearDown(firstFrame.dispose);
    await tester.pumpWidget(
      _app(
        Stack(
          fit: StackFit.expand,
          children: [
            ValueListenableBuilder<bool>(
              valueListenable: firstFrame,
              builder: (context, ready, _) => PlayerStageLoadingOverlay(
                active: !ready,
                firstFrameReady: ready,
                phaseText: '正在缓冲首帧...',
              ),
            ),
          ],
        ),
      ),
    );
    expect(find.byKey(const Key('player-stage-loading-opacity')), findsNothing);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const Key('player-stage-loading-opacity')), findsNothing);
    expect(find.byType(PiliLoader), findsNothing);

    firstFrame.value = true;
    await tester.pump();
    expect(find.byKey(const Key('player-stage-loading-opacity')), findsNothing);
    expect(find.byType(PiliLoader), findsNothing);
  });

  testWidgets('stage overlay fades in after 150ms and out on first frame', (
    tester,
  ) async {
    final firstFrame = ValueNotifier(false);
    addTearDown(firstFrame.dispose);
    await tester.pumpWidget(
      _app(
        Stack(
          fit: StackFit.expand,
          children: [
            ValueListenableBuilder<bool>(
              valueListenable: firstFrame,
              builder: (context, ready, _) => PlayerStageLoadingOverlay(
                active: !ready,
                firstFrameReady: ready,
                phaseText: '正在缓冲首帧...',
              ),
            ),
          ],
        ),
      ),
    );
    Opacity overlay() => tester.widget<Opacity>(
      find.byKey(const Key('player-stage-loading-opacity')),
    );
    await tester.pump(const Duration(milliseconds: 160));
    await tester.pump(const Duration(milliseconds: 200));
    expect(overlay().opacity, 1);
    expect(find.text('正在缓冲首帧...'), findsOneWidget);
    expect(find.byType(VideoBufferingPill), findsOneWidget);
    expect(find.byType(ElasticArcLoader), findsOneWidget);

    firstFrame.value = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const Key('player-stage-loading-opacity')), findsNothing);
  });

  testWidgets('switching overlay renders the matte buffering pill', (tester) async {
    await tester.pumpWidget(
      _app(
        const PlayerStageLoadingOverlay(
          active: true,
          firstFrameReady: false,
          phaseText: '正在切换至 4K...',
          switching: true,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 160));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(VideoBufferingPill), findsOneWidget);
    expect(find.byType(ElasticArcLoader), findsOneWidget);
    expect(find.text('正在切换至 4K...'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('stage overlay keeps the pill when it reappears mid fade-out', (
    tester,
  ) async {
    final firstFrame = ValueNotifier(false);
    addTearDown(firstFrame.dispose);
    await tester.pumpWidget(
      _app(
        Stack(
          fit: StackFit.expand,
          children: [
            ValueListenableBuilder<bool>(
              valueListenable: firstFrame,
              builder: (context, ready, _) => PlayerStageLoadingOverlay(
                active: !ready,
                firstFrameReady: ready,
                phaseText: '正在缓冲首帧...',
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 160));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(VideoBufferingPill), findsOneWidget);
    final pillState = tester.state(find.byType(VideoBufferingPill));

    firstFrame.value = true; // start fading out
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(find.byType(VideoBufferingPill), findsOneWidget);

    firstFrame.value = false; // wait again before the fade-out finishes
    await tester.pump();
    expect(find.byType(VideoBufferingPill), findsOneWidget);
    expect(
      identical(tester.state(find.byType(VideoBufferingPill)), pillState),
      isTrue,
    );

    await tester.pump(const Duration(milliseconds: 220));
    expect(find.byType(VideoBufferingPill), findsOneWidget);

    firstFrame.value = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(VideoBufferingPill), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('buffering pill preserves a minimum width for speed text', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const PlayerStageLoadingOverlay(
          active: true,
          firstFrameReady: false,
          phaseText: '正在缓冲首帧...',
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 160));
    await tester.pump(const Duration(milliseconds: 200));
    final labelBox = tester.widget<ConstrainedBox>(
      find
          .ancestor(
            of: find.text('正在缓冲首帧...'),
            matching: find.byType(ConstrainedBox),
          )
          .first,
    );
    expect(labelBox.constraints.minWidth, 68);
    expect(tester.takeException(), isNull);
  });

  testWidgets('status pill uses the matte capsule and a stable text width', (
    tester,
  ) async {
    await tester.pumpWidget(_app(const BiliStatusPill(text: '正在切换至 4K...')));
    final pill = tester.widget<Container>(
      find.byKey(const Key('player-status-pill')),
    );
    final decoration = pill.decoration! as BoxDecoration;
    expect(decoration.color, const Color(0xFF1B1B1F).withValues(alpha: 0.88));
    final border = decoration.border! as Border;
    expect(border.top.width, 1);
    expect(border.top.color, Colors.white.withValues(alpha: 0.08));
    final textBox = tester.widget<ConstrainedBox>(
      find
          .ancestor(
            of: find.text('正在切换至 4K...'),
            matching: find.byType(ConstrainedBox),
          )
          .first,
    );
    expect(textBox.constraints.minWidth, 132);
    expect(textBox.constraints.maxWidth, 260);
    expect(tester.takeException(), isNull);
  });

  testWidgets('buffering gate ignores stalls shorter than 200ms', (
    tester,
  ) async {
    final buffering = ValueNotifier(true);
    addTearDown(buffering.dispose);
    await tester.pumpWidget(
      _app(
        ValueListenableBuilder<bool>(
          valueListenable: buffering,
          builder: (context, value, _) =>
              BiliBufferingGate(buffering: value, enabled: true),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byKey(const Key('player-buffering-gate')), findsNothing);
    expect(find.byType(VideoBufferingPill), findsNothing);
    buffering.value = false;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('player-buffering-gate')), findsNothing);
  });

  testWidgets('buffering gate keeps the pill when stalls resume mid fade', (
    tester,
  ) async {
    final buffering = ValueNotifier(true);
    addTearDown(buffering.dispose);
    await tester.pumpWidget(
      _app(
        ValueListenableBuilder<bool>(
          valueListenable: buffering,
          builder: (context, value, _) =>
              BiliBufferingGate(buffering: value, enabled: true),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 210));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(VideoBufferingPill), findsOneWidget);
    final pillState = tester.state(find.byType(VideoBufferingPill));

    buffering.value = false;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(find.byType(VideoBufferingPill), findsOneWidget);

    buffering.value = true; // resume before the 150ms fade-out finishes
    await tester.pump();
    expect(
      identical(tester.state(find.byType(VideoBufferingPill)), pillState),
      isTrue,
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(VideoBufferingPill), findsOneWidget);

    buffering.value = false;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(find.byType(VideoBufferingPill), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('buffering gate appears after 200ms and fades on recovery', (
    tester,
  ) async {
    final buffering = ValueNotifier(true);
    addTearDown(buffering.dispose);
    await tester.pumpWidget(
      _app(
        ValueListenableBuilder<bool>(
          valueListenable: buffering,
          builder: (context, value, _) =>
              BiliBufferingGate(buffering: value, enabled: true),
        ),
      ),
    );
    double opacity() => tester
        .widget<Opacity>(find.byKey(const Key('player-buffering-gate')))
        .opacity;
    await tester.pump(const Duration(milliseconds: 210));
    await tester.pump(const Duration(milliseconds: 200));
    expect(opacity(), 1);
    buffering.value = false;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(find.byKey(const Key('player-buffering-gate')), findsNothing);
  });

  test('dark video accent protection lifts lightness and clamps saturation', () {
    final protected = computeEffectiveVideoAccent(const Color(0xFF0A0D12));
    final hsl = HSLColor.fromColor(protected);
    expect(hsl.lightness, greaterThanOrEqualTo(0.619));
    expect(hsl.saturation, inInclusiveRange(0.35, 0.85));
  });

  test('formatBufferSpeed formats adaptive KB/s and MB/s units', () {
    expect(
      formatBufferSpeed(0, elapsed: const Duration(milliseconds: 400)),
      '缓冲中...',
    );
    expect(
      formatBufferSpeed(0, elapsed: const Duration(milliseconds: 1200)),
      '0 KB/s',
    );
    expect(
      formatBufferSpeed(842 * 1024, elapsed: const Duration(seconds: 2)),
      '842 KB/s',
    );
    expect(
      formatBufferSpeed(4.6 * 1024 * 1024, elapsed: const Duration(seconds: 2)),
      '4.6 MB/s',
    );
  });

  testWidgets('VideoBufferingPill updates live speed every 500ms', (
    tester,
  ) async {
    var currentSpeed = 842.0 * 1024.0;
    await tester.pumpWidget(
      _app(
        VideoBufferingPill(
          accentColor: const Color(0xFF102018),
          speedReader: () async => currentSpeed,
        ),
      ),
    );
    await tester.pump();
    expect(find.text('842 KB/s'), findsOneWidget);

    currentSpeed = 4.6 * 1024 * 1024;
    await tester.pump(const Duration(milliseconds: 520));
    await tester.pump();
    expect(find.text('4.6 MB/s'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('VideoBufferingPill with pollSpeed false keeps stage fallback past 1s', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const VideoBufferingPill(
          fallbackText: '正在缓冲首帧...',
          pollSpeed: false,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 1200));
    await tester.pump();
    expect(find.text('正在缓冲首帧...'), findsOneWidget);
    expect(find.text('0 KB/s'), findsNothing);

    await tester.pumpWidget(
      _app(
        const PlayerStageLoadingOverlay(
          active: true,
          firstFrameReady: false,
          phaseText: '正在解析播放地址...',
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 160));
    await tester.pump(const Duration(milliseconds: 1200));
    await tester.pump();
    final pill = tester.widget<VideoBufferingPill>(
      find.byType(VideoBufferingPill),
    );
    expect(pill.pollSpeed, isFalse);
    expect(find.text('正在解析播放地址...'), findsOneWidget);
    expect(find.text('0 KB/s'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('delayed skeleton never flashes for fast requests', (
    tester,
  ) async {
    final loading = ValueNotifier(true);
    addTearDown(loading.dispose);
    await tester.pumpWidget(
      _app(
        ValueListenableBuilder<bool>(
          valueListenable: loading,
          builder: (context, value, _) => DelayedSkeletonSwitcher(
            loading: value,
            skeleton: const Text('skeleton'),
            child: const Text('content'),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('skeleton'), findsNothing);
    expect(find.text('content'), findsNothing);

    loading.value = false;
    await tester.pump();
    expect(find.text('content'), findsOneWidget);
    expect(find.text('skeleton'), findsNothing);
  });

  testWidgets('delayed skeleton appears after 150ms and switches to content', (
    tester,
  ) async {
    final loading = ValueNotifier(true);
    addTearDown(loading.dispose);
    await tester.pumpWidget(
      _app(
        ValueListenableBuilder<bool>(
          valueListenable: loading,
          builder: (context, value, _) => DelayedSkeletonSwitcher(
            loading: value,
            skeleton: const Text('skeleton'),
            child: const Text('content'),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 160));
    await tester.pump();
    expect(find.text('skeleton'), findsOneWidget);

    loading.value = false;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    await tester.pump();
    expect(find.text('content'), findsOneWidget);
    expect(find.text('skeleton'), findsNothing);
  });

  testWidgets('video card presses down to 0.985 and springs back', (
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
                    id: 'BV1',
                    bvid: 'BV1',
                    title: '按压测试',
                    upName: 'UP',
                    viewsText: '1万',
                    duration: '01:00',
                    badge: '动画',
                  ),
                  onTap: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    AnimatedScale scale() => tester.widget<AnimatedScale>(
      find.byKey(const Key('video-card-press-scale')),
    );
    expect(scale().scale, 1.0);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(BiliVideoCard)),
    );
    await tester.pump();
    expect(scale().scale, 0.985);
    await gesture.up();
    await tester.pump();
    expect(scale().scale, 1.0);
  });

  test('route preview carries card metadata', () {
    const summary = VideoSummary(
      bvid: 'BV1xx',
      title: '标题',
      coverUrl: 'cover',
      ownerName: 'UP主',
      durationText: '02:00',
      viewCount: 10,
      danmakuCount: 2,
      aid: 42,
      cid: 77,
      ownerMid: 99,
      ownerAvatarUrl: 'avatar',
    );
    final preview = PlayerRoutePreview.fromSummary(summary);
    expect(preview.bvid, 'BV1xx');
    expect(preview.aid, 42);
    expect(preview.cid, 77);
    expect(preview.title, '标题');
    expect(preview.upName, 'UP主');
    expect(preview.upAvatar, 'avatar');
    expect(preview.upMid, 99);
    expect(preview.hasHeader, isTrue);
  });
}
