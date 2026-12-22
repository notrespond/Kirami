import 'package:bilipure/core/widgets/pili_player_top_bar.dart';
import 'package:bilipure/core/widgets/pili_stats_overlay.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeStatsReader implements PiliMpvStatsReader {
  int calls = 0;

  @override
  Future<PiliMpvStats> read() async {
    calls++;
    return const PiliMpvStats(
      videoWidth: 1920,
      videoHeight: 1080,
      containerFps: 60,
      estimatedFps: 59.9,
      frameDropCount: 3,
      videoCodec: 'hevc',
      videoBitrate: 5000000,
      audioCodec: 'aac',
      audioSampleRate: 48000,
      audioChannels: 'stereo',
      mpvVersion: 'mpv 0.39',
      hwdecCurrent: 'd3d11va',
      hwdecInterop: 'd3d11',
      cacheDuration: 2.5,
      cacheBytes: 1048576,
      cacheSpeed: 3565158.4,
      shaderCount: 3,
    );
  }
}

PiliStatsMetadata _metadata() => const PiliStatsMetadata(
  pipelineLabel: 'B 站官源',
  mediaLabel: 'BV BV1TEST · CID 100',
  viewportWidth: 1280,
  viewportHeight: 720,
  copyLink: 'https://www.bilibili.com/video/BV1TEST',
  streamUrl: 'https://upos-sz-mirrorcos.bilivideo.com/video.m4s',
  streamInfo: '1080P · hevc',
  shaderLabel: 'Anime4K · 均衡',
  activeDanmaku: 12,
  totalDanmaku: 500,
  danmakuVisible: true,
  danmakuOffset: Duration(milliseconds: 500),
);

void main() {
  testWidgets('stats overlay renders telemetry and stops polling on dispose', (
    tester,
  ) async {
    final reader = _FakeStatsReader();
    var closed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 800,
            height: 600,
            child: PiliStatsOverlay(
              metadata: _metadata,
              reader: reader,
              onClose: () => closed++,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('Kirami 遥测'), findsOneWidget);
    expect(find.text('B 站官源'), findsOneWidget);
    expect(find.textContaining('1920×1080'), findsWidgets);
    expect(find.textContaining('59.9'), findsWidgets);
    expect(find.textContaining('HEVC'), findsWidgets);
    expect(find.textContaining('Anime4K'), findsWidgets);
    expect(find.textContaining('3.4 MB/s'), findsOneWidget);
    expect(find.textContaining('upos-sz-mirrorcos'), findsOneWidget);
    expect(find.textContaining('12 活跃 · 500 池'), findsOneWidget);
    expect(find.textContaining('+0.5s'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(reader.calls, greaterThanOrEqualTo(1));

    final callsBefore = reader.calls;
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(reader.calls, greaterThan(callsBefore));

    await tester.tap(find.byTooltip('关闭统计信息'));
    await tester.pump();
    expect(closed, 1);

    final callsAtDispose = reader.calls;
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
    expect(reader.calls, callsAtDispose);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'close button stays clickable and hoverable above fullscreen top bar',
    (tester) async {
      final reader = _FakeStatsReader();
      var visible = true;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => SizedBox(
                width: 900,
                height: 600,
                child: Stack(
                  children: [
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: PiliPlayerTopBar(title: '全屏测试', onBack: () {}),
                    ),
                    if (visible)
                      PiliStatsOverlay(
                        metadata: _metadata,
                        reader: reader,
                        onClose: () => setState(() => visible = false),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final closeFinder = find.byTooltip('关闭统计信息');
      expect(closeFinder, findsOneWidget);

      final hoverContainerFinder = find.ancestor(
        of: find.byIcon(Icons.close_rounded),
        matching: find.byType(AnimatedContainer),
      );
      final beforeHover =
          (tester.widget<AnimatedContainer>(hoverContainerFinder).decoration!
                  as BoxDecoration)
              .color;

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(closeFinder));
      addTearDown(mouse.removePointer);
      await tester.pump(const Duration(milliseconds: 200));

      final duringHover =
          (tester.widget<AnimatedContainer>(hoverContainerFinder).decoration!
                  as BoxDecoration)
              .color;
      expect(duringHover, isNot(beforeHover));

      await tester.tap(closeFinder);
      await tester.pump();
      expect(visible, isFalse);
      expect(find.byType(PiliStatsOverlay), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('drop-frame telemetry sums VO+decoder, tracks live rate, and falls back fps', (
    tester,
  ) async {
    final samples = <PiliMpvStats>[
      // Static single startup VO drop at 24fps (estimated=0 falls back to 24).
      const PiliMpvStats(
        videoWidth: 1920,
        videoHeight: 1080,
        containerFps: 24,
        estimatedFps: 0,
        frameDropCount: 1,
        decoderFrameDropCount: 0,
        voDelayedFrameCount: 0,
        positionSeconds: 1.0,
      ),
      // Active drop spike: +3 total drops (VO=2, decoder=2) over 0.5s => 6.0/s.
      const PiliMpvStats(
        videoWidth: 1920,
        videoHeight: 1080,
        containerFps: 24,
        estimatedFps: 24,
        frameDropCount: 2,
        decoderFrameDropCount: 2,
        voDelayedFrameCount: 3,
        positionSeconds: 1.5,
      ),
      // Stream switch resets counters back to 0.
      const PiliMpvStats(
        videoWidth: 1920,
        videoHeight: 1080,
        containerFps: 24,
        estimatedFps: 24,
        frameDropCount: 0,
        decoderFrameDropCount: 0,
        voDelayedFrameCount: 0,
        positionSeconds: 0.2,
      ),
    ];
    var now = DateTime(2026, 12, 16, 16, 0, 0);
    final reader = _SequenceStatsReader(samples);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 800,
            height: 600,
            child: PiliStatsOverlay(
              metadata: _metadata,
              reader: reader,
              now: () => now,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('24.0 fps'), findsOneWidget);
    expect(find.text('丢帧 1'), findsOneWidget);
    expect(find.text('VO 1 · 解码 0 · 延迟 0'), findsOneWidget);
    final staticColor = tester
        .widget<Text>(find.byKey(const Key('pili-stats-drops-sub')))
        .style
        ?.color;
    expect(staticColor, const Color(0xFF8E8E96));

    // Poll 2: active drop spike (VO 2 + decoder 2 = 4, rate 6.0/s => danger).
    now = now.add(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(find.text('丢帧 4'), findsOneWidget);
    expect(find.text('VO 2 · 解码 2 · 延迟 3 · 实时 6.0/s'), findsOneWidget);
    final activeColor = tester
        .widget<Text>(find.byKey(const Key('pili-stats-drops-sub')))
        .style
        ?.color;
    expect(activeColor, const Color(0xFFF0A6A6));

    // Poll 3: stream reset clears rate cleanly.
    now = now.add(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(find.text('丢帧 0'), findsOneWidget);
    expect(find.text('VO 0 · 解码 0 · 延迟 0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _SequenceStatsReader implements PiliMpvStatsReader {
  _SequenceStatsReader(this.samples);

  final List<PiliMpvStats> samples;
  int _index = 0;

  @override
  Future<PiliMpvStats> read() async {
    final i = _index < samples.length ? _index++ : samples.length - 1;
    return samples[i];
  }
}
