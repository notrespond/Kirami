import '../core/content/content_text.dart';

class LiveRoom {
  const LiveRoom({
    required this.roomId,
    required this.uid,
    required this.title,
    required this.coverUrl,
    required this.ownerName,
    required this.ownerFace,
    required this.areaName,
    this.parentAreaName = '',
    required this.areaId,
    required this.parentAreaId,
    required this.online,
    this.onlineLabel,
    required this.live,
  });

  final int roomId;
  final int uid;
  final String title;
  final String coverUrl;
  final String ownerName;
  final String ownerFace;
  final String areaName;
  final String parentAreaName;
  final int areaId;
  final int parentAreaId;
  final int online;

  /// Pre-formatted popularity from the live list API, or `null` when the room
  /// has no usable popularity value. Falls back to [online] for rooms built
  /// outside the list parser.
  final String? onlineLabel;
  final bool live;

  String get onlineText =>
      onlineLabel ?? (online > 0 ? formatCount(online) : '');

  bool get hasOnline => onlineText.isNotEmpty;

  factory LiveRoom.fromJson(Map<String, dynamic> json) {
    final status = json['live_status'];
    final online = asInt(json['online']);
    return LiveRoom(
      roomId: asInt(json['roomid'] ?? json['room_id']),
      uid: asInt(json['uid']),
      title: stripHtml(json['title']?.toString() ?? ''),
      coverUrl: normalizeMediaUrl(
        (json['cover'] ?? json['user_cover'] ?? json['keyframe'])?.toString() ??
            '',
      ),
      ownerName: stripHtml(
        (json['uname'] ?? json['owner_name'])?.toString() ?? '',
      ),
      ownerFace: normalizeMediaUrl(
        (json['face'] ?? json['owner_face'])?.toString() ?? '',
      ),
      areaName: stripHtml(
        (json['area_name'] ?? json['areaName'])?.toString() ?? '',
      ),
      parentAreaName: stripHtml(
        (json['parent_area_name'] ?? json['parentAreaName'])?.toString() ?? '',
      ),
      areaId: asInt(json['area_id']),
      parentAreaId: asInt(json['parent_area_id']),
      online: online,
      onlineLabel: _readOnlineLabel(json, online),
      live: status == null || status == 1,
    );
  }

  /// The live list `online` field is often 0 while `watched_show` carries the
  /// real popularity. Prefer `text_small` (already formatted), then `num`, and
  /// only then the legacy `online` field. Return `null` when nothing is usable
  /// so the UI can hide the whole popularity item instead of showing `0`.
  static String? _readOnlineLabel(Map<String, dynamic> json, int online) {
    final watched = json['watched_show'];
    if (watched is Map) {
      final textSmall = watched['text_small']?.toString().trim() ?? '';
      if (textSmall.isNotEmpty && textSmall != '0') return textSmall;
      final num = asInt(watched['num']);
      if (num > 0) return formatCount(num);
    }
    return online > 0 ? formatCount(online) : null;
  }
}

class LiveRoomPage {
  const LiveRoomPage({required this.rooms, required this.hasMore});

  final List<LiveRoom> rooms;
  final bool hasMore;
}

class LiveStreamSource {
  const LiveStreamSource({
    required this.url,
    required this.protocol,
    required this.format,
    required this.codec,
    required this.qn,
    required this.quality,
    required this.lineIndex,
    required this.hostPrefix,
    required this.headers,
  });

  final String url;
  final String protocol;
  final String format;
  final String codec;
  final int qn;
  final String quality;
  final int lineIndex;
  final String hostPrefix;
  final Map<String, String> headers;

  String get lineLabel => lineIndex == 0 ? '主线' : '备线 $lineIndex';
  String get protocolLabel => switch (format) {
    'fmp4' => 'fmp4',
    'flv' => 'flv',
    'ts' => 'ts',
    _ => format,
  };
  String get codecLabel => codec.toUpperCase();
}

class LivePlayInfo {
  const LivePlayInfo({
    required this.roomId,
    required this.liveStatus,
    required this.areaId,
    required this.parentAreaId,
    required this.sources,
    this.qualities = const [],
    this.selectedQn = 10000,
  });

  final int roomId;
  final int liveStatus;
  final int areaId;
  final int parentAreaId;
  final List<LiveStreamSource> sources;
  final List<LiveQualityOption> qualities;
  final int selectedQn;

  LiveStreamSource? get bestSource {
    if (sources.isEmpty) return null;
    for (final source in sources) {
      if (source.format == 'fmp4') return source;
    }
    for (final source in sources) {
      if (source.format == 'ts') return source;
    }
    for (final source in sources) {
      if (source.format == 'flv') return source;
    }
    return sources.first;
  }
}

class LiveQualityOption {
  const LiveQualityOption({required this.qn, required this.label});

  final int qn;
  final String label;
}

class LiveDanmakuHost {
  const LiveDanmakuHost({required this.host, required this.wssPort});

  final String host;
  final int wssPort;
}

class LiveDanmakuInfo {
  const LiveDanmakuInfo({required this.token, required this.hosts});

  final String token;
  final List<LiveDanmakuHost> hosts;
}

class LiveDanmakuMessage {
  const LiveDanmakuMessage({
    required this.text,
    required this.userName,
    required this.color,
    this.uid = 0,
    this.isRoomAdmin = false,
    this.guardLevel = 0,
    this.fanName = '',
    this.fanLevel = 0,
    this.medalColor = 0,
  });

  final String text;
  final String userName;
  final int color;
  final int uid;
  final bool isRoomAdmin;

  /// 大航海等级：0 无，1 总督，2 提督，3 舰长。
  final int guardLevel;
  final String fanName;
  final int fanLevel;

  /// 粉丝勋章主色（接口 `info[3][4]`），0 表示未下发。
  final int medalColor;
}
