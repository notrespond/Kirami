import 'video_summary.dart';

/// Lightweight metadata handed to the player route so the first frame can show
/// the title and uploader before `/x/web-interface/view` returns.
class PlayerRoutePreview {
  const PlayerRoutePreview({
    required this.bvid,
    this.aid = 0,
    this.cid = 0,
    this.title = '',
    this.upName = '',
    this.upAvatar = '',
    this.upMid = 0,
  });

  final String bvid;
  final int aid;
  final int cid;
  final String title;
  final String upName;
  final String upAvatar;
  final int upMid;

  bool get hasHeader => title.isNotEmpty || upName.isNotEmpty;

  factory PlayerRoutePreview.fromSummary(VideoSummary video, {int? cid}) {
    return PlayerRoutePreview(
      bvid: video.bvid,
      aid: video.aid,
      cid: cid ?? video.cid,
      title: video.title,
      upName: video.ownerName,
      upAvatar: video.ownerAvatarUrl ?? '',
      upMid: video.ownerMid,
    );
  }
}
