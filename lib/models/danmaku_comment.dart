import 'dart:ui' show Color;

enum DanmakuCommentMode { scroll, top, bottom }

class DanmakuLikeInfo {
  const DanmakuLikeInfo({required this.likes, required this.liked});

  final int likes;
  final bool liked;
}

class CloudDanmakuFilterRule {
  const CloudDanmakuFilterRule({
    required this.id,
    required this.type,
    required this.value,
  });

  final String id;
  final int type;
  final String value;
}

class DanmakuComment {
  const DanmakuComment({
    required this.time,
    required this.mode,
    required this.fontSize,
    required this.color,
    required this.text,
    this.sentAt,
    this.uidHash = '',
    this.dmid = '',
    this.likes,
    this.liked = false,
  });

  final Duration time;
  final DanmakuCommentMode mode;
  final double fontSize;
  final Color color;
  final String text;
  final DateTime? sentAt;
  final String uidHash;
  final String dmid;
  final int? likes;
  final bool liked;

  DanmakuComment copyWith({
    Duration? time,
    DanmakuCommentMode? mode,
    double? fontSize,
    Color? color,
    String? text,
    DateTime? sentAt,
    String? uidHash,
    String? dmid,
    int? likes,
    bool? liked,
  }) => DanmakuComment(
    time: time ?? this.time,
    mode: mode ?? this.mode,
    fontSize: fontSize ?? this.fontSize,
    color: color ?? this.color,
    text: text ?? this.text,
    sentAt: sentAt ?? this.sentAt,
    uidHash: uidHash ?? this.uidHash,
    dmid: dmid ?? this.dmid,
    likes: likes ?? this.likes,
    liked: liked ?? this.liked,
  );
}
