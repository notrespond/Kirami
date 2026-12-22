import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/core/widgets/pili_loader.dart';
import 'package:bilipure/features/anime/models/anime_source.dart';
import 'package:bilipure/features/anime/models/anime_source_probe.dart';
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
    sourceOrder: ['fast', 'slow'],
    probeStates: {
      'fast': AnimeSourceProbeState.probing(),
      'slow': AnimeSourceProbeState.probing(),
    },
    probeProgress: AnimeProbeProgress(epoch: 1, total: 2, completed: 0),
  );

  void finishFast() {
    final current = state.requireValue;
    final probes = Map<String, AnimeSourceProbeState>.of(current.probeStates)
      ..['fast'] = const AnimeSourceProbeState.reachable(88);
    final sources = [
      for (final source in current.sources)
        if (source.id == 'fast') source.withLatency(88) else source,
    ];
    final progress = current.probeProgress!;
    final next = progress.advanced();
    state = AsyncData(
      current.copyWith(
        sources: sortAnimeSourcesByProbe(
          sources,
          probes,
          sourceOrder: current.sourceOrder,
        ),
        probeStates: Map.unmodifiable(probes),
        probeProgress: next.isRunning ? next : null,
        clearProbeProgress: !next.isRunning,
      ),
    );
  }
}

class _ReorderSourcesController extends AnimeSourcesController {
  @override
  Future<AnimeSourcesState> build() async => const AnimeSourcesState(
    sources: [
      AnimeSource(
        id: 'a',
        name: '源 A',
        type: AnimeSourceType.maccmsJson,
        apiUrl: 'https://a.example/api.php/provide/vod/',
      ),
      AnimeSource(
        id: 'b',
        name: '源 B',
        type: AnimeSourceType.maccmsJson,
        apiUrl: 'https://b.example/api.php/provide/vod/',
      ),
    ],
    sourceOrder: ['a', 'b'],
    probeStates: {
      'a': AnimeSourceProbeState.probing(),
      'b': AnimeSourceProbeState.probing(),
    },
    probeProgress: AnimeProbeProgress(epoch: 1, total: 2, completed: 0),
  );

  void finish(String id, int latencyMs) {
    final current = state.requireValue;
    final probes = Map<String, AnimeSourceProbeState>.of(current.probeStates)
      ..[id] = AnimeSourceProbeState.reachable(latencyMs);
    final sources = [
      for (final source in current.sources)
        if (source.id == id) source.withLatency(latencyMs) else source,
    ];
    final progress = current.probeProgress!;
    final next = progress.advanced();
    state = AsyncData(
      current.copyWith(
        sources: sortAnimeSourcesByProbe(
          sources,
          probes,
          sourceOrder: current.sourceOrder,
        ),
        probeStates: Map.unmodifiable(probes),
        probeProgress: next.isRunning ? next : null,
        clearProbeProgress: !next.isRunning,
      ),
    );
  }
}

class _FakeSourcesController extends AnimeSourcesController {
  int testCalls = 0;
  int cancelCalls = 0;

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
    sourceOrder: ['fast', 'unknown', 'timeout', 'blocked', 'slow', 'slowest'],
    cacheOnly: false,
  );

  @override
  Future<void> testLatency() async {
    testCalls++;
    final current = state.requireValue;
    state = AsyncData(
      current.copyWith(
        probeStates: {
          for (final source in current.sources)
            source.id: const AnimeSourceProbeState.probing(),
        },
        probeProgress: AnimeProbeProgress(
          epoch: testCalls,
          total: current.enabledCount,
          completed: 0,
        ),
      ),
    );
  }

  @override
  void cancelLatencyTest() {
    cancelCalls++;
    super.cancelLatencyTest();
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

  testWidgets('test button restarts probing and reports live progress', (
    tester,
  ) async {
    final controller = _FakeSourcesController();
    await tester.pumpWidget(_app(controller));
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('测速'));
    await tester.pump();

    expect(controller.testCalls, 1);
    expect(find.text('测速中'), findsOneWidget);
    expect(find.text('0/6'), findsOneWidget);
    // Tapping again starts a fresh batch; the controller invalidates the old
    // epoch, so late callbacks cannot pollute the new run.
    await tester.tap(find.text('测速中'));
    await tester.pump();
    expect(controller.testCalls, 2);
    expect(find.text('0/6'), findsOneWidget);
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

    // The finished row shows its latency immediately while the slow row keeps
    // the very same loader state and the top progress advances to 1/2.
    expect(find.text('88ms'), findsOneWidget);
    expect(find.text('1/2'), findsOneWidget);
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

  testWidgets('finished rows move into latency order while spinner rows keep state', (
    tester,
  ) async {
    final controller = _ReorderSourcesController();
    await tester.pumpWidget(_app(controller));
    await tester.tap(find.text('打开'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    final aRow = find.byKey(const ValueKey('source-a'));
    final bRow = find.byKey(const ValueKey('source-b'));
    expect(tester.getTopLeft(aRow).dy, lessThan(tester.getTopLeft(bRow).dy));
    final aSpinner = find.descendant(
      of: aRow,
      matching: find.byType(PiliLoader),
    );
    final aSpinnerState = tester.state(aSpinner);

    controller.finish('b', 60);
    await tester.pump();
    expect(tester.getTopLeft(bRow).dy, lessThan(tester.getTopLeft(aRow).dy));
    expect(find.descendant(of: bRow, matching: find.text('60ms')), findsOneWidget);
    expect(tester.state(aSpinner), same(aSpinnerState));
    expect(find.text('1/2'), findsOneWidget);

    controller.finish('a', 20);
    await tester.pump();
    expect(tester.getTopLeft(aRow).dy, lessThan(tester.getTopLeft(bRow).dy));
    expect(find.descendant(of: aRow, matching: find.text('20ms')), findsOneWidget);
    expect(find.text('测速'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('closing the manager cancels the active probe batch', (
    tester,
  ) async {
    final controller = _FakeSourcesController();
    await tester.pumpWidget(_app(controller));
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('测速'));
    await tester.pump();
    expect(find.text('测速中'), findsOneWidget);

    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('源管理'), findsNothing);
    expect(controller.cancelCalls, 1);
    expect(controller.state.requireValue.testing, isFalse);
    expect(tester.takeException(), isNull);
  });
}
