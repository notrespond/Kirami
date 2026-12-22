class BiliSubtitleTrack {
  const BiliSubtitleTrack({
    required this.id,
    required this.lan,
    required this.lanDoc,
    required this.subtitleUrl,
    this.isAi = false,
    this.aiStatus = 0,
  });

  final int id;
  final String lan;
  final String lanDoc;
  final String subtitleUrl;
  final bool isAi;
  final int aiStatus;

  String get displayLabel {
    final base = lanDoc.trim().isNotEmpty ? lanDoc.trim() : lan;
    if (isAi && !base.toUpperCase().contains('AI')) {
      return '$base (AI)';
    }
    return base;
  }

  static BiliSubtitleTrack? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final url = normalizeBiliHttpsUrl(raw['subtitle_url']?.toString() ?? '');
    if (url.isEmpty) return null;
    final lan = raw['lan']?.toString().trim() ?? '';
    final aiType = _asInt(raw['ai_type']);
    final type = _asInt(raw['type']);
    final isAi = aiType > 0 || type == 1 || lan.startsWith('ai-');
    return BiliSubtitleTrack(
      id: _asInt(raw['id']),
      lan: lan,
      lanDoc: raw['lan_doc']?.toString().trim() ?? lan,
      subtitleUrl: url,
      isAi: isAi,
      aiStatus: _asInt(raw['ai_status']),
    );
  }
}

class BiliSubtitleCue {
  const BiliSubtitleCue({
    required this.from,
    required this.to,
    required this.content,
    this.location = 2,
  });

  final Duration from;
  final Duration to;
  final String content;
  final int location;

  /// Parses Bilibili BCC subtitle JSON (`{ "body": [ { from, to, content, location } ] }`).
  static List<BiliSubtitleCue> parseBccJson(Map<String, dynamic> json) {
    final body = json['body'];
    if (body is! List) return const [];
    final cues = <BiliSubtitleCue>[];
    for (final entry in body) {
      if (entry is! Map) continue;
      final content = entry['content']?.toString().trim() ?? '';
      if (content.isEmpty) continue;
      final fromSec = _asDouble(entry['from']);
      final toSec = _asDouble(entry['to']);
      if (fromSec == null || toSec == null || toSec < fromSec) continue;
      cues.add(
        BiliSubtitleCue(
          from: Duration(milliseconds: (fromSec * 1000).round()),
          to: Duration(milliseconds: (toSec * 1000).round()),
          content: content,
          location: _asInt(entry['location'], fallback: 2),
        ),
      );
    }
    var sorted = true;
    for (var i = 1; i < cues.length; i++) {
      if (cues[i].from < cues[i - 1].from) {
        sorted = false;
        break;
      }
    }
    if (!sorted) {
      cues.sort((a, b) => a.from.compareTo(b.from));
    }
    return cues;
  }
}

class BiliDanmakuMaskMeta {
  const BiliDanmakuMaskMeta({
    required this.cid,
    required this.plat,
    required this.fps,
    required this.time,
    required this.maskUrl,
  });

  final int cid;
  final int plat;
  final int fps;
  final int time;
  final String maskUrl;

  static BiliDanmakuMaskMeta? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final url = normalizeBiliHttpsUrl(raw['mask_url']?.toString() ?? '');
    if (url.isEmpty) return null;
    return BiliDanmakuMaskMeta(
      cid: _asInt(raw['cid']),
      plat: _asInt(raw['plat']),
      fps: _asInt(raw['fps'], fallback: 30),
      time: _asInt(raw['time']),
      maskUrl: url,
    );
  }
}

String normalizeBiliHttpsUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  if (trimmed.startsWith('//')) return 'https:$trimmed';
  if (trimmed.startsWith('http://')) {
    return 'https://${trimmed.substring(7)}';
  }
  return trimmed;
}

int _asInt(Object? value, {int fallback = 0}) => switch (value) {
  int v => v,
  num v => v.toInt(),
  String v => int.tryParse(v) ?? fallback,
  _ => fallback,
};

double? _asDouble(Object? value) => switch (value) {
  num v when v.isFinite => v.toDouble(),
  String v => double.tryParse(v),
  _ => null,
};
