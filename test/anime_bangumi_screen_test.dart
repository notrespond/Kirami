import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bilipure/core/storage/settings_store.dart';
import 'package:bilipure/features/anime/metadata/bangumi_metadata_provider.dart';
import 'package:bilipure/features/anime/models/anime_watch_progress.dart';
import 'package:bilipure/features/anime/state/anime_providers.dart';
import 'package:bilipure/features/anime/ui/anime_home_page.dart';
import 'package:bilipure/models/app_settings.dart';
import 'package:bilipure/providers/app_settings_provider.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FixtureAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    if (path.endsWith('/calendar')) {
      return _json([
        {
          'weekday': {'id': DateTime.now().weekday},
          'items': [
            {
              'id': 12,
              'type': 2,
              'name': 'ちょびっツ',
              'name_cn': 'Bangumi 放送表条目',
              'images': <String, Object?>{},
              'eps': 27,
              'rating': {'score': 8.2},
            },
          ],
        },
      ]);
    }
    if (path.endsWith('/v0/subjects')) {
      return _json({
        'total': 1,
        'limit': 20,
        'offset': 0,
        'data': [
          {
            'id': 13,
            'type': 2,
            'name': 'Index item',
            'name_cn': 'Bangumi 索引条目',
            'images': <String, Object?>{},
            'eps': 12,
            'rating': {'score': 7.5},
          },
        ],
      });
    }
    return ResponseBody.fromString('not found', 404);
  }

  ResponseBody _json(Object body) => ResponseBody.fromString(
    jsonEncode(body),
    200,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );

  @override
  void close({bool force = false}) {}
}

class _EmptyAnimeSources extends AnimeSourcesController {
  @override
  Future<AnimeSourcesState> build() async => const AnimeSourcesState();
}

class _EmptyAnimeProgress extends AnimeProgressController {
  @override
  Future<List<AnimeWatchProgress>> build() async => const [];
}

void main() {
  late BangumiMetadataProvider fixture;

  setUp(() {
    final dio = Dio(BaseOptions(baseUrl: 'https://bangumi.test/'))
      ..httpClientAdapter = _FixtureAdapter();
    fixture = BangumiMetadataProvider(
      dio: dio,
      imageBaseUrl: 'https://img.example/bgm',
    );
  });

  test('enabling Bangumi selects the Bangumi catalog provider', () async {
    final directory = await Directory.systemTemp.createTemp('bilipure-bg-');
    addTearDown(() => directory.delete(recursive: true));
    final container = ProviderContainer(
      overrides: [
        settingsStoreProvider.overrideWithValue(
          SettingsStore(directory: directory),
        ),
        initialSettingsProvider.overrideWithValue(
          const AppSettings(animeBangumiEnabled: true),
        ),
      ],
    );
    addTearDown(container.dispose);
    final catalog = await container.read(animeCatalogProvider.future);
    expect(catalog, isA<BangumiMetadataProvider>());
  });

  testWidgets('Bangumi items render on the timeline and index', (tester) async {
    final container = ProviderContainer(
      overrides: [
        animeCatalogProvider.overrideWith((ref) async => fixture),
        animeSourcesProvider.overrideWith(_EmptyAnimeSources.new),
        animeProgressProvider.overrideWith(_EmptyAnimeProgress.new),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: AnimeHomePage())),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Bangumi 放送表条目'), findsOneWidget);

    await tester.tap(find.text('番剧索引'));
    await tester.pumpAndSettle();
    expect(find.text('Bangumi 索引条目'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
