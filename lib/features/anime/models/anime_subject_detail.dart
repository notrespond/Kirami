import 'anime_item.dart';
import 'anime_source.dart';

class AnimeCharacter {
  const AnimeCharacter({
    this.id,
    required this.name,
    this.role,
    this.avatarUrl,
    this.cvName,
  });

  final int? id;
  final String name;
  final String? role;
  final String? avatarUrl;
  final String? cvName;
}

class AnimeStaffGroup {
  const AnimeStaffGroup({required this.role, required this.names});

  final String role;
  final List<String> names;
}

class AnimeRelation {
  const AnimeRelation({
    required this.relationType,
    required this.item,
    required this.playable,
  });

  final String relationType;
  final AnimeItem item;
  final bool playable;
}

/// Unified metadata shown by the anime detail page.
///
/// Named `AnimeSubjectDetail` to avoid a clash with the existing playback
/// route model `AnimeDetail` in `anime_stream_models.dart`.
class AnimeSubjectDetail {
  const AnimeSubjectDetail({
    required this.id,
    required this.title,
    required this.coverUrl,
    required this.summary,
    required this.metadataSource,
    this.originalTitle,
    this.airDate,
    this.statusText,
    this.area,
    this.score,
    this.ratingCount,
    this.rank,
    this.scoreBuckets = const {},
    this.tags = const [],
    this.characters = const [],
    this.staffGroups = const [],
    this.relations = const [],
  });

  final String id;
  final String title;
  final String? originalTitle;
  final String coverUrl;
  final String summary;
  final String? airDate;
  final String? statusText;
  final String? area;
  final double? score;
  final int? ratingCount;
  final int? rank;

  /// 1..10 score -> number of ratings.
  final Map<int, int> scoreBuckets;
  final List<String> tags;
  final List<AnimeCharacter> characters;
  final List<AnimeStaffGroup> staffGroups;
  final List<AnimeRelation> relations;

  /// `bangumi`, `bili_pgc` or `direct_source`.
  final String metadataSource;
}

/// Navigation payload for the detail page. Direct-source entries also carry
/// the search hit and source so the page can play or enrich them.
class AnimeDetailRequest {
  const AnimeDetailRequest({required this.item, this.hit, this.source});

  final AnimeItem item;
  final AnimeSearchHit? hit;
  final AnimeSource? source;
}
