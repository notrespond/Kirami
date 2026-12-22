import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import '../player/player_engine.dart';
import 'pili_toast.dart';

/// Session-specific fields that the page knows and mpv does not.
class PiliStatsMetadata {
  const PiliStatsMetadata({
    required this.pipelineLabel,
    required this.mediaLabel,
    this.viewportWidth = 0,
    this.viewportHeight = 0,
    this.copyLink = '',
    this.streamUrl = '',
    this.streamInfo = '',
    this.shaderLabel = '',
    this.shaderCount = 0,
    this.activeDanmaku = 0,
    this.totalDanmaku = 0,
    this.danmakuVisible = false,
    this.danmakuOffset,
    this.loopbackUsedBytes,
    this.loopbackLimitBytes,
  });

  final String pipelineLabel;
  final String mediaLabel;
  final int viewportWidth;
  final int viewportHeight;
  final String copyLink;

  /// Current media URL, used to derive the CDN node shown in the HUD.
  final String streamUrl;
  final String streamInfo;
  final String shaderLabel;
  final int shaderCount;
  final int activeDanmaku;
  final int totalDanmaku;
  final bool danmakuVisible;
  final Duration? danmakuOffset;
  final int? loopbackUsedBytes;
  final int? loopbackLimitBytes;
}

/// Real mpv telemetry read once per poll.
class PiliMpvStats {
  const PiliMpvStats({
    this.videoWidth,
    this.videoHeight,
    this.containerFps,
    this.estimatedFps,
    this.frameDropCount,
    this.decoderFrameDropCount,
    this.voDelayedFrameCount,
    this.positionSeconds,
    this.videoCodec,
    this.videoBitrate,
    this.audioCodec,
    this.audioSampleRate,
    this.audioChannels,
    this.mpvVersion,
    this.hwdecCurrent,
    this.hwdecInterop,
    this.gpuDumbMode,
    this.cacheDuration,
    this.cacheBytes,
    this.cacheSpeed,
    this.shaderCount,
  });

  final int? videoWidth;
  final int? videoHeight;
  final double? containerFps;
  final double? estimatedFps;
  /// Frames dropped by the video output (cumulative for the current file).
  final int? frameDropCount;

  /// Frames dropped by the decoder when falling behind audio.
  final int? decoderFrameDropCount;

  /// Frames presented late by the video output.
  final int? voDelayedFrameCount;

  /// Current playback timestamp in seconds (used to separate active drops from
  /// seeks or stream resets).
  final double? positionSeconds;

  int get totalDroppedFrames =>
      (frameDropCount ?? 0) + (decoderFrameDropCount ?? 0);
  final String? videoCodec;
  final int? videoBitrate;
  final String? audioCodec;
  final int? audioSampleRate;
  final String? audioChannels;
  final String? mpvVersion;
  final String? hwdecCurrent;
  final String? hwdecInterop;
  final String? gpuDumbMode;
  final double? cacheDuration;
  final int? cacheBytes;

  /// Live demuxer download rate in bytes per second.
  final double? cacheSpeed;
  final int? shaderCount;
}

abstract class PiliMpvStatsReader {
  Future<PiliMpvStats> read();
}

/// Reads the live properties from the active libmpv instance.
///
/// The main and anime players share [PlayerEngine.player]; live owns a separate
/// player, so callers can pass a provider that resolves their session's player.
class MediaKitMpvStatsReader implements PiliMpvStatsReader {
  const MediaKitMpvStatsReader({this.playerProvider});

  final Player? Function()? playerProvider;

  static const _properties = <String>[
    'video-params/w',
    'video-params/h',
    'container-fps',
    'estimated-vf-fps',
    'frame-drop-count',
    'decoder-frame-drop-count',
    'vo-delayed-frame-count',
    'time-pos',
    'video-codec',
    'video-bitrate',
    'audio-codec',
    'audio-samplerate',
    'audio-params/samplerate',
    'hwdec-current',
    'hwdec-interop',
    'gpu-dumb-mode',
    'demuxer-cache-duration',
    'demuxer-cache-state',
    'cache-speed',
    'glsl-shaders',
  ];

  @override
  Future<PiliMpvStats> read() async {
    final player = playerProvider?.call() ?? PlayerEngine.player;
    final native = player?.platform;
    if (native is! NativePlayer) return const PiliMpvStats();
    Future<String> property(String name) async {
      try {
        return (await native.getProperty(name)).trim();
      } catch (_) {
        return '';
      }
    }

    final values = await Future.wait([
      for (final name in _properties) property(name),
    ]);
    final byName = <String, String>{
      for (var index = 0; index < _properties.length; index++)
        _properties[index]: values[index],
    };
    final cacheState = byName['demuxer-cache-state'] ?? '';
    // `fw-bytes` is the forward demuxer buffer; older builds only expose
    // `cache-bytes` / `bytes`.
    final cacheMatch =
        RegExp(r'fw-bytes\s*[=:]\s*(\d+)').firstMatch(cacheState) ??
        RegExp(r'(?:cache-)?bytes\s*[=:]\s*(\d+)').firstMatch(cacheState);
    final speedFromState = _double(
      RegExp(r'cache-speed\s*[=:]\s*([\d.]+)').firstMatch(cacheState)?.group(1),
    );
    final shaderText = byName['glsl-shaders'] ?? '';
    final shaders = shaderText
        .split(RegExp(r'[;,\n]'))
        .where((entry) => entry.trim().isNotEmpty)
        .length;
    final rawAudioRate = _int(byName['audio-samplerate']);
    final fallbackAudioRate = _int(byName['audio-params/samplerate']);
    return PiliMpvStats(
      videoWidth: _int(byName['video-params/w']),
      videoHeight: _int(byName['video-params/h']),
      containerFps: _double(byName['container-fps']),
      estimatedFps: _double(byName['estimated-vf-fps']),
      frameDropCount: _int(byName['frame-drop-count']),
      decoderFrameDropCount: _int(byName['decoder-frame-drop-count']),
      voDelayedFrameCount: _int(byName['vo-delayed-frame-count']),
      positionSeconds: _double(byName['time-pos']),
      videoCodec: _codec(byName['video-codec']),
      videoBitrate: _int(byName['video-bitrate']),
      audioCodec: _codec(byName['audio-codec']),
      audioSampleRate: (rawAudioRate != null && rawAudioRate > 0)
          ? rawAudioRate
          : (fallbackAudioRate != null && fallbackAudioRate > 0
                ? fallbackAudioRate
                : null),
      audioChannels: _text(byName['audio-channels']),
      mpvVersion: _text(byName['mpv-version']),
      hwdecCurrent: _text(byName['hwdec-current']),
      hwdecInterop: _text(byName['hwdec-interop']),
      gpuDumbMode: _text(byName['gpu-dumb-mode']),
      cacheDuration: _double(byName['demuxer-cache-duration']),
      cacheBytes: cacheMatch == null
          ? null
          : int.tryParse(cacheMatch.group(1)!),
      cacheSpeed: _double(byName['cache-speed']) ?? speedFromState,
      shaderCount: shaders > 0 ? shaders : null,
    );
  }

  static int? _int(String? value) {
    if (value == null || value.isEmpty) return null;
    return int.tryParse(RegExp(r'-?\d+').firstMatch(value)?.group(0) ?? '');
  }

  static double? _double(String? value) {
    if (value == null || value.isEmpty) return null;
    return double.tryParse(
      RegExp(r'-?\d+(?:\.\d+)?').firstMatch(value)?.group(0) ?? '',
    );
  }

  static String? _text(String? value) {
    if (value == null) return null;
    final text = value.trim();
    if (text.isEmpty ||
        text == 'no' ||
        text == 'null' ||
        text.toLowerCase() == '(null)') {
      return null;
    }
    return text;
  }

  static String? _codec(String? value) {
    final text = _text(value);
    if (text == null) return null;
    // libmpv may append a profile: "hevc (Main)" -> "HEVC".
    final token = text.split(RegExp(r'[\s/(]')).first.trim();
    if (token.isEmpty || token.toLowerCase() == 'null') return null;
    return token.toUpperCase();
  }
}

class PiliStatsOverlay extends StatefulWidget {
  const PiliStatsOverlay({
    super.key,
    required this.metadata,
    this.reader,
    this.onClose,
    this.now,
  });

  final PiliStatsMetadata Function() metadata;
  final PiliMpvStatsReader? reader;
  final VoidCallback? onClose;
  final DateTime Function()? now;

  @override
  State<PiliStatsOverlay> createState() => _PiliStatsOverlayState();
}

class _PiliStatsOverlayState extends State<PiliStatsOverlay> {
  late PiliMpvStatsReader _reader;
  Timer? _timer;
  bool _sampling = false;
  PiliMpvStats _stats = const PiliMpvStats();
  int? _lastTotalDrops;
  double? _lastPositionSeconds;
  DateTime? _lastSampleAt;
  DateTime? _lastActiveDropAt;
  double _dropsPerSecond = 0;
  Offset _position = const Offset(14, 14);

  @override
  void initState() {
    super.initState();
    _reader = widget.reader ?? const MediaKitMpvStatsReader();
    _timer = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => unawaited(_sample()),
    );
    unawaited(_sample());
  }

  @override
  void didUpdateWidget(covariant PiliStatsOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reader != widget.reader) {
      _reader = widget.reader ?? const MediaKitMpvStatsReader();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }

  Future<void> _sample() async {
    if (_sampling) return;
    _sampling = true;
    try {
      final stats = await _reader.read();
      if (!mounted) return;
      final now = (widget.now ?? DateTime.now)();
      _updateDropRate(stats, now);
      setState(() => _stats = stats);
    } finally {
      _sampling = false;
    }
  }

  void _updateDropRate(PiliMpvStats stats, DateTime now) {
    final total = stats.totalDroppedFrames;
    final pos = stats.positionSeconds;
    final prevTotal = _lastTotalDrops;
    final prevPos = _lastPositionSeconds;
    final prevAt = _lastSampleAt;
    _lastTotalDrops = total;
    _lastPositionSeconds = pos;
    _lastSampleAt = now;

    if (prevTotal == null || prevAt == null || total < prevTotal) {
      // Initial sample or stream reset after reload/switch.
      _dropsPerSecond = 0;
      _lastActiveDropAt = null;
      return;
    }
    final isPlayingSample =
        pos != null &&
        prevPos != null &&
        pos > prevPos + 0.05 &&
        (pos - prevPos) <= 1.5;
    if (!isPlayingSample) {
      // Ignore paused, buffering, or seek-jump intervals.
      if (_lastActiveDropAt != null &&
          now.difference(_lastActiveDropAt!) >=
              const Duration(milliseconds: 2500)) {
        _dropsPerSecond = 0;
        _lastActiveDropAt = null;
      }
      return;
    }
    final delta = total - prevTotal;
    final elapsedSec = now.difference(prevAt).inMilliseconds / 1000.0;
    if (delta > 0 && elapsedSec > 0.05) {
      _dropsPerSecond = delta / elapsedSec;
      _lastActiveDropAt = now;
    } else if (_lastActiveDropAt == null ||
        now.difference(_lastActiveDropAt!) >=
            const Duration(milliseconds: 2500)) {
      _dropsPerSecond = 0;
      _lastActiveDropAt = null;
    }
  }

  void _drag(Offset delta, BoxConstraints constraints, double width) {
    final maxLeft = math.max(14.0, constraints.maxWidth - width - 14);
    final maxTop = math.max(14.0, constraints.maxHeight - 64);
    setState(() {
      _position = Offset(
        (_position.dx + delta.dx).clamp(14.0, maxLeft),
        (_position.dy + delta.dy).clamp(14.0, maxTop),
      );
    });
  }

  Future<void> _copySnapshot() async {
    final metadata = widget.metadata();
    final text = _snapshotText(metadata, _stats, dropsPerSecond: _dropsPerSecond);
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) PiliToast.show(context, '统计信息已复制');
  }

  @override
  Widget build(BuildContext context) {
    final metadata = widget.metadata();
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.min(
          348.0,
          math.max(220.0, constraints.maxWidth - 28),
        );
        final maxLeft = math.max(14.0, constraints.maxWidth - width - 14);
        final maxTop = math.max(14.0, constraints.maxHeight - 64);
        final left = _position.dx.clamp(14.0, maxLeft).toDouble();
        final top = _position.dy.clamp(14.0, maxTop).toDouble();
        return Stack(
          children: [
            Positioned(
              left: left,
              top: top,
              width: width,
              child: _StatsCard(
                metadata: metadata,
                stats: _stats,
                dropsPerSecond: _dropsPerSecond,
                maxHeight: math.max(180.0, constraints.maxHeight - top - 14),
                onDrag: (delta) => _drag(delta, constraints, width),
                onCopy: () => unawaited(_copySnapshot()),
                onClose: widget.onClose,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _StatsCard extends StatelessWidget {
  const _StatsCard({
    required this.metadata,
    required this.stats,
    required this.dropsPerSecond,
    required this.maxHeight,
    required this.onDrag,
    required this.onCopy,
    required this.onClose,
  });

  final PiliStatsMetadata metadata;
  final PiliMpvStats stats;
  final double dropsPerSecond;
  final double maxHeight;
  final ValueChanged<Offset> onDrag;
  final VoidCallback onCopy;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final source = _videoSize(stats);
    final viewport = _viewport(metadata);
    final picture = source == '未知'
        ? viewport
        : (viewport != '未知' && viewport != source
              ? '$source · 视口 $viewport'
              : source);
    final audio = _audioText(stats);
    final decode = _decodeText(metadata, stats);
    final danmaku = metadata.danmakuVisible ? _danmakuText(metadata) : null;
    final speed = _speed(stats.cacheSpeed);
    final speedActive = (stats.cacheSpeed ?? 0) > 0;
    final buffered = _bufferSeconds(stats.cacheDuration);
    final bufferWarning = buffered < 5;
    final effectiveFps =
        (stats.estimatedFps != null && stats.estimatedFps! > 0)
        ? stats.estimatedFps
        : stats.containerFps;
    final fps = _fps(effectiveFps);
    final drops = stats.totalDroppedFrames;
    final decoderDrops = stats.decoderFrameDropCount ?? 0;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Container(
        key: const Key('pili-stats-overlay'),
        decoration: BoxDecoration(
          color: const Color(0xFF16171A).withValues(alpha: 0.90),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        ),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanUpdate: (details) => onDrag(details.delta),
                child: MouseRegion(
                  cursor: SystemMouseCursors.move,
                  child: Row(
                    children: [
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CustomPaint(painter: _PiliStarPainter()),
                      ),
                      const SizedBox(width: 6),
                      const Text(
                        'Kirami 遥测',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: Color(0xFFF4F4F6),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: _PipelineBadge(label: metadata.pipelineLabel),
                      ),
                      const Spacer(),
                      _HeaderIcon(
                        tooltip: '复制统计信息',
                        icon: Icons.copy_rounded,
                        onTap: onCopy,
                      ),
                      const SizedBox(width: 2),
                      if (onClose != null)
                        _HeaderIcon(
                          tooltip: '关闭统计信息',
                          icon: Icons.close_rounded,
                          onTap: onClose!,
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              _KpiStrip(
                accent: accent,
                network: speed,
                networkSub: speedActive ? '拉流中' : '已就绪',
                networkActive: speedActive,
                buffer: '${buffered.toStringAsFixed(1)} s',
                bufferSub: _bytes(stats.cacheBytes),
                bufferWarning: bufferWarning,
                fps: fps,
                drops: drops,
                decoderDrops: decoderDrops,
                dropsPerSecond: dropsPerSecond,
              ),
              const SizedBox(height: 10),
              _DetailRow(label: '画面', value: picture),
              _DetailRow(
                label: '视频',
                value: _codecAndBitrate(stats.videoCodec, stats.videoBitrate),
              ),
              if (audio != null) _DetailRow(label: '音频', value: audio),
              _DetailRow(label: '解码', value: decode),
              _DetailRow(
                label: '丢帧',
                value: _dropBreakdown(stats, dropsPerSecond: dropsPerSecond),
              ),
              _DetailRow(label: '节点', value: _cdnNode(metadata.streamUrl)),
              if (danmaku != null) _DetailRow(label: '弹幕', value: danmaku),
            ],
          ),
        ),
      ),
    );
  }
}

class _KpiStrip extends StatelessWidget {
  const _KpiStrip({
    required this.accent,
    required this.network,
    required this.networkSub,
    required this.networkActive,
    required this.buffer,
    required this.bufferSub,
    required this.bufferWarning,
    required this.fps,
    required this.drops,
    required this.decoderDrops,
    required this.dropsPerSecond,
  });

  final Color accent;
  final String network;
  final String networkSub;
  final bool networkActive;
  final String buffer;
  final String bufferSub;
  final bool bufferWarning;
  final String fps;
  final int drops;
  final int decoderDrops;
  final double dropsPerSecond;

  @override
  Widget build(BuildContext context) {
    const normal = Color(0xFFE4E4E7);
    const warning = Color(0xFFE8D08A);
    const danger = Color(0xFFF0A6A6);
    return Row(
      children: [
        Expanded(
          child: _KpiCell(
            value: network,
            sub: networkSub,
            valueColor: networkActive ? accent : normal,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: _KpiCell(
            value: buffer,
            sub: bufferSub,
            valueColor: bufferWarning ? warning : normal,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: _KpiCell(
            value: fps,
            sub: '丢帧 $drops',
            subKey: const Key('pili-stats-drops-sub'),
            valueColor: normal,
            subColor: dropsPerSecond >= 4 || decoderDrops >= 10 || drops > 30
                ? danger
                : dropsPerSecond > 0 || decoderDrops > 0 || drops >= 10
                ? warning
                : null,
          ),
        ),
      ],
    );
  }
}

class _KpiCell extends StatelessWidget {
  const _KpiCell({
    required this.value,
    required this.sub,
    required this.valueColor,
    this.subColor,
    this.subKey,
  });

  final String value;
  final String sub;
  final Color valueColor;
  final Color? subColor;
  final Key? subKey;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(9, 8, 9, 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: valueColor,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 3),
          Text(
            sub,
            key: subKey,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 9.5,
              color: subColor ?? const Color(0xFF8E8E96),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
      child: Row(
        children: [
          SizedBox(
            width: 42,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 10.5,
                height: 1.3,
                color: Color(0xFF8E8E96),
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 10.5,
                height: 1.3,
                color: Color(0xFFE4E4E7),
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PipelineBadge extends StatelessWidget {
  const _PipelineBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontSize: 9.5,
          height: 1.2,
          color: Color(0xFFB4B4BE),
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

class _HeaderIcon extends StatefulWidget {
  const _HeaderIcon({
    required this.tooltip,
    required this.icon,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;

  @override
  State<_HeaderIcon> createState() => _HeaderIconState();
}

class _HeaderIconState extends State<_HeaderIcon> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: _hover ? 0.14 : 0),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(
              widget.icon,
              size: 15,
              color: _hover ? const Color(0xFFF4F4F6) : const Color(0xFFB4B4BE),
            ),
          ),
        ),
      ),
    );
  }
}

class _PiliStarPainter extends CustomPainter {
  const _PiliStarPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2;
    Path star(double scale) {
      final r = radius * scale;
      return Path()
        ..moveTo(center.dx, center.dy - r)
        ..quadraticBezierTo(center.dx, center.dy, center.dx + r, center.dy)
        ..quadraticBezierTo(center.dx, center.dy, center.dx, center.dy + r)
        ..quadraticBezierTo(center.dx, center.dy, center.dx - r, center.dy)
        ..quadraticBezierTo(center.dx, center.dy, center.dx, center.dy - r)
        ..close();
    }

    canvas.drawPath(
      star(1),
      Paint()..color = const Color(0xFF9EB8FF).withValues(alpha: 0.55),
    );
    canvas.drawPath(star(0.66), Paint()..color = const Color(0xFFFB7299));
  }

  @override
  bool shouldRepaint(covariant _PiliStarPainter oldDelegate) => false;
}

String _viewport(PiliStatsMetadata metadata) {
  if (metadata.viewportWidth <= 0 || metadata.viewportHeight <= 0) {
    return '未知';
  }
  return '${metadata.viewportWidth}×${metadata.viewportHeight}';
}

String _videoSize(PiliMpvStats stats) {
  if (stats.videoWidth == null || stats.videoHeight == null) return '未知';
  return '${stats.videoWidth}×${stats.videoHeight}';
}

String _fps(double? value) =>
    '${(value == null || value <= 0 ? 0 : value).toStringAsFixed(1)} fps';

String _speed(double? bytesPerSecond) {
  if (bytesPerSecond == null || bytesPerSecond <= 0) return '0 KB/s';
  if (bytesPerSecond >= 1024 * 1024) {
    return '${(bytesPerSecond / (1024 * 1024)).toStringAsFixed(1)} MB/s';
  }
  if (bytesPerSecond >= 1024) {
    return '${(bytesPerSecond / 1024).toStringAsFixed(0)} KB/s';
  }
  return '${bytesPerSecond.toStringAsFixed(0)} B/s';
}

double _bufferSeconds(double? value) =>
    value == null || value < 0 ? 0 : value;

String _bytes(int? value) {
  if (value == null || value <= 0) return '0 B';
  if (value >= 1024 * 1024) {
    return '${(value / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  if (value >= 1024) return '${(value / 1024).toStringAsFixed(1)} KB';
  return '$value B';
}

String _codecAndBitrate(String? codec, int? bits) {
  final name = codec == null || codec.isEmpty ? '未知' : codec.toUpperCase();
  if (bits == null || bits <= 0) return name;
  if (bits >= 1000000) {
    return '$name · ${(bits / 1000000).toStringAsFixed(2)} Mbps';
  }
  return '$name · ${(bits / 1000).toStringAsFixed(0)} Kbps';
}

String? _audioText(PiliMpvStats stats) {
  final parts = <String>[];
  if (stats.audioCodec != null && stats.audioCodec!.isNotEmpty) {
    parts.add(stats.audioCodec!.toUpperCase());
  }
  final rate = stats.audioSampleRate;
  if (rate != null && rate > 0) {
    final khz = rate / 1000;
    final digits = khz == khz.roundToDouble() ? 0 : 1;
    parts.add('${khz.toStringAsFixed(digits)} kHz');
  }
  return parts.isEmpty ? null : parts.join(' · ');
}

String _decodeText(PiliStatsMetadata metadata, PiliMpvStats stats) {
  final shader = _shaderShort(metadata);
  final hardware = _hwdecLabel(stats);
  return shader == null ? hardware : '$hardware · $shader';
}

String? _shaderShort(PiliStatsMetadata metadata) {
  final label = metadata.shaderLabel.trim();
  if (label.isEmpty || label == '原画关闭') return null;
  final first = label.split(' · ').first.trim();
  return first.isEmpty ? null : first;
}

String _hwdecLabel(PiliMpvStats stats) {
  final current = stats.hwdecCurrent;
  final interop = stats.hwdecInterop;
  if (current == null || current == 'no' || current == 'auto-safe') {
    return interop != null && interop.isNotEmpty
        ? '$interop · 硬件解码'
        : '软件解码';
  }
  if (stats.gpuDumbMode == 'yes') return '$current · 软件回读';
  if (interop != null && interop.isNotEmpty) return '$current · 零拷贝直通';
  return '$current · 硬件解码';
}

String _cdnNode(String url) {
  if (url.isEmpty) return '未知';
  final host = Uri.tryParse(url)?.host ?? '';
  if (host.isEmpty) return '未知';
  final parts = host.split('.');
  if (parts.length < 2) return host;
  if (host.contains('bilivideo')) return parts.first;
  final clean = host.startsWith('www.') ? host.substring(4) : host;
  return _middleEllipsis(clean, 30);
}

String _middleEllipsis(String value, int max) {
  if (value.length <= max) return value;
  final head = (max ~/ 2) - 1;
  final tail = max - head - 1;
  return '${value.substring(0, head)}…${value.substring(value.length - tail)}';
}

String _danmakuText(PiliStatsMetadata metadata) {
  final offset = metadata.danmakuOffset;
  final offsetText = offset == null || offset == Duration.zero
      ? ''
      : ' · ${offset.inMilliseconds >= 0 ? '+' : ''}'
            '${(offset.inMilliseconds / 1000).toStringAsFixed(1)}s';
  return '${metadata.activeDanmaku} 活跃 · '
      '${metadata.totalDanmaku} 池$offsetText';
}

String _dropBreakdown(
  PiliMpvStats stats, {
  required double dropsPerSecond,
}) {
  final vo = stats.frameDropCount ?? 0;
  final dec = stats.decoderFrameDropCount ?? 0;
  final delayed = stats.voDelayedFrameCount ?? 0;
  final base = 'VO $vo · 解码 $dec · 延迟 $delayed';
  if (dropsPerSecond > 0) {
    return '$base · 实时 ${dropsPerSecond.toStringAsFixed(1)}/s';
  }
  return base;
}

String _snapshotText(
  PiliStatsMetadata metadata,
  PiliMpvStats stats, {
  double dropsPerSecond = 0,
}) {
  final effectiveFps =
      (stats.estimatedFps != null && stats.estimatedFps! > 0)
      ? stats.estimatedFps
      : stats.containerFps;
  final buffer = StringBuffer()
    ..writeln('Kirami 遥测')
    ..writeln('管线：${metadata.pipelineLabel}')
    ..writeln('网速：${_speed(stats.cacheSpeed)}')
    ..writeln(
      '缓冲：${_bufferSeconds(stats.cacheDuration).toStringAsFixed(1)} s · '
      '${_bytes(stats.cacheBytes)}',
    )
    ..writeln(
      '帧率：${_fps(effectiveFps)} · '
      '丢帧 ${stats.totalDroppedFrames}（${_dropBreakdown(stats, dropsPerSecond: dropsPerSecond)}）',
    )
    ..writeln('画面：${_videoSize(stats)} · 视口 ${_viewport(metadata)}')
    ..writeln(
      '视频：${_codecAndBitrate(stats.videoCodec, stats.videoBitrate)}',
    );
  final audio = _audioText(stats);
  if (audio != null) buffer.writeln('音频：$audio');
  buffer
    ..writeln('解码：${_decodeText(metadata, stats)}')
    ..writeln('节点：${_cdnNode(metadata.streamUrl)}');
  if (metadata.danmakuVisible) {
    buffer.writeln('弹幕：${_danmakuText(metadata)}');
  }
  if (metadata.loopbackUsedBytes != null) {
    buffer.writeln(
      '环回预取：${_bytes(metadata.loopbackUsedBytes)} / '
      '${_bytes(metadata.loopbackLimitBytes)}',
    );
  }
  if (metadata.streamInfo.isNotEmpty) {
    buffer.writeln('流信息：${metadata.streamInfo}');
  }
  if (metadata.copyLink.isNotEmpty) {
    buffer.writeln('链接：${metadata.copyLink}');
  }
  return buffer.toString();
}
