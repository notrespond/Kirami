import '../core/content/content_text.dart';

class WatchLaterItem {
  const WatchLaterItem({
    required this.aid,
    required this.bvid,
    required this.title,
    required this.coverUrl,
    required this.ownerName,
    required this.duration,
    required this.progress,
    required this.viewCount,
  });

  final int aid;
  final String bvid;
  final String title;
  final String coverUrl;
  final String ownerName;
  final Duration duration;
  final Duration progress;
  final int viewCount;

  bool get isPlayable => bvid.isNotEmpty;

  factory WatchLaterItem.fromJson(Map<String, dynamic> json) {
    final owner = json['owner'];
    final stat = json['stat'];
    final duration = asInt(json['duration']);
    final progress = asInt(json['progress']);
    return WatchLaterItem(
      aid: asInt(json['aid']),
      bvid: json['bvid']?.toString() ?? '',
      title: stripHtml(json['title']?.toString() ?? ''),
      coverUrl: normalizeMediaUrl(json['pic']?.toString() ?? ''),
      ownerName: owner is Map ? stripHtml(owner['name']?.toString() ?? '') : '',
      duration: Duration(seconds: duration),
      progress: Duration(seconds: progress.clamp(0, duration).toInt()),
      viewCount: stat is Map ? asInt(stat['view']) : 0,
    );
  }
}
