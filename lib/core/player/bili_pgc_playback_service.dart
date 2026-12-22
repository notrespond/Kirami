import 'package:dio/dio.dart';

import '../../features/anime/models/pgc_models.dart';
import '../../models/playback_stream.dart';
import '../../utils/first_frame_profiler.dart';
import '../constants/api_constants.dart';
import '../network/api_exception.dart';
import '../network/dio_client.dart';

/// Bilibili PGC (season/movie/documentary) playurl.
///
/// Unlike UGC `/x/player/wbi/playurl`, this public endpoint returns the DASH
/// tracks under `result.video_info` and does not need WBI signing. The PGC
/// player still sends the episode page Referer so Bilibili treats the request
/// as a normal web playback session.
class BiliPgcPlaybackService {
  BiliPgcPlaybackService(this.client);

  final BiliDioClient client;

  Future<Map<String, String>> streamHeaders(Uri uri) =>
      client.streamHeaders(uri);

  Future<PgcPlaybackInfo> fetchPlayUrl({
    required int epId,
    int qn = 120,
    CancelToken? cancelToken,
  }) async {
    if (epId <= 0) {
      throw const PgcPlaybackException(-1, '无效的 ep_id');
    }
    try {
      final body = await client.getEnvelope(
        ApiConstants.pgcPlayUrl,
        parameters: {
          'ep_id': epId,
          'qn': qn,
          'fnval': 4048,
          'fnver': 0,
          'fourk': 1,
          'voice_balance': 1,
        },
        headers: {
          'Referer': 'https://www.bilibili.com/bangumi/play/ep$epId',
          'Origin': 'https://www.bilibili.com',
        },
        cancelToken: cancelToken,
      );
      final result = body['result'];
      if (result is! Map) {
        throw const PgcPlaybackException(-1, '播放信息缺少 result');
      }
      final videoInfo = result['video_info'];
      if (videoInfo is! Map) {
        throw const PgcPlaybackException(-1, '播放信息缺少 video_info');
      }
      final profiler = FirstFrameProfiler.instance;
      if (!profiler.enabled) {
        return parsePgcPlaybackInfo(
          epId: epId,
          requestedQn: qn,
          videoInfo: Map<String, dynamic>.from(videoInfo),
        );
      }
      final watch = Stopwatch()..start();
      final parsed = parsePgcPlaybackInfo(
        epId: epId,
        requestedQn: qn,
        videoInfo: Map<String, dynamic>.from(videoInfo),
      );
      watch.stop();
      profiler.recordParse(
        'pgc_playurl_parse_sync',
        milliseconds: watch.elapsedMicroseconds / 1000.0,
        bytes: profiler.bytesForPath('/pgc/player/web/v2/playurl'),
        detail:
            'qn=${parsed.actualQn} preview=${parsed.isPreview} '
            'durl=${parsed.durlUrls.length}',
      );
      return parsed;
    } on BiliApiException catch (error) {
      throw PgcPlaybackException(
        error.code,
        error.message,
        isRegionRestricted: error.code == -10403,
        isPreview: false,
      );
    }
  }
}

PgcPlaybackInfo parsePgcPlaybackInfo({
  required int epId,
  required int requestedQn,
  required Map<String, dynamic> videoInfo,
}) {
  final isPreview = _int(videoInfo['is_preview']) == 1;
  final duration = Duration(milliseconds: _int(videoInfo['timelength']));
  PlaybackStreamInfo? stream;
  try {
    stream = PlaybackStreamInfo.fromJson(videoInfo);
  } catch (_) {
    stream = null;
  }
  final durls = _urls(videoInfo['durl'] ?? videoInfo['durls']);
  final message = _text(videoInfo['message']);
  if (!isPreview && stream == null && durls.isEmpty) {
    throw PgcPlaybackException(
      _int(videoInfo['code']),
      message.isEmpty ? '该集暂无可播放地址' : message,
    );
  }
  return PgcPlaybackInfo(
    epId: epId,
    requestedQn: requestedQn,
    actualQn: _int(videoInfo['quality']),
    isPreview: isPreview,
    duration: duration,
    stream: stream,
    durlUrls: durls,
    message: message,
    canWatchReason: _text(videoInfo['can_watch_reason']),
  );
}

List<String> _urls(Object? value) {
  final result = <String>[];
  if (value is List) {
    for (final entry in value) {
      if (entry is String && entry.trim().isNotEmpty) {
        result.add(entry.trim());
      } else if (entry is Map && entry['url'] is String) {
        final url = (entry['url'] as String).trim();
        if (url.isNotEmpty) result.add(url);
      }
    }
  } else if (value is String && value.trim().isNotEmpty) {
    result.add(value.trim());
  }
  return result;
}

int _int(Object? value) => switch (value) {
  int v => v,
  num v => v.toInt(),
  String v => int.tryParse(v) ?? 0,
  _ => 0,
};

String _text(Object? value) => value?.toString().trim() ?? '';
