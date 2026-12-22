enum AnimeCatalogSource { pgc, rule, bangumi }

/// A catalog entry shown on the timeline/index grids or in direct search.
class AnimeItem {
  const AnimeItem({
    required this.key,
    required this.title,
    required this.coverUrl,
    this.originalTitle,
    this.score,
    this.popularityCount,
    this.badge,
    this.detailUrl,
    this.seasonId = 0,
    this.episodeCount,
    this.source = AnimeCatalogSource.pgc,
    this.ruleId,
    this.ruleName,
  });

  final String key;
  final String title;

  /// Original-language title when [title] is a localized one. Used as an extra
  /// search keyword so sources that list the original name are not missed.
  final String? originalTitle;
  final String coverUrl;
  final double? score;

  /// Real popularity / active-watcher count when exposed by the catalog API
  /// (for example Bangumi `collection.doing`), or `null` when unavailable.
  final int? popularityCount;

  /// Short metadata such as "更新至第 12 话" or "2026".
  final String? badge;
  final String? detailUrl;
  final int seasonId;
  final int? episodeCount;
  final AnimeCatalogSource source;
  final String? ruleId;
  final String? ruleName;

  bool get isPgc => source == AnimeCatalogSource.pgc && seasonId > 0;

  AnimeItem copyWith({
    String? key,
    String? title,
    String? originalTitle,
    String? coverUrl,
    double? score,
    int? popularityCount,
    String? badge,
    String? detailUrl,
    int? seasonId,
    int? episodeCount,
    AnimeCatalogSource? source,
    String? ruleId,
    String? ruleName,
  }) => AnimeItem(
    key: key ?? this.key,
    title: title ?? this.title,
    originalTitle: originalTitle ?? this.originalTitle,
    coverUrl: coverUrl ?? this.coverUrl,
    score: score ?? this.score,
    popularityCount: popularityCount ?? this.popularityCount,
    badge: badge ?? this.badge,
    detailUrl: detailUrl ?? this.detailUrl,
    seasonId: seasonId ?? this.seasonId,
    episodeCount: episodeCount ?? this.episodeCount,
    source: source ?? this.source,
    ruleId: ruleId ?? this.ruleId,
    ruleName: ruleName ?? this.ruleName,
  );
}

class AnimeTimelineDay {
  const AnimeTimelineDay({required this.weekday, required this.items});

  /// 1 = Monday ... 7 = Sunday.
  final int weekday;
  final List<AnimeItem> items;
}

class AnimeIndexPage {
  const AnimeIndexPage({
    required this.items,
    required this.page,
    required this.hasMore,
  });

  final List<AnimeItem> items;
  final int page;
  final bool hasMore;
}

/// A hit returned by a PiliPala source's search.
class AnimeSearchHit {
  const AnimeSearchHit({
    required this.sourceId,
    required this.sourceName,
    required this.title,
    required this.detailUrl,
    this.coverUrl = '',
    this.latestEpisode,
    this.vodId = '',
    this.playFrom = '',
    this.playUrl = '',
    this.summary = '',
    this.score,
    this.tags = const [],
    this.actors = '',
    this.director = '',
    this.year = '',
  });

  final String sourceId;
  final String sourceName;
  final String title;
  final String detailUrl;
  final String coverUrl;
  final String? latestEpisode;

  /// MacCMS id, used to re-fetch play data when the search result did not
  /// include `vod_play_from` / `vod_play_url`.
  final String vodId;

  /// Raw MacCMS play data cached from the search response.
  final String playFrom;
  final String playUrl;

  /// Optional MacCMS metadata used by the direct-source detail page.
  final String summary;
  final double? score;
  final List<String> tags;
  final String actors;
  final String director;
  final String year;

  AnimeSearchHit copyWith({
    String? sourceId,
    String? sourceName,
    String? title,
    String? detailUrl,
    String? coverUrl,
    String? latestEpisode,
    String? vodId,
    String? playFrom,
    String? playUrl,
    String? summary,
    double? score,
    List<String>? tags,
    String? actors,
    String? director,
    String? year,
  }) => AnimeSearchHit(
    sourceId: sourceId ?? this.sourceId,
    sourceName: sourceName ?? this.sourceName,
    title: title ?? this.title,
    detailUrl: detailUrl ?? this.detailUrl,
    coverUrl: coverUrl ?? this.coverUrl,
    latestEpisode: latestEpisode ?? this.latestEpisode,
    vodId: vodId ?? this.vodId,
    playFrom: playFrom ?? this.playFrom,
    playUrl: playUrl ?? this.playUrl,
    summary: summary ?? this.summary,
    score: score ?? this.score,
    tags: tags ?? this.tags,
    actors: actors ?? this.actors,
    director: director ?? this.director,
    year: year ?? this.year,
  );
}
