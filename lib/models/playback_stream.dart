class QualityOption {
  const QualityOption({
    required this.qn,
    required this.label,
    this.superscript = '',
    this.codecsInfo = '',
  });

  final int qn;
  final String label;
  final String superscript;
  final String codecsInfo;
}

class DashVideoStream {
  const DashVideoStream({
    required this.id,
    required this.baseUrl,
    required this.backupUrls,
    required this.bandwidth,
    required this.width,
    required this.height,
    required this.frameRate,
    required this.codecs,
  });

  final int id;
  final String baseUrl;
  final List<String> backupUrls;
  final int bandwidth;
  final int width;
  final int height;
  final String frameRate;
  final String codecs;

  /// Returns the mirror with the best startup characteristics available in
  /// [baseUrl] and [backupUrls]. PCDN hosts are kept as a last resort.
  String get preferredUrl => pickPreferredCdnUrl([baseUrl, ...backupUrls]);

  factory DashVideoStream.fromJson(Map<String, dynamic> json) =>
      DashVideoStream(
        id: _int(json['id']),
        baseUrl: _url(json),
        backupUrls: _urls(json),
        bandwidth: _int(json['bandwidth']),
        width: _int(json['width']),
        height: _int(json['height']),
        frameRate: json['frameRate']?.toString() ?? '',
        codecs: json['codecs']?.toString() ?? '',
      );
}

class DashAudioStream {
  const DashAudioStream({
    required this.id,
    required this.baseUrl,
    required this.backupUrls,
    required this.bandwidth,
    required this.codecs,
  });

  final int id;
  final String baseUrl;
  final List<String> backupUrls;
  final int bandwidth;
  final String codecs;

  String get preferredUrl => pickPreferredCdnUrl([baseUrl, ...backupUrls]);

  factory DashAudioStream.fromJson(Map<String, dynamic> json) =>
      DashAudioStream(
        id: _int(json['id']),
        baseUrl: _url(json),
        backupUrls: _urls(json),
        bandwidth: _int(json['bandwidth']),
        codecs: json['codecs']?.toString() ?? '',
      );
}

class PlaybackVolumeInfo {
  const PlaybackVolumeInfo({
    required this.measuredI,
    this.measuredLra = double.nan,
    this.measuredTp = double.nan,
    this.measuredThreshold = double.nan,
    this.targetOffset = 0.0,
    this.targetI = -14.0,
    this.targetTp = -1.0,
  });

  final double measuredI;
  final double measuredLra;
  final double measuredTp;
  final double measuredThreshold;
  final double targetOffset;
  final double targetI;
  final double targetTp;

  /// True when the server provided a plausible integrated loudness measurement.
  bool get isValid => measuredI.isFinite && measuredI < 0 && measuredI > -70;

  static PlaybackVolumeInfo? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final measuredI = _nullableDouble(raw['measured_i']);
    if (measuredI == null) return null;
    final info = PlaybackVolumeInfo(
      measuredI: measuredI,
      measuredLra: _nullableDouble(raw['measured_lra']) ?? double.nan,
      measuredTp: _nullableDouble(raw['measured_tp']) ?? double.nan,
      measuredThreshold: _nullableDouble(raw['measured_threshold']) ?? double.nan,
      targetOffset: _nullableDouble(raw['target_offset']) ?? 0.0,
      targetI: _nullableDouble(raw['target_i']) ?? -14.0,
      targetTp: _nullableDouble(raw['target_tp']) ?? -1.0,
    );
    return info.isValid ? info : null;
  }
}

class PlaybackStreamInfo {
  const PlaybackStreamInfo({
    required this.quality,
    required this.qualities,
    required this.videos,
    required this.audios,
    this.volume,
  });

  final int quality;
  final List<QualityOption> qualities;
  final List<DashVideoStream> videos;
  final List<DashAudioStream> audios;
  final PlaybackVolumeInfo? volume;

  factory PlaybackStreamInfo.fromJson(Map<String, dynamic> json) {
    final dash = json['dash'];
    if (dash is! Map<String, dynamic>) {
      throw const FormatException('播放流缺少 DASH 数据');
    }
    final videos = _list(dash['video'], DashVideoStream.fromJson);
    final audios = _list(dash['audio'], DashAudioStream.fromJson);
    if (videos.isEmpty || audios.isEmpty) {
      throw const FormatException('播放流缺少视频或音频轨道');
    }
    final qnList = <int>[];
    final rawQualities = json['accept_quality'];
    if (rawQualities is List) {
      for (final value in rawQualities) {
        final qn = _int(value, fallback: -1);
        if (qn >= 0) qnList.add(qn);
      }
    }
    final labels = <String>[];
    final rawLabels = json['accept_description'];
    if (rawLabels is List) {
      for (final value in rawLabels) {
        labels.add(value?.toString() ?? '');
      }
    }
    final formats = <int, QualityOption>{};
    final rawFormats = json['support_formats'];
    if (rawFormats is List) {
      for (final raw in rawFormats) {
        if (raw is! Map) continue;
        final qn = _int(raw['quality'], fallback: -1);
        if (qn < 0) continue;
        final display = raw['display_desc']?.toString().trim() ?? '';
        final format = raw['format']?.toString().trim() ?? '';
        final codecs = raw['codecs_info']?.toString().trim() ?? '';
        final codecList = raw['codecs'];
        final codecText = codecs.isNotEmpty
            ? codecs
            : codecList is List
            ? codecList.whereType<String>().join(' / ')
            : '';
        formats[qn] = QualityOption(
          qn: qn,
          label: display.isNotEmpty
              ? display
              : format.isNotEmpty
              ? format
              : _fallbackQualityLabel(qn),
          superscript: raw['superscript']?.toString().trim() ?? '',
          codecsInfo: codecText,
        );
      }
    }
    final qualities = <QualityOption>[
      for (var i = 0; i < qnList.length; i++)
        formats[qnList[i]] ??
            QualityOption(
              qn: qnList[i],
              label: i < labels.length && labels[i].isNotEmpty
                  ? labels[i]
                  : _fallbackQualityLabel(qnList[i]),
            ),
    ];
    if (qnList.isEmpty && formats.isNotEmpty) {
      final sorted = formats.keys.toList()..sort((a, b) => b.compareTo(a));
      qualities.addAll([for (final qn in sorted) formats[qn]!]);
    }
    return PlaybackStreamInfo(
      quality: _int(json['quality']),
      qualities: qualities,
      videos: videos,
      audios: audios,
      volume: PlaybackVolumeInfo.tryParse(json['volume']),
    );
  }

  DashVideoStream? videoFor(int qn) {
    final matches = [
      for (final video in videos)
        if (video.id == qn) video,
    ]..sort(_compareVideo);
    return matches.isEmpty ? null : matches.first;
  }

  /// Best frame rate advertised for [qn]; used by the quality menu labels.
  double frameRateFor(int qn) {
    var best = 0.0;
    for (final video in videos) {
      if (video.id != qn) continue;
      final parsed = double.tryParse(video.frameRate);
      if (parsed != null && parsed > best) best = parsed;
    }
    return best;
  }

  /// Highest bandwidth advertised for [qn]; identifies high-bitrate tiers.
  int bandwidthFor(int qn) {
    var best = 0;
    for (final video in videos) {
      if (video.id == qn && video.bandwidth > best) best = video.bandwidth;
    }
    return best;
  }

  DashVideoStream get bestVideo => ([...videos]..sort(_compareVideo)).first;

  static int _compareVideo(DashVideoStream a, DashVideoStream b) {
    final quality = b.id.compareTo(a.id);
    if (quality != 0) return quality;
    final codec = _codecRank(a).compareTo(_codecRank(b));
    return codec != 0 ? codec : b.bandwidth.compareTo(a.bandwidth);
  }

  /// Prefer HEVC, then H.264. AV1 is the most expensive software decode path
  /// on desktop, so keep it as the last resort.
  static int _codecRank(DashVideoStream video) {
    final codecs = video.codecs.toLowerCase();
    if (codecs.contains('hev') ||
        codecs.contains('hvc') ||
        codecs.contains('h265')) {
      return 0;
    }
    if (codecs.contains('avc') || codecs.contains('h264')) return 1;
    if (codecs.contains('av01') || codecs.contains('av1')) return 3;
    return 2;
  }

  DashAudioStream get bestAudio {
    final sorted = [...audios]
      ..sort((a, b) => b.bandwidth.compareTo(a.bandwidth));
    return sorted.first;
  }
}

String _fallbackQualityLabel(int qn) => switch (qn) {
  127 => '8K',
  126 => '杜比视界',
  125 => 'HDR',
  120 => '4K',
  116 => '1080P60',
  112 => '1080P+',
  80 => '1080P',
  74 => '720P60',
  64 => '720P',
  32 => '480P',
  16 => '360P',
  _ => '清晰度 $qn',
};

int _int(Object? value, {int fallback = 0}) => switch (value) {
  int v => v,
  num v => v.toInt(),
  String v => int.tryParse(v) ?? fallback,
  _ => fallback,
};

double? _nullableDouble(Object? value) => switch (value) {
  num v when v.isFinite => v.toDouble(),
  String v => double.tryParse(v),
  _ => null,
};

/// Prefers standard upos mirrors, then regular bilivideo nodes, then other
/// CDN domains; PCDN (`mcdn`/`szbdyd`) is only a fallback.
String pickPreferredCdnUrl(Iterable<String> candidates) {
  String? best;
  var bestRank = 99;
  String? first;
  for (final raw in candidates) {
    if (raw.isEmpty) continue;
    first ??= raw;
    final uri = Uri.tryParse(raw);
    if (uri == null || !uri.hasAuthority) continue;
    final rank = _cdnRank(uri.host);
    if (rank < bestRank) {
      bestRank = rank;
      best = raw;
    }
  }
  return best ?? first ?? '';
}

int _cdnRank(String host) {
  final value = host.toLowerCase();
  if (value.contains('mcdn') || value.contains('szbdyd')) return 4;
  if (value.startsWith('upos-')) return 0;
  if (value.endsWith('.bilivideo.com') || value.endsWith('.bilivideo.cn')) {
    return 1;
  }
  return 2;
}

String _url(Map<String, dynamic> json) {
  for (final key in ['baseUrl', 'base_url', 'url']) {
    final value = json[key];
    if (value is String && value.isNotEmpty) return value;
  }
  throw const FormatException('播放流缺少地址');
}

List<String> _urls(Map<String, dynamic> json) {
  for (final key in ['backupUrl', 'backup_url']) {
    final value = json[key];
    if (value is List) {
      return [
        for (final item in value)
          if (item is String && item.isNotEmpty) item,
      ];
    }
  }
  return const [];
}

List<T> _list<T>(Object? raw, T Function(Map<String, dynamic>) parse) {
  if (raw is! List) return const [];
  return [
    for (final item in raw)
      if (item is Map<String, dynamic>) parse(item),
  ];
}
