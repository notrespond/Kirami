import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/features/anime/models/anime_stream_models.dart';
import 'package:bilipure/features/anime/ui/anime_player_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

AnimeDetail _detail() => AnimeDetail(
  title: '测试番',
  detailUrl: 'https://example.com/detail',
  routes: [
    AnimeRoute(
      name: '线路一',
      episodes: [
        for (var index = 0; index < 60; index++)
          AnimeEpisode(
            title: '第${index + 1}集',
            url: 'https://example.com/r1/$index',
            index: index,
          ),
      ],
    ),
    AnimeRoute(
      name: '线路二',
      episodes: [
        for (var index = 0; index < 3; index++)
          AnimeEpisode(
            title: '第${index + 1}集',
            url: 'https://example.com/r2/$index',
            index: index,
          ),
      ],
    ),
  ],
);

Widget _app({
  int routeIndex = 0,
  int episodeIndex = 0,
  void Function(int)? onRoute,
  void Function(int)? onEpisode,
  VoidCallback? onSwitchSource,
  AnimeDetail? detail,
  Set<String> watchedKeys = const <String>{},
  String Function(int routeIndex, AnimeEpisode episode)? episodeWatchKey,
}) {
  return MaterialApp(
    theme: AppTheme.build(Brightness.dark),
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 300,
          height: 600,
          child: AnimeEpisodePanel(
            detail: detail ?? _detail(),
            routeIndex: routeIndex,
            episodeIndex: episodeIndex,
            sourceName: 'MX动漫',
            watchedKeys: watchedKeys,
            episodeWatchKey: episodeWatchKey,
            onSwitchSource: onSwitchSource ?? () {},
            onRoute: onRoute ?? (_) {},
            onEpisode: onEpisode ?? (_) {},
          ),
        ),
      ),
    ),
  );
}

AnimeDetail _shortRouteDetail() => AnimeDetail(
  title: '测试番',
  detailUrl: 'https://example.com/detail',
  routes: [
    AnimeRoute(
      name: 'ffm3u8',
      episodes: [
        AnimeEpisode(title: '第01集', url: 'https://example.com/a/0', index: 0),
      ],
    ),
    AnimeRoute(
      name: 'feifan',
      episodes: [
        AnimeEpisode(title: '第01集', url: 'https://example.com/b/0', index: 1),
      ],
    ),
  ],
);

void main() {
  testWidgets('segments long routes and locates the current episode', (
    tester,
  ) async {
    await tester.pumpWidget(_app());
    await tester.pump();

    expect(find.text('选集 (60)'), findsOneWidget);
    expect(find.text('1-50'), findsOneWidget);
    expect(find.text('51-60'), findsOneWidget);
    expect(find.text('第1集'), findsOneWidget);

    await tester.tap(find.text('51-60'));
    await tester.pump();
    expect(find.text('第51集'), findsOneWidget);
    expect(find.text('第1集'), findsNothing);

    await tester.tap(find.byTooltip('定位当前集'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(find.text('第1集'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sort toggle jumps to the latest segment and reverses tiles', (
    tester,
  ) async {
    var played = -1;
    await tester.pumpWidget(_app(onEpisode: (index) => played = index));
    await tester.pump();

    await tester.tap(find.byTooltip('改为倒序'));
    await tester.pump();
    expect(find.byTooltip('改为正序'), findsOneWidget);
    expect(find.text('第60集'), findsOneWidget);
    expect(find.text('第51集'), findsOneWidget);

    await tester.tap(find.text('第60集'));
    await tester.pump();
    expect(played, 59);
    expect(tester.takeException(), isNull);
  });

  testWidgets('current episode dot keeps a clear gap from the title', (
    tester,
  ) async {
    await tester.pumpWidget(_app());
    await tester.pump();

    final dot = find.byKey(const ValueKey('episode-current-dot'));
    expect(dot, findsOneWidget);
    final dotRect = tester.getRect(dot);
    final titleRect = tester.getRect(find.text('第1集'));
    expect(dotRect.right, lessThanOrEqualTo(titleRect.left));
    expect(titleRect.left - dotRect.right, greaterThanOrEqualTo(4));
    expect(tester.takeException(), isNull);
  });

  testWidgets('short route pills stay side by side at content width', (
    tester,
  ) async {
    await tester.pumpWidget(_app(detail: _shortRouteDetail()));
    await tester.pump();

    final first = tester.getRect(find.text('ffm3u8'));
    final second = tester.getRect(find.text('feifan'));
    expect((first.top - second.top).abs(), lessThan(1));
    expect(first.left, lessThan(second.left));
    expect(first.width, lessThan(100));
    expect(second.width, lessThan(100));
    expect(tester.takeException(), isNull);
  });

  testWidgets('route and source actions stay wired', (tester) async {
    var route = -1;
    var switched = false;
    await tester.pumpWidget(
      _app(
        onRoute: (index) => route = index,
        onSwitchSource: () => switched = true,
      ),
    );
    await tester.pump();

    await tester.tap(find.text('线路二'));
    await tester.pump();
    expect(route, 1);

    await tester.tap(find.text('换源'));
    await tester.pump();
    expect(switched, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('watched keys mute only the matching non-current episode', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        watchedKeys: const {'k0-1'},
        episodeWatchKey: (route, episode) => 'k$route-${episode.index}',
      ),
    );
    await tester.pump();
    Color? colorOf(String text) =>
        tester.widget<Text>(find.text(text)).style?.color;
    expect(colorOf('第1集'), const Color(0xFFF4F4F6)); // current
    expect(colorOf('第2集'), const Color(0xFF7E7E8A)); // watched
    expect(colorOf('第3集'), const Color(0xFFC8C8D0)); // untouched
    expect(tester.takeException(), isNull);
  });

  testWidgets('jumping ahead does not mark earlier episodes as watched', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        episodeIndex: 7,
        watchedKeys: const {'k0-7'},
        episodeWatchKey: (route, episode) => 'k$route-${episode.index}',
      ),
    );
    await tester.pump();
    Color? colorOf(String text) =>
        tester.widget<Text>(find.text(text)).style?.color;
    expect(colorOf('第1集'), const Color(0xFFC8C8D0));
    expect(colorOf('第7集'), const Color(0xFFC8C8D0));
    expect(colorOf('第8集'), const Color(0xFFF4F4F6));
    expect(tester.takeException(), isNull);
  });
}
