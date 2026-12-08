import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/core/widgets/pili_loader.dart';
import 'package:bilipure/features/anime/models/anime_source.dart';
import 'package:bilipure/features/anime/state/anime_providers.dart';
import 'package:bilipure/features/anime/ui/anime_rule_manager_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _StreamingSourcesController extends AnimeSourcesController {
  @override
  Future<AnimeSourcesState> build() async => const AnimeSourcesState(
    sources: [
      AnimeSource(
        id: 'fast',
        name: '快速源',
        type: AnimeSourceType.maccmsJson,
        latencyMs: 100,
        apiUrl: 'https://fast.example/api.php/provide/vod/',
      ),
      AnimeSource(
        id: 'slow',
        name: '慢速源',
        type: AnimeSourceType.maccmsJson,
        latencyMs: 500,
        apiUrl: 'https://slow.example/api.php/provide/vod/',
      ),
    ],
    testing: true,
  );

  void finishFast() {
    final current = state.requireValue;
    state = AsyncData(
      current.copyWith(
        sources: [
          for (final source in current.sources)
            if (source.id == 'fast') source.withLatency(88) else source,
        ],
      ),
    );
  }
}

class _FakeSourcesController extends AnimeSourcesController {
  int testCalls = 0;

  @override
  Future<AnimeSourcesState> build() async => const AnimeSourcesState(
    sources: [
      AnimeSource(
        id: 'fast',
        name: '快速源',
        type: AnimeSourceType.maccmsJson,
        latencyMs: 185,
        apiUrl: 'https://fast.example/api.php/provide/vod/',
      ),
      AnimeSource(
        id: 'unknown',
        name: '未测速源',
        type: AnimeSourceType.htmlCss,
        baseUrl: 'https://unknown.example',
      ),
      AnimeSource(
        id: 'timeout',
        name: '超时源',
        type: AnimeSourceType.htmlCss,
        baseUrl: 'https://timeout.example',
        latencyMs: AnimeSource.latencyTimeout,
      ),
      AnimeSource(
        id: 'blocked',
        name: '拦截源',
        type: AnimeSourceType.htmlCss,
        baseUrl: 'https://blocked.example',
        latencyMs: AnimeSource.latencyTimeout,
        probeError: 'http_403',
        probeDetail: '站点返回 HTTP 403',
      ),
      AnimeSource(
        id: 'slow',
        name: '慢速源',
        type: AnimeSourceType.maccmsJson,
        latencyMs: 420,
        apiUrl: 'https://slow.example/api.php/provide/vod/',
      ),
      AnimeSource(
        id: 'slowest',
        name: '极慢源',
        type: AnimeSourceType.htmlCss,
        latencyMs: 1200,
        baseUrl: 'https://slowest.example',
      ),
    ],
    cacheOnly: false,
  );

  @override
  Future<void> testLatency() async {
    testCalls++;
    state = AsyncData(state.requireValue.copyWith(testing: true));
  }
}

Widget _app(AnimeSourcesController controller) {
  return ProviderScope(
    overrides: [animeSourcesProvider.overrideWith(() => controller)],
    child: MaterialApp(
      theme: AppTheme.build(Brightness.dark),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => showAnimeSourceManager(context),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('shows measured, unmeasured and timed-out latency badges', (
    tester,
  ) async {
    final controller = _FakeSourcesController();
    await tester.pumpWidget(_app(controller));
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.text('源管理'), findsOneWidget);
    expect(find.text('6 / 6 已启用'), findsOneWidget);
    expect(find.text('185ms'), findsOneWidget);
    expect(find.text('420ms'), findsOneWidget);
    expect(find.text('未测速'), findsOneWidget);
    expect(find.text('超时'), findsOneWidget);
    expect(find.text('403 拦截'), findsOneWidget);
    expect(find.text('测速'), findsOneWidget);
    expect(find.text('立即同步'), findsOneWidget);
    expect(find.text('导入'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('1200ms'),
      100,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('1200ms'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('test button starts a latency run once', (tester) async {
    final controller = _FakeSourcesController();
    await tester.pumpWidget(_app(controller));
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('测速'));
    await tester.pump();

    expect(controller.testCalls, 1);
    expect(find.text('测速中'), findsOneWidget);
    // The button is disabled while testing, so a second tap cannot start a
    // concurrent run.
    await tester.tap(find.text('测速中'), warnIfMissed: false);
    await tester.pump();
    expect(controller.testCalls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('one finished source keeps other spinners alive', (tester) async {
    final controller = _StreamingSourcesController();
    await tester.pumpWidget(_app(controller));
    await tester.tap(find.text('打开'));
    // Spinners repeat forever, so settle on a fixed number of frames instead
    // of waiting for an idle tree.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    final slowRow = find.byKey(const ValueKey('source-slow'));
    final slowSpinner = find.descendant(
      of: slowRow,
      matching: find.byType(PiliLoader),
    );
    expect(slowSpinner, findsOneWidget);
    final slowState = tester.state(slowSpinner);

    final testButton = find.ancestor(
      of: find.text('测速中'),
      matching: find.byType(TextButton),
    );
    final buttonSpinner = find.descendant(
      of: testButton,
      matching: find.byType(PiliLoader),
    );
    final buttonState = tester.state(buttonSpinner);

    controller.finishFast();
    await tester.pump();

    // The slow row keeps the very same loader state (no rebuild reset), and
    // its row position is untouched while another source finishes.
    expect(tester.state(slowSpinner), same(slowState));
    expect(tester.state(buttonSpinner), same(buttonState));
    expect(find.text('测速中'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('rows keep their order and keys while testing', (tester) async {
    final controller = _StreamingSourcesController();
    await tester.pumpWidget(_app(controller));
    await tester.tap(find.text('打开'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    // Both rows exist, keyed by source id (never index).
    expect(find.byKey(const ValueKey('source-fast')), findsOneWidget);
    expect(find.byKey(const ValueKey('source-slow')), findsOneWidget);

    // Finishing one source must not reorder the list mid-run: the slow row
    // still sits below the fast row.
    controller.finishFast();
    await tester.pump();
    final fastCenter = tester.getCenter(
      find.byKey(const ValueKey('source-fast')),
    );
    final slowCenter = tester.getCenter(
      find.byKey(const ValueKey('source-slow')),
    );
    expect(slowCenter.dy, greaterThan(fastCenter.dy));
    expect(tester.takeException(), isNull);
  });

  testWidgets('latency slot keeps a fixed box while testing', (tester) async {
    final controller = _StreamingSourcesController();
    await tester.pumpWidget(_app(controller));
    await tester.tap(find.text('打开'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    final fastRow = find.byKey(const ValueKey('source-fast'));
    // The 80×22 slot exists even while the spinner is showing.
    final slot = find.descendant(
      of: fastRow,
      matching: find.byWidgetPredicate(
        (w) => w is SizedBox && w.width == 80 && w.height == 22,
      ),
    );
    expect(slot, findsOneWidget);
    final before = tester.getRect(slot);

    controller.finishFast();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // The slot keeps its exact left edge and width: the spinner never snapped
    // left, and the row above/below stayed put.
    final after = tester.getRect(slot);
    expect(after.left, before.left);
    expect(after.width, before.width);
    expect(after.top, before.top);
    expect(tester.takeException(), isNull);
  });
}
