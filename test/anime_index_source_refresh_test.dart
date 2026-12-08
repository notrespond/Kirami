import 'package:bilipure/features/anime/metadata/anime_metadata_provider.dart';
import 'package:bilipure/features/anime/models/anime_item.dart';
import 'package:bilipure/features/anime/models/anime_subject_detail.dart';
import 'package:bilipure/features/anime/state/anime_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _UseBangumi extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool value) => state = value;
}

final _useBangumi = NotifierProvider<_UseBangumi, bool>(_UseBangumi.new);

class _Catalog implements AnimeMetadataProvider {
  _Catalog(this.label);

  final String label;

  @override
  Future<List<AnimeTimelineDay>> fetchTimeline() async => const [];

  @override
  Future<AnimeIndexPage> fetchIndex({int page = 1}) async => AnimeIndexPage(
    items: [AnimeItem(key: label, title: label, coverUrl: '')],
    page: page,
    hasMore: false,
  );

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

Future<void> _waitFor(bool Function() condition) async {
  for (var attempt = 0; attempt < 200; attempt++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('condition not met');
}

void main() {
  test('index reloads and clears old items when the catalog changes', () async {
    final bili = _Catalog('B站');
    final bangumi = _Catalog('Bangumi');
    final container = ProviderContainer(
      overrides: [
        animeCatalogProvider.overrideWith((ref) async {
          return ref.watch(_useBangumi) ? bangumi : bili;
        }),
      ],
    );
    addTearDown(container.dispose);
    final subscription = container.listen(
      animeIndexProvider,
      (previous, next) {},
      fireImmediately: true,
    );
    addTearDown(subscription.close);

    await _waitFor(() => container.read(animeIndexProvider).items.isNotEmpty);
    expect(container.read(animeIndexProvider).items.single.title, 'B站');

    container.read(_useBangumi.notifier).set(true);
    await _waitFor(
      () =>
          container.read(animeIndexProvider).items.isNotEmpty &&
          container.read(animeIndexProvider).items.single.title == 'Bangumi',
    );
    expect(container.read(animeIndexProvider).items.single.title, 'Bangumi');
    expect(container.read(animeIndexProvider).error, isNull);
  });
}
