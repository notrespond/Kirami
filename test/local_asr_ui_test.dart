import 'dart:convert';

import 'package:bilipure/core/asr/asr_error_messages.dart';
import 'package:bilipure/core/asr/asr_manifest.dart';
import 'package:bilipure/core/asr/local_asr_plugin_manager.dart';
import 'package:bilipure/core/asr/local_asr_sidecar.dart';
import 'package:bilipure/core/asr/local_asr_subtitle_controller.dart';
import 'package:bilipure/core/asr/subtitle_translator.dart';
import 'package:bilipure/core/live/bili_live_service.dart';
import 'package:bilipure/core/live/live_session.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/player/player_session.dart';
import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/models/bili_subtitle.dart';
import 'package:bilipure/models/live_room.dart';
import 'package:bilipure/ui/pages/live/live_player_page.dart';
import 'package:bilipure/ui/widgets/bili_subtitle_overlay.dart';
import 'package:bilipure/ui/widgets/floating_glass_player_dock.dart';
import 'package:bilipure/ui/widgets/subtitle_menu_panel.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'local_asr_test_helpers.dart';

Future<void> settleAsr(WidgetTester tester, [int frames = 8]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump();
  }
}

String _textOf(Text widget) =>
    widget.data ?? widget.textSpan?.toPlainText() ?? '';

List<TextSpan> _spansOf(Text widget) {
  final span = widget.textSpan;
  if (span is! TextSpan) return const [];
  return span.children?.cast<TextSpan>() ?? const [];
}

Future<void> settleCaptionAnimations(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 240));
  await tester.pump();
}

class _StubPlaybackService extends BiliPlaybackService {
  _StubPlaybackService(this.cues)
    : super(BiliDioClient(cookies: CookieService(CookieJar())));

  final Map<String, List<BiliSubtitleCue>> cues;

  @override
  Future<List<BiliSubtitleCue>> fetchSubtitleCues(
    String rawUrl, {
    CancelToken? cancelToken,
  }) async => cues[rawUrl] ?? const [];
}

class _FakeLiveSession extends LiveSession {
  _FakeLiveSession({required super.service}) {
    playing = true;
    volume = 60;
    activeSource = _sources.first;
    info = LivePlayInfo(
      roomId: 1001,
      liveStatus: 1,
      areaId: 9,
      parentAreaId: 9,
      sources: _sources,
      qualities: const [
        LiveQualityOption(qn: 10000, label: '原画'),
        LiveQualityOption(qn: 400, label: '蓝光'),
      ],
      selectedQn: 10000,
    );
  }

  static const _sources = [
    LiveStreamSource(
      url: 'https://live.example.com/main.flv',
      protocol: 'http_stream',
      format: 'flv',
      codec: 'avc',
      qn: 10000,
      quality: '原画',
      lineIndex: 0,
      hostPrefix: 'cn-gotcha04',
      headers: {},
    ),
  ];

  @override
  List<LiveStreamSource> get sources => _sources;

  @override
  List<int> get lineIndexes => const [0];

  @override
  List<String> get formats => const ['flv'];

  @override
  List<String> get codecs => const ['avc'];
}

class _Harness {
  _Harness({bool installed = true, bool gpuInstalled = false})
    : manager = FakePluginManager(
        installedValue: installed,
        gpuInstalledValue: gpuInstalled,
      ) {
    sidecar = LocalAsrSidecar(
      processStarter: (_, _) async {
        final child = FakeAsrChildProcess(id: 2000 + children.length);
        children.add(child);
        return child;
      },
      jobAttacher: (_) => FakeAsrJobHandle(),
    );
    controller = LocalAsrController(manager: manager, sidecar: sidecar);
  }

  final FakePluginManager manager;
  final List<FakeAsrChildProcess> children = [];
  late final LocalAsrSidecar sidecar;
  late final LocalAsrController controller;

  Future<void> activate(Object owner) async {
    await controller.activate(owner: owner, targetPid: 42);
  }

  void dispose() {
    controller.dispose();
    manager.dispose();
  }
}

void main() {
  testWidgets(
    'local overlay renders stable left-aligned two-line rolling lines and shared style',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final harness = _Harness(installed: true);
      addTearDown(harness.dispose);
      final owner = Object();
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(Brightness.dark),
          home: Scaffold(
            body: SizedBox(
              width: 1000,
              height: 600,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  BiliSubtitleOverlay(
                    controller: harness.controller,
                    controlsVisible: false,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const Key('bili-subtitle-primary')), findsNothing);
      await harness.activate(owner);
      await settleAsr(tester);
      expect(harness.children, hasLength(1));
      final child = harness.children.single;
      child.emitReady(epoch: 1);
      await settleAsr(tester);
      await tester.pump();

      final base = List.filled(10, '实时字幕测试文本内容').join();
      final text45 = base.substring(0, 45);
      final text50 = base.substring(0, 50);
      child.emitPartial(epoch: 1, seq: 1, text: text45);
      await settleAsr(tester);
      await tester.pump();

      Text primary() =>
          tester.widget<Text>(find.byKey(const Key('bili-subtitle-primary')));
      Text settled() => tester.widget<Text>(
        find.byKey(const Key('bili-subtitle-settled-line')),
      );
      expect(_textOf(settled()), isNotEmpty);
      expect(_textOf(primary()), isNotEmpty);
      expect('${_textOf(settled())}${_textOf(primary())}', text45);
      expect(settled().textAlign, TextAlign.left);
      expect(primary().textAlign, TextAlign.left);
      expect(primary().maxLines, 1);
      expect(primary().softWrap, isFalse);
      expect(primary().overflow, TextOverflow.clip);
      expect(primary().style?.fontSize, 18);
      expect(primary().style?.color?.a, closeTo(1.0, 0.01));
      expect(settled().style?.color?.a, closeTo(0.78, 0.01));

      final pillFinder = find.byKey(const Key('bili-subtitle-pill'));
      final maxPillWidth = BiliSubtitleOverlay.streamingPillWidth(1000);
      expect(
        tester.getSize(pillFinder).width,
        lessThanOrEqualTo(maxPillWidth + 0.5),
      );
      expect(
        tester.getSize(pillFinder).width,
        greaterThanOrEqualTo(BiliSubtitleOverlay.streamingMinWidth),
      );
      expect(tester.getCenter(pillFinder).dx, closeTo(500, 0.5));
      final settledBefore = _textOf(settled());
      final activeBefore = _textOf(primary());

      // Appending characters keeps the settled line and active prefix intact;
      // the centered pill grows smoothly within maxWidth.
      child.emitPartial(epoch: 1, seq: 2, text: text50);
      await settleAsr(tester);
      await settleCaptionAnimations(tester);
      expect(_textOf(settled()), settledBefore);
      expect(_textOf(primary()).startsWith(activeBefore), isTrue);
      expect('${_textOf(settled())}${_textOf(primary())}', text50);
      expect(tester.getCenter(pillFinder).dx, closeTo(500, 0.5));
      expect(
        tester.getSize(pillFinder).width,
        lessThanOrEqualTo(maxPillWidth + 0.5),
      );

      harness.controller.updatePreferences(fontSize: 22, bgOpacity: 0.2);
      await tester.pump();
      expect(primary().style?.fontSize, 22);
      final pill = tester.widget<Container>(pillFinder);
      final decoration = pill.decoration! as BoxDecoration;
      expect(decoration.color!.a, closeTo(0.2, 0.01));

      harness.controller.syncSession(
        owner: owner,
        playing: true,
        muted: true,
        volume: 60,
        pipActive: false,
      );
      await tester.pump();
      expect(find.text(LocalAsrController.mutedHint), findsOneWidget);
      expect(find.byKey(const Key('bili-subtitle-primary')), findsNothing);

      harness.controller.syncSession(
        owner: owner,
        playing: true,
        muted: false,
        volume: 60,
        pipActive: false,
      );
      await settleAsr(tester);
      await tester.pump();
      expect(find.byKey(const Key('bili-subtitle-hint')), findsNothing);
    },
  );

  testWidgets(
    'local streaming pill hugs short captions and expands smoothly to maxWidth',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final harness = _Harness(installed: true);
      addTearDown(harness.dispose);
      final owner = Object();
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(Brightness.dark),
          home: Scaffold(
            body: SizedBox(
              width: 1000,
              height: 600,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  BiliSubtitleOverlay(
                    controller: harness.controller,
                    controlsVisible: false,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await harness.activate(owner);
      await settleAsr(tester);
      final child = harness.children.single;
      child.emitReady(epoch: 1);
      await settleAsr(tester);
      await tester.pump();

      const shortText = '你好世界啊';
      child.emitPartial(epoch: 1, seq: 1, text: shortText);
      await settleAsr(tester);
      await settleCaptionAnimations(tester);

      final pillFinder = find.byKey(const Key('bili-subtitle-pill'));
      final initialWidth = tester.getSize(pillFinder).width;
      expect(initialWidth, lessThan(500.0));
      expect(initialWidth, lessThan(220.0));
      expect(
        initialWidth,
        greaterThanOrEqualTo(BiliSubtitleOverlay.streamingMinWidth),
      );
      expect(tester.getCenter(pillFinder).dx, closeTo(500, 0.5));
      expect(
        _textOf(
          tester.widget<Text>(find.byKey(const Key('bili-subtitle-primary'))),
        ),
        shortText,
      );

      final overlay = find.byType(BiliSubtitleOverlay);
      expect(
        find.descendant(of: overlay, matching: find.byType(ScaleTransition)),
        findsNothing,
      );
      expect(
        find.descendant(of: overlay, matching: find.byType(BackdropFilter)),
        findsNothing,
      );
      final animatedSize = tester.widget<AnimatedSize>(
        find.byKey(const Key('bili-subtitle-pill-size')),
      );
      expect(
        animatedSize.duration,
        BiliSubtitleOverlay.streamingResizeDuration,
      );
      expect(animatedSize.curve, BiliSubtitleOverlay.streamingResizeCurve);

      const longText = '$shortText实时字幕测试文本内容实时字幕测试文本内容';
      expect(longText.runes.length, 25);
      final maxWidth = BiliSubtitleOverlay.streamingPillWidth(1000);
      child.emitPartial(epoch: 1, seq: 2, text: longText);
      await settleAsr(tester);
      await tester.pump();
      final startWidth = tester.getSize(pillFinder).width;
      expect(startWidth, closeTo(initialWidth, 1.0));
      await tester.pump(const Duration(milliseconds: 90));
      final midWidth = tester.getSize(pillFinder).width;
      expect(midWidth, greaterThan(startWidth));
      expect(midWidth, lessThan(maxWidth));
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump();
      final grownWidth = tester.getSize(pillFinder).width;
      expect(grownWidth, greaterThan(midWidth));
      expect(grownWidth, greaterThan(initialWidth * 2));
      expect(grownWidth, lessThanOrEqualTo(maxWidth + 0.5));
      expect(tester.getCenter(pillFinder).dx, closeTo(500, 0.5));

      // A new short sentence shrinks back down instead of keeping empty black.
      child.emitFinal(epoch: 1, seq: 3, text: '好的');
      await settleAsr(tester);
      await settleCaptionAnimations(tester);
      expect(tester.getSize(pillFinder).width, lessThan(initialWidth));
      expect(tester.getCenter(pillFinder).dx, closeTo(500, 0.5));
      expect(tester.takeException(), isNull);
      await harness.controller.disable(owner: owner);
      await tester.pump();
    },
  );

  testWidgets(
    'local streaming tail fades in while committed prefix stays opaque',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final harness = _Harness(installed: true);
      addTearDown(harness.dispose);
      final owner = Object();
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(Brightness.dark),
          home: Scaffold(
            body: SizedBox(
              width: 1000,
              height: 600,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  BiliSubtitleOverlay(
                    controller: harness.controller,
                    controlsVisible: false,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await harness.activate(owner);
      await settleAsr(tester);
      final child = harness.children.single;
      child.emitReady(epoch: 1);
      await settleAsr(tester);
      await tester.pump();

      child.emitPartial(epoch: 1, seq: 1, text: '你好世界');
      await settleAsr(tester);
      await settleCaptionAnimations(tester);
      expect(find.text('你好世界'), findsOneWidget);

      child.emitPartial(epoch: 1, seq: 2, text: '你好世界啊');
      await settleAsr(tester);
      await tester.pump();
      final primaryFinder = find.byKey(const Key('bili-subtitle-primary'));
      final fadeStart = tester.widget<Text>(primaryFinder);
      expect(_textOf(fadeStart), '你好世界啊');
      final startSpans = _spansOf(fadeStart);
      expect(startSpans, hasLength(2));
      expect(startSpans[0].text, '你好世界');
      expect(startSpans[0].style?.color?.a, closeTo(1.0, 0.001));
      expect(startSpans[1].text, '啊');
      expect(startSpans[1].style?.color?.a ?? -1, closeTo(0.0, 0.05));

      await tester.pump(const Duration(milliseconds: 70));
      final fadeMid = tester.widget<Text>(primaryFinder);
      final midSpans = _spansOf(fadeMid);
      expect(midSpans[0].text, '你好世界');
      expect(midSpans[0].style?.color?.a, closeTo(1.0, 0.001));
      expect(midSpans[1].text, '啊');
      final midAlpha = midSpans[1].style?.color?.a ?? -1;
      expect(midAlpha, greaterThan(0.0));
      expect(midAlpha, lessThan(1.0));

      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(_textOf(tester.widget<Text>(primaryFinder)), '你好世界啊');

      // Appending again keeps the previously committed suffix opaque and only
      // fades the brand-new trailing fragment.
      child.emitPartial(epoch: 1, seq: 3, text: '你好世界啊，');
      await settleAsr(tester);
      await tester.pump();
      final next = tester.widget<Text>(primaryFinder);
      final nextSpans = _spansOf(next);
      expect(nextSpans, hasLength(2));
      expect(nextSpans[0].text, '你好世界啊');
      expect(nextSpans[0].style?.color?.a, closeTo(1.0, 0.001));
      expect(nextSpans[1].text, '，');
      expect(nextSpans[1].style?.color?.a ?? -1, lessThan(0.2));
      // Non-append sliding-window revision preserves shared prefix opacity
      // and settles changed suffix without blinking from 0.0 alpha.
      child.emitPartial(epoch: 1, seq: 4, text: '开放式');
      await settleAsr(tester);
      await settleCaptionAnimations(tester);
      child.emitPartial(epoch: 1, seq: 5, text: '开放时间');
      await settleAsr(tester);
      await tester.pump();
      final revised = tester.widget<Text>(primaryFinder);
      expect(_textOf(revised), '开放时间');
      final revSpans = _spansOf(revised);
      expect(revSpans, hasLength(2));
      expect(revSpans[0].text, '开放');
      expect(revSpans[0].style?.color?.a, closeTo(1.0, 0.001));
      expect(revSpans[1].text, '时间');
      expect(revSpans[1].style?.color?.a ?? -1, greaterThanOrEqualTo(0.5));
      expect(tester.takeException(), isNull);
      await harness.controller.disable(owner: owner);
      await tester.pump();
    },
  );

  testWidgets(
    'local streaming preserves short mixed English tokens next to Chinese',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final harness = _Harness(installed: true);
      addTearDown(harness.dispose);
      final owner = Object();
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(Brightness.dark),
          home: Scaffold(
            body: SizedBox(
              width: 1000,
              height: 600,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  BiliSubtitleOverlay(
                    controller: harness.controller,
                    controlsVisible: false,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await harness.activate(owner);
      await settleAsr(tester);
      final child = harness.children.single;
      child.emitReady(epoch: 1);
      await settleAsr(tester);
      await tester.pump();

      final steps = <(String, String)>[
        ('这个是T', '这个是T'),
        ('这个是T的就倒了', '这个是T的就倒了'),
        ('打ECO', '打eco'),
        ('打ECO局', '打eco局'),
        ('用CT', '用CT'),
        ('用CT检查', '用CT检查'),
        ('要PEEK', '要peek'),
        ('要PEEK一下', '要peek一下'),
        ('买B超', '买B超'),
        ('用AI的', '用AI的'),
      ];
      var seq = 0;
      for (final (raw, expected) in steps) {
        seq++;
        child.emitPartial(epoch: 1, seq: seq, text: raw);
        await settleAsr(tester);
        await tester.pump();
        expect(
          harness.controller.activeFrame.value.primary,
          expected,
          reason: 'short mixed token should not be swallowed: $raw',
        );
        expect(
          find.text(expected),
          findsOneWidget,
          reason: 'expected full rendered caption for $raw',
        );
      }
      expect(tester.takeException(), isNull);
      await harness.controller.disable(owner: owner);
      await tester.pump();
    },
  );

  testWidgets(
    'local overlay protects words, freezes on pause and clears on seek',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final harness = _Harness(installed: true);
      addTearDown(harness.dispose);
      final owner = Object();
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(Brightness.dark),
          home: Scaffold(
            body: SizedBox(
              width: 1000,
              height: 600,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  BiliSubtitleOverlay(
                    controller: harness.controller,
                    controlsVisible: false,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await harness.activate(owner);
      await settleAsr(tester);
      final child = harness.children.single;
      child.emitReady(epoch: 1);
      await settleAsr(tester);
      await tester.pump();

      for (final fragment in ['IN', 'INFR', 'INFRAST']) {
        child.emitPartial(epoch: 1, seq: fragment.length, text: fragment);
        await settleAsr(tester);
        await tester.pump();
        expect(find.byKey(const Key('bili-subtitle-pill')), findsNothing);
      }
      child.emitFinal(epoch: 1, seq: 10, text: 'INFRASTRUCTURE');
      await settleAsr(tester);
      await tester.pump();
      expect(find.text('Infrastructure'), findsOneWidget);

      child.emitFinal(
        epoch: 1,
        seq: 11,
        text: 'THE NATIONAL INFRASTRUCTURE INVESTMENT PLAN TODAY',
      );
      await settleAsr(tester);
      await tester.pump();
      final settledLine = _textOf(
        tester.widget<Text>(
          find.byKey(const Key('bili-subtitle-settled-line')),
        ),
      );
      final activeLine = _textOf(
        tester.widget<Text>(find.byKey(const Key('bili-subtitle-primary'))),
      );
      final visibleWords = '$settledLine $activeLine'.split(' ');
      final originalWords = 'The national infrastructure investment plan today'
          .split(' ');
      expect(visibleWords, everyElement(isIn(originalWords)));
      expect('$settledLine $activeLine', contains('infrastructure'));
      expect(activeLine.startsWith('TRUCTURE'), isFalse);
      expect('$settledLine $activeLine', isNot(contains('TRUCTURE')));
      expect(activeLine.contains(' '), isTrue, reason: 'no single orphan word');

      child.emitFinal(epoch: 1, seq: 12, text: 'HELLO WORLD');
      await settleAsr(tester);
      await tester.pump();
      expect(find.text('Hello world'), findsOneWidget);

      // Pause keeps the last caption frozen; tail noise from the reset epoch
      // must not overwrite it.
      harness.controller.syncSession(
        owner: owner,
        playing: false,
        muted: false,
        volume: 60,
        pipActive: false,
      );
      await tester.pump();
      expect(find.text('Hello world'), findsOneWidget);
      final pausedEpoch =
          (jsonDecode(child.sentLines.last) as Map)['epoch'] as int;
      child.emitPartial(epoch: pausedEpoch, seq: 1, text: 'NOISE');
      child.emitFinal(epoch: pausedEpoch, seq: 2, text: 'NOISE');
      await settleAsr(tester);
      await tester.pump();
      expect(find.text('Hello world'), findsOneWidget);
      expect(find.textContaining('Noise'), findsNothing);

      // Resume keeps the frozen caption until a new non-empty caption arrives.
      harness.controller.syncSession(
        owner: owner,
        playing: true,
        muted: false,
        volume: 60,
        pipActive: false,
      );
      await tester.pump();
      final resumedEpoch =
          (jsonDecode(child.sentLines.last) as Map)['epoch'] as int;
      expect(resumedEpoch, greaterThan(pausedEpoch));
      expect(find.text('Hello world'), findsOneWidget);
      child.emitPartial(epoch: resumedEpoch, seq: 1, text: '');
      await settleAsr(tester);
      await tester.pump();
      expect(find.text('Hello world'), findsOneWidget);
      child.emitPartial(epoch: resumedEpoch, seq: 2, text: '新字幕');
      await settleAsr(tester);
      await tester.pump();
      expect(find.text('新字幕'), findsOneWidget);
      expect(find.text('Hello world'), findsNothing);

      // Seek / media change clears immediately.
      harness.controller.resetForMediaChange(owner: owner, reason: 'seek');
      await tester.pump();
      expect(find.byKey(const Key('bili-subtitle-pill')), findsNothing);
      expect(harness.controller.activeFrame.value.isEmpty, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('local overlay wraps long English text with the real app font', (
    tester,
  ) async {
    final loader = FontLoader('HarmonyOSSansSC')
      ..addFont(rootBundle.load('assets/fonts/HarmonyOS_Sans_SC_Regular.ttf'));
    await loader.load();
    tester.view.physicalSize = const Size(520, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final harness = _Harness(installed: true);
    addTearDown(harness.dispose);
    final owner = Object();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          brightness: Brightness.dark,
          fontFamily: 'HarmonyOSSansSC',
        ),
        home: Scaffold(
          body: SizedBox(
            width: 520,
            height: 600,
            child: Stack(
              fit: StackFit.expand,
              children: [
                BiliSubtitleOverlay(
                  controller: harness.controller,
                  controlsVisible: false,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await harness.activate(owner);
    await settleAsr(tester);
    final child = harness.children.single;
    child.emitReady(epoch: 1);
    await settleAsr(tester);
    await tester.pump();

    child.emitFinal(
      epoch: 1,
      seq: 1,
      text: 'THE NATIONAL INFRASTRUCTURE INVESTMENT PLAN IS TODAY',
    );
    await settleAsr(tester);
    await tester.pump();

    final settledFinder = find.byKey(const Key('bili-subtitle-settled-line'));
    final activeFinder = find.byKey(const Key('bili-subtitle-primary'));
    expect(settledFinder, findsOneWidget);
    expect(activeFinder, findsOneWidget);
    final settledText = tester.widget<Text>(settledFinder);
    final activeText = tester.widget<Text>(activeFinder);
    final settledData = _textOf(settledText);
    final activeData = _textOf(activeText);
    expect('$settledData $activeData', isNot(contains('TRUCTURE')));
    final originalWords = 'The national infrastructure investment plan is today'
        .split(' ');
    final visibleWords = '$settledData $activeData'.split(' ');
    expect(visibleWords, everyElement(isIn(originalWords)));
    expect(
      settledData.contains('infrastructure') ||
          activeData.contains('infrastructure'),
      isTrue,
    );
    expect(activeData.contains(' '), isTrue);
    expect(settledText.style?.color?.a, closeTo(0.78, 0.01));
    expect(activeText.style?.color?.a, closeTo(1.0, 0.01));
    expect(settledText.textAlign, TextAlign.left);
    expect(activeText.textAlign, TextAlign.left);
    expect(
      (tester.getTopLeft(settledFinder).dx - tester.getTopLeft(activeFinder).dx)
          .abs(),
      lessThan(0.5),
    );
    expect(
      tester.getSize(find.byKey(const Key('bili-subtitle-pill'))).width,
      lessThanOrEqualTo(BiliSubtitleOverlay.streamingPillWidth(520) + 0.5),
    );
    expect(
      tester.getCenter(find.byKey(const Key('bili-subtitle-pill'))).dx,
      closeTo(260, 0.5),
    );
    expect(tester.takeException(), isNull);
    await harness.controller.disable(owner: owner);
    await tester.pump();
  });

  testWidgets('local overlay shows loading and error hints', (tester) async {
    final harness = _Harness(installed: true);
    addTearDown(harness.dispose);
    final owner = Object();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              BiliSubtitleOverlay(
                controller: harness.controller,
                controlsVisible: false,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await harness.controller.activate(owner: owner, targetPid: 42);
    await settleAsr(tester);
    await tester.pump();
    expect(find.text(LocalAsrController.startingHint), findsOneWidget);
    expect(find.byKey(const Key('bili-subtitle-hint')), findsOneWidget);

    harness.children.single.emitError(
      code: 'UNSUPPORTED_OS',
      message: 'old windows',
      epoch: 1,
    );
    await settleAsr(tester);
    await tester.pump();
    expect(find.text(LocalAsrController.errorHint), findsOneWidget);
  });

  testWidgets('VOD CC menu offers local download guide without auto download', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final service = _StubPlaybackService(const {});
    addTearDown(() => service.client.close());
    final session = PlayerSession(service: service);
    addTearDown(session.dispose);
    final harness = _Harness(installed: false);
    addTearDown(harness.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(Brightness.dark),
        home: Scaffold(
          body: SizedBox(
            width: 1000,
            height: 560,
            child: Stack(
              fit: StackFit.expand,
              children: [
                FloatingGlassPlayerDock(
                  session: session,
                  localAsrController: harness.controller,
                  localAsrPluginManager: harness.manager,
                  localAsrThreads: 2,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.byKey(const Key('player-subtitle')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.byKey(const Key('subtitle-track-local-live')), findsOneWidget);
    expect(
      find.byKey(const Key('subtitle-track-local-sensevoice')),
      findsOneWidget,
    );
    expect(find.text('需下载'), findsNWidgets(2));
    expect(harness.manager.installCalls, 0);

    await tester.tap(find.byKey(const Key('subtitle-track-local-live')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(
      find.byKey(const Key('subtitle-local-live-download-guide')),
      findsOneWidget,
    );
    expect(find.textContaining('中英双语流式识别'), findsOneWidget);
    expect(find.textContaining('预估下载：约'), findsOneWidget);
    expect(find.textContaining('plugins/asr'), findsNothing);
    expect(
      find.byKey(const Key('subtitle-local-live-download-confirm')),
      findsOneWidget,
    );
    expect(harness.manager.installCalls, 0);

    await tester.tap(
      find.byKey(const Key('subtitle-local-live-download-confirm')),
    );
    await tester.pump();
    expect(harness.manager.installCalls, 1);
    expect(
      find.byKey(const Key('subtitle-local-live-progress')),
      findsOneWidget,
    );
    expect(find.text('25%'), findsOneWidget);
    await tester.tap(
      find.byKey(const Key('subtitle-local-live-download-cancel')),
    );
    await tester.pump();
    expect(harness.manager.cancelCalls, 1);
    expect(harness.controller.phase, LocalAsrPhase.inactive);

    harness.manager.update(() {
      harness.manager.busyValue = false;
      harness.manager.phaseValue = LocalAsrInstallPhase.error;
      harness.manager.installError = AsrErrorMessages.manifestNotFound;
      harness.manager.errorCodeValue = 'MANIFEST_FAILED';
    });
    await tester.pump();
    expect(find.text(AsrErrorMessages.manifestNotFound), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('重新下载'), findsNothing);
    final errorText = tester.widget<Text>(
      find.byKey(const Key('subtitle-local-live-error')),
    );
    expect(errorText.maxLines, 1);
    for (final visible in tester.widgetList<Text>(find.byType(Text))) {
      final data = visible.data ?? '';
      expect(data.contains('DioException'), isFalse);
      expect(data.contains('RequestOptions'), isFalse);
      expect(data.contains('developer.mozilla.org'), isFalse);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'CC menu pins dual tracks above divider, shows GPU micro-bar and fades scrollable tracks',
    (tester) async {
      final loader = FontLoader('HarmonyOSSansSC')
        ..addFont(rootBundle.load('assets/fonts/HarmonyOS_Sans_SC_Regular.ttf'))
        ..addFont(rootBundle.load('assets/fonts/HarmonyOS_Sans_SC_Medium.ttf'));
      await loader.load();

      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final tracks = [
        for (var i = 0; i < 10; i++)
          BiliSubtitleTrack(
            id: i + 1,
            lan: 'lang-$i',
            lanDoc: i == 0 ? '中文 (AI)' : 'Track $i',
            subtitleUrl: 'https://example.com/$i.json',
          ),
      ];
      final service = _StubPlaybackService(const {});
      addTearDown(() => service.client.close());
      final session = PlayerSession(service: service);
      addTearDown(session.dispose);
      session.subtitles.setTracks(tracks, loginRequiredForAi: false);
      final harness = _Harness(installed: true, gpuInstalled: true);
      addTearDown(harness.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(Brightness.dark),
          home: Scaffold(
            body: SizedBox(
              width: 1000,
              height: 560,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  FloatingGlassPlayerDock(
                    session: session,
                    localAsrController: harness.controller,
                    localAsrPluginManager: harness.manager,
                    localAsrThreads: 2,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.byKey(const Key('player-subtitle')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();

      final panel = find.byKey(const Key('subtitle-menu-panel'));
      expect(panel, findsOneWidget);
      expect(
        find.descendant(of: panel, matching: find.byType(BackdropFilter)),
        findsNothing,
      );
      expect(
        find.descendant(of: panel, matching: find.byType(ScaleTransition)),
        findsNothing,
      );
      // Installed idle rows stay crisp single-line without verbose release copy.
      expect(find.textContaining('按需启动'), findsNothing);
      expect(find.byKey(const Key('subtitle-online-divider')), findsOneWidget);
      expect(
        find.byKey(const Key('subtitle-online-scroll-mask')),
        findsOneWidget,
      );
      // Both engine rows sit outside the online ScrollView.
      final scroll = find.byKey(const Key('subtitle-online-scroll'));
      expect(
        find.descendant(
          of: scroll,
          matching: find.byKey(const Key('subtitle-track-local-live')),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: scroll,
          matching: find.byKey(const Key('subtitle-track-local-sensevoice')),
        ),
        findsNothing,
      );

      // Select GPU track -> expands 28px micro-bar with Vulkan + quick chips.
      await tester.tap(find.byKey(const Key('subtitle-track-local-sensevoice')));
      await settleAsr(tester);
      await tester.pump();
      expect(
        harness.controller.isProfileSelected(
          session,
          AsrProfileId.sensevoiceMultiVulkan,
        ),
        isTrue,
      );
      final microbar = find.byKey(const Key('subtitle-sensevoice-microbar'));
      expect(microbar, findsOneWidget);
      expect(tester.getSize(microbar).height, closeTo(28, 0.5));
      expect(find.text('Vulkan'), findsOneWidget);

      // Emit CPU fallback backend metadata and verify 'CPU 回退' fits cleanly.
      harness.children.single.emitReady(
        epoch: 1,
        backend: 'cpu',
        deviceName: 'Fallback CPU',
      );
      await settleAsr(tester);
      await tester.pump();
      expect(find.text('CPU 回退'), findsOneWidget);

      // Quick language chip hot-switches session language without respawning.
      await tester.tap(find.byKey(const Key('subtitle-sensevoice-lang-ja')));
      await settleAsr(tester);
      await tester.pump();
      expect(harness.controller.activeLanguage, 'ja');
      expect(harness.children, hasLength(1));
      expect(
        jsonDecode(harness.children.single.sentLines.last) as Map<String, dynamic>,
        allOf(
          containsPair('type', 'set_language'),
          containsPair('language', 'ja'),
        ),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'VOD local selection is mutually exclusive with official tracks',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const track = BiliSubtitleTrack(
        id: 1,
        lan: 'zh-CN',
        lanDoc: '中文',
        subtitleUrl: 'https://example.com/zh.json',
      );
      final service = _StubPlaybackService({
        track.subtitleUrl: const [
          BiliSubtitleCue(
            from: Duration.zero,
            to: Duration(seconds: 5),
            content: '官方字幕',
          ),
        ],
      });
      addTearDown(() => service.client.close());
      final session = PlayerSession(service: service);
      addTearDown(session.dispose);
      session.subtitles.setTracks([track], loginRequiredForAi: false);
      await session.subtitles.selectPrimary(track, persist: false);
      final harness = _Harness(installed: true);
      addTearDown(harness.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(Brightness.dark),
          home: Scaffold(
            body: SizedBox(
              width: 1000,
              height: 560,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  FloatingGlassPlayerDock(
                    session: session,
                    localAsrController: harness.controller,
                    localAsrPluginManager: harness.manager,
                    localAsrThreads: 2,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.byKey(const Key('player-subtitle')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      await tester.tap(find.byKey(const Key('subtitle-track-local-live')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(harness.controller.isOwnerSelected(session), isTrue);
      expect(session.subtitles.primaryTrack, isNull);
      expect(harness.children, hasLength(1));
      final start = jsonDecode(harness.children.single.sentLines.single) as Map;
      expect(start['type'], 'start');
      expect(
        find.descendant(
          of: find.byKey(const Key('player-subtitle')),
          matching: find.byIcon(Icons.closed_caption_rounded),
        ),
        findsOneWidget,
      );

      harness.children.single.emitError(
        code: 'AUDIO_CAPTURE_LOST',
        message: 'lost',
        epoch: 1,
      );
      await settleAsr(tester);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(harness.controller.phase, LocalAsrPhase.error);
      expect(
        find.byKey(const Key('subtitle-local-live-retry')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('subtitle-local-live-retry')));
      await settleAsr(tester);
      await tester.pump();
      expect(harness.children, hasLength(2));

      // Switching back to an official track stops the local sidecar.
      await tester.tap(find.byKey(const ValueKey('subtitle-track-zh-CN')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(harness.controller.isOwnerSelected(session), isFalse);
      expect(session.subtitles.primaryTrack?.lan, 'zh-CN');
      expect(harness.controller.phase, LocalAsrPhase.inactive);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'live dock exposes shared CC panel above 720px and hides it below',
    (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      addTearDown(client.close);
      final session = _FakeLiveSession(service: BiliLiveService(client));
      addTearDown(session.dispose);
      final harness = _Harness(installed: true);
      addTearDown(harness.dispose);
      final styleCallbacks = <String>[];

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(Brightness.dark),
          home: Scaffold(
            body: LiveDockTestHost(
              session: session,
              isFullscreen: true,
              localAsr: harness.controller,
              localAsrThreads: 3,
              onLocalFontSizeChanged: (value) =>
                  styleCallbacks.add('font:$value'),
              onLocalBgOpacityChanged: (value) =>
                  styleCallbacks.add('bg:$value'),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const Key('live-subtitle')), findsOneWidget);
      await tester.tap(find.byKey(const Key('live-subtitle')));
      await tester.pump();
      final panel = find.byKey(const Key('subtitle-menu-panel'));
      expect(panel, findsOneWidget);
      expect(
        find.byKey(const Key('subtitle-track-local-live')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('subtitle-track-local-sensevoice')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('subtitle-online-divider')), findsNothing);
      expect(
        find.descendant(of: panel, matching: find.byType(BackdropFilter)),
        findsNothing,
      );
      expect(
        find.descendant(of: panel, matching: find.byType(ScaleTransition)),
        findsNothing,
      );
      final panelRect = tester.getRect(panel);
      expect(panelRect.left, greaterThanOrEqualTo(12));
      expect(panelRect.right, lessThanOrEqualTo(1920 - 12));

      await tester.tap(find.text('显示样式'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      await tester.tap(find.text('大'));
      await tester.pump();
      expect(harness.controller.fontSize, 22);
      expect(styleCallbacks.contains('font:22.0'), isTrue);
      expect(
        find.descendant(of: panel, matching: find.byType(BackdropFilter)),
        findsNothing,
      );

      await tester.tapAt(const Offset(20, 20));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(panel, findsNothing);

      // Selecting local from the live CC panel starts with configured threads.
      await tester.tap(find.byKey(const Key('live-subtitle')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('subtitle-track-local-live')));
      await settleAsr(tester);
      await tester.pump();
      expect(harness.children, hasLength(1));
      final start = jsonDecode(harness.children.single.sentLines.single) as Map;
      expect(start['type'], 'start');
      expect(start['threads'], 3);
      expect(
        find.descendant(
          of: find.byKey(const Key('live-subtitle')),
          matching: find.byIcon(Icons.closed_caption_rounded),
        ),
        findsOneWidget,
      );

      tester.view.physicalSize = const Size(720, 640);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('live-subtitle')), findsNothing);
      expect(find.byKey(const Key('subtitle-menu-panel')), findsNothing);
      expect(tester.takeException(), isNull);

      tester.view.physicalSize = const Size(360, 640);
      await tester.pump();
      expect(find.byKey(const Key('live-subtitle')), findsNothing);
      expect(tester.takeException(), isNull);

      tester.view.physicalSize = const Size(1120, 720);
      await tester.pump();
      expect(find.byKey(const Key('live-subtitle')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('live CC panel shares download guide when plugin is missing', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final client = BiliDioClient(cookies: CookieService(CookieJar()));
    addTearDown(client.close);
    final session = _FakeLiveSession(service: BiliLiveService(client));
    addTearDown(session.dispose);
    final harness = _Harness(installed: false);
    addTearDown(harness.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(Brightness.dark),
        home: Scaffold(
          body: LiveDockTestHost(
            session: session,
            isFullscreen: true,
            localAsr: harness.controller,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('live-subtitle')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('subtitle-track-local-live')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(
      find.byKey(const Key('subtitle-local-live-download-guide')),
      findsOneWidget,
    );
    expect(harness.manager.installCalls, 0);
    expect(find.textContaining('预估下载：约'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'streaming pill fits HarmonyOSSansSC text without ellipsis during growth and steady state',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final loader = FontLoader('HarmonyOSSansSC')
        ..addFont(rootBundle.load('assets/fonts/HarmonyOS_Sans_SC_Regular.ttf'))
        ..addFont(rootBundle.load('assets/fonts/HarmonyOS_Sans_SC_Medium.ttf'));
      await loader.load();

      final harness = _Harness(installed: true);
      addTearDown(harness.dispose);
      final owner = Object();
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(Brightness.dark),
          home: Scaffold(
            body: SizedBox(
              width: 1280,
              height: 720,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  BiliSubtitleOverlay(
                    controller: harness.controller,
                    controlsVisible: false,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await harness.activate(owner);
      await settleAsr(tester);
      final child = harness.children.single;
      child.emitReady(epoch: 1);
      await settleAsr(tester);

      Text primary() =>
          tester.widget<Text>(find.byKey(const Key('bili-subtitle-primary')));

      child.emitPartial(epoch: 1, seq: 1, text: '老师');
      await settleAsr(tester);
      await settleCaptionAnimations(tester);

      child.emitPartial(epoch: 1, seq: 2, text: '老师说过生化危机');
      await settleAsr(tester);
      await tester.pump(const Duration(milliseconds: 60));
      expect(primary().overflow, TextOverflow.clip);

      await settleCaptionAnimations(tester);
      final textFinder = find.text('老师说过生化危机');
      expect(textFinder, findsOneWidget);
      final paragraph = tester.renderObject<RenderParagraph>(textFinder);
      expect(paragraph.didExceedMaxLines, isFalse);
      final pillSize = tester.getSize(find.byKey(const Key('bili-subtitle-pill')));
      final innerWidth =
          pillSize.width - BiliSubtitleOverlay.streamingHorizontalPadding * 2;
      final measuredWidth = paragraph
          .getDryLayout(const BoxConstraints())
          .width;
      expect(innerWidth, greaterThanOrEqualTo(measuredWidth));
      expect(primary().overflow, TextOverflow.clip);

      await harness.controller.disable(owner: owner);
      await tester.pump();
    },
  );

  testWidgets(
    'CC menu shows translation quick toggles and streaming pill renders bilingual line with real font',
    (tester) async {
      final loader = FontLoader('HarmonyOSSansSC')
        ..addFont(rootBundle.load('assets/fonts/HarmonyOS_Sans_SC_Regular.ttf'));
      await loader.load();
      final manager = FakePluginManager(
        installedValue: true,
        gpuInstalledValue: true,
      );
      final child = FakeAsrChildProcess(id: 5001);
      final sidecar = LocalAsrSidecar(
        processStarter: (_, _) async => child,
        jobAttacher: (_) => FakeAsrJobHandle(),
      );
      final translator = _StubUiTranslator();
      final controller = LocalAsrController(
        manager: manager,
        sidecar: sidecar,
        translator: translator,
        translateEnabled: false,
        bilingual: true,
      );
      final owner = Object();
      addTearDown(() {
        controller.dispose();
        translator.dispose();
        manager.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            brightness: Brightness.dark,
            fontFamily: 'HarmonyOSSansSC',
          ),
          home: Scaffold(
            body: Stack(
              children: [
                Align(
                  alignment: Alignment.topLeft,
                  child: SubtitleMenuPanel(
                    videoSession: null,
                    localAsr: controller,
                    pluginManager: manager,
                    owner: owner,
                    threads: 2,
                    onClose: () {},
                  ),
                ),
                Positioned.fill(
                  child: BiliSubtitleOverlay(
                    controller: controller,
                    controlsVisible: false,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await controller.activate(
        owner: owner,
        targetPid: 99,
        profile: AsrProfileId.sensevoiceMultiVulkan,
        language: 'en',
      );
      await settleAsr(tester);
      child.emitReady(epoch: 1, backend: 'vulkan', deviceName: 'GPU');
      await settleAsr(tester);
      await tester.pump();

      final subpanel = find.byKey(const Key('subtitle-local-subpanel'));
      final sensevoiceBar = find.byKey(const Key('subtitle-sensevoice-microbar'));
      final microbar = find.byKey(const Key('subtitle-translate-microbar'));
      expect(subpanel, findsOneWidget);
      expect(
        find.descendant(of: subpanel, matching: sensevoiceBar),
        findsOneWidget,
      );
      expect(
        find.descendant(of: subpanel, matching: microbar),
        findsOneWidget,
      );
      expect(tester.getSize(sensevoiceBar).height, closeTo(28, 0.5));
      expect(tester.getSize(microbar).height, closeTo(28, 0.5));
      expect(find.byKey(const Key('subtitle-translate-toggle')), findsOneWidget);
      expect(find.byKey(const Key('subtitle-bilingual-toggle')), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(
        find.descendant(
          of: microbar,
          matching: find.byType(ScaleTransition),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('subtitle-menu-panel')),
          matching: find.byType(ScaleTransition),
        ),
        findsNothing,
      );

      // When collapsed, '显示译文' sits flush with the right edge of '日'.
      final jaRightCollapsed = tester
          .getBottomRight(find.byKey(const Key('subtitle-sensevoice-lang-ja')))
          .dx;
      final translateRightCollapsed = tester
          .getBottomRight(find.byKey(const Key('subtitle-translate-toggle')))
          .dx;
      expect((jaRightCollapsed - translateRightCollapsed).abs(), lessThan(0.5));

      // Missing key hint appears once enabled without credentials, and bilingual toggle animates in.
      translator.hasKey = false;
      await tester.tap(find.byKey(const Key('subtitle-translate-toggle')));
      await tester.pumpAndSettle();
      expect(controller.translateEnabled, isTrue);
      expect(find.byKey(const Key('subtitle-bilingual-toggle')), findsOneWidget);
      expect(find.text('需配置密钥'), findsOneWidget);

      // Both rows share an exact flush right edge ('日' == '双语对照').
      final jaRight = tester
          .getBottomRight(find.byKey(const Key('subtitle-sensevoice-lang-ja')))
          .dx;
      final bilingualRight = tester
          .getBottomRight(find.byKey(const Key('subtitle-bilingual-toggle')))
          .dx;
      expect((jaRight - bilingualRight).abs(), lessThan(0.5));

      // With credentials, partial translation shows bilingual line and grows
      // without fading the shared prefix down from opacity 0.
      translator.hasKey = true;
      translator.reply = '今天天气';
      child.emitPartial(
        epoch: 1,
        seq: 1,
        sentenceId: 1,
        text: 'The weather today',
      );
      await settleAsr(tester);
      await settleCaptionAnimations(tester);
      expect(find.byKey(const Key('bili-subtitle-primary')), findsOneWidget);
      expect(find.byKey(const Key('bili-subtitle-secondary')), findsOneWidget);
      expect(find.text('今天天气'), findsOneWidget);

      translator.reply = '今天天气非常好';
      child.emitFinal(
        epoch: 1,
        seq: 2,
        sentenceId: 1,
        text: 'The weather is wonderful today',
      );
      await settleAsr(tester);
      await tester.pump(const Duration(milliseconds: 20));
      final secondaryMid = tester.widget<Text>(
        find.byKey(const Key('bili-subtitle-secondary')),
      );
      final spans = (secondaryMid.textSpan as TextSpan?)?.children;
      expect(spans, isNotNull);
      expect((spans!.first as TextSpan).text, '今天天气');
      expect(
        (spans.first as TextSpan).style?.color?.a,
        closeTo(secondaryMid.style!.color!.a, 0.01),
      );
      await settleCaptionAnimations(tester);
      expect(find.text('今天天气非常好'), findsOneWidget);

      // Turning bilingual off replaces primary with translated text only.
      await tester.tap(find.byKey(const Key('subtitle-bilingual-toggle')));
      await settleCaptionAnimations(tester);
      expect(controller.bilingual, isFalse);
      expect(find.byKey(const Key('bili-subtitle-secondary')), findsNothing);
      expect(find.text('今天天气非常好'), findsOneWidget);
      await controller.disable(owner: owner);
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'CC GPU micro-bar shows lookahead buffer status and fallback tag',
    (tester) async {
      final manager = FakePluginManager(gpuInstalledValue: true);
      final children = <FakeAsrChildProcess>[];
      final sidecar = LocalAsrSidecar(
        processStarter: (_, _) async {
          final child = FakeAsrChildProcess(id: 3100 + children.length);
          children.add(child);
          return child;
        },
        jobAttacher: (_) => FakeAsrJobHandle(),
      );
      final controller = LocalAsrController(
        manager: manager,
        sidecar: sidecar,
        libmpvPathResolver: () => r'C:\app\libmpv-2.dll',
      );
      addTearDown(() {
        controller.dispose();
        manager.dispose();
      });
      final owner = Object();
      controller.setLookaheadSource(
        owner,
        const AsrLookaheadSource(mediaUrl: 'https://cdn.example/a.m4s'),
      );
      await controller.activate(
        owner: owner,
        targetPid: 42,
        profile: AsrProfileId.sensevoiceMultiVulkan,
      );
      await settleAsr(tester);
      children.first.emitReady(
        epoch: 1,
        backend: 'vulkan',
        mode: 'lookahead',
        capabilities: const ['lookahead'],
      );
      await settleAsr(tester);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(Brightness.dark),
          home: Scaffold(
            body: Center(
              child: SubtitleMenuPanel(
                videoSession: null,
                localAsr: controller,
                pluginManager: manager,
                owner: owner,
                threads: 2,
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Vulkan · 预读中'), findsOneWidget);

      children.first.emitHorizon(epoch: 1, decodedMs: 24000, inferredMs: 22500);
      await settleAsr(tester);
      expect(find.text('Vulkan · +22s'), findsOneWidget);

      children.first.emitHorizon(
        epoch: 1,
        decodedMs: 30000,
        inferredMs: 30000,
        eof: true,
      );
      await settleAsr(tester);
      expect(find.text('Vulkan · 已预读完'), findsOneWidget);

      final backendText = tester.widget<Text>(
        find.byKey(const Key('subtitle-sensevoice-backend')),
      );
      expect(
        backendText.style?.fontFeatures,
        contains(const FontFeature.tabularFigures()),
      );

      children.first.emitError(
        code: 'LOOKAHEAD_OPEN_FAILED',
        epoch: 1,
        fatal: true,
      );
      await settleAsr(tester);
      children[1].emitReady(epoch: 2, backend: 'vulkan');
      await settleAsr(tester);
      expect(find.text('Vulkan · 实时'), findsOneWidget);
      await controller.disable(owner: owner);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'CC CPU status bar shows lookahead buffer progress and fallback tag',
    (tester) async {
      final manager = FakePluginManager(installedValue: true);
      final children = <FakeAsrChildProcess>[];
      final sidecar = LocalAsrSidecar(
        processStarter: (_, _) async {
          final child = FakeAsrChildProcess(id: 3200 + children.length);
          children.add(child);
          return child;
        },
        jobAttacher: (_) => FakeAsrJobHandle(),
      );
      final controller = LocalAsrController(
        manager: manager,
        sidecar: sidecar,
        libmpvPathResolver: () => r'C:\app\libmpv-2.dll',
      );
      addTearDown(() {
        controller.dispose();
        manager.dispose();
      });
      final owner = Object();
      controller.setLookaheadSource(
        owner,
        const AsrLookaheadSource(mediaUrl: 'https://cdn.example/cpu.m4s'),
      );
      await controller.activate(
        owner: owner,
        targetPid: 42,
        profile: AsrProfileId.zipformerZhEnCpu,
      );
      await settleAsr(tester);
      children.first.emitReady(
        epoch: 1,
        backend: 'cpu',
        mode: 'lookahead',
        capabilities: const ['lookahead'],
      );
      await settleAsr(tester);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(Brightness.dark),
          home: Scaffold(
            body: Center(
              child: SubtitleMenuPanel(
                videoSession: null,
                localAsr: controller,
                pluginManager: manager,
                owner: owner,
                threads: 2,
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('CPU · 预读中'), findsOneWidget);
      children.first.emitHorizon(epoch: 1, decodedMs: 20000, inferredMs: 18500);
      await settleAsr(tester);
      expect(find.text('CPU · +18s'), findsOneWidget);
      final statusText = tester.widget<Text>(
        find.byKey(const Key('subtitle-cpu-lookahead-status')),
      );
      expect(
        statusText.style?.fontFeatures,
        contains(const FontFeature.tabularFigures()),
      );
      children.first.emitError(
        code: 'LOOKAHEAD_OPEN_FAILED',
        epoch: 1,
        fatal: true,
      );
      await settleAsr(tester);
      children[1].emitReady(epoch: 2, backend: 'cpu');
      await settleAsr(tester);
      expect(find.text('CPU · 实时'), findsOneWidget);
      await controller.disable(owner: owner);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'CC menu aligns panel, rows, and non-scrolling online track to integer physical pixels at 125% DPR',
    (tester) async {
      final loader = FontLoader('HarmonyOSSansSC')
        ..addFont(rootBundle.load('assets/fonts/HarmonyOS_Sans_SC_Regular.ttf'))
        ..addFont(rootBundle.load('assets/fonts/HarmonyOS_Sans_SC_Medium.ttf'));
      await loader.load();

      const dpr = 1.25;
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = dpr;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const zhTrack = BiliSubtitleTrack(
        id: 1,
        lan: 'zh-CN',
        lanDoc: '中文',
        subtitleUrl: 'https://example.com/zh.json',
      );
      final service = _StubPlaybackService(const {});
      addTearDown(() => service.client.close());
      final session = PlayerSession(service: service);
      addTearDown(session.dispose);
      session.subtitles.setTracks(const [zhTrack], loginRequiredForAi: false);
      await session.subtitles.selectPrimary(zhTrack, persist: false);
      final harness = _Harness(installed: true, gpuInstalled: true);
      addTearDown(harness.dispose);

      final playerBoxKey = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(Brightness.dark),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(20),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 68,
                    child: Column(
                      children: [
                        const SizedBox(height: 47.4),
                        ClipRRect(
                          key: playerBoxKey,
                          borderRadius: BorderRadius.circular(16),
                          child: AspectRatio(
                            aspectRatio: 16 / 9,
                            child: FloatingGlassPlayerDock(
                              session: session,
                              playerBoxKey: playerBoxKey,
                              localAsrController: harness.controller,
                              localAsrPluginManager: harness.manager,
                              localAsrThreads: 2,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 20),
                  const Expanded(flex: 32, child: SizedBox.shrink()),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('player-subtitle')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();

      final menu = find.byKey(const Key('subtitle-menu-panel'));
      expect(menu, findsOneWidget);
      // Single non-scrolling track must not be wrapped in an offscreen ShaderMask.
      expect(
        find.byKey(const Key('subtitle-online-scroll-mask')),
        findsNothing,
      );

      final misalignments = <String>[];
      void checkPixel(double logical, String label) {
        final px = logical * dpr;
        if ((px - px.roundToDouble()).abs() >= 1e-5) {
          misalignments.add('$label=$logical (${px.toStringAsFixed(4)}px)');
        }
      }

      void auditCurrent(String stateTag) {
        final menuRect = tester.getRect(menu);
        checkPixel(menuRect.left, '$stateTag.menu.left');
        checkPixel(menuRect.top, '$stateTag.menu.top');
        checkPixel(menuRect.bottom, '$stateTag.menu.bottom');
        for (final key in const [
          Key('subtitle-track-off'),
          Key('subtitle-track-local-live'),
          Key('subtitle-track-local-sensevoice'),
          ValueKey('subtitle-track-zh-CN'),
        ]) {
          final r = tester.getRect(find.byKey(key));
          checkPixel(r.left, '$stateTag.${key.toString()}.left');
          checkPixel(r.top, '$stateTag.${key.toString()}.top');
        }
        for (final label in const [
          '关闭字幕',
          '轻量实时字幕',
          '精准实时字幕',
          '中文',
        ]) {
          final r = tester.getRect(
            find.descendant(of: menu, matching: find.text(label)),
          );
          checkPixel(r.left, '$stateTag.text[$label].left');
          checkPixel(r.top, '$stateTag.text[$label].top');
        }
      }

      auditCurrent('zh');
      // Now activate GPU track (matches screenshot 2 with subpanel above 中文).
      await tester.tap(find.byKey(const Key('subtitle-track-local-sensevoice')));
      await settleAsr(tester);
      await tester.pump(const Duration(milliseconds: 200));
      auditCurrent('gpu');

      expect(
        misalignments,
        isEmpty,
        reason: 'Misaligned CC menu @ DPR $dpr: ${misalignments.join(', ')}',
      );
      expect(tester.takeException(), isNull);
    },
  );
}

class _StubUiTranslator extends SubtitleTranslator {
  bool hasKey = true;
  String? reply;

  @override
  TranslatorStatusKind get status =>
      hasKey ? TranslatorStatusKind.idle : TranslatorStatusKind.missingKey;

  @override
  String? get statusHint => hasKey ? null : '需配置密钥';

  @override
  bool get hasCredentials => hasKey;

  @override
  bool get isCircuitOpen => false;

  @override
  void updateConfig({
    TranslatorProviderPreset? preset,
    String? baseUrl,
    String? model,
    String? apiKey,
    bool clearApiKey = false,
  }) {}

  @override
  Future<String?> translateFinal({
    required String text,
    required String sourceLang,
    required int epoch,
    required int seq,
    SubtitleTranslationContext? context,
  }) async => reply;

  @override
  void cancelPending() {}

  @override
  void resetCircuitBreaker() {}
}
