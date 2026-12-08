import '../core/content/content_text.dart';

class VideoPageEntry {
  const VideoPageEntry({
    required this.cid,
    required this.page,
    required this.part,
    required this.duration,
  });

  final int cid;
  final int page;
  final String part;
  final Duration duration;

  factory VideoPageEntry.fromJson(Map<String, dynamic> json) => VideoPageEntry(
    cid: _int(json['cid']),
    page: _int(json['page'], fallback: 1),
    part: json['part']?.toString() ?? '',
    duration: Duration(seconds: _int(json['duration'])),
  );
}

class VideoDetail {
  const VideoDetail({
    required this.aid,
    required this.bvid,
    required this.title,
    required this.tid,
    required this.cid,
    required this.duration,
    required this.pic,
    required this.ownerName,
    required this.ownerFace,
    required this.description,
    required this.viewCount,
    required this.danmakuCount,
    required this.pages,
    this.likeCount = 0,
    this.coinCount = 0,
    this.favoriteCount = 0,
    this.shareCount = 0,
    this.replyCount = 0,
    this.ownerMid = 0,
    this.publishedAt,
    this.categoryName = '',
    this.tags = const [],
    this.isInteractive = false,
    this.steinGuideCid = 0,
  });

  final int aid;
  final String bvid;
  final String title;
  final int tid;
  final int cid;
  final Duration duration;
  final String pic;
  final String ownerName;
  final String ownerFace;
  final String description;
  final int viewCount;
  final int danmakuCount;
  final List<VideoPageEntry> pages;
  final int likeCount;
  final int coinCount;
  final int favoriteCount;
  final int shareCount;
  final int replyCount;
  final int ownerMid;
  final DateTime? publishedAt;
  final String categoryName;
  final List<String> tags;
  final bool isInteractive;
  final int steinGuideCid;

  factory VideoDetail.fromJson(Map<String, dynamic> json) {
    final pages = <VideoPageEntry>[];
    final rawPages = json['pages'];
    if (rawPages is List) {
      for (final page in rawPages) {
        if (page is Map<String, dynamic>) {
          pages.add(VideoPageEntry.fromJson(page));
        }
      }
    }
    final owner = json['owner'];
    final stat = json['stat'];
    final rights = json['rights'];
    final isInteractive = rights is Map && _int(rights['is_stein_gate']) == 1;
    final steinGuideCid = _int(json['stein_guide_cid']);
    final cid = _int(
      json['cid'],
      fallback: pages.isEmpty ? steinGuideCid : pages.first.cid,
    );
    if (cid <= 0) throw const FormatException('视频缺少 cid');
    final pubdate = _int(json['pubdate']);
    var desc = json['desc']?.toString() ?? '';
    if (desc.trim().isEmpty || desc.trim() == '-') {
      final rawDescV2 = json['desc_v2'];
      if (rawDescV2 is List) {
        final buf = StringBuffer();
        for (final chunk in rawDescV2) {
          if (chunk is Map) {
            final text = chunk['raw_text']?.toString() ?? '';
            if (text.isNotEmpty) buf.write(text);
          }
        }
        final joined = buf.toString();
        if (joined.trim().isNotEmpty) desc = joined;
      }
    }
    final dynamicText = json['dynamic']?.toString() ?? '';
    final categoryName = json['tname']?.toString() ?? '';
    final tags = <String>[
      if (categoryName.trim().isNotEmpty) categoryName.trim(),
      for (final tag in extractTopicTags(desc, limit: 12)) tag,
      for (final tag in extractTopicTags(dynamicText, limit: 12)) tag,
    ];
    final dedupTags = <String>[];
    for (final tag in tags) {
      if (!dedupTags.contains(tag)) dedupTags.add(tag);
    }
    return VideoDetail(
      aid: _int(json['aid']),
      bvid: json['bvid']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      tid: _int(json['tid']),
      cid: cid,
      duration: Duration(seconds: _int(json['duration'])),
      pic: normalizeMediaUrl(json['pic']?.toString() ?? ''),
      ownerName: owner is Map ? owner['name']?.toString() ?? '' : '',
      ownerFace: owner is Map
          ? normalizeMediaUrl(owner['face']?.toString() ?? '')
          : '',
      description: desc,
      viewCount: stat is Map ? _int(stat['view']) : 0,
      danmakuCount: stat is Map ? _int(stat['danmaku']) : 0,
      pages: pages,
      likeCount: stat is Map ? _int(stat['like']) : 0,
      coinCount: stat is Map ? _int(stat['coin']) : 0,
      favoriteCount: stat is Map ? _int(stat['favorite']) : 0,
      shareCount: stat is Map ? _int(stat['share']) : 0,
      replyCount: stat is Map ? _int(stat['reply']) : 0,
      ownerMid: owner is Map ? _int(owner['mid']) : 0,
      publishedAt: pubdate > 0
          ? DateTime.fromMillisecondsSinceEpoch(pubdate * 1000)
          : null,
      categoryName: categoryName,
      tags: List.unmodifiable(dedupTags),
      isInteractive: isInteractive,
      steinGuideCid: steinGuideCid,
    );
  }
}

int _int(Object? value, {int fallback = 0}) => switch (value) {
  int v => v,
  num v => v.toInt(),
  String v => int.tryParse(v) ?? fallback,
  _ => fallback,
};
