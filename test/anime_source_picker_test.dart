import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/features/anime/engine/anime_http_client.dart';
import 'package:bilipure/features/anime/engine/anime_source_parser.dart';
import 'package:bilipure/features/anime/models/anime_item.dart';
import 'package:bilipure/features/anime/models/anime_source.dart';
import 'package:bilipure/features/anime/models/vod_search_scope.dart';
import 'package:bilipure/features/anime/state/anime_providers.dart';
import 'package:bilipure/features/anime/ui/anime_source_picker.dart';
import 'package:dio/dio.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeParser extends AnimeSourceParser {
  _FakeParser() : super(AnimeHttpClient());

  @override
  Future<List<AnimeSearchHit>> search(
    AnimeSource source,
    String keyword, {
    CancelToken? cancelToken,
    VodSearchScope? scope,
  }) async {
    return [
      AnimeSearchHit(
        sourceId: source.id,
        sourceName: source.name,
        title: '测试番',
        detailUrl: 'https://example.com/${source.id}/1',
        latestEpisode: '更新至 12 集',
      ),
      AnimeSearchHit(
        sourceId: source.id,
        sourceName: source.name,
        title: '测试番 第二季',
        detailUrl: 'https://example.com/${source.id}/2',
      ),
    ];
  }
}

class _KeywordParser extends AnimeSourceParser {
  _KeywordParser(this.hitsByKeyword) : super(AnimeHttpClient());

  final Map<String, List<AnimeSearchHit>> hitsByKeyword;
  final keywords = <String>[];

  @override
  Future<List<AnimeSearchHit>> search(
    AnimeSource source,
    String keyword, {
    CancelToken? cancelToken,
    VodSearchScope? scope,
  }) async {
    keywords.add(keyword);
    return hitsByKeyword[keyword] ?? const [];
  }
}

const _sources = [
  AnimeSource(
    id: 's1',
    name: '源A',
    type: AnimeSourceType.maccmsJson,
    latencyMs: 185,
  ),
  AnimeSource(id: 's2', name: '源B', type: AnimeSourceType.htmlCss),
];

Widget _app({
  Brightness brightness = Brightness.dark,
  AnimeSourceParser? parser,
  List<AnimeSource> sources = _sources,
  String title = '测试番剧',
  String? alternateTitle,
}) {
  return ProviderScope(
    overrides: [
      animeSourceParserProvider.overrideWithValue(parser ?? _FakeParser()),
    ],
    child: MaterialApp(
      theme: AppTheme.build(brightness),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => showAnimeSourcePicker(
                context,
                title: title,
                sources: sources,
                alternateTitle: alternateTitle,
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    ),
  );
}

Future<void> _openPicker(WidgetTester tester) async {
  await tester.tap(find.text('打开'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('groups hits by source and hides redundant labels', (
    tester,
  ) async {
    await tester.pumpWidget(_app());
    await _openPicker(tester);

    expect(find.text('测试番剧'), findsOneWidget);
    expect(find.text('全部 (4)'), findsOneWidget);
    expect(find.text('源A (2)'), findsOneWidget);
    expect(find.text('源B (2)'), findsOneWidget);
    expect(find.text('API'), findsOneWidget);
    expect(find.text('WEB'), findsOneWidget);
    expect(find.text('185ms'), findsOneWidget);
    expect(find.textContaining('未测速'), findsNothing);
    expect(find.textContaining('HTML 源'), findsNothing);
    expect(find.textContaining('JSON 源'), findsNothing);
    expect(find.text('2 项'), findsNWidgets(2));

    final countRight = tester
        .getTopRight(find.byKey(const ValueKey('source-group-count')).first)
        .dx;
    final playRight = tester
        .getTopRight(find.byKey(const ValueKey('source-hit-play')).first)
        .dx;
    expect((countRight - playRight).abs(), lessThan(0.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('single source view drops the group header', (tester) async {
    await tester.pumpWidget(_app());
    await _openPicker(tester);

    await tester.tap(find.text('源A (2)'));
    await tester.pumpAndSettle();

    expect(find.text('源A'), findsNothing);
    expect(find.text('2 项'), findsNothing);
    expect(find.text('测试番'), findsOneWidget);
    expect(find.text('测试番 第二季'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('falls back to the cleaned title for sources without hits', (
    tester,
  ) async {
    const hit = AnimeSearchHit(
      sourceId: 's1',
      sourceName: '源A',
      title: '测试番剧',
      detailUrl: 'https://example.com/s1/clean',
    );
    final parser = _KeywordParser({
      '测试番剧': [hit],
    });
    await tester.pumpWidget(_app(parser: parser, title: '测试番剧 第二季'));
    await _openPicker(tester);

    expect(find.text('测试番剧'), findsOneWidget);
    expect(parser.keywords.first, '测试番剧 第二季');
    expect(parser.keywords, contains('测试番剧'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps multiple seasons and drops unrelated rows', (
    tester,
  ) async {
    final parser = _KeywordParser({
      '测试番剧': [
        const AnimeSearchHit(
          sourceId: 's1',
          sourceName: '源A',
          title: '测试番剧 第一季',
          detailUrl: 'https://example.com/s1/season-1',
        ),
        const AnimeSearchHit(
          sourceId: 's1',
          sourceName: '源A',
          title: '测试番剧 第二季',
          detailUrl: 'https://example.com/s1/season-2',
        ),
        const AnimeSearchHit(
          sourceId: 's1',
          sourceName: '源A',
          title: '完全无关的作品',
          detailUrl: 'https://example.com/s1/other',
        ),
      ],
    });
    await tester.pumpWidget(_app(parser: parser));
    await _openPicker(tester);

    expect(find.text('测试番剧 第一季'), findsOneWidget);
    expect(find.text('测试番剧 第二季'), findsOneWidget);
    expect(find.text('完全无关的作品'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('play button keeps its center while hovered', (tester) async {
    await tester.pumpWidget(_app());
    await _openPicker(tester);

    final play = find.byKey(const ValueKey('source-hit-play')).first;
    final icon = find
        .descendant(of: play, matching: find.byIcon(Icons.play_arrow_rounded))
        .first;
    final beforePlay = tester.getCenter(play);
    final beforeIcon = tester.getCenter(icon);

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(beforePlay);
    await tester.pump(const Duration(milliseconds: 220));

    final afterPlay = tester.getCenter(play);
    final afterIcon = tester.getCenter(icon);
    expect(afterPlay.dx, moreOrLessEquals(beforePlay.dx, epsilon: 0.01));
    expect(afterPlay.dy, moreOrLessEquals(beforePlay.dy, epsilon: 0.01));
    expect(afterIcon.dx, moreOrLessEquals(beforeIcon.dx, epsilon: 0.01));
    expect(afterIcon.dy, moreOrLessEquals(beforeIcon.dy, epsilon: 0.01));
    expect(tester.takeException(), isNull);
  });

  testWidgets('names sources that returned no matching hits', (tester) async {
    final parser = _KeywordParser({
      '测试番剧': [
        const AnimeSearchHit(
          sourceId: 's1',
          sourceName: '源A',
          title: '测试番剧 第一季',
          detailUrl: 'https://example.com/s1/1',
        ),
      ],
    });
    await tester.pumpWidget(_app(parser: parser));
    await _openPicker(tester);

    expect(find.text('测试番剧 第一季'), findsOneWidget);
    expect(find.text('未匹配：源B'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow light theme has no overflow', (tester) async {
    tester.view.physicalSize = const Size(420, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_app(brightness: Brightness.light));
    await _openPicker(tester);

    expect(find.text('全部 (4)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
