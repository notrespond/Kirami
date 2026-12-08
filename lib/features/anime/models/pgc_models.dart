import '../../../models/playback_stream.dart';

/// One main PGC episode (正片). Extras live in [PgcExtraSection] and never
/// participate in story numbering or automatic source matching.
class PgcEpisode {
  const PgcEpisode({
    required this.seasonId,
    required this.epId,
    required this.aid,
    required this.cid,
    required this.bvid,
    required this.index,
    required this.title,
    required this.showTitle,
    required this.duration,
    this.longTitle = '',
    this.badge = '',
    this.sectionType = 0,
    this.isVip = false,
    this.isPreview = false,
    this.isExtra = false,
    this.coverUrl = '',
  });

  final int seasonId;
  final int epId;
  final int aid;
  final int cid;
  final String bvid;

  /// Zero-based index inside the main story list. Extras keep the index of
  /// their section entry but are never used for story alignment.
  final int index;
  final String title;
  final String showTitle;
  final String longTitle;
  final Duration duration;
  final String badge;
  final int sectionType;
  final bool isVip;
  final bool isPreview;
  final bool isExtra;
  final String coverUrl;

  /// Best-effort story number used for cross-source alignment. PGC titles are
  /// often bare numbers (`1`) or prefixed (`第1话`), so try both and fall back
  /// to the one-based list position.
  int get number {
    for (final value in [title, showTitle, longTitle]) {
      final parsed = _episodeNumber(value);
      if (parsed != null) return parsed;
    }
    return index + 1;
  }

  String get displayTitle {
    if (showTitle.trim().isNotEmpty) return showTitle.trim();
    if (title.trim().isNotEmpty) return title.trim();
    return '第 ${index + 1} 集';
  }

  String get playbackUrl => 'pgc:ep:$epId';
}

class PgcExtraSection {
  const PgcExtraSection({
    required this.title,
    required this.type,
    required this.episodes,
  });

  final String title;
  final int type;
  final List<PgcEpisode> episodes;
}

class PgcUserProgress {
  const PgcUserProgress({
    required this.lastEpId,
    this.lastEpIndex = '',
    this.lastTimeSeconds = 0,
  });

  final int lastEpId;
  final String lastEpIndex;
  final int lastTimeSeconds;
}

class PgcSeason {
  const PgcSeason({
    required this.seasonId,
    required this.seasonType,
    required this.title,
    required this.coverUrl,
    required this.summary,
    required this.episodes,
    this.extraSections = const [],
    this.mediaId = 0,
    this.score,
    this.year = '',
    this.area = '',
    this.isFinished = false,
    this.isPreview = false,
    this.paymentTip = '',
    this.progress,
  });

  final int seasonId;

  /// PGC `result.type`: 1 番剧, 2 电影, 3 纪录片, 4 国创, 5 电视剧.
  final int seasonType;
  final int mediaId;
  final String title;
  final String coverUrl;
  final String summary;
  final double? score;
  final String year;
  final String area;
  final bool isFinished;

  /// Season-level preview flag. Individual episodes carry their own badge and
  /// the playurl endpoint is still the authority for what is playable.
  final bool isPreview;
  final String paymentTip;
  final List<PgcEpisode> episodes;
  final List<PgcExtraSection> extraSections;
  final PgcUserProgress? progress;

  bool get hasEpisodes => episodes.isNotEmpty;

  /// Movie / single-film mode. Documentaries with exactly one main episode
  /// are treated as films; episodic documentaries keep the episode grid.
  bool get isMovie =>
      seasonType == 2 || (seasonType == 3 && episodes.length <= 1);

  bool get isAnimeLike => seasonType == 1 || seasonType == 4;

  PgcEpisode? episodeById(int epId) {
    for (final episode in episodes) {
      if (episode.epId == epId) return episode;
    }
    for (final section in extraSections) {
      for (final episode in section.episodes) {
        if (episode.epId == epId) return episode;
      }
    }
    return null;
  }

  PgcEpisode? episodeByNumber(int number) {
    for (final episode in episodes) {
      if (episode.number == number) return episode;
    }
    if (number > 0 && number <= episodes.length) return episodes[number - 1];
    return null;
  }

  PgcEpisode? get firstEpisode => episodes.isEmpty ? null : episodes.first;
}

class PgcPlaybackInfo {
  const PgcPlaybackInfo({
    required this.epId,
    required this.requestedQn,
    required this.actualQn,
    required this.isPreview,
    required this.duration,
    this.stream,
    this.durlUrls = const [],
    this.message = '',
    this.canWatchReason = '',
  });

  final int epId;
  final int requestedQn;
  final int actualQn;
  final bool isPreview;
  final Duration duration;
  final PlaybackStreamInfo? stream;
  final List<String> durlUrls;
  final String message;
  final String canWatchReason;

  bool get hasStream => stream != null || durlUrls.isNotEmpty;

  /// Preview clips are deliberately not played: the user asked for an
  /// automatic third-party fallback instead of a few-minute official teaser.
  bool get playable => hasStream && !isPreview;

  List<QualityOption> get qualities => stream?.qualities ?? const [];
}

class PgcPlaybackException implements Exception {
  const PgcPlaybackException(
    this.code,
    this.message, {
    this.isRegionRestricted = false,
    this.isPreview = false,
  });

  final int code;
  final String message;
  final bool isRegionRestricted;
  final bool isPreview;

  @override
  String toString() => message;
}

int? _episodeNumber(String value) {
  final text = value.trim();
  if (text.isEmpty) return null;
  final patterns = [
    RegExp(r'第\s*(\d{1,4})\s*[话話集期]'),
    RegExp(
      r'(?:^|[^a-z])(?:episode|ep|e)\s*[.\-]?\s*(\d{1,4})',
      caseSensitive: false,
    ),
    RegExp(r'^\s*(\d{1,4})\s*$'),
  ];
  for (final pattern in patterns) {
    final match = pattern.firstMatch(text);
    final number = int.tryParse(match?.group(1) ?? '');
    if (number != null && number > 0) return number;
  }
  return null;
}
