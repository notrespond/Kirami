import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/player/bili_subtitle_controller.dart';
import 'package:bilipure/core/player/player_session.dart';
import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/models/bili_subtitle.dart';
import 'package:bilipure/models/player_v2_meta.dart';
import 'package:bilipure/ui/widgets/bili_subtitle_overlay.dart';
import 'package:bilipure/ui/widgets/floating_glass_player_dock.dart';
import 'package:bilipure/ui/widgets/kirami_danmaku_slider.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _StubSubtitleService extends BiliPlaybackService {
  _StubSubtitleService(this.cuesByUrl)
    : super(BiliDioClient(cookies: CookieService(CookieJar())));

  final Map<String, List<BiliSubtitleCue>> cuesByUrl;
  int fetchCalls = 0;

  @override
  Future<List<BiliSubtitleCue>> fetchSubtitleCues(
    String rawUrl, {
    CancelToken? cancelToken,
  }) async {
    fetchCalls++;
    return cuesByUrl[rawUrl] ?? const [];
  }
}

void main() {
  test('PlayerV2Meta parses subtitle tracks, dm_mask, and login flag', () {
    final meta = PlayerV2Meta.fromJson({
      'need_login_subtitle': true,
      'subtitle': {
        'subtitles': [
          {
            'id': 1,
            'lan': 'ai-zh',
            'lan_doc': '中文（自动生成）',
            'subtitle_url': '//aisubtitle.hdslb.com/bfs/ai_subtitle/a.json',
            'ai_type': 1,
          },
          {
            'id': 2,
            'lan': 'en-US',
            'lan_doc': 'English',
            'subtitle_url': 'http://aisubtitle.hdslb.com/bfs/sub/b.json',
            'type': 0,
          },
        ],
      },
      'dm_mask': {
        'cid': 12345,
        'plat': 0,
        'fps': 30,
        'time': 0,
        'mask_url': '//upos-sz-staticcos-cmask.bilivideo.com/x.webmask',
      },
    });
    expect(meta.loginRequiredForAiSubtitle, isTrue);
    expect(meta.subtitles.length, 2);
    expect(meta.subtitles[0].isAi, isTrue);
    expect(
      meta.subtitles[0].subtitleUrl,
      'https://aisubtitle.hdslb.com/bfs/ai_subtitle/a.json',
    );
    expect(meta.subtitles[1].isAi, isFalse);
    expect(
      meta.subtitles[1].subtitleUrl,
      'https://aisubtitle.hdslb.com/bfs/sub/b.json',
    );
    expect(
      meta.dmMask?.maskUrl,
      'https://upos-sz-staticcos-cmask.bilivideo.com/x.webmask',
    );
  });

  test('BiliSubtitleCue.parseBccJson sorts cues and skips malformed rows', () {
    final cues = BiliSubtitleCue.parseBccJson({
      'body': [
        {'from': 5.0, 'to': 7.5, 'content': '第二句'},
        {'from': 1.2, 'to': 3.4, 'content': '第一句', 'location': 2},
        {'from': 8.0, 'to': 6.0, 'content': '无效反转'},
        {'from': 9.0, 'to': 10.0, 'content': '   '},
      ],
    });
    expect(cues.length, 2);
    expect(cues[0].content, '第一句');
    expect(cues[1].content, '第二句');
    expect(
      BiliSubtitleController.cueTextAt(cues, const Duration(milliseconds: 2000)),
      '第一句',
    );
    expect(
      BiliSubtitleController.cueTextAt(cues, const Duration(milliseconds: 4000)),
      '',
    );
  });

  testWidgets('BiliSubtitleOverlay renders bilingual primary and secondary lines', (
    tester,
  ) async {
    const zh = BiliSubtitleTrack(
      id: 1,
      lan: 'zh-CN',
      lanDoc: '中文',
      subtitleUrl: 'https://example.com/zh.json',
    );
    const en = BiliSubtitleTrack(
      id: 2,
      lan: 'en-US',
      lanDoc: 'English',
      subtitleUrl: 'https://example.com/en.json',
    );
    final service = _StubSubtitleService({
      zh.subtitleUrl: const [
        BiliSubtitleCue(
          from: Duration(seconds: 1),
          to: Duration(seconds: 4),
          content: '你好世界',
        ),
      ],
      en.subtitleUrl: const [
        BiliSubtitleCue(
          from: Duration(seconds: 1),
          to: Duration(seconds: 4),
          content: 'Hello World',
        ),
      ],
    });
    final controller = BiliSubtitleController(service: service);
    addTearDown(controller.dispose);
    controller.setTracks([zh, en], loginRequiredForAi: false);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              BiliSubtitleOverlay(controller: controller, controlsVisible: false),
            ],
          ),
        ),
      ),
    );
    expect(find.byKey(const Key('bili-subtitle-pill')), findsNothing);

    await controller.selectPrimary(zh);
    await controller.selectSecondary(en);
    controller.updatePosition(const Duration(seconds: 2));
    await tester.pump();

    expect(find.text('你好世界'), findsOneWidget);
    expect(find.text('Hello World'), findsOneWidget);
    final officialPrimary = tester.widget<Text>(find.text('你好世界'));
    expect(officialPrimary.textAlign, TextAlign.center);
    expect(officialPrimary.maxLines, isNull);
    expect(service.fetchCalls, 2);

    // Seeking past cue hides pill.
    controller.updatePosition(const Duration(seconds: 6));
    await tester.pump();
    expect(find.byKey(const Key('bili-subtitle-pill')), findsNothing);
  });

  testWidgets('BiliSubtitleOverlay clears the full floating dock height', (
    tester,
  ) async {
    const zh = BiliSubtitleTrack(
      id: 1,
      lan: 'zh-CN',
      lanDoc: '中文',
      subtitleUrl: 'https://example.com/zh.json',
    );
    final service = _StubSubtitleService({
      zh.subtitleUrl: const [
        BiliSubtitleCue(
          from: Duration.zero,
          to: Duration(seconds: 5),
          content: '迪哥迪哥',
        ),
      ],
    });
    final controller = BiliSubtitleController(service: service);
    addTearDown(controller.dispose);
    controller.setTracks([zh], loginRequiredForAi: false);
    await controller.selectPrimary(zh);
    controller.updatePosition(const Duration(seconds: 1));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              BiliSubtitleOverlay(controller: controller, controlsVisible: true),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final visiblePadding = tester.widget<AnimatedPadding>(
      find.byKey(const Key('bili-subtitle-padding')),
    );
    expect(
      (visiblePadding.padding as EdgeInsets).bottom,
      greaterThanOrEqualTo(BiliSubtitleOverlay.dockVisibleBottomPadding),
    );
    // Dock height is 102px (12+8+36+4+36+6) and hovered wave peaks at 106px.
    expect(BiliSubtitleOverlay.dockVisibleBottomPadding, greaterThan(106));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              BiliSubtitleOverlay(
                controller: controller,
                controlsVisible: false,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final hiddenPadding = tester.widget<AnimatedPadding>(
      find.byKey(const Key('bili-subtitle-padding')),
    );
    expect(
      (hiddenPadding.padding as EdgeInsets).bottom,
      BiliSubtitleOverlay.hiddenBottomPadding,
    );
  });

  testWidgets('subtitle popover deduplicates tracks, isolates AI badge, and uses Kirami slider', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tracks = [
      const BiliSubtitleTrack(
        id: 1,
        lan: 'ai-zh',
        lanDoc: '中文',
        subtitleUrl: 'https://example.com/zh.json',
        isAi: true,
      ),
      const BiliSubtitleTrack(
        id: 2,
        lan: 'ai-en',
        lanDoc: 'English',
        subtitleUrl: 'https://example.com/en.json',
        isAi: true,
      ),
      const BiliSubtitleTrack(
        id: 3,
        lan: 'ai-ar',
        lanDoc: 'العربية',
        subtitleUrl: 'https://example.com/ar.json',
        isAi: true,
      ),
      const BiliSubtitleTrack(
        id: 4,
        lan: 'ai-ja',
        lanDoc: '日本語',
        subtitleUrl: 'https://example.com/ja.json',
        isAi: true,
      ),
    ];
    final service = _StubSubtitleService({
      for (final t in tracks)
        t.subtitleUrl: [
          BiliSubtitleCue(
            from: Duration.zero,
            to: const Duration(seconds: 5),
            content: t.lanDoc,
          ),
        ],
    });
    final session = PlayerSession(service: service);
    addTearDown(session.dispose);
    session.subtitles.setTracks(tracks, loginRequiredForAi: false);
    await session.subtitles.selectPrimary(tracks[0]);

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
                FloatingGlassPlayerDock(session: session),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('player-subtitle')));
    await tester.pumpAndSettle();

    expect(find.text('字幕轨道'), findsOneWidget);
    expect(find.text('显示样式'), findsOneWidget);
    final subtitleMenu = find.byKey(const ValueKey(DockPopoverType.subtitle));
    expect(subtitleMenu, findsOneWidget);
    for (final type in [
      ScaleTransition,
      AnimatedScale,
      SlideTransition,
      AnimatedSlide,
      SizeTransition,
    ]) {
      expect(
        find.descendant(of: subtitleMenu, matching: find.byType(type)),
        findsNothing,
      );
    }
    // Each language appears exactly once (no duplicate Wrap chip list).
    expect(find.text('English'), findsOneWidget);
    expect(find.text('日本語'), findsOneWidget);
    // Arabic track text is separated from the AI micro-badge.
    expect(find.text('العربية'), findsOneWidget);
    expect(find.text('AI'), findsNWidgets(4));
    expect(find.text('双语副轨'), findsNothing);

    // Toggling secondary pill does not replace primary track.
    await tester.tap(find.byKey(const ValueKey('subtitle-secondary-ai-en')));
    await tester.pumpAndSettle();
    expect(session.subtitles.primaryTrack?.lan, 'ai-zh');
    expect(session.subtitles.secondaryTrack?.lan, 'ai-en');
    expect(find.text('清除副轨'), findsOneWidget);

    // Style tab renders preview and unified KiramiDanmakuSlider.
    await tester.tap(find.text('显示样式'));
    await tester.pumpAndSettle();
    expect(find.text('字幕预览效果'), findsOneWidget);
    expect(find.byType(KiramiDanmakuSlider), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
