import '../core/content/content_text.dart';

enum DownloadStatus { queued, downloading, paused, completed, failed }

class DownloadTask {
  const DownloadTask({
    required this.id,
    required this.bvid,
    required this.aid,
    this.cid = 0,
    required this.title,
    required this.coverUrl,
    required this.ownerName,
    required this.qualityLabel,
    required this.codec,
    required this.estimatedBytes,
    required this.downloadedBytes,
    required this.status,
    required this.videoPath,
    required this.audioPath,
    required this.createdAt,
    this.error,
    this.outputPath = '',
  });

  final String id;
  final String bvid;
  final int aid;
  final int cid;
  final String title;
  final String coverUrl;
  final String ownerName;
  final String qualityLabel;
  final String codec;
  final int estimatedBytes;
  final int downloadedBytes;
  final DownloadStatus status;
  final String videoPath;
  final String audioPath;
  final DateTime createdAt;
  final String? error;

  /// Merged MP4 (video + audio). Empty for tasks created before merging.
  final String outputPath;

  double get progress {
    if (status == DownloadStatus.completed) return 1;
    final total = estimatedBytes;
    if (total <= 0) return 0;
    return (downloadedBytes / total).clamp(0.0, 1.0);
  }

  String get sizeText {
    final bytes = downloadedBytes > 0 ? downloadedBytes : estimatedBytes;
    return _size(bytes);
  }

  DownloadTask copyWith({
    int? estimatedBytes,
    int? downloadedBytes,
    DownloadStatus? status,
    String? videoPath,
    String? audioPath,
    String? outputPath,
    String? error,
    bool clearError = false,
  }) => DownloadTask(
    id: id,
    bvid: bvid,
    aid: aid,
    cid: cid,
    title: title,
    coverUrl: coverUrl,
    ownerName: ownerName,
    qualityLabel: qualityLabel,
    codec: codec,
    estimatedBytes: estimatedBytes ?? this.estimatedBytes,
    downloadedBytes: downloadedBytes ?? this.downloadedBytes,
    status: status ?? this.status,
    videoPath: videoPath ?? this.videoPath,
    audioPath: audioPath ?? this.audioPath,
    createdAt: createdAt,
    error: clearError ? null : (error ?? this.error),
    outputPath: outputPath ?? this.outputPath,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'bvid': bvid,
    'aid': aid,
    'cid': cid,
    'title': title,
    'coverUrl': coverUrl,
    'ownerName': ownerName,
    'qualityLabel': qualityLabel,
    'codec': codec,
    'estimatedBytes': estimatedBytes,
    'downloadedBytes': downloadedBytes,
    'status': status.name,
    'videoPath': videoPath,
    'audioPath': audioPath,
    'createdAt': createdAt.millisecondsSinceEpoch,
    'error': error,
    'outputPath': outputPath,
  };

  factory DownloadTask.fromJson(Map<String, dynamic> json) {
    final status = switch (json['status']) {
      'queued' => DownloadStatus.queued,
      'downloading' => DownloadStatus.downloading,
      'paused' => DownloadStatus.paused,
      'completed' => DownloadStatus.completed,
      _ => DownloadStatus.failed,
    };
    return DownloadTask(
      id: json['id']?.toString() ?? '',
      bvid: json['bvid']?.toString() ?? '',
      aid: _int(json['aid']),
      cid: _int(json['cid']),
      title: json['title']?.toString() ?? '',
      coverUrl: json['coverUrl']?.toString() ?? '',
      ownerName: json['ownerName']?.toString() ?? '',
      qualityLabel: json['qualityLabel']?.toString() ?? '',
      codec: json['codec']?.toString() ?? '',
      estimatedBytes: _int(json['estimatedBytes']),
      downloadedBytes: _int(json['downloadedBytes']),
      status: status,
      videoPath: json['videoPath']?.toString() ?? '',
      audioPath: json['audioPath']?.toString() ?? '',
      createdAt: DateTime.fromMillisecondsSinceEpoch(_int(json['createdAt'])),
      error: json['error']?.toString(),
      outputPath: json['outputPath']?.toString() ?? '',
    );
  }
}

String _size(int bytes) {
  if (bytes <= 0) return '0.0 MB';
  final mb = bytes / 1024 / 1024;
  if (mb < 1) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (mb >= 1024) return '${(mb / 1024).toStringAsFixed(2)} GB';
  return '${mb.toStringAsFixed(1)} MB';
}

String formatDownloadSpeed(int bytesPerSecond) {
  if (bytesPerSecond <= 0) return '';
  if (bytesPerSecond < 1024) return '$bytesPerSecond B/s';
  final kb = bytesPerSecond / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(0)} KB/s';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(1)} MB/s';
  return '${(mb / 1024).toStringAsFixed(2)} GB/s';
}

int _int(Object? value) => switch (value) {
  int v => v,
  num v => v.toInt(),
  String v => int.tryParse(v) ?? 0,
  _ => 0,
};

String downloadQualityLabel(int qn) => switch (qn) {
  120 => '4K 120帧',
  116 => '1080P 60帧',
  112 => '1080P+',
  80 => '1080P',
  64 => '720P',
  32 => '480P',
  16 => '360P',
  _ => '清晰度 $qn',
};

String downloadCodecLabel(String codec) {
  final value = codec.toLowerCase();
  if (value.contains('hev') ||
      value.contains('hvc') ||
      value.contains('h265')) {
    return 'HEVC';
  }
  if (value.contains('av01') || value.contains('av1')) return 'AV1';
  return 'AVC';
}

String downloadCreatedText(DateTime time) => formatRelativeTime(time);
