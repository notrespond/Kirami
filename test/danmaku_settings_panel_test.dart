import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/player/player_session.dart';
import 'package:bilipure/models/danmaku_comment.dart';
import 'package:bilipure/models/danmaku_filter.dart';
import 'package:bilipure/ui/widgets/danmaku_settings_panel.dart';
import 'package:bilipure/ui/widgets/kirami_danmaku_slider.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(PlayerSession session) => MaterialApp(
  theme: AppTheme.build(Brightness.dark),
  home: Scaffold(
    body: Center(
      child: DanmakuSettingsPanel(
        session: session,
        maxWidth: 340,
        onClose: () {},
      ),
    ),
  ),
);

void main() {
  late BiliDioClient client;
  late PlayerSession session;

  setUp(() {
    client = BiliDioClient(cookies: CookieService(CookieJar()));
    session = PlayerSession(service: BiliPlaybackService(client));
  });

  tearDown(() {
    session.dispose();
    client.close();
  });

  testWidgets('header is fixed and tabs switch without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(520, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_host(session));
    await tester.pump();
    expect(tester.getSize(find.byType(DanmakuSettingsPanel)).width, 340);
    expect(find.text('常规设置'), findsOneWidget);
    expect(find.text('屏蔽规则 (0)'), findsOneWidget);
    // General settings fits without a scrollbar.
    expect(
      find.descendant(
        of: find.byType(DanmakuSettingsPanel),
        matching: find.byType(Scrollbar),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);

    await tester.tap(find.textContaining('屏蔽规则'));
    await tester.pump();
    expect(find.byKey(const Key('filter-input')), findsOneWidget);
    expect(find.text('同步账户'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // The fixed header survives switching back and forth.
    await tester.tap(find.text('常规设置'));
    await tester.pump();
    expect(find.text('不透明度'), findsOneWidget);
    expect(find.text('常规设置'), findsOneWidget);
    final sliderTheme = tester.widget<SliderTheme>(
      find.descendant(
        of: find.byType(KiramiDanmakuSlider),
        matching: find.byType(SliderTheme),
      ),
    );
    expect(sliderTheme.data.trackHeight, 4);
    expect(
      sliderTheme.data.inactiveTrackColor,
      Colors.white.withValues(alpha: 0.20),
    );
    expect(sliderTheme.data.trackShape, isNotNull);
  });

  testWidgets('adding and removing a rule updates the tab counter', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(520, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_host(session));
    await tester.pump();
    await tester.tap(find.textContaining('屏蔽规则'));
    await tester.pump();

    await tester.enterText(find.byKey(const Key('filter-input')), '剧透');
    await tester.tap(find.byKey(const Key('filter-add')));
    await tester.pump();
    expect(find.text('剧透'), findsOneWidget);
    expect(find.text('屏蔽规则 (1)'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('filter-remove-剧透')));
    await tester.pump();
    expect(find.text('剧透'), findsNothing);
    expect(find.text('屏蔽规则 (0)'), findsOneWidget);
  });

  testWidgets('long rule lists scroll inside their own 220px corridor', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(520, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    session.updateFilter(
      DanmakuFilter(textRules: [for (var i = 0; i < 40; i++) '屏蔽词$i']),
    );
    await tester.pumpWidget(_host(session));
    await tester.pump();
    await tester.tap(find.textContaining('屏蔽规则'));
    await tester.pump();

    final scrollbar = find.descendant(
      of: find.byType(DanmakuSettingsPanel),
      matching: find.byType(RawScrollbar),
    );
    expect(scrollbar, findsOneWidget);
    final tagsView = tester.getSize(
      find.descendant(
        of: scrollbar,
        matching: find.byType(SingleChildScrollView),
      ),
    );
    expect(tagsView.height, lessThanOrEqualTo(220));
    expect(tester.takeException(), isNull);
  });

  testWidgets('general settings update the shared option and send state', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(520, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var optionChanged = false;
    DanmakuCommentMode? sendMode;
    Color? sendColor;
    session.onDanmakuOptionChanged = (_) => optionChanged = true;
    session.onDanmakuSendChanged = (mode, color) {
      sendMode = mode;
      sendColor = color;
    };
    await tester.pumpWidget(_host(session));
    await tester.pump();

    await tester.tap(find.text('1/4'));
    await tester.pump();
    expect(session.danmakuOption.area, 0.25);
    expect(optionChanged, isTrue);

    await tester.tap(find.text('大'));
    await tester.pump();
    expect(session.danmakuOption.fontSize, 22);

    final safeBefore = session.danmakuOption.safeArea;
    await tester.tap(find.byKey(const Key('danmaku-safe-area')));
    await tester.pump();
    expect(session.danmakuOption.safeArea, isNot(safeBefore));

    var mergedCallback = session.mergeDuplicateDanmaku;
    session.onDanmakuMergeDuplicatesChanged = (value) => mergedCallback = value;
    final mergeBefore = session.mergeDuplicateDanmaku;
    await tester.tap(find.byKey(const Key('danmaku-merge-duplicates')));
    await tester.pump();
    expect(session.mergeDuplicateDanmaku, isNot(mergeBefore));
    expect(mergedCallback, session.mergeDuplicateDanmaku);

    var perfCallback = session.danmakuPerformanceMode;
    session.onDanmakuPerformanceModeChanged = (value) => perfCallback = value;
    final perfBefore = session.danmakuPerformanceMode;
    await tester.tap(find.byKey(const Key('danmaku-performance-mode')));
    await tester.pump();
    expect(session.danmakuPerformanceMode, isNot(perfBefore));
    expect(perfCallback, session.danmakuPerformanceMode);
    expect(
      session.danmakuOption.shadowBlurRadius,
      session.danmakuPerformanceMode ? 0 : PlayerSession.defaultDanmakuShadowBlurRadius,
    );
    expect(find.byType(Scrollbar), findsNothing);

    await tester.tap(find.text('顶部'));
    await tester.pump();
    expect(session.sendMode, DanmakuCommentMode.top);
    expect(sendMode, DanmakuCommentMode.top);
    expect(sendColor, session.sendColor);
    expect(tester.takeException(), isNull);
  });
}
