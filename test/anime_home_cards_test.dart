import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/features/anime/metadata/anime_metadata_provider.dart';
import 'package:bilipure/features/anime/models/anime_item.dart';
import 'package:bilipure/features/anime/models/anime_source.dart';
import 'package:bilipure/features/anime/models/anime_subject_detail.dart';
import 'package:bilipure/features/anime/models/anime_watch_progress.dart';
import 'package:bilipure/features/anime/state/anime_providers.dart';
import 'package:bilipure/features/anime/ui/anime_cover_placeholder.dart';
import 'package:bilipure/features/anime/ui/anime_home_page.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Sources extends AnimeSourcesController {
  _Sources(this.sources);

  final List<AnimeSource> sources;

  @override
  Future<AnimeSourcesState> build() async =>
      AnimeSourcesState(sources: sources, cacheOnly: false);
}

class _Progress extends AnimeProgressController {
  _Progress(this.records);

  final List<AnimeWatchProgress> records;

  @override
  Future<List<AnimeWatchProgress>> build() async => records;

  @override
  void remove(String key) {
    state = AsyncData(
      state.requireValue.where((record) => record.key != key).toList(),
    );
  }

  @override
  void recordProgress(AnimeWatchProgress record) {
    state = AsyncData([
      record,
      for (final existing in state.requireValue)
        if (existing.key != record.key) existing,
    ]);
  }

  @override
  Future<void> clear() async {
    state = const AsyncData([]);
  }
}

class _FakeCatalog implements AnimeMetadataProvider {
  @override
  Future<List<AnimeTimelineDay>> fetchTimeline() async => [
    AnimeTimelineDay(
      weekday: DateTime.now().weekday,
      items: const [
        AnimeItem(key: 'pgc:1', title: '放送中的番剧', coverUrl: '', seasonId: 1),
      ],
    ),
  ];

  @override
  Future<AnimeIndexPage> fetchIndex({int page = 1}) async =>
      const AnimeIndexPage(items: [], page: 1, hasMore: false);

  @override
  Future<List<AnimeItem>> searchCatalog(String keyword, {int page = 1}) async =>
      const [];

  @override
  Future<List<AnimeItem>> searchAnime(String keyword) async => const [];

  @override
  Future<AnimeSubjectDetail> fetchDetail(
    AnimeItem item, {
    bool refresh = false,
  }) async => throw UnimplementedError();
}

Widget _app({List<AnimeWatchProgress> records = const []}) {
  return ProviderScope(
    overrides: [
      animeCatalogProvider.overrideWith((ref) async => _FakeCatalog()),
      animeSourcesProvider.overrideWith(() => _Sources(const [])),
      animeProgressProvider.overrideWith(() => _Progress(records)),
    ],
    child: MaterialApp(
      theme: AppTheme.build(Brightness.dark),
      home: const Scaffold(body: AnimeHomePage()),
    ),
  );
}

final _records = [
  AnimeWatchProgress(
    key: 'w1',
    title: '观看中的番',
    ruleName: 'MX动漫',
    episodeTitle: '第02集',
    positionMs: 504000,
    durationMs: 1440000,
    followed: true,
    updatedAt: DateTime.now().subtract(const Duration(hours: 3)),
  ),
  AnimeWatchProgress(
    key: 'w2',
    title: '未开始的番',
    ruleName: '非凡资源',
    updatedAt: DateTime.now().subtract(const Duration(minutes: 1)),
  ),
  AnimeWatchProgress(
    key: 'w3',
    title: '已看完的番',
    ruleName: 'MX动漫',
    episodeTitle: '第12集',
    positionMs: 1390000,
    durationMs: 1440000,
    followed: true,
    updatedAt: DateTime.now().subtract(const Duration(days: 1)),
  ),
];

Future<void> _openWatch(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
  await tester.tap(find.text('追番记录'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
}

void main() {
  setUp(() {
    // Each test sets its own view size.
  });

  testWidgets('watch records render as a responsive card grid', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_app(records: _records));
    await _openWatch(tester);

    expect(find.text('全部 (3)'), findsOneWidget);
    expect(find.text('最近观看 (2)'), findsOneWidget);
    expect(find.text('已追番 (2)'), findsOneWidget);
    expect(find.text('观看中的番'), findsOneWidget);
    expect(find.text('未开始的番'), findsOneWidget);
    expect(find.text('已看完的番'), findsOneWidget);
    expect(find.text('08:24 / 24:00'), findsOneWidget);
    expect(find.text('本集已看完'), findsOneWidget);
    expect(find.text('未开始'), findsOneWidget);
    expect(find.byType(AnimeCoverPlaceholder), findsAtLeastNWidgets(1));

    final progressValues = tester
        .widgetList<LinearProgressIndicator>(
          find.byType(LinearProgressIndicator),
        )
        .map((indicator) => indicator.value)
        .toList();
    expect(progressValues, hasLength(3));
    expect(progressValues[0], closeTo(0.35, 0.001));
    // No duration -> zero fill, never a stray dot.
    expect(progressValues[1], 0);
    expect(progressValues[2], greaterThan(0.95));

    final first = tester.getTopLeft(find.byKey(const ValueKey('watch-w1')));
    final second = tester.getTopLeft(find.byKey(const ValueKey('watch-w2')));
    final third = tester.getTopLeft(find.byKey(const ValueKey('watch-w3')));
    // 1200px -> two columns: w1/w2 share a row and w3 starts the next one.
    expect((first.dy - second.dy).abs(), lessThan(1));
    expect(second.dx, greaterThan(first.dx));
    expect(third.dy, greaterThan(first.dy + 20));

    await tester.tap(find.text('已追番 (2)'));
    await tester.pump();
    expect(find.text('未开始的番'), findsNothing);
    expect(find.text('观看中的番'), findsOneWidget);

    await tester.tap(find.text('最近观看 (2)'));
    await tester.pump();
    expect(find.text('观看中的番'), findsOneWidget);
    expect(find.text('已看完的番'), findsOneWidget);

    await tester.tap(find.text('全部 (3)'));
    await tester.pump();
    expect(find.text('未开始的番'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('watch grid uses three columns on wide screens', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_app(records: _records));
    await _openWatch(tester);

    final positions = [
      for (final key in ['w1', 'w2', 'w3'])
        tester.getTopLeft(find.byKey(ValueKey('watch-$key'))),
    ];
    expect((positions[0].dy - positions[1].dy).abs(), lessThan(1));
    expect((positions[1].dy - positions[2].dy).abs(), lessThan(1));
    expect(positions[1].dx, greaterThan(positions[0].dx));
    expect(positions[2].dx, greaterThan(positions[1].dx));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'removing a record offers undo and clearing asks for confirmation',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(_app(records: _records));
      await _openWatch(tester);

      final card = find.byKey(const ValueKey('watch-w1'));
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
      await gesture.moveTo(tester.getCenter(card));
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(
        find.descendant(of: card, matching: find.byTooltip('移除记录')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('已移除「观看中的番」'), findsOneWidget);
      expect(card, findsNothing);

      await tester.tap(find.text('撤销'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byKey(const ValueKey('watch-w1')), findsOneWidget);

      await tester.tap(find.text('清空记录'));
      await tester.pump();
      expect(find.text('清空追番记录'), findsOneWidget);
      await tester.tap(find.text('清空'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('还没有观看记录'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
