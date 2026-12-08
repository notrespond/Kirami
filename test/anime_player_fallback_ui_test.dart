import 'package:bilipure/features/anime/models/anime_item.dart';
import 'package:bilipure/features/anime/models/anime_stream_models.dart';
import 'package:bilipure/features/anime/models/anime_watch_progress.dart';
import 'package:bilipure/features/anime/state/anime_providers.dart';
import 'package:bilipure/features/anime/ui/anime_player_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _EmptyAnimeSources extends AnimeSourcesController {
  @override
  Future<AnimeSourcesState> build() async => const AnimeSourcesState();
}

class _EmptyAnimeProgress extends AnimeProgressController {
  @override
  Future<List<AnimeWatchProgress>> build() async => const [];
}

void main() {
  testWidgets('detail failure exposes retry and next-source actions', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        animeSourcesProvider.overrideWith(_EmptyAnimeSources.new),
        animeProgressProvider.overrideWith(_EmptyAnimeProgress.new),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: AnimePlayerPage(
            request: const AnimePlaybackRequest(
              hit: AnimeSearchHit(
                sourceId: 'missing',
                sourceName: '缺失源',
                title: '测试番',
                detailUrl: 'https://missing.example/detail',
              ),
              title: '测试番',
              progressKey: 'rule:missing:test',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('该源已不存在或已停用，请重新选择番源'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('切换下一源'), findsOneWidget);
    expect(find.text('返回'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
  });
}
