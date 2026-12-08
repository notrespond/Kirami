import 'anime_item.dart';

enum AnimeStreamKind { hls, mp4, unknown }

class AnimeEpisode {
  const AnimeEpisode({
    required this.title,
    required this.url,
    required this.index,
  });

  final String title;
  final String url;
  final int index;
}

class AnimeRoute {
  const AnimeRoute({required this.name, required this.episodes});

  final String name;
  final List<AnimeEpisode> episodes;
}

class AnimeDetail {
  const AnimeDetail({
    required this.title,
    required this.detailUrl,
    required this.routes,
    this.coverUrl = '',
  });

  final String title;
  final String detailUrl;
  final List<AnimeRoute> routes;
  final String coverUrl;

  AnimeRoute? get firstRoute => routes.isEmpty ? null : routes.first;
}

class AnimeResolvedStream {
  const AnimeResolvedStream({
    required this.url,
    required this.kind,
    this.headers = const {},
    this.qualityLabel,
    this.knownDuration = Duration.zero,
    this.verifySsl = true,
  });

  final String url;
  final AnimeStreamKind kind;
  final Map<String, String> headers;
  final String? qualityLabel;

  /// Authoritative duration computed from the delivered M3U8 `#EXTINF` values.
  /// Zero when the resolver has not measured it (for example a plain MP4).
  final Duration knownDuration;

  /// Mirrors the source's `verifySsl`. Playlist clients and mpv use it so a
  /// source with a broken certificate chain can still play without relaxing
  /// TLS for every other source.
  final bool verifySsl;
}

/// Identifies a Bilibili PGC season/episode route. `epId == 0` means "choose
/// the resume episode or the first main episode after loading the season".
class PgcPlaybackRef {
  const PgcPlaybackRef({
    required this.seasonId,
    this.epId = 0,
    this.title = '',
    this.coverUrl = '',
    this.startPositionMs = 0,
  });

  final int seasonId;
  final int epId;
  final String title;
  final String coverUrl;
  final int startPositionMs;
}

class AnimePlaybackRequest {
  const AnimePlaybackRequest({
    required this.hit,
    this.pgc,
    this.seasonId = 0,
    this.title = '',
    this.coverUrl = '',
    this.routeIndex = 0,
    this.episodeIndex = 0,
    this.episodeUrl = '',
    this.startPositionMs = 0,
    this.progressKey = '',
    this.alternateHits = const [],
  });

  factory AnimePlaybackRequest.pgc({
    required int seasonId,
    int epId = 0,
    String title = '',
    String coverUrl = '',
    int startPositionMs = 0,
  }) {
    final detailUrl = 'https://www.bilibili.com/bangumi/play/ss$seasonId';
    return AnimePlaybackRequest(
      hit: AnimeSearchHit(
        sourceId: 'bili_pgc',
        sourceName: 'B站官源',
        title: title,
        detailUrl: detailUrl,
        coverUrl: coverUrl,
      ),
      pgc: PgcPlaybackRef(
        seasonId: seasonId,
        epId: epId,
        title: title,
        coverUrl: coverUrl,
        startPositionMs: startPositionMs,
      ),
      seasonId: seasonId,
      title: title,
      coverUrl: coverUrl,
      startPositionMs: startPositionMs,
      progressKey: 'pgc:$seasonId',
    );
  }

  final AnimeSearchHit hit;
  final PgcPlaybackRef? pgc;
  final int seasonId;
  final String title;
  final String coverUrl;
  final int routeIndex;
  final int episodeIndex;
  final String episodeUrl;
  final int startPositionMs;
  final String progressKey;

  /// Same-title hits from other sources. The player only tries them after the
  /// primary source fails, so normal playback never pays for extra requests.
  final List<AnimeSearchHit> alternateHits;

  bool get isPgc => pgc != null;

  String get displayTitle {
    if (title.isNotEmpty) return title;
    if (hit.title.isNotEmpty) return hit.title;
    return pgc?.title ?? '';
  }
}

class AnimeStreamException implements Exception {
  const AnimeStreamException(
    this.message, {
    this.requiresDynamicSniff = false,
    this.sniffSettingRequired = false,
  });

  final String message;

  /// Tier 1 could not find a direct stream; the UI can offer a retry/next
  /// source. Phase 1 does not include the WebView sniff fallback.
  final bool requiresDynamicSniff;

  /// The source needs the WebView sniff fallback, but the user has not
  /// enabled it. The UI can offer a one-click "enable and retry" action
  /// instead of showing a misleading "no direct link" error.
  final bool sniffSettingRequired;

  @override
  String toString() => message;
}
