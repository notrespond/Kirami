import 'package:dio/dio.dart';

import '../constants/api_constants.dart';
import '../content/content_text.dart';
import '../network/api_exception.dart';
import '../network/dio_client.dart';
import '../../models/live_room.dart';

class BiliLiveService {
  BiliLiveService(this.client);

  final BiliDioClient client;

  static const _liveHeaders = {
    'Referer': 'https://live.bilibili.com/',
    'Origin': 'https://live.bilibili.com',
    'Accept': 'application/json, text/plain, */*',
  };

  Future<Map<String, dynamic>> _get(
    String path, {
    Map<String, Object?> query = const {},
    bool signed = false,
  }) async {
    final parameters = signed ? await client.signer.sign(query) : query;
    final response = await client.dio.get<Map<String, dynamic>>(
      '${ApiConstants.liveBase}$path',
      queryParameters: parameters,
      options: Options(headers: _liveHeaders),
    );
    final body = response.data;
    if (body == null || body['code'] is! int) {
      throw const FormatException('直播接口响应格式错误');
    }
    final code = body['code'] as int;
    if (code != 0) {
      throw BiliApiException(code, body['message']?.toString() ?? '直播请求失败');
    }
    return body['data'] as Map<String, dynamic>? ?? const {};
  }

  Future<LiveRoomPage> rooms({int page = 1, int pageSize = 20}) async {
    final data = await _get(
      ApiConstants.liveRoomList,
      signed: true,
      query: {
        'platform': 'web',
        'sort': 'online',
        'page': page,
        'page_size': pageSize,
        'web_location': '444.8',
      },
    );
    final raw = data['list'];
    final rooms = <LiveRoom>[];
    if (raw is List) {
      for (final item in raw) {
        if (item is Map) {
          final room = LiveRoom.fromJson(Map<String, dynamic>.from(item));
          if (room.roomId > 0) rooms.add(room);
        }
      }
    }
    final hasMore =
        data['has_more'] == true || (raw is List && raw.length >= pageSize);
    return LiveRoomPage(rooms: rooms, hasMore: hasMore);
  }

  Future<List<LiveRoom>> followedRooms({int pageSize = 50}) async {
    const int maxPages = 8;
    final rooms = <LiveRoom>[];
    final seen = <int>{};
    void collect(Map<String, dynamic> data) {
      final raw = data['list'] ?? data['rooms'];
      if (raw is! List) return;
      for (final item in raw) {
        if (item is! Map) continue;
        final room = LiveRoom.fromJson(Map<String, dynamic>.from(item));
        // Keep every followed room that is currently live; no fixed cap.
        if (room.roomId > 0 && room.live && seen.add(room.roomId)) {
          rooms.add(room);
        }
      }
    }

    final first = await _get(
      ApiConstants.followedLive,
      signed: true,
      query: {'page': 1, 'page_size': pageSize, 'platform': 'web'},
    );
    collect(first);
    final firstRaw = first['list'] ?? first['rooms'];
    if (firstRaw is! List || firstRaw.isEmpty) return rooms;
    final totalPage = asInt(
      first['totalPage'] ?? first['total_page'],
      fallback: 1,
    );
    final remaining = [
      for (var page = 2; page <= totalPage && page <= maxPages; page++) page,
    ];
    if (remaining.isEmpty) return rooms;
    // Fetch the remaining pages concurrently; serial pages made the live page
    // wait a full network round-trip per page before the first paint.
    final results = await Future.wait([
      for (final page in remaining)
        _get(
          ApiConstants.followedLive,
          signed: true,
          query: {'page': page, 'page_size': pageSize, 'platform': 'web'},
        ),
    ]);
    for (final data in results) {
      collect(data);
    }
    return rooms;
  }

  Future<LivePlayInfo> playInfo(int roomId, {int qn = 10000}) async {
    final data = await _get(
      ApiConstants.livePlayInfo,
      query: {
        'room_id': roomId,
        'protocol': '0,1',
        'format': '0,1,2',
        'codec': '0,1',
        'qn': qn,
        'platform': 'web',
        'ptype': 8,
      },
    );
    final playurlInfo = data['playurl_info'];
    final playurl = playurlInfo is Map ? playurlInfo['playurl'] : null;
    final stream = playurl is Map ? playurl['stream'] : null;
    final roomInfo = data['room_info'] is Map
        ? Map<String, dynamic>.from(data['room_info'] as Map)
        : const <String, dynamic>{};
    final sources = <LiveStreamSource>[];
    final acceptedQns = <int>{};
    final dolbyQn = playurl is Map ? asInt(playurl['dolby_qn']) : 0;
    if (dolbyQn > 0) acceptedQns.add(dolbyQn);
    var selectedQn = qn;
    if (stream is List) {
      for (final rawStream in stream) {
        if (rawStream is! Map) continue;
        final protocolName = rawStream['protocol_name']?.toString() ?? '';
        final formats = rawStream['format'];
        if (formats is! List) continue;
        for (final rawFormat in formats) {
          if (rawFormat is! Map) continue;
          final formatName = rawFormat['format_name']?.toString() ?? '';
          final codecs = rawFormat['codec'];
          if (codecs is! List) continue;
          for (final rawCodec in codecs) {
            if (rawCodec is! Map) continue;
            final codecName = rawCodec['codec_name']?.toString() ?? '';
            final streamQn = asInt(rawCodec['current_qn'], fallback: qn);
            final accepted = rawCodec['accept_qn'];
            if (accepted is List) {
              for (final value in accepted) {
                final acceptedQn = asInt(value);
                if (acceptedQn > 0) acceptedQns.add(acceptedQn);
              }
            }
            if (sources.isEmpty) selectedQn = streamQn;
            final urls = rawCodec['url_info'];
            if (urls is! List) continue;
            for (var index = 0; index < urls.length; index++) {
              final rawUrl = urls[index];
              if (rawUrl is! Map) continue;
              final host = rawUrl['host']?.toString() ?? '';
              final base = rawCodec['base_url']?.toString() ?? '';
              final extra = rawUrl['extra']?.toString() ?? '';
              final url = joinLiveUrl(host, base, extra);
              if (url.isEmpty) continue;
              final headers = await client.streamHeaders(Uri.parse(url));
              sources.add(
                LiveStreamSource(
                  url: url,
                  protocol: protocolName,
                  format: formatName,
                  codec: codecName,
                  qn: streamQn,
                  quality: _qualityLabel(streamQn),
                  lineIndex: index,
                  hostPrefix: _hostPrefix(host),
                  headers: headers,
                ),
              );
            }
          }
        }
      }
    }
    final descriptions = <int, LiveQualityOption>{};
    final rawQualities = playurl is Map ? playurl['g_qn_desc'] : null;
    if (rawQualities is List) {
      for (final raw in rawQualities) {
        if (raw is! Map) continue;
        final value = asInt(raw['qn']);
        final label = _qualityDescription(raw);
        if (value > 0 && label.isNotEmpty) {
          descriptions[value] = LiveQualityOption(qn: value, label: label);
        }
      }
    }
    final qualities = <LiveQualityOption>[];
    if (acceptedQns.isNotEmpty) {
      final available = acceptedQns.toList()..sort((a, b) => b.compareTo(a));
      for (final value in available) {
        qualities.add(
          descriptions[value] ??
              LiveQualityOption(qn: value, label: _qualityLabel(value)),
        );
      }
    } else if (descriptions.isNotEmpty) {
      qualities.addAll(descriptions.values);
    } else {
      final seen = <int>{};
      for (final source in sources) {
        if (seen.add(source.qn)) {
          qualities.add(
            LiveQualityOption(qn: source.qn, label: source.quality),
          );
        }
      }
    }
    return LivePlayInfo(
      roomId: asInt(
        data['room_id'],
        fallback: asInt(roomInfo['room_id'], fallback: roomId),
      ),
      liveStatus: asInt(data['live_status'], fallback: 1),
      areaId: asInt(roomInfo['area_id']),
      parentAreaId: asInt(roomInfo['parent_area_id']),
      sources: sources,
      qualities: qualities,
      selectedQn: selectedQn,
    );
  }

  /// Low-frequency fallback for title, area, live status, cumulative watched
  /// count, like count and real-time room viewer count.
  ///
  /// `getInfoByRoom` supplies watched/likes/title/area but does not expose a
  /// real-time viewer count (`room_info.online` there is legacy popularity and
  /// is ignored). `getRoomBaseInfo.online` matches the web recommendation
  /// list's live `online` value, so it seeds the initial online viewers.
  Future<LiveRoomInfoSnapshot> roomInfo(int roomId) async {
    final data = await _get(
      ApiConstants.liveRoomInfo,
      query: {'room_id': roomId, 'web_location': '444.8'},
    );
    final base = LiveRoomInfoSnapshot.fromJson(data);
    try {
      final baseData = await _get(
        ApiConstants.liveRoomBaseInfo,
        query: {
          'req_biz': 'web_room_componet',
          'room_ids': roomId,
        },
      );
      final byRoomIds = baseData['by_room_ids'];
      Map<String, dynamic>? roomMap;
      if (byRoomIds is Map) {
        for (final entry in byRoomIds.entries) {
          if (entry.key.toString() == '$roomId' && entry.value is Map) {
            roomMap = Map<String, dynamic>.from(entry.value as Map);
            break;
          }
        }
      }
      if (roomMap != null) {
        final online = asInt(roomMap['online']);
        if (online > 0) {
          return base.copyWith(
            onlineCount: online,
            onlineCountText: formatCount(online),
          );
        }
      }
    } catch (_) {
      // Best-effort initial online count; WS ONLINE_RANK_COUNT remains primary.
    }
    // If getInfoByRoom already carried an explicit online viewer count, keep it.
    return base;
  }

  /// Room-available emote packages: universal inline emoji, official big
  /// stickers and room/fan-club exclusives.
  Future<LiveEmoteCatalog> liveEmotes(int roomId) async {
    final data = await _get(
      ApiConstants.liveEmoticons,
      query: {'platform': 'pc', 'room_id': roomId},
    );
    return LiveEmoteCatalog.fromApiData(data, roomId);
  }

  Future<LiveDanmakuInfo> danmakuInfo(int roomId) async {
    await client.initialize();
    final data = await _get(
      ApiConstants.liveDanmakuInfo,
      signed: true,
      query: {'id': roomId, 'type': 0, 'web_location': '444.8'},
    );
    final hosts = <LiveDanmakuHost>[];
    final seenHosts = <String>{};
    final rawHosts = data['host_list'];
    if (rawHosts is List) {
      for (final item in rawHosts) {
        if (item is Map) {
          final host = item['host']?.toString() ?? '';
          if (host.isEmpty) continue;
          final wssPort = asInt(item['wss_port'], fallback: 443);
          if (!seenHosts.add('$host:$wssPort')) continue;
          hosts.add(
            LiveDanmakuHost(
              host: host,
              wssPort: wssPort,
            ),
          );
        }
      }
    }
    return LiveDanmakuInfo(
      token: data['token']?.toString() ?? '',
      hosts: hosts,
    );
  }

  /// Sends a live-room chat danmaku or standalone sticker through `/msg/send`.
  ///
  /// [dmType] is `0` for normal text (including inline text emoji tokens) and
  /// `1` for a standalone emote, where [message] must be the item's
  /// `emoticon_unique` rather than its display name. The endpoint expects a
  /// form body and both `csrf` and `csrf_token` from the login `bili_jct`
  /// cookie. Live risk-control rejections come back as a non-zero `code` with
  /// a user-facing `message`.
  Future<LiveDanmakuSendResult> sendDanmaku({
    required int roomId,
    required String message,
    int dmType = 0,
  }) async {
    final text = message.trim();
    if (roomId <= 0) throw StateError('直播间尚未就绪');
    if (text.isEmpty) throw StateError('弹幕内容不能为空');
    if (dmType != 0 && dmType != 1) {
      throw ArgumentError.value(dmType, 'dmType', 'unsupported live dm type');
    }
    final csrf = await client.cookies.read('bili_jct');
    if (csrf == null || csrf.isEmpty) {
      throw StateError('请先登录后再发送弹幕');
    }
    final rnd = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final response = await client.dio.post<Map<String, dynamic>>(
      '${ApiConstants.liveBase}${ApiConstants.liveMsgSend}',
      data: {
        'roomid': roomId,
        'msg': text,
        'dm_type': dmType,
        'color': 16777215,
        'fontsize': 25,
        'mode': 1,
        'bubble': 0,
        'rnd': rnd,
        'csrf': csrf,
        'csrf_token': csrf,
      },
      options: Options(
        contentType: Headers.formUrlEncodedContentType,
        headers: _liveHeaders,
      ),
    );
    final body = response.data;
    if (body == null || body['code'] is! int) {
      throw const FormatException('直播弹幕接口响应格式错误');
    }
    final code = body['code'] as int;
    if (code == 0) return LiveDanmakuSendResult(rnd: rnd);
    final detail = body['message']?.toString().trim() ?? '';
    throw BiliApiException(
      code,
      detail.isNotEmpty ? detail : _liveSendError(code),
    );
  }

  static String _liveSendError(int code) => switch (code) {
    -101 => '请先登录后再发送弹幕',
    -111 => '账号已被封禁',
    -400 => '弹幕格式有误',
    -412 => '请求被风控拦截，请稍后再试',
    10030 => '弹幕内容不能为空',
    10031 => '发送太频繁，请稍后再试',
    1003212 => '超出当前粉丝勋章限制',
    10037 => '你已被禁言',
    _ => '直播弹幕发送失败（$code）',
  };

  static String _qualityDescription(Map<dynamic, dynamic> raw) {
    final media = raw['media_base_desc'];
    if (media is Map) {
      final detail = media['detail_desc'];
      if (detail is Map) {
        final desc = detail['desc']?.toString() ?? '';
        final rawTags = detail['tag'];
        final tags = rawTags is List
            ? rawTags
                  .map((value) => value.toString().trim())
                  .where((value) => value.isNotEmpty)
                  .toList()
            : const <String>[];
        if (desc.isNotEmpty) {
          return tags.isEmpty ? desc : '$desc (${tags.join(' ')})';
        }
      }
    }
    return raw['desc']?.toString() ?? '';
  }

  static String joinLiveUrl(String host, String base, String extra) {
    if (host.isEmpty) return '';
    if (extra.isEmpty) return '$host$base';
    var query = extra;
    if (query.startsWith('?') || query.startsWith('&')) {
      query = query.substring(1);
    }
    final separator = base.contains('?')
        ? (base.endsWith('?') || base.endsWith('&') ? '' : '&')
        : '?';
    return '$host$base$separator$query';
  }

  String _qualityLabel(int qn) => switch (qn) {
    30000 => '杜比',
    20000 => '4K',
    15000 => '2K',
    10000 => '原画',
    400 => '蓝光',
    250 => '超清',
    150 => '高清',
    80 => '流畅',
    4000 => '蓝光',
    _ => qn > 0 ? 'QN$qn' : '直播',
  };

  String _hostPrefix(String host) {
    final value = Uri.tryParse(host)?.host ?? host;
    if (value.isEmpty) return '';
    final withoutEdge = value.replaceFirst(RegExp(r'^d\d+--'), '');
    return withoutEdge.split('.').first;
  }
}
