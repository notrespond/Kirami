import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;

import '../../models/live_room.dart';
import '../constants/api_constants.dart';
import '../content/content_text.dart';

class LiveDanmakuClient {
  LiveDanmakuClient({
    required this.roomId,
    required this.info,
    required this.buvid,
    this.uid = 0,
    required this.onMessage,
    required this.onState,
    required this.onError,
    this.onWatchedChange,
    this.onOnlineRankCount,
    this.onLikeCount,
    this.onRoomChange,
    this.onLiveStatus,
    this.onPopularity,
    this.socketConnector,
  });

  final int roomId;
  final LiveDanmakuInfo info;
  final String buvid;
  final int uid;
  final ValueChanged<LiveDanmakuMessage> onMessage;
  final ValueChanged<bool> onState;
  final ValueChanged<String> onError;
  final ValueChanged<LiveWatchedChange>? onWatchedChange;
  final ValueChanged<LiveOnlineRankCount>? onOnlineRankCount;
  final ValueChanged<int>? onLikeCount;
  final ValueChanged<LiveRoomChange>? onRoomChange;
  final ValueChanged<bool>? onLiveStatus;

  /// Legacy popularity from heartbeat opcode 3. Debug/fallback only; never
  /// wired to online viewers or watched counters.
  final ValueChanged<int>? onPopularity;
  final Future<WebSocket> Function(Uri uri, Map<String, dynamic> headers)?
  socketConnector;

  WebSocket? _socket;
  StreamSubscription<dynamic>? _subscription;
  Timer? _heartbeat;
  Timer? _authTimeout;
  Completer<bool>? _authAttempt;
  String _lastAuthError = '直播弹幕服务器连接失败';
  bool _authenticated = false;
  bool _closed = false;

  @visibleForTesting
  static List<LiveDanmakuHost> deduplicateHosts(List<LiveDanmakuHost> hosts) {
    final unique = <LiveDanmakuHost>[];
    final seen = <String>{};
    for (final host in hosts) {
      if (host.host.isEmpty) continue;
      if (seen.add('${host.host}:${host.wssPort}')) {
        unique.add(host);
      }
    }
    return unique;
  }

  @visibleForTesting
  Map<String, Object?> authBodyForTest({int? overrideUid}) =>
      _authBody(overrideUid: overrideUid);

  @visibleForTesting
  void parseFramesForTest(Uint8List raw, {int depth = 0}) =>
      _parseFrames(raw, depth: depth);

  Future<void> connect() async {
    _lastAuthError = '直播弹幕服务器连接失败';
    final rawHosts = info.hosts.isEmpty
        ? const [
            LiveDanmakuHost(
              host: 'broadcastlv.chat.bilibili.com',
              wssPort: 443,
            ),
          ]
        : info.hosts;
    final deduplicated = deduplicateHosts(rawHosts);
    final hosts = deduplicated.isEmpty
        ? const [
            LiveDanmakuHost(
              host: 'broadcastlv.chat.bilibili.com',
              wssPort: 443,
            ),
          ]
        : deduplicated;
    final primaryUid = uid > 0 ? uid : 0;
    if (await _connectWithUid(hosts, primaryUid)) return;
    if (!_closed && primaryUid > 0) {
      debugPrint(
        '[live-danmaku] authenticated uid=$primaryUid failed, retrying with uid=0',
      );
      if (await _connectWithUid(hosts, 0)) return;
    }
    if (_closed) return;
    onError(_lastAuthError);
    onState(false);
  }

  Future<bool> _connectWithUid(
    List<LiveDanmakuHost> hosts,
    int effectiveUid,
  ) async {
    for (final host in hosts) {
      if (_closed) return false;
      await _disposeSocket();
      _authenticated = false;
      final attempt = Completer<bool>();
      _authAttempt = attempt;
      try {
        final uri = Uri(
          scheme: 'wss',
          host: host.host,
          port: host.wssPort,
          path: '/sub',
        );
        const headers = {
          'User-Agent': ApiConstants.userAgent,
          'Origin': 'https://live.bilibili.com',
        };
        final socket = await (socketConnector != null
                ? socketConnector!(uri, headers)
                : WebSocket.connect(uri.toString(), headers: headers))
            .timeout(const Duration(seconds: 10));
        if (_closed) {
          await socket.close();
          return false;
        }
        _socket = socket;
        _subscription = socket.listen(
          (message) {
            if (!identical(_socket, socket)) return;
            _handleMessage(message);
          },
          onError: (Object error) {
            if (!identical(_socket, socket)) return;
            _stopHeartbeat();
            if (_authAttempt != null) {
              if (!_authAttempt!.isCompleted) _authAttempt!.complete(false);
              return;
            }
            if (!_closed) onError('直播弹幕连接中断：$error');
            onState(false);
          },
          onDone: () {
            if (!identical(_socket, socket)) return;
            _stopHeartbeat();
            if (_authAttempt != null) {
              if (!_authAttempt!.isCompleted) _authAttempt!.complete(false);
              return;
            }
            if (!_closed) onError('直播弹幕连接已关闭');
            onState(false);
          },
        );
        socket.add(_packet(7, jsonEncode(_authBody(overrideUid: effectiveUid))));
        _authTimeout = Timer(const Duration(seconds: 10), () {
          if (_closed || _authenticated) return;
          _lastAuthError = '直播弹幕鉴权超时';
          if (_authAttempt != null && !_authAttempt!.isCompleted) {
            _authAttempt!.complete(false);
          }
        });
        final ok = await attempt.future.timeout(
          const Duration(seconds: 11),
          onTimeout: () => false,
        );
        _authAttempt = null;
        if (_closed) return false;
        if (ok && _authenticated) {
          _authTimeout?.cancel();
          _authTimeout = null;
          _sendHeartbeat();
          _heartbeat = Timer.periodic(
            const Duration(seconds: 30),
            (_) => _sendHeartbeat(),
          );
          debugPrint(
            '[live-danmaku] authenticated host=${host.host} uid=$effectiveUid',
          );
          return true;
        }
        debugPrint(
          '[live-danmaku] host failed: ${host.host} ($_lastAuthError)',
        );
      } catch (error) {
        _lastAuthError = '直播弹幕服务器连接失败';
        debugPrint('[live-danmaku] connect failed host=${host.host}: $error');
      }
      await _disposeSocket();
    }
    return false;
  }

  void _sendHeartbeat() {
    final socket = _socket;
    if (_closed || !_authenticated || socket == null) return;
    try {
      socket.add(_packet(2, '[object Object]'));
    } catch (error) {
      debugPrint('[live-danmaku] heartbeat failed: $error');
    }
  }

  Map<String, Object?> _authBody({int? overrideUid}) {
    final effectiveUid = overrideUid ?? (uid > 0 ? uid : 0);
    return {
      'uid': effectiveUid > 0 ? effectiveUid : 0,
      'roomid': roomId,
      'protover': 2,
      'platform': 'web',
      'type': 2,
      'key': info.token,
      if (buvid.isNotEmpty) 'buvid': buvid,
    };
  }

  Future<void> _disposeSocket() async {
    _stopHeartbeat();
    _authTimeout?.cancel();
    _authTimeout = null;
    _authenticated = false;
    final subscription = _subscription;
    _subscription = null;
    await subscription?.cancel();
    final socket = _socket;
    _socket = null;
    if (socket != null) {
      try {
        await socket.close().timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
  }

  Uint8List _packet(int operation, String body) {
    final bytes = utf8.encode(body);
    final header = ByteData(16);
    header.setUint32(0, 16 + bytes.length);
    header.setUint16(4, 16);
    header.setUint16(6, 1);
    header.setUint32(8, operation);
    header.setUint32(12, 1);
    return Uint8List.fromList([...header.buffer.asUint8List(0, 16), ...bytes]);
  }

  static const int _maxFrameDepth = 3;
  static const int _maxDecompressedBytes = 4 * 1024 * 1024;

  void _handleMessage(dynamic message) {
    if (message is! List<int>) return;
    _parseFrames(Uint8List.fromList(message), depth: 0);
  }

  Uint8List _decodeZlibBounded(Uint8List compressed) {
    final builder = BytesBuilder(copy: false);
    final decoder = ZLibDecoder().startChunkedConversion(
      ByteConversionSink.withCallback((chunk) {
        if (builder.length + chunk.length > _maxDecompressedBytes) {
          throw const FormatException('弹幕解压体积超出上限');
        }
        builder.add(chunk);
      }),
    );
    decoder.add(compressed);
    decoder.close();
    return builder.takeBytes();
  }

  void _parseFrames(Uint8List raw, {required int depth}) {
    if (depth > _maxFrameDepth) {
      onError('直播弹幕嵌套层数异常');
      return;
    }
    var offset = 0;
    while (offset + 16 <= raw.length) {
      final header = ByteData.sublistView(raw, offset);
      final length = header.getUint32(0);
      final headerLength = header.getUint16(4);
      final version = header.getUint16(6);
      final operation = header.getUint32(8);
      if (length < 16 ||
          headerLength < 16 ||
          headerLength > length ||
          offset + length > raw.length) {
        break;
      }
      final body = raw.sublist(offset + headerLength, offset + length);
      if (version == 2) {
        try {
          _parseFrames(_decodeZlibBounded(body), depth: depth + 1);
        } catch (_) {
          onError('直播弹幕解压失败');
        }
      } else if (version == 3) {
        onError('直播弹幕使用了不支持的压缩格式');
      } else if (operation == 5 && body.isNotEmpty) {
        _handleCommand(body);
      } else if (operation == 3 && body.isNotEmpty) {
        _handleHeartbeatReply(body);
      } else if (operation == 8) {
        _handleAuthReply(body);
      }
      offset += length;
    }
  }

  void _handleHeartbeatReply(Uint8List body) {
    final callback = onPopularity;
    if (callback == null) return;
    if (body.length >= 4) {
      final data = ByteData.sublistView(body);
      final popularity = data.getUint32(0);
      if (popularity > 0) callback(popularity);
      return;
    }
    try {
      final decoded = jsonDecode(utf8.decode(body, allowMalformed: true));
      if (decoded is Map) {
        final num = asInt(decoded['popularity'] ?? decoded['num']);
        if (num > 0) callback(num);
      }
    } catch (_) {
      // Older servers occasionally return non-numeric heartbeat bodies.
    }
  }

  void _handleAuthReply(Uint8List body) {
    try {
      final json = jsonDecode(utf8.decode(body, allowMalformed: true));
      final code = json is Map ? json['code'] : null;
      if (code == 0) {
        _authenticated = true;
        _authTimeout?.cancel();
        _authTimeout = null;
        onState(true);
        final attempt = _authAttempt;
        if (attempt != null && !attempt.isCompleted) attempt.complete(true);
      } else {
        _lastAuthError = '直播弹幕鉴权失败（code=$code）';
        _authTimeout?.cancel();
        _authTimeout = null;
        final attempt = _authAttempt;
        if (attempt != null && !attempt.isCompleted) {
          attempt.complete(false);
        } else {
          onError(_lastAuthError);
          onState(false);
        }
      }
    } catch (_) {
      _lastAuthError = '直播弹幕鉴权响应解析失败';
      _authTimeout?.cancel();
      _authTimeout = null;
      final attempt = _authAttempt;
      if (attempt != null && !attempt.isCompleted) {
        attempt.complete(false);
      } else {
        onError(_lastAuthError);
        onState(false);
      }
    }
  }

  static Map<String, dynamic>? _decodeJsonMap(Object? raw) {
    if (raw is Map) {
      try {
        return Map<String, dynamic>.from(raw);
      } catch (_) {
        return null;
      }
    }
    if (raw is String) {
      final trimmed = raw.trim();
      if (!trimmed.startsWith('{') || !trimmed.endsWith('}')) return null;
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {
        // Ignore malformed emote metadata; the text fallback still works.
      }
    }
    return null;
  }

  static LiveDanmakuEmote? _parseEmote(
    String text,
    Map<String, dynamic> raw,
  ) {
    final url = normalizeMediaUrl(raw['url']?.toString() ?? '');
    if (url.isEmpty) return null;
    final width = asInt(raw['width'], fallback: 24);
    final height = asInt(raw['height'], fallback: width);
    return LiveDanmakuEmote(
      text: text,
      url: url,
      width: width > 0 ? width : 24,
      height: height > 0 ? height : (width > 0 ? width : 24),
    );
  }

  static Map<String, LiveDanmakuEmote> _parseEmoteMap(Object? raw) {
    final map = _decodeJsonMap(raw);
    if (map == null || map.isEmpty) return const {};
    final result = <String, LiveDanmakuEmote>{};
    for (final entry in map.entries) {
      final value = _decodeJsonMap(entry.value);
      if (value == null) continue;
      var key = entry.key.toString();
      if (key.isEmpty) {
        key = (value['emoji'] ?? value['descript'] ?? '').toString();
      }
      if (key.isEmpty) continue;
      final emote = _parseEmote(key, value);
      if (emote != null) result[key] = emote;
    }
    return result;
  }

  static ({LiveDanmakuEmote? primary, Map<String, LiveDanmakuEmote> inline})
  _parseDanmakuEmotes(Object? meta, String text) {
    var inline = <String, LiveDanmakuEmote>{};
    LiveDanmakuEmote? primaryEmote;
    if (meta is! List) return (primary: null, inline: const {});
    if (meta.length > 13) {
      final rawEmote = _decodeJsonMap(meta[13]);
      if (rawEmote != null && rawEmote.isNotEmpty) {
        if ((rawEmote['url']?.toString() ?? '').isNotEmpty) {
          primaryEmote = _parseEmote(text, rawEmote);
        } else {
          inline = {...inline, ..._parseEmoteMap(rawEmote)};
        }
      }
    }
    if (meta.length > 15) {
      final modeInfo = _decodeJsonMap(meta[15]);
      final extra = modeInfo == null ? null : _decodeJsonMap(modeInfo['extra']);
      final rawEmots = extra?['emots'];
      if (rawEmots != null) {
        inline = {...inline, ..._parseEmoteMap(rawEmots)};
      }
    }
    return (primary: primaryEmote, inline: inline);
  }

  void _handleCommand(Uint8List body) {
    try {
      final json = jsonDecode(utf8.decode(body, allowMalformed: true));
      if (json is! Map) return;
      final command = json['cmd']?.toString() ?? '';
      final baseCommand = command.split(':').first;
      switch (baseCommand) {
        case 'DANMU_MSG':
          _handleDanmakuCommand(json);
          break;
        case 'WATCHED_CHANGE':
          final watchedData = _decodeJsonMap(json['data']);
          if (watchedData != null) {
            onWatchedChange?.call(LiveWatchedChange.fromData(watchedData));
          }
          break;
        case 'ONLINE_RANK_COUNT':
          final rankData = _decodeJsonMap(json['data']);
          if (rankData != null &&
              (rankData.containsKey('online_count_text') ||
                  rankData.containsKey('online_count') ||
                  rankData.containsKey('count_text') ||
                  rankData.containsKey('count'))) {
            onOnlineRankCount?.call(LiveOnlineRankCount.fromData(rankData));
          }
          break;
        case 'LIKE_INFO_V3_UPDATE':
          final likeData = _decodeJsonMap(json['data']);
          if (likeData != null && likeData.containsKey('click_count')) {
            final likes = asInt(likeData['click_count']);
            if (likes > 0) onLikeCount?.call(likes);
          }
          break;
        case 'ROOM_CHANGE':
          final roomData = _decodeJsonMap(json['data']);
          if (roomData != null) {
            onRoomChange?.call(LiveRoomChange.fromData(roomData));
          }
          break;
        case 'LIVE':
          onLiveStatus?.call(true);
          break;
        case 'PREPARING':
          onLiveStatus?.call(false);
          break;
      }
    } catch (_) {
      // Unknown or malformed control packets are intentionally ignored.
    }
  }

  void _handleDanmakuCommand(Map<dynamic, dynamic> json) {
    final info = json['info'];
    if (info is! List || info.length < 3) return;
    final meta = info[0];
    var text = info[1]?.toString().trim() ?? '';
    final emoteData = _parseDanmakuEmotes(meta, text);
    if (text.isEmpty &&
        emoteData.primary == null &&
        emoteData.inline.isEmpty) {
      return;
    }
    final userInfo = info[2];
    final user = userInfo is List && userInfo.length > 1
        ? userInfo[1]?.toString() ?? ''
        : '';
    final uid = userInfo is List && userInfo.isNotEmpty
        ? asInt(userInfo[0])
        : 0;
    final isRoomAdmin =
        userInfo is List && userInfo.length > 2 && asInt(userInfo[2]) == 1;
    var color = 0xFFFFFF;
    String? rnd;
    if (meta is List && meta.length > 3) {
      final value = meta[3];
      if (value is int && value >= 0) color = value & 0xFFFFFF;
      if (meta.length > 5 && meta[5] != null) {
        rnd = meta[5].toString();
      } else if (meta.length > 4 && meta[4] != null) {
        rnd = meta[4].toString();
      }
    }
    var emoticonUnique = '';
    if (meta is List && meta.length > 13) {
      final rawEmote = _decodeJsonMap(meta[13]);
      if (rawEmote != null) {
        emoticonUnique =
            rawEmote['emoticon_unique']?.toString().trim() ?? '';
      }
    }
    var sentFromMe = false;
    if (meta is List && meta.length > 15) {
      final modeInfo = _decodeJsonMap(meta[15]);
      final extra = modeInfo == null
          ? null
          : _decodeJsonMap(modeInfo['extra']);
      if (extra != null) {
        sentFromMe = extra['send_from_me'] == true;
        if (emoticonUnique.isEmpty) {
          emoticonUnique =
              extra['emoticon_unique']?.toString().trim() ?? '';
        }
      }
    }
    var fanName = '';
    var fanLevel = 0;
    var medalColor = 0;
    if (info.length > 3) {
      final medal = info[3];
      if (medal is List && medal.length > 1) {
        fanLevel = asInt(medal[0]);
        fanName = medal[1]?.toString() ?? '';
        if (medal.length > 4) medalColor = asInt(medal[4]) & 0xFFFFFF;
      }
    }
    final guardLevel = info.length > 7 ? asInt(info[7]) : 0;
    if (text.isEmpty && emoteData.primary != null) {
      text = emoteData.primary!.text;
    }
    onMessage(
      LiveDanmakuMessage(
        text: text,
        userName: user,
        color: color,
        uid: uid,
        isRoomAdmin: isRoomAdmin,
        guardLevel: guardLevel,
        fanName: fanName,
        fanLevel: fanLevel,
        medalColor: medalColor,
        emotes: emoteData.inline,
        primaryEmote: emoteData.primary,
        emoticonUnique: emoticonUnique,
        sentFromMe: sentFromMe,
        rnd: rnd,
      ),
    );
  }

  void _stopHeartbeat() {
    _heartbeat?.cancel();
    _heartbeat = null;
  }

  Future<void> close() async {
    _closed = true;
    final attempt = _authAttempt;
    _authAttempt = null;
    if (attempt != null && !attempt.isCompleted) attempt.complete(false);
    await _disposeSocket();
    onState(false);
  }
}

typedef ValueChanged<T> = void Function(T value);
