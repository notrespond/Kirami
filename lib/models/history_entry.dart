import '../core/content/content_text.dart';

class HistoryEntry {
  const HistoryEntry({
    required this.bvid,
    required this.aid,
    required this.title,
    required this.coverUrl,
    required this.ownerName,
    this.ownerMid = 0,
    this.kind = 'video',
    this.seasonId = 0,
    this.epId = 0,
    this.cid = 0,
    this.partTitle = '',
    required this.duration,
    required this.position,
    required this.qualityLabel,
    required this.updatedAt,
    required this.completed,
  });

  final String bvid;
  final int aid;
  final String kind;
  final int seasonId;
  final int epId;
  final int cid;
  final String partTitle;
  final String title;
  final String coverUrl;
  final String ownerName;
  final int ownerMid;
  final Duration duration;
  final Duration position;
  final String qualityLabel;
  final DateTime updatedAt;
  final bool completed;

  /// Canonical deduplication key across UGC videos and PGC seasons.
  String get historyKey =>
      kind == 'pgc' && seasonId > 0 ? 'pgc:$seasonId' : bvid;

  double get progress {
    final total = duration.inMilliseconds;
    if (total <= 0) return 0;
    return (position.inMilliseconds / total).clamp(0.0, 1.0);
  }

  HistoryEntry copyWith({
    int? cid,
    String? partTitle,
    int? epId,
    Duration? position,
    Duration? duration,
    String? qualityLabel,
    DateTime? updatedAt,
    bool? completed,
  }) => HistoryEntry(
    bvid: bvid,
    aid: aid,
    title: title,
    coverUrl: coverUrl,
    ownerName: ownerName,
    ownerMid: ownerMid,
    kind: kind,
    seasonId: seasonId,
    epId: epId ?? this.epId,
    cid: cid ?? this.cid,
    partTitle: partTitle ?? this.partTitle,
    duration: duration ?? this.duration,
    position: position ?? this.position,
    qualityLabel: qualityLabel ?? this.qualityLabel,
    updatedAt: updatedAt ?? this.updatedAt,
    completed: completed ?? this.completed,
  );

  Map<String, Object?> toJson() => {
    'bvid': bvid,
    'aid': aid,
    'title': title,
    'coverUrl': coverUrl,
    'ownerName': ownerName,
    'ownerMid': ownerMid,
    'kind': kind,
    'seasonId': seasonId,
    'epId': epId,
    if (cid > 0) 'cid': cid,
    if (partTitle.isNotEmpty) 'partTitle': partTitle,
    'duration': duration.inSeconds,
    'position': position.inSeconds,
    'quality': qualityLabel,
    'updatedAt': updatedAt.millisecondsSinceEpoch,
    'completed': completed,
  };

  factory HistoryEntry.fromJson(Map<String, dynamic> json) => HistoryEntry(
    bvid: json['bvid']?.toString() ?? '',
    aid: _int(json['aid']),
    title: json['title']?.toString() ?? '',
    coverUrl: json['coverUrl']?.toString() ?? '',
    ownerName: json['ownerName']?.toString() ?? '',
    ownerMid: _int(json['ownerMid']),
    kind: json['kind']?.toString() ?? 'video',
    seasonId: _int(json['seasonId']),
    epId: _int(json['epId']),
    cid: _int(json['cid']),
    partTitle: json['partTitle']?.toString() ?? '',
    duration: Duration(seconds: _int(json['duration'])),
    position: Duration(seconds: _int(json['position'])),
    qualityLabel: json['quality']?.toString() ?? '',
    updatedAt: DateTime.fromMillisecondsSinceEpoch(_int(json['updatedAt'])),
    completed: json['completed'] == true,
  );

  /// Parses one item from Bilibili `/x/web-interface/history/cursor`.
  ///
  /// Only playable UGC (`archive`) and PGC (`pgc`) entries are returned; live,
  /// article, and unrecognized entries return `null`.
  static HistoryEntry? fromCloudJson(Map<String, dynamic> json) {
    final rawHistory = json['history'];
    if (rawHistory is! Map) return null;
    final history = Map<String, dynamic>.from(rawHistory);
    final business = history['business']?.toString() ?? '';
    if (business != 'archive' && business != 'pgc') return null;

    final title = json['title']?.toString().trim() ?? '';
    if (title.isEmpty) return null;

    final uri = json['uri']?.toString() ?? '';
    final isPgc = business == 'pgc';
    final bvid = history['bvid']?.toString().trim() ?? '';
    final oid = _int(history['oid']);
    final cid = _int(history['cid']);
    final epId = isPgc
        ? (_int(history['epid']) > 0 ? _int(history['epid']) : _matchId(uri, _epPattern))
        : 0;
    final seasonId = isPgc
        ? (oid > 0 ? oid : _matchId(uri, _seasonPattern))
        : 0;
    final aid = isPgc ? 0 : oid;

    if (!isPgc && bvid.isEmpty) return null;
    if (isPgc && seasonId <= 0) return null;

    final cover = _pickCover(json);
    final durationSec = _int(json['duration']);
    final duration = Duration(seconds: durationSec < 0 ? 0 : durationSec);
    final rawProgress = _int(json['progress']);
    final completed =
        rawProgress == -1 || (durationSec > 0 && rawProgress >= durationSec);
    final positionSec = completed
        ? durationSec
        : (rawProgress > 0 ? rawProgress : 0);
    final viewAt = _int(json['view_at']);
    final updatedAt = viewAt > 0
        ? DateTime.fromMillisecondsSinceEpoch(viewAt * 1000)
        : DateTime.now();

    final badge = json['badge']?.toString().trim() ?? '';
    final tagName = json['tag_name']?.toString().trim() ?? '';
    final showTitle = json['show_title']?.toString().trim() ?? '';
    final part = history['part']?.toString().trim() ?? '';
    final partTitle = showTitle.isNotEmpty ? showTitle : part;
    final qualityLabel = badge.isNotEmpty
        ? badge
        : tagName.isNotEmpty
        ? tagName
        : (isPgc ? '番剧' : '');

    return HistoryEntry(
      bvid: bvid,
      aid: aid,
      title: title,
      coverUrl: cover,
      ownerName: json['author_name']?.toString().trim() ?? '',
      ownerMid: _int(json['author_mid']),
      kind: isPgc ? 'pgc' : 'video',
      seasonId: seasonId,
      epId: epId,
      cid: cid,
      partTitle: partTitle,
      duration: duration,
      position: Duration(seconds: positionSec < 0 ? 0 : positionSec),
      qualityLabel: qualityLabel,
      updatedAt: updatedAt,
      completed: completed,
    );
  }
}

final _epPattern = RegExp(r'/ep(\d+)');
final _seasonPattern = RegExp(r'/ss(\d+)');

int _matchId(String uri, RegExp pattern) {
  final match = pattern.firstMatch(uri);
  return match == null ? 0 : int.tryParse(match.group(1) ?? '') ?? 0;
}

String _pickCover(Map<String, dynamic> json) {
  final cover = normalizeMediaUrl(json['cover']?.toString() ?? '');
  if (cover.isNotEmpty) return cover;
  final covers = json['covers'];
  if (covers is List) {
    for (final entry in covers) {
      final normalized = normalizeMediaUrl(entry?.toString() ?? '');
      if (normalized.isNotEmpty) return normalized;
    }
  }
  return '';
}

class CloudHistoryCursor {
  const CloudHistoryCursor({
    required this.max,
    required this.viewAt,
    required this.business,
    required this.ps,
  });

  final int max;
  final int viewAt;
  final String business;
  final int ps;

  bool get hasMore => viewAt > 0 && ps > 0;

  factory CloudHistoryCursor.fromJson(Map<String, dynamic> json) =>
      CloudHistoryCursor(
        max: _int(json['max']),
        viewAt: _int(json['view_at']),
        business: json['business']?.toString() ?? '',
        ps: _int(json['ps']),
      );
}

class CloudHistoryPage {
  const CloudHistoryPage({
    required this.items,
    required this.cursor,
    required this.hasMore,
  });

  final List<HistoryEntry> items;
  final CloudHistoryCursor cursor;
  final bool hasMore;
}

int _int(Object? value) => switch (value) {
  int v => v,
  num v => v.toInt(),
  String v => int.tryParse(v) ?? 0,
  _ => 0,
};
