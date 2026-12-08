import 'package:dio/dio.dart';

import '../../../utils/first_frame_profiler.dart';
import '../models/pgc_models.dart';
import 'bili_season_service.dart';

/// Rich adapter over `/pgc/view/web/season`.
///
/// [BiliSeasonService] intentionally exposes only the CID needed by danmaku;
/// the unified PGC player also needs episode ids, permissions, duration and
/// movie detection. Keep the network call in one place and parse the same
/// `result` object here.
class PiliBiliPgcAdapter {
  PiliBiliPgcAdapter(this._seasons);

  final BiliSeasonService _seasons;

  Future<PgcSeason> fetchSeason(
    int seasonId, {
    CancelToken? cancelToken,
  }) async {
    if (seasonId <= 0) {
      throw const PgcPlaybackException(-1, '无效的 season_id');
    }
    final result = await _seasons.fetchSeason(
      seasonId,
      cancelToken: cancelToken,
    );
    return _parseSeasonTracked(seasonId, result);
  }

  Future<PgcSeason> fetchSeasonByEpisode(
    int epId, {
    CancelToken? cancelToken,
  }) async {
    if (epId <= 0) {
      throw const PgcPlaybackException(-1, '无效的 ep_id');
    }
    final result = await _seasons.fetchSeasonByEpisode(
      epId,
      cancelToken: cancelToken,
    );
    final seasonId = _int(result['season_id']);
    if (seasonId <= 0) {
      throw const PgcPlaybackException(-1, '该集没有可用的季信息');
    }
    return _parseSeasonTracked(seasonId, result);
  }

  PgcSeason _parseSeasonTracked(int seasonId, Map<String, dynamic> result) {
    final profiler = FirstFrameProfiler.instance;
    if (!profiler.enabled) return parsePgcSeason(seasonId, result);
    final watch = Stopwatch()..start();
    final season = parsePgcSeason(seasonId, result);
    watch.stop();
    profiler.recordParse(
      'pgc_season_parse_sync',
      milliseconds: watch.elapsedMicroseconds / 1000.0,
      bytes: profiler.bytesForPath('/pgc/view/web/season'),
      detail:
          'episodes=${season.episodes.length} '
          'extras=${season.extraSections.length}',
    );
    return season;
  }
}

PgcSeason parsePgcSeason(int seasonId, Map<String, dynamic> result) {
  final seasonType = _int(
    result['type'] ?? result['show_season_type'] ?? result['season_type'],
  );
  final main = <PgcEpisode>[];
  final badgeExtras = <PgcEpisode>[];
  final seen = <int>{};
  for (final raw in _maps(result['episodes'])) {
    final episode = _parseEpisode(
      seasonId,
      raw,
      index: main.length + badgeExtras.length,
      isExtra: false,
    );
    if (episode == null || !seen.add(episode.epId)) continue;
    if (_looksLikeExtra(episode)) {
      badgeExtras.add(episode.copyAsExtra());
    } else {
      main.add(episode);
    }
  }
  // Re-index after filtering so a PV never consumes a story number.
  final indexedMain = [
    for (var index = 0; index < main.length; index++)
      main[index].copyWith(index: index),
  ];

  final sections = <PgcExtraSection>[];
  if (badgeExtras.isNotEmpty) {
    sections.add(
      PgcExtraSection(
        title: '其他',
        type: 0,
        episodes: [
          for (var index = 0; index < badgeExtras.length; index++)
            badgeExtras[index].copyWith(index: index),
        ],
      ),
    );
  }
  for (final rawSection in _maps(result['section'])) {
    final title = _text(rawSection['title']);
    final type = _int(rawSection['type']);
    final episodes = <PgcEpisode>[];
    for (final raw in _maps(rawSection['episodes'])) {
      final episode = _parseEpisode(
        seasonId,
        raw,
        index: episodes.length,
        isExtra: true,
      );
      if (episode == null || !seen.add(episode.epId)) continue;
      episodes.add(episode);
    }
    if (episodes.isEmpty) continue;
    sections.add(
      PgcExtraSection(
        title: title.isEmpty ? '花絮' : title,
        type: type,
        episodes: episodes,
      ),
    );
  }

  final rating = _map(result['rating']);
  final publish = _map(result['publish']);
  final rights = _map(result['rights']);
  final payment = _map(result['payment']);
  final userStatus = _map(result['user_status']);
  final rawProgress = _map(userStatus['progress']);
  final lastEpId = _int(rawProgress['last_ep_id']);
  final progress = lastEpId > 0
      ? PgcUserProgress(
          lastEpId: lastEpId,
          lastEpIndex: _text(rawProgress['last_ep_index']),
          lastTimeSeconds: _int(rawProgress['last_time']),
        )
      : null;
  final areas = [
    for (final area in _maps(result['areas']))
      if (_text(area['name']).isNotEmpty) _text(area['name']),
  ];
  final cover = _text(result['cover']).isNotEmpty
      ? _text(result['cover'])
      : _text(result['square_cover']);
  return PgcSeason(
    seasonId: seasonId,
    seasonType: seasonType,
    mediaId: _int(result['media_id']),
    title: _seasonTitle(result),
    coverUrl: _url(cover),
    summary: _clean(_text(result['evaluate'])),
    score: _double(rating['score']) > 0 ? _double(rating['score']) : null,
    year: _year(publish),
    area: areas.join(' / '),
    isFinished: _bool(publish['is_finish']),
    isPreview: _int(rights['is_preview']) == 1,
    paymentTip: _text(payment['tip']),
    episodes: indexedMain,
    extraSections: sections,
    progress: progress,
  );
}

PgcEpisode? _parseEpisode(
  int seasonId,
  Map<String, dynamic> raw, {
  required int index,
  required bool isExtra,
}) {
  final epId = _int(raw['ep_id'] ?? raw['id']);
  if (epId <= 0) return null;
  final cid = _int(raw['cid']);
  final badge = _text(raw['badge']);
  final badgeInfo = _map(raw['badge_info']);
  final badgeText = _text(badgeInfo['text']);
  final status = _int(raw['status']);
  final sectionType = _int(raw['section_type']);
  return PgcEpisode(
    seasonId: seasonId,
    epId: epId,
    aid: _int(raw['aid']),
    cid: cid,
    bvid: _text(raw['bvid']),
    index: index,
    title: _text(raw['title']),
    showTitle: _text(raw['show_title']),
    longTitle: _text(raw['long_title']),
    duration: Duration(milliseconds: _int(raw['duration'])),
    badge: badge.isNotEmpty ? badge : badgeText,
    sectionType: sectionType,
    isVip: badge.contains('会员') || status == 13,
    isPreview: badge.contains('试看') || badgeText.contains('试看'),
    isExtra: isExtra || sectionType != 0,
    coverUrl: _url(_text(raw['cover'])),
  );
}

bool _looksLikeExtra(PgcEpisode episode) {
  if (episode.sectionType != 0) return true;
  return RegExp(
    r'预告|花絮|特典|总集篇|(?:^|[\s·_-])(?:pv|op|ed|sp)\d*',
    caseSensitive: false,
  ).hasMatch('${episode.title} ${episode.showTitle} ${episode.badge}');
}

String _seasonTitle(Map<String, dynamic> result) {
  final title = _text(result['season_title']);
  if (title.isNotEmpty) return title;
  return _text(result['title']);
}

String _year(Map<String, dynamic> publish) {
  for (final key in ['pub_time_show', 'pub_time', 'release_date']) {
    final match = RegExp(r'(20\d{2})').firstMatch(_text(publish[key]));
    if (match != null) return match.group(1)!;
  }
  return '';
}

String _text(Object? value) => value?.toString().trim() ?? '';

Map<String, dynamic> _map(Object? value) => value is Map
    ? {for (final entry in value.entries) entry.key.toString(): entry.value}
    : const {};

List<Map<String, dynamic>> _maps(Object? value) => value is List
    ? [
        for (final entry in value)
          if (entry is Map)
            {for (final item in entry.entries) item.key.toString(): item.value},
      ]
    : const [];

int _int(Object? value) => switch (value) {
  int v => v,
  num v => v.toInt(),
  String v => int.tryParse(v) ?? 0,
  _ => 0,
};

double _double(Object? value) => switch (value) {
  num v => v.toDouble(),
  String v => double.tryParse(v) ?? 0,
  _ => 0,
};

bool _bool(Object? value) => value == true || value == 1 || value == '1';

String _url(String value) {
  final url = value.trim();
  if (url.startsWith('//')) return 'https:$url';
  if (url.startsWith('http://')) return 'https://${url.substring(7)}';
  return url;
}

String _clean(String value) {
  var text = value.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
  text = text.replaceAll(RegExp(r'<[^>]*>'), ' ');
  return text
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .split('\n')
      .map((line) => line.replaceAll(RegExp(r'[ \t]+'), ' ').trim())
      .where((line) => line.isNotEmpty)
      .join('\n');
}

extension on PgcEpisode {
  PgcEpisode copyWith({int? index, bool? isExtra}) => PgcEpisode(
    seasonId: seasonId,
    epId: epId,
    aid: aid,
    cid: cid,
    bvid: bvid,
    index: index ?? this.index,
    title: title,
    showTitle: showTitle,
    longTitle: longTitle,
    duration: duration,
    badge: badge,
    sectionType: sectionType,
    isVip: isVip,
    isPreview: isPreview,
    isExtra: isExtra ?? this.isExtra,
    coverUrl: coverUrl,
  );

  PgcEpisode copyAsExtra() => copyWith(isExtra: true);
}
