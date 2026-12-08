import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;

import '../../models/live_room.dart';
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
  });

  final int roomId;
  final LiveDanmakuInfo info;
  final String buvid;
  final int uid;
  final ValueChanged<LiveDanmakuMessage> onMessage;
  final ValueChanged<bool> onState;
  final ValueChanged<String> onError;

  WebSocket? _socket;
  StreamSubscription<dynamic>? _subscription;
  Timer? _heartbeat;
  Timer? _authTimeout;
  Completer<bool>? _authAttempt;
  String _lastAuthError = '直播弹幕服务器连接失败';
  bool _authenticated = false;
  bool _closed = false;

  Future<void> connect() async {
    _lastAuthError = '直播弹幕服务器连接失败';
    final hosts = info.hosts.isEmpty
        ? const [LiveDanmakuHost(host: 'broadcastlv.chat.bilibili.com', wssPort: 443)]
        : info.hosts;
    for (final host in hosts) {
      if (_closed) return;
      await _disposeSocket();
      _authenticated = false;
      final attempt = Completer<bool>();
      _authAttempt = attempt;
      try {
        final socket = await WebSocket.connect(
          'wss://${host.host}:${host.wssPort}/sub',
        ).timeout(const Duration(seconds: 10));
        if (_closed) {
          await socket.close();
          return;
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
        socket.add(_packet(7, jsonEncode(_authBody())));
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
        if (_closed) return;
        if (ok && _authenticated) {
          _authTimeout?.cancel();
          _authTimeout = null;
          _heartbeat = Timer.periodic(const Duration(seconds: 30), (_) {
            _socket?.add(_packet(2, '{}'));
          });
          debugPrint('[live-danmaku] authenticated host=${host.host}');
          return;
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
    if (_closed) return;
    onError(_lastAuthError);
    onState(false);
  }

  Map<String, Object?> _authBody() => {
    'uid': uid > 0 ? uid : 0,
    'roomid': roomId,
    'protover': 2,
    'platform': 'web',
    'type': 2,
    'key': info.token,
    'buvid': buvid,
    'buvid3': buvid,
    'web_location': '444.8',
  };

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
    await socket?.close();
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

  void _handleMessage(dynamic message) {
    if (message is! List<int>) return;
    _parseFrames(Uint8List.fromList(message));
  }

  void _parseFrames(Uint8List raw) {
    var offset = 0;
    while (offset + 16 <= raw.length) {
      final header = ByteData.sublistView(raw, offset);
      final length = header.getUint32(0);
      final headerLength = header.getUint16(4);
      final version = header.getUint16(6);
      final operation = header.getUint32(8);
      if (length < 16 || headerLength < 16 || offset + length > raw.length) {
        break;
      }
      final body = raw.sublist(offset + headerLength, offset + length);
      if (version == 2) {
        try {
          _parseFrames(Uint8List.fromList(zlib.decode(body)));
        } catch (_) {
          onError('直播弹幕解压失败');
        }
      } else if (version == 3) {
        onError('直播弹幕使用了不支持的压缩格式');
      } else if (operation == 5 && body.isNotEmpty) {
        _handleCommand(body);
      } else if (operation == 8) {
        _handleAuthReply(body);
      }
      offset += length;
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

  void _handleCommand(Uint8List body) {
    try {
      final json = jsonDecode(utf8.decode(body, allowMalformed: true));
      if (json is! Map) return;
      final command = json['cmd']?.toString() ?? '';
      if (!command.startsWith('DANMU_MSG')) return;
      final info = json['info'];
      if (info is! List || info.length < 3) return;
      final text = info[1]?.toString().trim() ?? '';
      if (text.isEmpty) return;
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
      final meta = info[0];
      if (meta is List && meta.length > 3) {
        final value = meta[3];
        if (value is int && value >= 0) color = value & 0xFFFFFF;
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
        ),
      );
    } catch (_) {
      // Unknown or malformed control packets are intentionally ignored.
    }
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
