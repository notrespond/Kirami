import 'package:dio/dio.dart';

import '../../models/history_entry.dart';
import '../constants/api_constants.dart';
import '../content/content_text.dart';
import '../network/dio_client.dart';

class CloudVideoProgress {
  const CloudVideoProgress({
    required this.lastPlayTimeMs,
    required this.lastPlayCid,
  });

  final int lastPlayTimeMs;
  final int lastPlayCid;
}

abstract interface class HistorySyncService {
  Future<CloudHistoryPage> fetchCursor({
    int max = 0,
    int viewAt = 0,
    String business = '',
    int ps = 30,
    CancelToken? cancelToken,
  });

  Future<CloudVideoProgress?> fetchVideoProgress(
    String bvid, {
    required int cid,
    int aid = 0,
    CancelToken? cancelToken,
  });

  Future<void> reportHeartbeat({
    required int aid,
    required int cid,
    String bvid = '',
    required int playedSeconds,
    bool completed = false,
    bool isPgc = false,
    int seasonId = 0,
    int epId = 0,
    int subType = 0,
    CancelToken? cancelToken,
  });
}

class BiliHistoryService implements HistorySyncService {
  BiliHistoryService(this.client);

  final BiliDioClient client;

  @override
  Future<CloudHistoryPage> fetchCursor({
    int max = 0,
    int viewAt = 0,
    String business = '',
    int ps = 30,
    CancelToken? cancelToken,
  }) async {
    final data = await client.getData(
      ApiConstants.historyCursor,
      parameters: {
        'max': max,
        'view_at': viewAt,
        'business': business,
        'ps': ps,
      },
      cancelToken: cancelToken,
    );
    final rawCursor = data['cursor'];
    final cursor = rawCursor is Map
        ? CloudHistoryCursor.fromJson(Map<String, dynamic>.from(rawCursor))
        : const CloudHistoryCursor(max: 0, viewAt: 0, business: '', ps: 0);
    final rawList = data['list'];
    final items = <HistoryEntry>[];
    var rawCount = 0;
    if (rawList is List) {
      rawCount = rawList.length;
      for (final entry in rawList) {
        if (entry is! Map) continue;
        final parsed = HistoryEntry.fromCloudJson(
          Map<String, dynamic>.from(entry),
        );
        if (parsed != null) items.add(parsed);
      }
    }
    return CloudHistoryPage(
      items: items,
      cursor: cursor,
      hasMore: rawCount > 0 && cursor.hasMore,
    );
  }

  @override
  Future<CloudVideoProgress?> fetchVideoProgress(
    String bvid, {
    required int cid,
    int aid = 0,
    CancelToken? cancelToken,
  }) async {
    if (cid <= 0 || bvid.isEmpty) return null;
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
    return CloudVideoProgress(
      lastPlayTimeMs: asInt(data['last_play_time'], fallback: -1000),
      lastPlayCid: asInt(data['last_play_cid']),
    );
  }

  @override
  Future<void> reportHeartbeat({
    required int aid,
    required int cid,
    String bvid = '',
    required int playedSeconds,
    bool completed = false,
    bool isPgc = false,
    int seasonId = 0,
    int epId = 0,
    int subType = 0,
    CancelToken? cancelToken,
  }) async {
    if (cid <= 0 || (aid <= 0 && bvid.isEmpty)) return;
    final csrf = await client.cookies.read('bili_jct');
    if (csrf == null || csrf.isEmpty) return;
    final safeSeconds = playedSeconds < 0 ? 0 : playedSeconds;
    final params = <String, Object?>{
      if (aid > 0) 'aid': aid,
      if (bvid.isNotEmpty) 'bvid': bvid,
      'cid': cid,
      'played_time': completed ? -1 : safeSeconds,
      'realtime': safeSeconds,
      'dt': 2,
      'play_type': completed ? 4 : 0,
      'type': isPgc ? 4 : 3,
      if (isPgc && seasonId > 0) 'sid': seasonId,
      if (isPgc && epId > 0) 'epid': epId,
      if (isPgc && subType > 0) 'sub_type': subType,
      'csrf': csrf,
    };
    await client.postForm(
      ApiConstants.historyHeartbeat,
      parameters: params,
      cancelToken: cancelToken,
    );
  }
}
