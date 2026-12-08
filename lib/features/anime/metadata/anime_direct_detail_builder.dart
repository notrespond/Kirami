import '../engine/anime_source_parser.dart';
import '../models/anime_item.dart';
import '../models/anime_source.dart';
import '../models/anime_subject_detail.dart';
import 'anime_detail_cache.dart';

/// Builds a lightweight detail for a direct source hit. MacCMS sources are
/// enriched via `ac=detail` when the search response did not carry summary,
/// cast or score; HTML sources only expose what the search hit already had.
class AnimeDirectDetailBuilder {
  AnimeDirectDetailBuilder(this.parser);

  final AnimeSourceParser parser;

  Future<AnimeSubjectDetail> build({
    required AnimeSearchHit hit,
    required AnimeSource source,
    bool refresh = false,
  }) async {
    final id = 'direct:${source.id}:${_normalize(hit.detailUrl)}';
    final cacheKey = AnimeDetailCache.key('direct_source', id);
    if (!refresh) {
      final cached = AnimeDetailCache.instance.get(cacheKey);
      if (cached != null) return cached;
    }
    var data = hit;
    if (source.isMaccms &&
        (data.summary.isEmpty ||
            data.actors.isEmpty ||
            data.director.isEmpty ||
            data.tags.isEmpty ||
            data.score == null)) {
      data = await parser.enrichHit(source, hit);
    }
    final detail = _build(source, data, id);
    AnimeDetailCache.instance.put(cacheKey, detail);
    return detail;
  }

  AnimeSubjectDetail _build(
    AnimeSource source,
    AnimeSearchHit data,
    String id,
  ) {
    final actors = _splitNames(data.actors);
    final directors = _splitNames(data.director);
    return AnimeSubjectDetail(
      id: id,
      title: data.title,
      coverUrl: data.coverUrl,
      summary: data.summary,
      airDate: data.year.isEmpty ? null : data.year,
      statusText: data.latestEpisode,
      score: data.score,
      tags: data.tags,
      characters: [for (final name in actors) AnimeCharacter(name: name)],
      staffGroups: directors.isEmpty
          ? const []
          : [AnimeStaffGroup(role: '导演', names: directors)],
      metadataSource: 'direct_source',
    );
  }

  List<String> _splitNames(String value) => value
      .split(RegExp(r'[,，、/|]+'))
      .map((name) => name.trim())
      .where((name) => name.isNotEmpty)
      .toSet()
      .toList();

  String _normalize(String url) {
    var value = url.trim();
    while (value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    return value;
  }
}
