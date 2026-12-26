import 'bili_subtitle.dart';
import 'interactive_video.dart';

/// A single UP-defined chapter segment from `/x/player/wbi/v2` `view_points`.
class VideoChapter {
  const VideoChapter({
    required this.from,
    required this.to,
    required this.title,
  });

  final Duration from;
  final Duration to;
  final String title;

  static int? _parseSeconds(Object? raw) {
    if (raw is int) return raw;
    if (raw is num && raw.isFinite) return raw.round();
    if (raw is String) return int.tryParse(raw.trim());
    return null;
  }

  static VideoChapter? tryParse(Object? raw) {
    if (raw is! Map) return null;
    // Live `/x/player/wbi/v2` marks creator timeline chapters as type == 2.
    final type = _parseSeconds(raw['type']);
    if (type != 2) return null;
    final fromSec = _parseSeconds(raw['from']);
    final toSec = _parseSeconds(raw['to']);
    final title = raw['content']?.toString().trim() ?? '';
    if (fromSec == null || toSec == null || title.isEmpty) return null;
    if (fromSec < 0 || toSec <= fromSec) return null;
    return VideoChapter(
      from: Duration(seconds: fromSec),
      to: Duration(seconds: toSec),
      title: title,
    );
  }

  static List<VideoChapter> parseList(Object? raw) {
    if (raw is! List || raw.length < 2) return const [];
    final parsed = <VideoChapter>[];
    for (final item in raw) {
      final chapter = tryParse(item);
      if (chapter != null) parsed.add(chapter);
    }
    if (parsed.length < 2) return const [];
    parsed.sort((a, b) {
      final byFrom = a.from.compareTo(b.from);
      return byFrom != 0 ? byFrom : a.to.compareTo(b.to);
    });
    return List.unmodifiable(parsed);
  }
}

/// Aggregated payload parsed from a single `/x/player/wbi/v2` call so the
/// player never issues duplicate requests for interaction, subtitles,
/// chapters, and anti-blocking danmaku masks.
class PlayerV2Meta {
  const PlayerV2Meta({
    this.interaction,
    this.subtitles = const [],
    this.chapters = const [],
    this.dmMask,
    this.loginRequiredForAiSubtitle = false,
  });

  final InteractivePlayerMeta? interaction;
  final List<BiliSubtitleTrack> subtitles;
  final List<VideoChapter> chapters;
  final BiliDanmakuMaskMeta? dmMask;
  final bool loginRequiredForAiSubtitle;

  factory PlayerV2Meta.fromJson(Map<String, dynamic> json) {
    final interactionRaw = json['interaction'];
    final interaction = interactionRaw is Map
        ? InteractivePlayerMeta.fromJson(json)
        : null;

    final tracks = <BiliSubtitleTrack>[];
    final subtitleRaw = json['subtitle'];
    if (subtitleRaw is Map) {
      final list = subtitleRaw['subtitles'];
      if (list is List) {
        for (final item in list) {
          final parsed = BiliSubtitleTrack.tryParse(item);
          if (parsed != null) tracks.add(parsed);
        }
      }
    }

    return PlayerV2Meta(
      interaction: interaction,
      subtitles: List.unmodifiable(tracks),
      chapters: VideoChapter.parseList(json['view_points']),
      dmMask: BiliDanmakuMaskMeta.tryParse(json['dm_mask']),
      loginRequiredForAiSubtitle: json['need_login_subtitle'] == true,
    );
  }
}
