import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' show Color;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart'
    show debugPrint, debugPrintStack, kReleaseMode;

import '../../models/bili_subtitle.dart';
import '../../models/danmaku_comment.dart';
import '../../models/danmaku_shot.dart';
import '../../models/interactive_video.dart';
import '../../models/playback_stream.dart';
import '../../models/player_v2_meta.dart';
import '../../models/video_detail.dart';
import '../constants/api_constants.dart';
import '../../utils/first_frame_profiler.dart';
import '../network/api_exception.dart';
import '../network/dio_client.dart';
import '../network/wbi_signer.dart';
import 'danmaku_parser.dart';

class BiliPlaybackService {
  BiliPlaybackService(this.client);

  final BiliDioClient client;

  Future<VideoDetail> fetchVideo(
    String bvid, {
    CancelToken? cancelToken,
  }) async {
    final fetchWatch = Stopwatch()..start();
    final data = await client.getData(
      ApiConstants.videoView,
      parameters: {'bvid': bvid},
      cancelToken: cancelToken,
    );
    final parseWatch = Stopwatch()..start();
    final video = VideoDetail.fromJson(data);
    FirstFrameProfiler.instance.mark(
      'detail_parse_sync',
      milliseconds: parseWatch.elapsedMilliseconds,
      detail: 'total=${fetchWatch.elapsedMilliseconds}',
    );
    if (video.bvid.isEmpty) throw const FormatException('视频信息缺少 BV 号');
    return video;
  }

  Future<PlaybackStreamInfo> fetchPlayback(
    VideoDetail video, {
    int? cid,
    int qn = 120,
    CancelToken? cancelToken,
  }) => fetchPlaybackByCid(
    video.bvid,
    cid ?? video.cid,
    qn: qn,
    cancelToken: cancelToken,
  );

  /// Fetches playurl without requiring the `/view` response first. Used by the
  /// player when the feed card already supplied the current cid.
  Future<PlaybackStreamInfo> fetchPlaybackByCid(
    String bvid,
    int cid, {
    int qn = 120,
    CancelToken? cancelToken,
  }) async {
    final fetchWatch = Stopwatch()..start();
    final data = await client.getData(
      ApiConstants.playUrl,
      parameters: {
        'bvid': bvid,
        'cid': cid,
        'qn': qn,
        'fnval': 4048,
        'fnver': 0,
        'fourk': 1,
        'voice_balance': 1,
      },
      wbi: true,
      cancelToken: cancelToken,
    );
    final parseWatch = Stopwatch()..start();
    final info = PlaybackStreamInfo.fromJson(data);
    FirstFrameProfiler.instance.mark(
      'playurl_parse_sync',
      milliseconds: parseWatch.elapsedMilliseconds,
      detail:
          'qn=${info.quality} videos=${info.videos.length} '
          'fetchTotal=${fetchWatch.elapsedMilliseconds}',
    );
    return info;
  }

  /// Fetches `/x/player/wbi/v2` once to obtain interaction metadata, CC/AI
  /// subtitles, and smart anti-blocking danmaku mask metadata together.
  Future<PlayerV2Meta> fetchPlayerV2Meta(
    String bvid, {
    required int cid,
    int aid = 0,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getData(
      ApiConstants.playerV2,
      parameters: {
        'bvid': bvid,
        if (aid > 0) 'aid': aid,
        'cid': cid,
      },
      wbi: true,
      cancelToken: cancelToken,
    );
    return PlayerV2Meta.fromJson(data);
  }

  Future<InteractivePlayerMeta> fetchPlayerInteractionMeta(
    String bvid, {
    required int cid,
    int aid = 0,
    CancelToken? cancelToken,
  }) async {
    final meta = await fetchPlayerV2Meta(
      bvid,
      cid: cid,
      aid: aid,
      cancelToken: cancelToken,
    );
    return meta.interaction ?? const InteractivePlayerMeta(graphVersion: 0);
  }

  /// Downloads and parses a Bilibili BCC subtitle JSON payload off the UI thread.
  Future<List<BiliSubtitleCue>> fetchSubtitleCues(
    String rawUrl, {
    CancelToken? cancelToken,
  }) async {
    final url = normalizeBiliHttpsUrl(rawUrl);
    if (url.isEmpty) return const [];
    final response = await client.dio.get<String>(
      url,
      options: Options(
        responseType: ResponseType.plain,
        headers: ApiConstants.headers,
        validateStatus: (status) => status == 200,
      ),
      cancelToken: cancelToken,
    );
    final body = response.data;
    if (body == null || body.trim().isEmpty) return const [];
    return Isolate.run(() {
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) return const <BiliSubtitleCue>[];
      return BiliSubtitleCue.parseBccJson(decoded);
    });
  }

  Future<InteractiveEdgeInfo> fetchSteinEdgeInfo({
    required String bvid,
    int aid = 0,
    required int graphVersion,
    int edgeId = 0,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getData(
      ApiConstants.steinEdgeInfo,
      parameters: {
        'bvid': bvid,
        if (aid > 0) 'aid': aid,
        'graph_version': graphVersion,
        if (edgeId > 0) 'edge_id': edgeId,
      },
      cancelToken: cancelToken,
    );
    return InteractiveEdgeInfo.fromJson(data);
  }

  /// Loads danmaku through the WBI-protobuf segment API and falls back to the
  /// legacy raw-deflate XML list when the primary channel is blocked or empty.
  Future<List<DanmakuComment>> fetchDanmaku(
    int cid, {
    int aid = 0,
    String bvid = '',
    Duration duration = Duration.zero,
    CancelToken? cancelToken,
  }) async {
    if (cid <= 0) throw const FormatException('视频弹幕 CID 无效');
    Object? primaryError;
    StackTrace? primaryStack;
    try {
      final comments = await _fetchDanmakuSegments(
        cid: cid,
        aid: aid,
        bvid: bvid,
        duration: duration,
        cancelToken: cancelToken,
      );
      if (comments.isEmpty) {
        throw const FormatException('分段弹幕返回空数据');
      }
      if (!kReleaseMode) {
        debugPrint(
          '[danmaku] protobuf ok cid=$cid aid=$aid '
          'segments=${_segmentCount(duration)} count=${comments.length}',
        );
      }
      return comments;
    } catch (error, stack) {
      if (cancelToken?.isCancelled ?? false) {
        throw const FormatException('弹幕加载已取消');
      }
      primaryError = error;
      primaryStack = stack;
      debugPrint('[danmaku] protobuf failed cid=$cid: $error');
    }
    try {
      final comments = await _fetchDanmakuXml(
        cid: cid,
        bvid: bvid,
        cancelToken: cancelToken,
      );
      if (!kReleaseMode) {
        debugPrint(
          '[danmaku] xml fallback ok cid=$cid count=${comments.length}',
        );
      }
      return comments;
    } catch (error, stack) {
      if (cancelToken?.isCancelled ?? false) {
        throw const FormatException('弹幕加载已取消');
      }
      debugPrint('[danmaku] xml fallback failed cid=$cid: $error');
      debugPrintStack(
        label: '[danmaku] primary failure stack',
        stackTrace: primaryStack,
      );
      debugPrintStack(
        label: '[danmaku] fallback failure stack',
        stackTrace: stack,
      );
      throw FormatException('弹幕加载失败：主通道 $primaryError；兜底通道 $error');
    }
  }

  int _segmentCount(Duration duration) {
    if (duration <= Duration.zero) return 1;
    return (duration.inMilliseconds / Duration.millisecondsPerMinute / 6)
        .ceil()
        .clamp(1, 100);
  }

  Future<List<DanmakuComment>> _fetchDanmakuSegments({
    required int cid,
    required int aid,
    required String bvid,
    required Duration duration,
    CancelToken? cancelToken,
  }) async {
    await client.initialize();
    final count = _segmentCount(duration);
    final comments = <DanmakuComment>[];
    const batchSize = 4;
    for (var start = 1; start <= count; start += batchSize) {
      final end = (start + batchSize - 1).clamp(1, count);
      final pending = <Future<List<DanmakuComment>>>[];
      for (var index = start; index <= end; index++) {
        pending.add(
          _fetchDanmakuSegment(
            cid: cid,
            aid: aid,
            bvid: bvid,
            segmentIndex: index,
            cancelToken: cancelToken,
          ),
        );
      }
      final pages = await Future.wait(pending);
      for (final page in pages) {
        comments.addAll(page);
      }
    }
    if (!_isSortedByTime(comments)) {
      comments.sort((a, b) => a.time.compareTo(b.time));
    }
    return comments;
  }

  static bool _isSortedByTime(List<DanmakuComment> comments) {
    for (var i = 1; i < comments.length; i++) {
      if (comments[i].time < comments[i - 1].time) return false;
    }
    return true;
  }

  Future<List<DanmakuComment>> _fetchDanmakuSegment({
    required int cid,
    required int aid,
    required String bvid,
    required int segmentIndex,
    CancelToken? cancelToken,
  }) async {
    final signed = await client.signer.sign({
      'type': 1,
      'oid': cid,
      'pid': aid,
      'segment_index': segmentIndex,
    });
    final uri = Uri.parse(
      'https://api.bilibili.com${ApiConstants.danmakuSegment}'
      '?${WbiSigner.canonicalQuery(signed)}',
    );
    final response = await client.dio.get<List<int>>(
      uri.toString(),
      options: Options(
        responseType: ResponseType.bytes,
        headers: await _danmakuHeaders(uri, bvid: bvid),
        validateStatus: (status) => status == 200,
      ),
      cancelToken: cancelToken,
    );
    final data = response.data;
    if (data == null || data.isEmpty) {
      throw FormatException('第 $segmentIndex 段弹幕为空');
    }
    final bytes = Uint8List.fromList(data);
    // The segment endpoint returns a JSON envelope for business errors even
    // though successful responses are protobuf.
    if (bytes.first == 0x7B) {
      final decoded = jsonDecode(utf8.decode(bytes, allowMalformed: true));
      if (decoded is Map) {
        final code = decoded['code'];
        if (code is int && code != 0) {
          throw BiliApiException(
            code,
            decoded['message']?.toString() ?? '分段弹幕请求失败',
          );
        }
      }
      throw const FormatException('分段弹幕返回了非预期的 JSON');
    }
    final comments = await Isolate.run(() => parseDanmakuSegments(bytes));
    if (!kReleaseMode) {
      debugPrint(
        '[danmaku] segment=$segmentIndex cid=$cid bytes=${bytes.length} '
        'count=${comments.length}',
      );
    }
    return comments;
  }

  Future<List<DanmakuComment>> _fetchDanmakuXml({
    required int cid,
    required String bvid,
    CancelToken? cancelToken,
  }) async {
    final uri = Uri.parse(ApiConstants.danmaku)
        .replace(queryParameters: {'oid': '$cid'});
    final response = await client.dio.get<List<int>>(
      uri.toString(),
      options: Options(
        responseType: ResponseType.bytes,
        headers: await _danmakuHeaders(uri, bvid: bvid, identity: true),
      ),
      cancelToken: cancelToken,
    );
    final bytes = response.data;
    if (bytes == null || bytes.isEmpty) {
      throw const FormatException('XML 弹幕响应为空');
    }
    return Isolate.run(() => parseDanmakuXml(decodeDanmakuPayload(bytes)));
  }

  Future<Map<String, String>> _danmakuHeaders(
    Uri uri, {
    required String bvid,
    bool identity = false,
  }) async => {
    ...ApiConstants.headers,
    'Referer': bvid.isEmpty
        ? 'https://www.bilibili.com/'
        : 'https://www.bilibili.com/video/$bvid/',
    'Accept': 'application/octet-stream, application/xml, text/xml, */*',
    if (identity) 'Accept-Encoding': 'identity',
    ...await client.cookies.headersFor(uri),
  };

  Future<Map<String, String>> streamHeaders(Uri uri) =>
      client.streamHeaders(uri);

  Future<DanmakuVideoShot> fetchVideoShot({
    required String bvid,
    required int cid,
  }) async {
    final data = await client.getData(
      '/x/player/videoshot',
      parameters: {'bvid': bvid, 'cid': cid, 'index': 1},
    );
    final rawImages = data['image'];
    final rawIndexes = data['index'];
    final images = <String>[
      if (rawImages is List)
        for (final raw in rawImages)
          if (raw is String && raw.isNotEmpty)
            raw.startsWith('//') ? 'https:$raw' : raw,
    ];
    final indexes = <int>[
      if (rawIndexes is List)
        for (final raw in rawIndexes)
          if (raw is num) raw.toInt(),
    ];
    if (images.isEmpty || indexes.isEmpty) {
      throw const FormatException('视频缩略图不可用');
    }
    final imageBytes = await Future.wait([
      for (final image in images)
        () async {
          final response = await client.dio.get<List<int>>(
            image,
            options: Options(
              responseType: ResponseType.bytes,
              headers: ApiConstants.headers,
            ),
          );
          final bytes = response.data;
          if (bytes == null || bytes.isEmpty) {
            throw const FormatException('视频缩略图下载为空');
          }
          return Uint8List.fromList(bytes);
        }(),
    ]);
    return DanmakuVideoShot(
      imageUrls: images,
      imageBytes: imageBytes,
      indexes: indexes,
      columns: _int(data['img_x_len'], 10),
      rows: _int(data['img_y_len'], 10),
      frameWidth: _int(data['img_x_size'], 480),
      frameHeight: _int(data['img_y_size'], 270),
    );
  }

  Future<Map<String, DanmakuLikeInfo>> fetchLikeStats({
    required int cid,
    required Iterable<String> dmids,
  }) async {
    final ids = dmids.where((value) => value.isNotEmpty).toSet().toList();
    if (ids.isEmpty) return const {};
    final data = await client.getData(
      '/x/v2/dm/thumbup/stats',
      parameters: {'oid': cid, 'ids': ids.join(',')},
    );
    return {
      for (final entry in data.entries)
        if (entry.value is Map)
          entry.key: DanmakuLikeInfo(
            likes: _int((entry.value as Map)['likes'], 0),
            liked: _int((entry.value as Map)['user_like'], 0) == 1,
          ),
    };
  }

  Future<void> likeDanmaku({
    required int cid,
    required String dmid,
    required bool like,
  }) async {
    final csrf = await _csrf();
    await client.postForm(
      '/x/v2/dm/thumbup/add',
      parameters: {
        'dmid': dmid,
        'oid': cid,
        'op': like ? 1 : 2,
        'platform': 'web_player',
        'csrf': csrf,
      },
    );
  }

  Future<List<CloudDanmakuFilterRule>> fetchCloudFilterRules() async {
    final data = await client.getData('/x/dm/filter/user');
    // The API returns singular `rule`; all historical keys stay supported.
    final rawRules =
        data['rule'] ?? data['rules'] ?? data['list'] ?? data['filter'];
    if (rawRules is! List) {
      debugPrint('[danmaku] cloud filter payload has no rule array: $data');
      return const [];
    }
    return [
      for (final raw in rawRules)
        if (raw is Map)
          CloudDanmakuFilterRule(
            id: raw['id']?.toString() ?? '',
            type: _int(raw['type'], 0),
            value: raw['filter']?.toString() ?? '',
          ),
    ]..removeWhere((rule) => rule.value.isEmpty);
  }

  /// Returns the cloud filter id so the local rule can be deleted later.
  Future<String> addCloudFilterRule({
    required int type,
    required String value,
  }) async {
    final csrf = await _csrf();
    final body = await client.postForm(
      '/x/dm/filter/user/add',
      parameters: {'type': type, 'filter': value, 'csrf': csrf},
    );
    final data = body['data'];
    if (data is Map) {
      final id = data['id'] ?? data['tid'];
      if (id != null) return id.toString();
    }
    return '';
  }

  Future<void> deleteCloudFilterRule(String id) async {
    if (id.isEmpty) return;
    final csrf = await _csrf();
    await client.postForm(
      '/x/dm/filter/user/del',
      parameters: {'ids': id, 'csrf': csrf},
    );
  }

  Future<void> sendDanmaku({
    required VideoDetail video,
    required int cid,
    required String text,
    required Duration progress,
    required DanmakuCommentMode mode,
    required Color color,
  }) async {
    final csrf = await _csrf();
    await client.postForm(
      '/x/v2/dm/post',
      wbi: true,
      parameters: {
        'type': 1,
        'oid': cid,
        'msg': text,
        'bvid': video.bvid,
        'aid': video.aid,
        'progress': progress.inMilliseconds,
        'color': color.toARGB32() & 0xFFFFFF,
        'fontsize': 25,
        'pool': 0,
        'mode': switch (mode) {
          DanmakuCommentMode.scroll => 1,
          DanmakuCommentMode.top => 5,
          DanmakuCommentMode.bottom => 4,
        },
        'rnd': DateTime.now().microsecondsSinceEpoch,
        'csrf': csrf,
      },
    );
  }

  Future<String> _csrf() async {
    final value = await client.cookies.read('bili_jct');
    if (value == null || value.isEmpty) {
      throw StateError('请先登录后再操作弹幕');
    }
    return value;
  }

  static int _int(Object? value, int fallback) => switch (value) {
    int v => v,
    num v => v.toInt(),
    String v => int.tryParse(v) ?? fallback,
    _ => fallback,
  };
}
