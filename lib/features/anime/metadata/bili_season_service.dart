import 'package:dio/dio.dart';

import '../../../core/constants/api_constants.dart';
import '../../../core/network/dio_client.dart';

/// One main episode of a Bilibili PGC season. Extras (`section`) are not
/// included because they are PVs/OP/ED and must never match a story episode.
class BiliSeasonEpisode {
  const BiliSeasonEpisode({
    required this.index,
    required this.cid,
    required this.title,
    required this.showTitle,
  });

  final int index;
  final int cid;
  final String title;
  final String showTitle;
}

/// Fetches the season detail used only for danmaku CID resolution. The public
/// endpoint works without login and returns the same `episodes[].cid` the web
/// player uses.
class BiliSeasonService {
  BiliSeasonService(this.client);

  final BiliDioClient client;

  Future<Map<String, dynamic>> fetchSeason(
    int seasonId, {
    CancelToken? cancelToken,
  }) async {
    if (seasonId <= 0) throw const FormatException('无效的 season_id');
    final body = await client.getEnvelope(
      ApiConstants.bangumiSeasonDetail,
      parameters: {'season_id': seasonId},
      cancelToken: cancelToken,
      headers: const {
        'Referer': 'https://www.bilibili.com/bangumi/',
      },
    );
    final data = body['result'];
    if (data is! Map) throw const FormatException('季详情响应缺少 result');
    return Map<String, dynamic>.from(data);
  }

  /// Resolves a season from an episode id. The public endpoint accepts
  /// `ep_id` as an alternative key, which is required for `ep123` direct
  /// links that do not carry the season id.
  Future<Map<String, dynamic>> fetchSeasonByEpisode(
    int epId, {
    CancelToken? cancelToken,
  }) async {
    if (epId <= 0) throw const FormatException('无效的 ep_id');
    final body = await client.getEnvelope(
      ApiConstants.bangumiSeasonDetail,
      parameters: {'ep_id': epId},
      cancelToken: cancelToken,
      headers: const {
        'Referer': 'https://www.bilibili.com/bangumi/',
      },
    );
    final data = body['result'];
    if (data is! Map) throw const FormatException('季详情响应缺少 result');
    return Map<String, dynamic>.from(data);
  }

  Future<List<BiliSeasonEpisode>> fetchEpisodes(
    int seasonId, {
    CancelToken? cancelToken,
  }) async {
    if (seasonId <= 0) return const [];
    // This PGC endpoint returns `result`, unlike the standard `data` envelope.
    final body = await client.getEnvelope(
      ApiConstants.bangumiSeasonDetail,
      parameters: {'season_id': seasonId},
      cancelToken: cancelToken,
      headers: const {
        'Referer': 'https://www.bilibili.com/bangumi/',
      },
    );
    final data = body['result'];
    if (data is! Map) return const [];
    final raw = data['episodes'];
    if (raw is! List) return const [];
    final episodes = <BiliSeasonEpisode>[];
    for (final entry in raw) {
      if (entry is! Map) continue;
      final cid = _asInt(entry['cid']);
      if (cid <= 0) continue;
      episodes.add(
        BiliSeasonEpisode(
          index: episodes.length,
          cid: cid,
          title: _text(entry['title']),
          showTitle: _text(entry['show_title']).isNotEmpty
              ? _text(entry['show_title'])
              : _text(entry['long_title']),
        ),
      );
    }
    return episodes;
  }
}

int _asInt(Object? value) => switch (value) {
  int() => value,
  num() => value.toInt(),
  String() => int.tryParse(value) ?? 0,
  _ => 0,
};

String _text(Object? value) => value?.toString().trim() ?? '';
