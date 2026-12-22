import '../core/content/content_text.dart';

const Object _unset = Object();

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
    this.watchedText = '',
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

  /// Pre-formatted cumulative watched count (`watched_show.text_small`) from
  /// the live list API, or empty when absent. Kept separate from [online],
  /// which is popularity/viewer weight rather than cumulative watched people.
  final String? onlineLabel;

  /// Formatted cumulative watched count (`watched_show`). Cards render this as
  /// `X 人看过`. Empty when the source has no watched_show data.
  final String watchedText;

  final bool live;

  String get onlineText =>
      onlineLabel ?? (online > 0 ? formatCount(online) : '');

  bool get hasOnline => onlineText.isNotEmpty;

  bool get hasWatched => watchedText.trim().isNotEmpty;

  /// What the card pill should show: cumulative watched first, then legacy
  /// popularity as `人气`.
  String get cardMetricText =>
      hasWatched ? watchedText : (online > 0 ? formatCount(online) : '');

  bool get hasCardMetric => cardMetricText.isNotEmpty;

  String get cardMetricSuffix => hasWatched ? '人看过' : '人气';

  LiveRoom copyWith({
    String? title,
    String? coverUrl,
    String? ownerName,
    String? ownerFace,
    String? areaName,
    String? parentAreaName,
    int? areaId,
    int? parentAreaId,
    int? online,
    Object? onlineLabel = _unset,
    String? watchedText,
    bool? live,
  }) => LiveRoom(
    roomId: roomId,
    uid: uid,
    title: title ?? this.title,
    coverUrl: coverUrl ?? this.coverUrl,
    ownerName: ownerName ?? this.ownerName,
    ownerFace: ownerFace ?? this.ownerFace,
    areaName: areaName ?? this.areaName,
    parentAreaName: parentAreaName ?? this.parentAreaName,
    areaId: areaId ?? this.areaId,
    parentAreaId: parentAreaId ?? this.parentAreaId,
    online: online ?? this.online,
    onlineLabel: identical(onlineLabel, _unset)
        ? this.onlineLabel
        : onlineLabel as String?,
    watchedText: watchedText ?? this.watchedText,
    live: live ?? this.live,
  );

  factory LiveRoom.fromJson(Map<String, dynamic> json) {
    final status = json['live_status'];
    final online = asInt(json['online']);
    return LiveRoom(
      roomId: asInt(json['roomid'] ?? json['room_id']),
      uid: asInt(json['uid']),
      title: stripHtml(json['title']?.toString() ?? ''),
      coverUrl: normalizeMediaUrl(
        _firstNonEmpty([
          json['room_cover'],
          json['cover_from_user'],
          json['cover'],
          json['user_cover'],
          json['keyframe'],
        ], rejectZero: true),
      ),
      ownerName: stripHtml(
        _firstNonEmpty([json['uname'], json['owner_name']]),
      ),
      ownerFace: normalizeMediaUrl(
        _firstNonEmpty([json['face'], json['owner_face']], rejectZero: true),
      ),
      // Prefer v2 secondary area fields (GetWebList's legacy `area_name` can
      // hold stale coarse labels such as "手游直播" for non-mobile rooms).
      areaName: stripHtml(
        _firstNonEmpty([
          json['area_v2_name'],
          json['area_name_v2'],
          json['area_name'],
          json['areaName'],
        ]),
      ),
      parentAreaName: stripHtml(
        _firstNonEmpty([
          json['area_v2_parent_name'],
          json['parent_area_name_v2'],
          json['parent_area_name'],
          json['parentAreaName'],
          json['parent_name'],
        ]),
      ),
      areaId: _firstPositiveInt([json['area_v2_id'], json['area_id']]),
      parentAreaId: _firstPositiveInt([
        json['area_v2_parent_id'],
        json['parent_area_id'],
        json['parent_id'],
      ]),
      online: online,
      onlineLabel: _readOnlineLabel(json),
      watchedText: _readWatchedText(json),
      live: status == null || status == 1,
    );
  }

  static String _firstNonEmpty(
    Iterable<Object?> values, {
    bool rejectZero = false,
  }) {
    for (final value in values) {
      if (value == null) continue;
      final text = value.toString().trim();
      if (text.isEmpty) continue;
      if (rejectZero && text == '0') continue;
      return text;
    }
    return '';
  }

  static int _firstPositiveInt(Iterable<Object?> values) {
    for (final value in values) {
      final parsed = asInt(value);
      if (parsed > 0) return parsed;
    }
    return 0;
  }

  /// Legacy list-card field. Prefers the API's cumulative `watched_show`
  /// (`text_small` then `num`) and falls back to top-level `text_small`, but
  /// never to the `online` popularity weight. Returns `null` when nothing is
  /// usable so the UI hides the pill instead of showing `0`.
  static String? _readOnlineLabel(Map<String, dynamic> json) {
    final watched = _readWatchedText(json);
    if (watched.isNotEmpty) return watched;
    final rootTextSmall = json['text_small']?.toString().trim() ?? '';
    if (rootTextSmall.isNotEmpty && rootTextSmall != '0') return rootTextSmall;
    return null;
  }

  static String _readWatchedText(Map<String, dynamic> json) {
    final watched = json['watched_show'];
    if (watched is Map) {
      final textSmall = watched['text_small']?.toString().trim() ?? '';
      if (textSmall.isNotEmpty && textSmall != '0') return textSmall;
      final num = asInt(watched['num']);
      if (num > 0) return formatCount(num);
    }
    return '';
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

/// Image emote carried by a live danmaku (`info[0][15].extra.emots` for
/// inline tokens such as `[捂脸]`, or `info[0][13]` for a whole-danmaku emote).
class LiveDanmakuEmote {
  const LiveDanmakuEmote({
    required this.text,
    required this.url,
    this.width = 24,
    this.height = 24,
  });

  final String text;
  final String url;
  final int width;
  final int height;
}

/// Frequently changing live-room counters. Kept in its own [ValueNotifier]
/// in [LiveSession] so viewer-count ticks never rebuild the video stage or chat.
///
/// The three audience metrics are strictly isolated:
/// - [onlineCount] / [onlineCountText]: real-time room viewers (online rank)
/// - [watchedNum] / [watchedText]: cumulative unique viewers (`看过`)
/// - [likeCount]: cumulative likes for this session
///
/// Legacy popularity (`room_info.online` / heartbeat opcode 3) is never stored
/// here; it lives in a separate debug field on [LiveSession].
class LiveRoomStats {
  const LiveRoomStats({
    this.watchedNum = 0,
    this.watchedText = '',
    this.onlineCount,
    this.onlineCountText = '',
    this.likeCount = 0,
    this.live = false,
  });

  final int watchedNum;
  final String watchedText;
  final int? onlineCount;
  final String onlineCountText;
  final int likeCount;
  final bool live;

  bool get hasWatched => watchedText.trim().isNotEmpty;

  bool get hasOnlineCount => onlineCountText.trim().isNotEmpty;

  String get likeText => likeCount > 0 ? formatCount(likeCount) : '';

  bool get hasLikes => likeText.isNotEmpty;

  LiveRoomStats copyWith({
    int? watchedNum,
    String? watchedText,
    Object? onlineCount = _unset,
    String? onlineCountText,
    int? likeCount,
    bool? live,
  }) => LiveRoomStats(
    watchedNum: watchedNum ?? this.watchedNum,
    watchedText: watchedText ?? this.watchedText,
    onlineCount: identical(onlineCount, _unset)
        ? this.onlineCount
        : onlineCount as int?,
    onlineCountText: onlineCountText ?? this.onlineCountText,
    likeCount: likeCount ?? this.likeCount,
    live: live ?? this.live,
  );

  @override
  bool operator ==(Object other) =>
      other is LiveRoomStats &&
      other.watchedNum == watchedNum &&
      other.watchedText == watchedText &&
      other.onlineCount == onlineCount &&
      other.onlineCountText == onlineCountText &&
      other.likeCount == likeCount &&
      other.live == live;

  @override
  int get hashCode => Object.hash(
    watchedNum,
    watchedText,
    onlineCount,
    onlineCountText,
    likeCount,
    live,
  );
}

/// Result of the low-frequency room base-info sync.
///
/// Supports both `getInfoByRoom` (`room_info` / `watched_show` /
/// `like_info_v3`) and the legacy flat `Room/get_info` shape. The legacy
/// `online` field is popularity and is intentionally ignored.
class LiveRoomInfoSnapshot {
  const LiveRoomInfoSnapshot({
    required this.roomId,
    required this.uid,
    required this.title,
    required this.coverUrl,
    required this.areaName,
    required this.parentAreaName,
    required this.areaId,
    required this.parentAreaId,
    required this.live,
    required this.watchedNum,
    required this.watchedText,
    this.onlineCount,
    this.onlineCountText = '',
    this.likeCount = 0,
  });

  final int roomId;
  final int uid;
  final String title;
  final String coverUrl;
  final String areaName;
  final String parentAreaName;
  final int areaId;
  final int parentAreaId;
  final bool live;
  final int watchedNum;
  final String watchedText;
  final int? onlineCount;
  final String onlineCountText;
  final int likeCount;

  bool get hasOnline =>
      onlineCountText.trim().isNotEmpty ||
      (onlineCount != null && onlineCount! > 0);

  LiveRoomInfoSnapshot copyWith({
    int? onlineCount,
    String? onlineCountText,
  }) => LiveRoomInfoSnapshot(
    roomId: roomId,
    uid: uid,
    title: title,
    coverUrl: coverUrl,
    areaName: areaName,
    parentAreaName: parentAreaName,
    areaId: areaId,
    parentAreaId: parentAreaId,
    live: live,
    watchedNum: watchedNum,
    watchedText: watchedText,
    onlineCount: onlineCount ?? this.onlineCount,
    onlineCountText: onlineCountText ?? this.onlineCountText,
    likeCount: likeCount,
  );

  factory LiveRoomInfoSnapshot.fromJson(Map<String, dynamic> json) {
    final rawRoomInfo = json['room_info'];
    final roomInfo = rawRoomInfo is Map
        ? Map<String, dynamic>.from(rawRoomInfo)
        : json;

    var watchedNum = 0;
    var watchedText = '';
    final watched = json['watched_show'];
    if (watched is Map) {
      watchedNum = asInt(watched['num']);
      final textSmall = watched['text_small']?.toString().trim() ?? '';
      if (textSmall.isNotEmpty && textSmall != '0') {
        watchedText = textSmall;
      } else if (watchedNum > 0) {
        watchedText = formatCount(watchedNum);
      }
    }

    var likeCount = 0;
    final likeInfo = json['like_info_v3'];
    if (likeInfo is Map) {
      likeCount = asInt(likeInfo['total_likes']);
    } else if (roomInfo['like_info_v3'] is Map) {
      likeCount = asInt((roomInfo['like_info_v3'] as Map)['total_likes']);
    }

    // Only explicit online-viewer fields are accepted here. `room_info.online`
    // (legacy popularity) must never leak into the visible online/watched
    // counters.
    var onlineText = LiveRoom._firstNonEmpty([
      json['online_count_text'],
      roomInfo['online_count_text'],
    ]);
    final rawOnlineCount =
        json['online_count'] ?? roomInfo['online_count'];
    final parsedOnline = rawOnlineCount == null
        ? 0
        : asInt(rawOnlineCount);
    final onlineCount = parsedOnline > 0 ? parsedOnline : null;
    if (onlineText.isEmpty && onlineCount != null) {
      onlineText = formatCount(onlineCount);
    }

    return LiveRoomInfoSnapshot(
      roomId: asInt(roomInfo['room_id'] ?? json['room_id'] ?? json['roomid']),
      uid: asInt(roomInfo['uid'] ?? json['uid']),
      title: stripHtml(roomInfo['title']?.toString() ?? ''),
      coverUrl: normalizeMediaUrl(
        LiveRoom._firstNonEmpty([
          roomInfo['cover'],
          roomInfo['user_cover'],
          roomInfo['keyframe'],
          json['cover'],
          json['user_cover'],
          json['keyframe'],
        ], rejectZero: true),
      ),
      areaName: stripHtml(roomInfo['area_name']?.toString() ?? ''),
      parentAreaName: stripHtml(
        roomInfo['parent_area_name']?.toString() ?? '',
      ),
      areaId: asInt(roomInfo['area_id'] ?? json['area_id']),
      parentAreaId: asInt(roomInfo['parent_area_id'] ?? json['parent_area_id']),
      live: asInt(roomInfo['live_status'] ?? json['live_status'], fallback: 1) ==
          1,
      watchedNum: watchedNum,
      watchedText: watchedText,
      onlineCount: onlineCount,
      onlineCountText: onlineText,
      likeCount: likeCount,
    );
  }
}

/// `WATCHED_CHANGE` payload.
class LiveWatchedChange {
  const LiveWatchedChange({
    required this.num,
    required this.textSmall,
    this.textLarge = '',
  });

  final int num;
  final String textSmall;
  final String textLarge;

  factory LiveWatchedChange.fromData(Map<String, dynamic> data) {
    final num = asInt(data['num']);
    final textSmall = data['text_small']?.toString().trim() ?? '';
    return LiveWatchedChange(
      num: num,
      textSmall: textSmall.isNotEmpty && textSmall != '0'
          ? textSmall
          : (num > 0 ? formatCount(num) : ''),
      textLarge: data['text_large']?.toString().trim() ?? '',
    );
  }
}

/// `ONLINE_RANK_COUNT` payload.
///
/// `online_count_text` / `online_count` are the real room viewer count (same
/// wording as the official web room viewer badge). `count_text` / `count` are
/// high-energy rank users and only serve as the last fallback when no online
/// viewer count is available.
class LiveOnlineRankCount {
  const LiveOnlineRankCount({
    this.onlineCountText = '',
    this.onlineCount,
    this.highEnergyText = '',
    this.highEnergyCount,
  });

  final String onlineCountText;
  final int? onlineCount;
  final String highEnergyText;
  final int? highEnergyCount;

  bool get hasOnline =>
      onlineCountText.isNotEmpty ||
      (onlineCount != null && onlineCount! > 0);

  bool get hasHighEnergy =>
      highEnergyText.isNotEmpty ||
      (highEnergyCount != null && highEnergyCount! > 0);

  factory LiveOnlineRankCount.fromData(Map<String, dynamic> data) {
    final onlineText = data['online_count_text']?.toString().trim() ?? '';
    final rawOnline = data['online_count'];
    final parsedOnline = rawOnline == null ? 0 : asInt(rawOnline);
    final highText = data['count_text']?.toString().trim() ?? '';
    final rawHigh = data['count'];
    final parsedHigh = rawHigh == null ? 0 : asInt(rawHigh);
    return LiveOnlineRankCount(
      onlineCountText: onlineText,
      onlineCount: parsedOnline > 0 ? parsedOnline : null,
      highEnergyText: highText,
      highEnergyCount: parsedHigh > 0 ? parsedHigh : null,
    );
  }
}

/// `ROOM_CHANGE` payload.
class LiveRoomChange {
  const LiveRoomChange({
    required this.title,
    required this.areaName,
    required this.parentAreaName,
    required this.areaId,
    required this.parentAreaId,
  });

  final String title;
  final String areaName;
  final String parentAreaName;
  final int areaId;
  final int parentAreaId;

  factory LiveRoomChange.fromData(Map<String, dynamic> data) => LiveRoomChange(
    title: stripHtml(data['title']?.toString() ?? ''),
    areaName: stripHtml(data['area_name']?.toString() ?? ''),
    parentAreaName: stripHtml(data['parent_area_name']?.toString() ?? ''),
    areaId: asInt(data['area_id']),
    parentAreaId: asInt(data['parent_area_id']),
  );
}

class LiveDanmakuSendResult {
  const LiveDanmakuSendResult({required this.rnd});

  final int rnd;
}

/// One live-room emote from `GetEmoticons`.
class LiveEmoteItem {
  const LiveEmoteItem({
    required this.id,
    required this.emoji,
    required this.descript,
    required this.emoticonUnique,
    required this.url,
    required this.width,
    required this.height,
    required this.perm,
    required this.unlockNeedGift,
    required this.unlockNeedLevel,
    required this.unlockShowText,
    required this.identity,
    required this.isDynamic,
    required this.bulgeDisplay,
    required this.inPlayerArea,
    required this.valueType,
    this.isRoomExclusive = false,
  });

  final int id;
  final String emoji;
  final String descript;
  final String emoticonUnique;
  final String url;
  final int width;
  final int height;
  final int perm;
  final int unlockNeedGift;
  final int unlockNeedLevel;
  final String unlockShowText;
  final int identity;
  final bool isDynamic;
  final int bulgeDisplay;
  final int inPlayerArea;
  final int valueType;
  final bool isRoomExclusive;

  bool get isLocked => perm == 0;

  /// Universal inline emoji tokens can be mixed with text and sent as `dm_type
  /// = 0`. Official/room stickers are standalone images sent as `dm_type = 1`.
  bool get isInlineEmoji =>
      emoticonUnique.startsWith('emoji_') ||
      (width > 0 && width <= 40 && height > 0 && height <= 40);

  bool get canSendSticker => emoticonUnique.trim().isNotEmpty;

  String get token => emoji.trim().isNotEmpty ? emoji.trim() : descript.trim();

  String get displayName {
    if (emoji.trim().isNotEmpty) return emoji.trim();
    if (descript.trim().isNotEmpty) return descript.trim();
    return '表情';
  }

  String get unlockHint {
    final custom = unlockShowText.trim();
    if (custom.isNotEmpty) return '需$custom解锁';
    if (unlockNeedLevel > 0) return '需粉丝勋章 $unlockNeedLevel 级解锁';
    if (unlockNeedGift > 0) return '需赠送礼物解锁';
    if (identity > 0 && identity != 99) return '当前账号暂未解锁该表情';
    return '该表情尚未解锁';
  }

  LiveDanmakuEmote toDanmakuEmote({String? text}) {
    final fallback = isInlineEmoji ? 24 : 160;
    return LiveDanmakuEmote(
      text: text ?? displayName,
      url: url,
      width: width > 0 ? width : fallback,
      height: height > 0 ? height : fallback,
    );
  }

  factory LiveEmoteItem.fromJson(
    Map<String, dynamic> json, {
    required bool roomExclusive,
  }) {
    final emoji = json['emoji']?.toString().trim() ?? '';
    final descript = json['descript']?.toString().trim() ?? '';
    final unique = json['emoticon_unique']?.toString().trim() ?? '';
    return LiveEmoteItem(
      id: asInt(json['emoticon_id']),
      emoji: emoji,
      descript: descript,
      emoticonUnique: unique,
      url: normalizeMediaUrl(json['url']?.toString() ?? ''),
      width: asInt(json['width']),
      height: asInt(json['height']),
      perm: asInt(json['perm'], fallback: 1),
      unlockNeedGift: asInt(json['unlock_need_gift']),
      unlockNeedLevel: asInt(json['unlock_need_level']),
      unlockShowText: json['unlock_show_text']?.toString().trim() ?? '',
      identity: asInt(json['identity']),
      isDynamic: asInt(json['is_dynamic']) == 1,
      bulgeDisplay: asInt(json['bulge_display']),
      inPlayerArea: asInt(json['in_player_area']),
      valueType: asInt(json['emoticon_value_type']),
      isRoomExclusive: roomExclusive,
    );
  }
}

class LiveEmotePackage {
  const LiveEmotePackage({
    required this.id,
    required this.name,
    required this.type,
    required this.coverUrl,
    required this.emotes,
    required this.perm,
    required this.description,
    required this.isRoomExclusive,
  });

  final int id;
  final String name;
  final int type;
  final String coverUrl;
  final List<LiveEmoteItem> emotes;
  final int perm;
  final String description;
  final bool isRoomExclusive;

  String get label {
    if (name.trim().isNotEmpty) return name.trim();
    if (description.trim().isNotEmpty) return description.trim();
    return '表情';
  }
}

class LiveEmoteCatalog {
  const LiveEmoteCatalog({
    this.packages = const [],
    this.loading = false,
    this.error,
  });

  final List<LiveEmotePackage> packages;
  final bool loading;
  final String? error;

  bool get isEmpty => packages.isEmpty;

  static LiveEmoteCatalog fromApiData(Object? rawData, int roomId) {
    final rawPackages = switch (rawData) {
      Map map when map['data'] is List => map['data'] as List,
      Map map when map['data'] is Map &&
          (map['data'] as Map)['data'] is List =>
        (map['data'] as Map)['data'] as List,
      List list => list,
      _ => const <Object?>[],
    };
    final parsed = <({LiveEmotePackage package, int order})>[];
    var order = 0;
    for (final rawPackage in rawPackages) {
      if (rawPackage is! Map) continue;
      final pkg = Map<String, dynamic>.from(rawPackage);
      final name = pkg['pkg_name']?.toString().trim() ?? '';
      final description = pkg['pkg_descript']?.toString().trim() ?? '';
      final rawEmotes = pkg['emoticons'];
      if (rawEmotes is! List) continue;
      final roomMarker = 'room_${roomId}_';
      final packageIsRoom =
          asInt(pkg['pkg_type']) == 2 ||
          name.contains('房间') ||
          name.contains('专属') ||
          name.contains('UP主') ||
          name.contains('粉丝团') ||
          name.contains('大航海');
      final emotes = <LiveEmoteItem>[];
      for (final rawEmote in rawEmotes) {
        if (rawEmote is! Map) continue;
        final itemMap = Map<String, dynamic>.from(rawEmote);
        final unique = itemMap['emoticon_unique']?.toString().trim() ?? '';
        final url = normalizeMediaUrl(itemMap['url']?.toString() ?? '');
        if (url.isEmpty) continue;
        final roomExclusive =
            packageIsRoom ||
            (roomId > 0 && unique.startsWith(roomMarker));
        final item = LiveEmoteItem.fromJson(
          itemMap,
          roomExclusive: roomExclusive,
        );
        if (item.token.isEmpty && unique.isEmpty) continue;
        emotes.add(item);
      }
      if (emotes.isEmpty) continue;
      var cover = normalizeMediaUrl(pkg['current_cover']?.toString() ?? '');
      if (cover.isEmpty) cover = emotes.first.url;
      parsed.add((
        package: LiveEmotePackage(
          id: asInt(pkg['pkg_id']),
          name: name,
          type: asInt(pkg['pkg_type']),
          coverUrl: cover,
          emotes: emotes,
          perm: asInt(pkg['pkg_perm'], fallback: 1),
          description: description,
          isRoomExclusive: packageIsRoom || emotes.any((e) => e.isRoomExclusive),
        ),
        order: order++,
      ));
    }
    int priority(LiveEmotePackage package) {
      if (package.name.contains('通用') || package.id == 1) return 0;
      if (package.isRoomExclusive) return 1;
      return 2;
    }

    parsed.sort((a, b) {
      final priorityCompare = priority(
        a.package,
      ).compareTo(priority(b.package));
      if (priorityCompare != 0) return priorityCompare;
      return a.order.compareTo(b.order);
    });
    return LiveEmoteCatalog(
      packages: [for (final entry in parsed) entry.package],
    );
  }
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
    this.emotes = const <String, LiveDanmakuEmote>{},
    this.primaryEmote,
    this.stickerEmote,
    this.emoticonUnique = '',
    this.sentFromMe = false,
    this.rnd,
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

  /// Inline emotes keyed by their text token (for example `[捂脸]`).
  final Map<String, LiveDanmakuEmote> emotes;

  /// Whole-danmaku emote from `info[0][13]`, shown instead of plain text when
  /// the message carries no matching inline emote token.
  final LiveDanmakuEmote? primaryEmote;

  /// Standalone sticker attached by local optimistic echo (or enriched from
  /// the emote pool). Takes precedence over [primaryEmote] in chat rendering.
  final LiveDanmakuEmote? stickerEmote;

  /// `emoticon_unique` carried by the WebSocket echo or local send.
  final String emoticonUnique;

  /// `info[0][15].extra.send_from_me`.
  final bool sentFromMe;

  /// Echo token used to correlate a local send with its WebSocket return.
  final String? rnd;

  LiveDanmakuMessage copyWith({
    String? text,
    String? userName,
    int? color,
    int? uid,
    bool? isRoomAdmin,
    int? guardLevel,
    String? fanName,
    int? fanLevel,
    int? medalColor,
    Map<String, LiveDanmakuEmote>? emotes,
    LiveDanmakuEmote? primaryEmote,
    LiveDanmakuEmote? stickerEmote,
    String? emoticonUnique,
    bool? sentFromMe,
    String? rnd,
  }) => LiveDanmakuMessage(
    text: text ?? this.text,
    userName: userName ?? this.userName,
    color: color ?? this.color,
    uid: uid ?? this.uid,
    isRoomAdmin: isRoomAdmin ?? this.isRoomAdmin,
    guardLevel: guardLevel ?? this.guardLevel,
    fanName: fanName ?? this.fanName,
    fanLevel: fanLevel ?? this.fanLevel,
    medalColor: medalColor ?? this.medalColor,
    emotes: emotes ?? this.emotes,
    primaryEmote: primaryEmote ?? this.primaryEmote,
    stickerEmote: stickerEmote ?? this.stickerEmote,
    emoticonUnique: emoticonUnique ?? this.emoticonUnique,
    sentFromMe: sentFromMe ?? this.sentFromMe,
    rnd: rnd ?? this.rnd,
  );
}
