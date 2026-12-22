import 'bili_subtitle.dart';
import 'interactive_video.dart';

/// Aggregated payload parsed from a single `/x/player/wbi/v2` call so the
/// player never issues duplicate requests for interaction, subtitles, and
/// anti-blocking danmaku masks.
class PlayerV2Meta {
  const PlayerV2Meta({
    this.interaction,
    this.subtitles = const [],
    this.dmMask,
    this.loginRequiredForAiSubtitle = false,
  });

  final InteractivePlayerMeta? interaction;
  final List<BiliSubtitleTrack> subtitles;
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
      dmMask: BiliDanmakuMaskMeta.tryParse(json['dm_mask']),
      loginRequiredForAiSubtitle: json['need_login_subtitle'] == true,
    );
  }
}
