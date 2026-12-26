import 'dart:convert';

/// Tuned endpoint defaults shared by the Flutter controller, the sidecar client
/// and the sidecar binary defaults. Shorter trailing-silence and max-utterance
/// rules split short spoken phrases naturally instead of gluing sentences.
const double kAsrEndpointRule1 = 1.2;
const double kAsrEndpointRule2 = 0.9;
const double kAsrEndpointRule3 = 8.0;

const List<String> kAsrSenseVoiceLanguages = [
  'auto',
  'zh',
  'en',
  'ja',
  'ko',
  'yue',
];

const List<String> kAsrQuickLanguages = ['auto', 'zh', 'en', 'ja'];

String normalizeAsrLanguage(String? raw) {
  final code = (raw ?? '').trim().toLowerCase();
  return kAsrSenseVoiceLanguages.contains(code) ? code : 'auto';
}

String asrLanguageLabel(String code) => switch (normalizeAsrLanguage(code)) {
  'zh' => '中文',
  'en' => '英文',
  'ja' => '日语',
  'ko' => '韩语',
  'yue' => '粤语',
  _ => '自动检测',
};

String asrLanguageShortLabel(String code) =>
    switch (normalizeAsrLanguage(code)) {
      'zh' => '中',
      'en' => '英',
      'ja' => '日',
      'ko' => '韩',
      'yue' => '粤',
      _ => '自动',
    };

enum AsrErrorSeverity { recoverable, fatal }

sealed class AsrEvent {
  const AsrEvent({required this.type, required this.epoch});

  final String type;
  final int epoch;
}

class AsrReadyEvent extends AsrEvent {
  const AsrReadyEvent({
    required super.epoch,
    this.protocol = 1,
    this.sampleRate = 16000,
    this.model = '',
    this.threads = 2,
    this.captureSampleRate = 0,
    this.captureChannels = 0,
    this.captureDirect16k = false,
    this.backend = '',
    this.deviceName = '',
    this.mode = '',
    this.capabilities = const [],
  }) : super(type: 'ready');

  final int protocol;
  final int sampleRate;
  final String model;
  final int threads;
  final int captureSampleRate;
  final int captureChannels;
  final bool captureDirect16k;
  final String backend;
  final String deviceName;
  final String mode;
  final List<String> capabilities;

  bool get supportsLookahead => capabilities.contains('lookahead');
}

class AsrCueEvent extends AsrEvent {
  const AsrCueEvent({
    required super.epoch,
    required this.seq,
    required this.sentenceId,
    required this.startMs,
    required this.endMs,
    required this.text,
    this.lang = '',
  }) : super(type: 'cue');

  final int seq;
  final int sentenceId;
  final int startMs;
  final int endMs;
  final String text;
  final String lang;
}

class AsrHorizonEvent extends AsrEvent {
  const AsrHorizonEvent({
    required super.epoch,
    required this.decodedMs,
    required this.inferredMs,
    this.eof = false,
  }) : super(type: 'horizon');

  final int decodedMs;
  final int inferredMs;
  final bool eof;
}

class AsrBackendEvent extends AsrEvent {
  const AsrBackendEvent({
    required super.epoch,
    required this.backend,
    this.deviceName = '',
  }) : super(type: 'backend');

  final String backend;
  final String deviceName;
}

class AsrPartialEvent extends AsrEvent {
  const AsrPartialEvent({
    required super.epoch,
    required this.seq,
    required this.sentenceId,
    required this.text,
    this.lang = '',
  }) : super(type: 'partial');

  final int seq;
  final int sentenceId;
  final String text;
  final String lang;
}

class AsrFinalEvent extends AsrEvent {
  const AsrFinalEvent({
    required super.epoch,
    required this.seq,
    required this.sentenceId,
    required this.text,
    this.lang = '',
  }) : super(type: 'final');

  final int seq;
  final int sentenceId;
  final String text;
  final String lang;
}

class AsrErrorEvent extends AsrEvent {
  const AsrErrorEvent({
    required super.epoch,
    required this.code,
    required this.message,
    required this.fatal,
  }) : super(type: 'error');

  final String code;
  final String message;
  final bool fatal;
}

String encodeAsrStart({
  required int epoch,
  required int pid,
  required String modelDir,
  required int threads,
  double rule1 = kAsrEndpointRule1,
  double rule2 = kAsrEndpointRule2,
  double rule3 = kAsrEndpointRule3,
  String? language,
  bool? preferGpu,
  bool? stripPunctuation,
  int? windowIntervalMs,
  String? mode,
  String? mediaUrl,
  String? backupUrl,
  String? libmpvPath,
  String? userAgent,
  String? referer,
  String? cookie,
  List<String>? headers,
  int? startMs,
  int? lookaheadMs,
}) {
  return jsonEncode({
    'type': 'start',
    'epoch': epoch,
    'pid': pid,
    'modelDir': modelDir,
    'threads': threads,
    'endpoint': {'rule1': rule1, 'rule2': rule2, 'rule3': rule3},
    if (language != null) 'language': normalizeAsrLanguage(language),
    'preferGpu': ?preferGpu,
    'stripPunctuation': ?stripPunctuation,
    'windowIntervalMs': ?windowIntervalMs,
    if (mode != null && mode.isNotEmpty) 'mode': mode,
    if (mediaUrl != null && mediaUrl.isNotEmpty) 'mediaUrl': mediaUrl,
    if (backupUrl != null && backupUrl.isNotEmpty) 'backupUrl': backupUrl,
    if (libmpvPath != null && libmpvPath.isNotEmpty) 'libmpvPath': libmpvPath,
    if (userAgent != null && userAgent.isNotEmpty) 'userAgent': userAgent,
    if (referer != null && referer.isNotEmpty) 'referer': referer,
    if (cookie != null && cookie.isNotEmpty) 'cookie': cookie,
    if (headers != null && headers.isNotEmpty) 'headers': headers,
    'startMs': ?startMs,
    'lookaheadMs': ?lookaheadMs,
  });
}

String encodeAsrPlayback({
  required int epoch,
  required int positionMs,
  required bool paused,
  int? lookaheadMs,
}) {
  return jsonEncode({
    'type': 'playback',
    'epoch': epoch,
    'positionMs': positionMs < 0 ? 0 : positionMs,
    'paused': paused,
    'lookaheadMs': ?lookaheadMs,
  });
}

String encodeAsrSeek({
  required int epoch,
  required int positionMs,
}) {
  return jsonEncode({
    'type': 'seek',
    'epoch': epoch,
    'positionMs': positionMs < 0 ? 0 : positionMs,
  });
}

String normalizeDetectedAsrLanguage(String? raw) {
  final code = (raw ?? '').trim().toLowerCase();
  if (code == 'zh' ||
      code == 'en' ||
      code == 'ja' ||
      code == 'ko' ||
      code == 'yue') {
    return code;
  }
  return '';
}

String encodeAsrReset(int epoch) {
  return jsonEncode({'type': 'reset', 'epoch': epoch});
}

String encodeAsrSetLanguage(String language, {int? epoch}) {
  return jsonEncode({
    'type': 'set_language',
    'language': normalizeAsrLanguage(language),
    'epoch': ?epoch,
  });
}

String encodeAsrStop() => jsonEncode({'type': 'stop'});

AsrEvent? parseAsrEventLine(String line) {
  try {
    final decoded = jsonDecode(line);
    if (decoded is! Map<String, dynamic>) return null;
    final type = decoded['type'];
    final epoch = decoded['epoch'] is num ? (decoded['epoch'] as num).toInt() : 0;
    if (type == 'ready') {
      final capture = decoded['capture'];
      final captureMap = capture is Map ? capture : const {};
      final rawCaps = decoded['capabilities'];
      final caps = rawCaps is List
          ? [
              for (final item in rawCaps)
                if (item is String && item.trim().isNotEmpty) item.trim(),
            ]
          : const <String>[];
      return AsrReadyEvent(
        epoch: epoch,
        protocol: decoded['protocol'] is num
            ? (decoded['protocol'] as num).toInt()
            : 1,
        sampleRate: decoded['sampleRate'] is num
            ? (decoded['sampleRate'] as num).toInt()
            : 16000,
        model: decoded['model']?.toString() ?? '',
        threads: decoded['threads'] is num
            ? (decoded['threads'] as num).toInt()
            : 2,
        captureSampleRate: captureMap['sampleRate'] is num
            ? (captureMap['sampleRate'] as num).toInt()
            : 0,
        captureChannels: captureMap['channels'] is num
            ? (captureMap['channels'] as num).toInt()
            : 0,
        captureDirect16k: captureMap['direct16k'] == true,
        backend: decoded['backend']?.toString().trim() ?? '',
        deviceName: decoded['deviceName']?.toString().trim() ?? '',
        mode: decoded['mode']?.toString().trim().toLowerCase() ?? '',
        capabilities: caps,
      );
    }
    if (type == 'cue') {
      final seq = decoded['seq'] is num ? (decoded['seq'] as num).toInt() : 0;
      final sentenceId = decoded['sentenceId'] is num
          ? (decoded['sentenceId'] as num).toInt()
          : 0;
      final startMs = decoded['startMs'] is num
          ? (decoded['startMs'] as num).toInt()
          : 0;
      final endMs = decoded['endMs'] is num
          ? (decoded['endMs'] as num).toInt()
          : startMs;
      return AsrCueEvent(
        epoch: epoch,
        seq: seq,
        sentenceId: sentenceId,
        startMs: startMs < 0 ? 0 : startMs,
        endMs: endMs < startMs ? startMs : endMs,
        text: decoded['text']?.toString() ?? '',
        lang: normalizeDetectedAsrLanguage(decoded['lang']?.toString()),
      );
    }
    if (type == 'horizon') {
      final decodedMs = decoded['decodedMs'] is num
          ? (decoded['decodedMs'] as num).toInt()
          : 0;
      final inferredMs = decoded['inferredMs'] is num
          ? (decoded['inferredMs'] as num).toInt()
          : 0;
      return AsrHorizonEvent(
        epoch: epoch,
        decodedMs: decodedMs < 0 ? 0 : decodedMs,
        inferredMs: inferredMs < 0 ? 0 : inferredMs,
        eof: decoded['eof'] == true,
      );
    }
    if (type == 'backend') {
      return AsrBackendEvent(
        epoch: epoch,
        backend: decoded['backend']?.toString().trim() ?? '',
        deviceName: decoded['deviceName']?.toString().trim() ?? '',
      );
    }
    if (type == 'partial' || type == 'final') {
      final seq = decoded['seq'] is num ? (decoded['seq'] as num).toInt() : 0;
      final sentenceId = decoded['sentenceId'] is num
          ? (decoded['sentenceId'] as num).toInt()
          : 0;
      final text = decoded['text']?.toString() ?? '';
      final lang = normalizeDetectedAsrLanguage(decoded['lang']?.toString());
      if (type == 'partial') {
        return AsrPartialEvent(
          epoch: epoch,
          seq: seq,
          sentenceId: sentenceId,
          text: text,
          lang: lang,
        );
      }
      return AsrFinalEvent(
        epoch: epoch,
        seq: seq,
        sentenceId: sentenceId,
        text: text,
        lang: lang,
      );
    }
    if (type == 'error') {
      return AsrErrorEvent(
        epoch: epoch,
        code: decoded['code']?.toString() ?? 'INTERNAL_ERROR',
        message: decoded['message']?.toString() ?? '',
        fatal: decoded['fatal'] == true,
      );
    }
    return null;
  } on FormatException {
    return null;
  }
}
