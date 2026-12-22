import 'dart:math' as math;

import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/player/player_session.dart';
import 'package:bilipure/models/danmaku_comment.dart';
import 'package:bilipure/models/danmaku_filter.dart';
import 'package:bilipure/ui/widgets/bili_segmented_control.dart';
import 'package:bilipure/ui/widgets/danmaku_settings_panel.dart';
import 'package:bilipure/ui/widgets/kirami_danmaku_slider.dart';
import 'package:bilipure/ui/widgets/popup_scroll_barrier.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/gestures.dart';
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
    await tester.pump(const Duration(milliseconds: 220));
    expect(find.byKey(const Key('filter-input')), findsOneWidget);
    expect(find.text('同步账户'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // The fixed header survives switching back and forth.
    await tester.tap(find.text('常规设置'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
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
    expect(session.danmakuOption.fontSize, 31);
    expect(session.danmakuOption.strokeWidth, greaterThan(2.0));

    await tester.tap(find.text('小'));
    await tester.pump();
    expect(session.danmakuOption.fontSize, 20);
    expect(session.danmakuOption.strokeWidth, lessThan(2.0));

    await tester.tap(find.text('标准'));
    await tester.pump();
    expect(session.danmakuOption.fontSize, 25);
    expect(session.danmakuOption.strokeWidth, closeTo(2.0, 0.001));

    final safeBefore = session.danmakuOption.safeArea;
    await tester.tap(find.byKey(const Key('danmaku-safe-area')));
    await tester.pump();
    expect(session.danmakuOption.safeArea, isNot(safeBefore));

    bool? maskCallback;
    session.onDanmakuSmartMaskChanged = (value) => maskCallback = value;
    final maskBefore = session.danmakuSmartMask;
    expect(find.text('防挡字幕'), findsOneWidget);
    expect(find.text('智能防挡弹幕'), findsOneWidget);
    expect(find.text('当前视频无蒙版'), findsOneWidget);
    expect(find.text('边缘羽化'), findsNothing);
    expect(find.byKey(const Key('danmaku-smart-mask-feather')), findsNothing);
    await tester.tap(find.byKey(const Key('danmaku-smart-mask')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(session.danmakuSmartMask, isNot(maskBefore));
    expect(maskCallback, session.danmakuSmartMask);
    expect(find.text('边缘羽化'), findsOneWidget);
    expect(find.byKey(const Key('danmaku-smart-mask-feather')), findsOneWidget);

    bool? featherCallback;
    session.onDanmakuSmartMaskFeatherChanged = (value) =>
        featherCallback = value;
    final featherBefore = session.danmakuSmartMaskFeather;
    await tester.tap(find.byKey(const Key('danmaku-smart-mask-feather')));
    await tester.pump();
    expect(session.danmakuSmartMaskFeather, isNot(featherBefore));
    expect(featherCallback, session.danmakuSmartMaskFeather);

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

  testWidgets(
    'feather option is an animated indented child of smart mask',
    (tester) async {
      tester.view.physicalSize = const Size(520, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      session.setDanmakuSmartMask(false, notifyCallback: false);
      await tester.pumpWidget(_host(session));
      await tester.pump();
      final panel = find.byType(DanmakuSettingsPanel);
      final cs = Theme.of(tester.element(panel)).colorScheme;

      final offHeight = tester.getSize(panel).height;
      expect(find.text('边缘羽化'), findsNothing);
      expect(find.byKey(const Key('danmaku-smart-mask-feather')), findsNothing);

      await tester.tap(find.byKey(const Key('danmaku-smart-mask')));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(session.danmakuSmartMask, isTrue);
      expect(find.text('边缘羽化'), findsOneWidget);
      expect(find.byKey(const Key('danmaku-smart-mask-feather')), findsOneWidget);
      expect(
        find.ancestor(
          of: find.byKey(const Key('danmaku-smart-mask-feather-row')),
          matching: find.byType(AnimatedSize),
        ),
        findsWidgets,
      );
      expect(
        find.ancestor(
          of: find.byKey(const Key('danmaku-smart-mask-feather-row')),
          matching: find.byType(AnimatedOpacity),
        ),
        findsOneWidget,
      );

      final label = tester.widget<Text>(find.text('边缘羽化'));
      expect(label.style?.fontSize, 12.5);
      expect(label.style?.color, cs.onSurfaceVariant);
      final primaryLabel = tester.widget<Text>(find.text('智能防挡弹幕'));
      expect(primaryLabel.style?.fontSize, 13);
      expect(primaryLabel.style?.fontWeight, FontWeight.w500);

      final maskRow = tester.getRect(
        find.byKey(const Key('danmaku-smart-mask-row')),
      );
      final featherRow = tester.getRect(
        find.byKey(const Key('danmaku-smart-mask-feather-row')),
      );
      expect(featherRow.top - maskRow.bottom, inInclusiveRange(4, 6));
      expect(
        tester.getTopLeft(find.text('边缘羽化')).dx -
            tester.getTopLeft(find.text('智能防挡弹幕')).dx,
        greaterThanOrEqualTo(12),
      );
      final guideFinder = find.byKey(
        const Key('danmaku-smart-mask-feather-guide'),
      );
      final guide = tester.widget<Container>(guideFinder);
      final guideDecoration = guide.decoration! as BoxDecoration;
      expect(guideDecoration.color, cs.outlineVariant.withValues(alpha: 0.45));
      expect(guideDecoration.borderRadius, BorderRadius.circular(1));
      expect(tester.getSize(guideFinder), const Size(2, 18));

      final onHeight = tester.getSize(panel).height;
      expect(onHeight, greaterThan(offHeight));

      await tester.tap(find.byKey(const Key('danmaku-smart-mask')));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(session.danmakuSmartMask, isFalse);
      expect(find.text('边缘羽化'), findsNothing);
      expect(find.byKey(const Key('danmaku-smart-mask-feather')), findsNothing);
      expect(tester.getSize(panel).height, closeTo(offHeight, 0.5));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('panel segmented controls use borderless matte track', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(520, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(_host(session));
    await tester.pump();
    final panel = find.byType(DanmakuSettingsPanel);
    final cs = Theme.of(tester.element(panel)).colorScheme;

    void expectMatte(Finder control, {double? height}) {
      expect(control, findsOneWidget);
      if (height != null) {
        expect(tester.getSize(control).height, height);
      }
      final container = tester.widget<Container>(
        find
            .descendant(of: control, matching: find.byType(Container))
            .first,
      );
      expect(container.padding, const EdgeInsets.all(2));
      final decoration = container.decoration! as BoxDecoration;
      expect(decoration.color, cs.surfaceContainerHigh);
      expect(decoration.border, isNull);
      expect(decoration.borderRadius, BorderRadius.circular(8));
      final indicator = tester.widget<DecoratedBox>(
        find.descendant(
          of: control,
          matching: find.byKey(const Key('segmented-indicator')),
        ),
      );
      final indicatorDecoration = indicator.decoration as BoxDecoration;
      expect(indicatorDecoration.color, cs.surfaceContainerHighest);
      expect(indicatorDecoration.borderRadius, BorderRadius.circular(6));
    }

    final tabControl = find.byType(BiliSegmentedControl<int>);
    expectMatte(tabControl, height: 26);
    expect(
      tester.widget<BiliSegmentedControl<int>>(tabControl).borderless,
      isTrue,
    );
    final doubleControls = find.byType(BiliSegmentedControl<double>);
    expect(doubleControls, findsNWidgets(2));
    expectMatte(doubleControls.at(0), height: 26);
    expectMatte(doubleControls.at(1), height: 26);
    final sendControl = find.byType(
      BiliSegmentedControl<DanmakuCommentMode>,
    );
    expectMatte(sendControl, height: 26);
    expect(
      tester
          .widget<BiliSegmentedControl<DanmakuCommentMode>>(sendControl)
          .borderless,
      isTrue,
    );
    // The panel shell itself also drops the old hard outline.
    final panelMaterial = tester.widget<Material>(
      find.descendant(of: panel, matching: find.byType(Material)).first,
    );
    expect(panelMaterial.shape, isNull);
    expect(panelMaterial.borderRadius, BorderRadius.circular(12));

    await tester.tap(find.textContaining('屏蔽规则'));
    await tester.pump();
    final ruleControl = find.byType(
      BiliSegmentedControl<DanmakuFilterRuleType>,
    );
    expectMatte(ruleControl, height: 26);
    expect(
      tester
          .widget<BiliSegmentedControl<DanmakuFilterRuleType>>(ruleControl)
          .borderless,
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('tab switch uses fade-only AnimatedSwitcher and AnimatedSize', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(520, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(_host(session));
    await tester.pump();
    final panel = find.byType(DanmakuSettingsPanel);
    expect(find.byKey(const ValueKey('danmaku-tab-general')), findsOneWidget);
    expect(
      find.descendant(of: panel, matching: find.byType(ScaleTransition)),
      findsNothing,
    );
    expect(
      find.descendant(of: panel, matching: find.byType(AnimatedScale)),
      findsNothing,
    );
    for (final transform in tester.widgetList<Transform>(
      find.descendant(of: panel, matching: find.byType(Transform)),
    )) {
      final m = transform.transform.storage;
      final sx = math.sqrt(m[0] * m[0] + m[1] * m[1]);
      final sy = math.sqrt(m[4] * m[4] + m[5] * m[5]);
      expect((sx - 1).abs() > 1e-6 || (sy - 1).abs() > 1e-6, isFalse);
    }
    final switcher = tester.widget<AnimatedSwitcher>(
      find.descendant(of: panel, matching: find.byType(AnimatedSwitcher)),
    );
    expect(switcher.duration, const Duration(milliseconds: 180));
    expect(switcher.switchInCurve, Curves.easeOutCubic);
    expect(switcher.switchOutCurve, Curves.easeInCubic);
    final probeTransition = switcher.transitionBuilder(
      const SizedBox(key: ValueKey('probe-transition')),
      const AlwaysStoppedAnimation<double>(1),
    );
    expect(probeTransition, isA<FadeTransition>());
    expect(probeTransition, isNot(isA<ScaleTransition>()));
    expect(
      find.descendant(of: panel, matching: find.byType(FadeTransition)),
      findsWidgets,
    );
    expect(
      find.descendant(of: panel, matching: find.byType(AnimatedSize)),
      findsWidgets,
    );
    final generalScroll = tester.widget<SingleChildScrollView>(
      find
          .descendant(
            of: panel,
            matching: find.byType(SingleChildScrollView),
          )
          .first,
    );
    expect(generalScroll.physics, isA<ClampingScrollPhysics>());
    expect(
      (generalScroll.physics! as ClampingScrollPhysics).parent,
      isA<AlwaysScrollableScrollPhysics>(),
    );
    expect(
      find.ancestor(
        of: find.byType(SingleChildScrollView).first,
        matching: find.byWidgetPredicate(
          (widget) => widget is NotificationListener<ScrollNotification>,
        ),
      ),
      findsWidgets,
    );

    await tester.tap(find.textContaining('屏蔽规则'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('danmaku-tab-rules')), findsOneWidget);
    expect(find.byKey(const ValueKey('danmaku-tab-general')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('panel blocks outer page wheel and header vertical drag', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(520, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    session.updateFilter(
      DanmakuFilter(textRules: [for (var i = 0; i < 40; i++) '规则$i']),
    );
    final outerController = ScrollController();
    addTearDown(outerController.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(Brightness.dark),
        home: Scaffold(
          body: ListView(
            controller: outerController,
            children: [
              const SizedBox(height: 120),
              Center(
                child: PopupScrollBarrier(
                  child: DanmakuSettingsPanel(
                    session: session,
                    maxWidth: 340,
                    onClose: () {},
                  ),
                ),
              ),
              const SizedBox(height: 1200),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(outerController.offset, 0);

    // Wheel over the top tab bar is swallowed before reaching the outer page.
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(find.byType(BiliSegmentedControl<int>)),
        scrollDelta: const Offset(0, 160),
      ),
    );
    await tester.pump();
    expect(outerController.offset, 0);

    // Wheel over the general panel content also stays inside the popup.
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(
          find.byKey(const Key('danmaku-smart-mask-row')),
        ),
        scrollDelta: const Offset(0, 160),
      ),
    );
    await tester.pump();
    expect(outerController.offset, 0);

    // Vertical drag on the non-scroll header does not drag the outer page.
    await tester.drag(
      find.byType(BiliSegmentedControl<int>),
      const Offset(0, -160),
    );
    await tester.pump();
    expect(outerController.offset, 0);

    // Switch to rules and wheel over the rule list: inner list scrolls, the
    // outer page stays still even at the edge.
    await tester.tap(find.textContaining('屏蔽规则'));
    await tester.pump();
    await tester.pumpAndSettle();
    final innerScroll = find
        .descendant(
          of: find.byType(RawScrollbar),
          matching: find.byType(SingleChildScrollView),
        )
        .first;
    final innerWidget = tester.widget<SingleChildScrollView>(innerScroll);
    expect(
      (innerWidget.physics! as ClampingScrollPhysics).parent,
      isA<AlwaysScrollableScrollPhysics>(),
    );
    final innerCenter = tester.getCenter(innerScroll);
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: innerCenter,
        scrollDelta: const Offset(0, 200),
      ),
    );
    await tester.pump();
    expect(outerController.offset, 0);
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: innerCenter,
        scrollDelta: const Offset(0, 2000),
      ),
    );
    await tester.pump();
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: innerCenter,
        scrollDelta: const Offset(0, 2000),
      ),
    );
    await tester.pump();
    expect(outerController.offset, 0);
    expect(tester.takeException(), isNull);
  });
}
