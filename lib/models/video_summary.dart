import '../core/content/content_text.dart';

class VideoSummary {
  const VideoSummary({
    required this.bvid,
    required this.title,
    required this.coverUrl,
    required this.ownerName,
    required this.durationText,
    required this.viewCount,
    required this.danmakuCount,
    this.aid = 0,
    this.cid = 0,
    this.ownerMid = 0,
    this.tid,
    this.typeName,
    this.ownerAvatarUrl,
    this.publishedAt,
    this.titleHtml = '',
    this.ownerNameHtml = '',
  });

  final String bvid;
  final String title;
  final String coverUrl;
  final String ownerName;
  final String durationText;
  final int viewCount;
  final int danmakuCount;
  final int aid;
  final int cid;
  final int ownerMid;
  final int? tid;
  final String? typeName;
  final String? ownerAvatarUrl;
  final DateTime? publishedAt;
  final String titleHtml;
  final String ownerNameHtml;

  bool get isPlayable => bvid.isNotEmpty;

  VideoSummary copyWith({
    String? ownerAvatarUrl,
    String? ownerName,
    int? ownerMid,
  }) => VideoSummary(
    bvid: bvid,
    title: title,
    coverUrl: coverUrl,
    ownerName: ownerName ?? this.ownerName,
    durationText: durationText,
    viewCount: viewCount,
    danmakuCount: danmakuCount,
    aid: aid,
    cid: cid,
    ownerMid: ownerMid ?? this.ownerMid,
    tid: tid,
    typeName: typeName,
    ownerAvatarUrl: ownerAvatarUrl ?? this.ownerAvatarUrl,
    publishedAt: publishedAt,
    titleHtml: titleHtml,
    ownerNameHtml: ownerNameHtml,
  );

  factory VideoSummary.fromFeed(Map<String, dynamic> json) {
    final stat = json['stat'];
    final rawTitle = json['title']?.toString() ?? '';
    final rawOwner = _ownerName(json);
    final bvid = json['bvid']?.toString() ?? '';
    final explicitAid = asInt(json['aid']);
    return VideoSummary(
      bvid: bvid,
      title: stripHtml(rawTitle),
      titleHtml: rawTitle,
      ownerNameHtml: rawOwner,
      coverUrl: normalizeMediaUrl(
        (json['pic'] ?? json['cover'])?.toString() ?? '',
      ),
      ownerName: _ownerName(json),
      durationText: _durationText(json['duration']),
      viewCount: stat is Map ? asInt(stat['view']) : asInt(json['play']),
      danmakuCount: stat is Map
          ? asInt(stat['danmaku'])
          : asInt(json['video_review'] ?? json['danmaku']),
      // Recommendation cards put the numeric aid in `id`; live/OGV entries do
      // not carry a BV id, so only fall back for playable video items.
      aid: explicitAid > 0
          ? explicitAid
          : (bvid.isNotEmpty ? asInt(json['id']) : 0),
      cid: asInt(json['cid']),
      ownerMid: _ownerMid(json),
      tid: json['tid'] is int ? json['tid'] as int : null,
      typeName: json['tname']?.toString(),
      ownerAvatarUrl: _ownerFace(json),
      publishedAt: _publishedAt(json),
    );
  }

  factory VideoSummary.fromSearch(Map<String, dynamic> json) {
    final rawTitle = json['title']?.toString() ?? '';
    final rawOwner = _ownerName(json);
    return VideoSummary(
      bvid: json['bvid']?.toString() ?? '',
      title: stripHtml(rawTitle),
      titleHtml: rawTitle,
      ownerNameHtml: rawOwner,
      coverUrl: normalizeMediaUrl(
        (json['pic'] ?? json['cover'])?.toString() ?? '',
      ),
      ownerName: _ownerName(json),
      durationText: _durationText(json['duration'] ?? json['length']),
      viewCount: asInt(json['play']),
      danmakuCount: asInt(json['video_review'] ?? json['danmaku']),
      aid: asInt(json['aid']),
      cid: asInt(json['cid']),
      ownerMid: _ownerMid(json),
      tid: json['typeid'] is int ? json['typeid'] as int : null,
      typeName: json['typename']?.toString(),
      ownerAvatarUrl: _ownerFace(json),
      publishedAt: _publishedAt(json),
    );
  }

  factory VideoSummary.fromRegionRanking(Map<String, dynamic> json) {
    final rawTitle = json['title']?.toString() ?? '';
    final rawOwner = _ownerName(json);
    return VideoSummary(
      bvid: json['bvid']?.toString() ?? '',
      title: stripHtml(rawTitle),
      titleHtml: rawTitle,
      ownerNameHtml: rawOwner,
      coverUrl: normalizeMediaUrl(json['pic']?.toString() ?? ''),
      ownerName: _ownerName(json),
      durationText: _durationText(json['duration']),
      viewCount: asInt(json['play']),
      danmakuCount: asInt(json['video_review'] ?? json['danmaku']),
      aid: asInt(json['aid']),
      cid: asInt(json['cid']),
      ownerMid: _ownerMid(json),
      typeName: json['typename']?.toString(),
      ownerAvatarUrl: _ownerFace(json),
      publishedAt: _publishedAt(json),
    );
  }
}

/// UP identity fields differ across Bilibili endpoints: `owner` is the modern
/// shape, while search/newlist/ranking payloads also expose `upic`, `author`,
/// `face` and `author_face`. Read them in priority order and normalise.
String _ownerFace(Map<String, dynamic> json) {
  final owner = json['owner'];
  final raw =
      (owner is Map ? owner['face'] : null) ??
      json['upic'] ??
      json['face'] ??
      json['author_face'] ??
      '';
  final value = raw.toString().trim();
  return value.isEmpty ? '' : normalizeMediaUrl(value);
}

String _ownerName(Map<String, dynamic> json) {
  final owner = json['owner'];
  final raw =
      (owner is Map ? owner['name'] : null) ??
      json['author'] ??
      json['uname'] ??
      json['owner_name'] ??
      '';
  return stripHtml(raw.toString());
}

int _ownerMid(Map<String, dynamic> json) {
  final owner = json['owner'];
  if (owner is Map) {
    final mid = asInt(owner['mid']);
    if (mid > 0) return mid;
  }
  return asInt(json['mid'] ?? json['uid'] ?? json['author_mid']);
}

String _durationText(Object? value) {
  if (value is num) return formatSeconds(value.toInt());
  return value?.toString().trim() ?? '';
}

DateTime? _publishedAt(Map<String, dynamic> json) {
  final timestamp = asInt(json['pubdate'] ?? json['ctime'] ?? json['created']);
  if (timestamp > 0) {
    return DateTime.fromMillisecondsSinceEpoch(timestamp * 1000);
  }
  return DateTime.tryParse(json['create']?.toString() ?? '');
}
