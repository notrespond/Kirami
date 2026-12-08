import 'dart:async';
import 'dart:ui' show FramePhase, FrameTiming;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// TEMPORARY PROFILE-ONLY DIAGNOSTIC. Remove this file and its call sites
/// after the first-frame investigation is complete.
///
/// Enable with `flutter run -d windows --profile` (kProfileMode), or explicitly
/// with `--dart-define=FIRST_FRAME_PROFILE=true`.
class FirstFrameProfiler {
  FirstFrameProfiler._();

  static final FirstFrameProfiler instance = FirstFrameProfiler._();

  static const bool _enabled =
      kProfileMode ||
      bool.fromEnvironment('FIRST_FRAME_PROFILE', defaultValue: false);

  bool get enabled => _enabled;

  final Stopwatch _watch = Stopwatch();
  final List<String> _setSizeCalls = <String>[];
  final Map<String, int> _buildSources = <String, int>{};
  final Map<String, int> _stages = <String, int>{};
  final List<String> _spikes = <String>[];
  final List<String> _userMarks = <String>[];
  final List<({int ms, String stage})> _timeline = <({int ms, String stage})>[];
  final Map<String, int> _httpBytes = <String, int>{};
  final List<String> _httpLines = <String>[];
  final List<String> _parseLines = <String>[];
  final List<String> _mpvOps = <String>[];
  final List<String> _storageLines = <String>[];
  final Map<String, ({int count, int totalUs, int maxUs})> _buildCosts =
      <String, ({int count, int totalUs, int maxUs})>{};
  Timer? _endTimer;
  SchedulerBinding? _binding;
  TimingsCallback? _timingCallback;

  bool _collecting = false;
  int _session = 0;
  int _builds = 0;
  int _frames = 0;
  int _ui16 = 0;
  int _ui33 = 0;
  int _ui50 = 0;
  int _raster16 = 0;
  int _raster33 = 0;
  int _raster50 = 0;
  double _maxUi = 0;
  double _maxRaster = 0;
  int _maxUiAt = 0;
  int _maxRasterAt = 0;
  String _maxUiStage = 'idle';
  String _maxRasterStage = 'idle';
  Duration _window = const Duration(seconds: 6);
  String _label = 'open';
  String? _codec;
  String? _hwdec;
  String? _videoSize;
  String? _fps;
  bool? _dash;
  String? _mediaLine;

  void start({
    String label = 'open',
    Duration duration = const Duration(seconds: 6),
  }) {
    if (!_enabled) return;
    if (_collecting) finish();
    _session++;
    _label = label;
    _window = duration;
    _watch
      ..reset()
      ..start();
    _setSizeCalls.clear();
    _buildSources.clear();
    _buildCosts.clear();
    _stages.clear();
    _spikes.clear();
    _userMarks.clear();
    _timeline.clear();
    _httpBytes.clear();
    _httpLines.clear();
    _parseLines.clear();
    _mpvOps.clear();
    _storageLines.clear();
    _builds = 0;
    _frames = 0;
    _ui16 = 0;
    _ui33 = 0;
    _ui50 = 0;
    _raster16 = 0;
    _raster33 = 0;
    _raster50 = 0;
    _maxUi = 0;
    _maxRaster = 0;
    _maxUiAt = 0;
    _maxRasterAt = 0;
    _maxUiStage = 'idle';
    _maxRasterStage = 'idle';
    _codec = null;
    _hwdec = null;
    _videoSize = null;
    _fps = null;
    _dash = null;
    _mediaLine = null;
    _collecting = true;
    _timeline.add((ms: 0, stage: 'session_start'));
    final binding = SchedulerBinding.instance;
    _binding = binding;
    void onTimings(List<FrameTiming> timings) => _onTimings(timings);
    _timingCallback = onTimings;
    binding.addTimingsCallback(onTimings);
    _endTimer = Timer(_window, finish);
    _print(
      '[ffp] start session=$_session label=$label '
      'window=${_window.inMilliseconds}ms',
    );
  }

  void startIfIdle({
    String label = 'open',
    Duration duration = const Duration(seconds: 6),
  }) {
    if (!_enabled || _collecting) return;
    start(label: label, duration: duration);
  }

  /// Manual F8/F9 marker from the profile-only driver.
  void markUser(String label) {
    if (!_collecting) return;
    _userMarks.add('+${_watch.elapsedMilliseconds}ms $label');
    mark('user_$label', detail: 'manual keyboard marker');
  }

  void mark(String stage, {int? milliseconds, String? detail}) {
    if (!_enabled) return;
    final ms = milliseconds ?? _watch.elapsedMilliseconds;
    if (_collecting) {
      _stages[stage] = ms;
      _timeline.add((ms: ms, stage: stage));
    }
    _print(
      '[ffp] stage phase=$stage ms=$ms'
      '${_collecting ? '' : ' late=true'}'
      '${detail == null ? '' : ' detail=$detail'}',
    );
  }

  /// Times an awaited operation without changing its result or errors.
  Future<T> timeAsync<T>(String name, Future<T> Function() action) async {
    if (!_enabled) return action();
    final watch = Stopwatch()..start();
    try {
      return await action();
    } finally {
      watch.stop();
      recordMpvOp(name, watch.elapsedMicroseconds / 1000.0);
    }
  }

  void recordMpvOp(String name, double milliseconds) {
    if (!_enabled) return;
    final line = '$name=${milliseconds.toStringAsFixed(2)}ms';
    if (_collecting) _mpvOps.add(line);
    _print(
      '[ffp] mpv-op at=+${_watch.elapsedMilliseconds}ms $line'
      '${_collecting ? '' : ' late=true'}',
    );
  }

  void recordHttp(String path, {required int? bytes, required int totalMs}) {
    if (!_collecting) return;
    final size = bytes ?? -1;
    _httpBytes[path] = size;
    final line = 'path=$path bytes=$size totalMs=$totalMs';
    _httpLines.add(line);
    _print('[ffp] http $line');
  }

  /// Response body size recorded by the last matching [recordHttp] call.
  int? bytesForPath(String path) => _httpBytes[path];

  void recordParse(
    String name, {
    required double milliseconds,
    int? bytes,
    String? detail,
  }) {
    if (!_collecting) return;
    final line =
        'name=$name ms=${milliseconds.toStringAsFixed(2)}'
        '${bytes == null ? '' : ' bytes=$bytes'}'
        '${detail == null ? '' : ' detail=$detail'}';
    _parseLines.add(line);
    _print('[ffp] parse $line');
  }

  void recordStorage(
    String name, {
    required double syncMs,
    required int totalMs,
    required int bytes,
    int? count,
  }) {
    if (!_collecting) return;
    final line =
        'name=$name syncMs=${syncMs.toStringAsFixed(2)} '
        'totalMs=$totalMs bytes=$bytes'
        '${count == null ? '' : ' count=$count'}';
    _storageLines.add(line);
    _print('[ffp] storage $line');
  }

  void recordMedia({
    String? videoCodec,
    String? pixelFormat,
    String? audioCodec,
    String? hwdecCurrent,
    int? subtitleTracks,
    String? colorMatrix,
    String? gamma,
  }) {
    if (!_enabled) return;
    final line =
        'video=${videoCodec ?? '?'} pixelformat=${pixelFormat ?? '?'} '
        'audio=${audioCodec ?? '?'} hwdec=${hwdecCurrent ?? '?'} '
        'subtitles=${subtitleTracks ?? -1} '
        'matrix=${colorMatrix ?? '?'} gamma=${gamma ?? '?'}';
    if (_collecting) _mediaLine = line;
    _print(
      '[ffp] media $line ${_collecting ? '' : 'late=true'} '
      'at=+${_watch.elapsedMilliseconds}ms',
    );
  }

  void recordSetSize(int? width, int? height, {String source = 'renderer'}) {
    if (!_collecting) return;
    final value = width == null || height == null
        ? 'native'
        : '${width}x$height';
    final entry = '+${_watch.elapsedMilliseconds}ms $value ($source)';
    _setSizeCalls.add(entry);
    _print('[ffp] setSize at=$entry');
  }

  void recordBuild(String source) {
    if (!_collecting) return;
    _builds++;
    _buildSources[source] = (_buildSources[source] ?? 0) + 1;
    _print(
      '[ffp] build n=$_builds at=+${_watch.elapsedMilliseconds}ms '
      'source=$source',
    );
  }

  /// Synchronous widget-build cost, measured around the page's `build()`.
  void recordBuildDuration(String source, double milliseconds) {
    if (!_collecting) return;
    _builds++;
    _buildSources[source] = (_buildSources[source] ?? 0) + 1;
    final us = (milliseconds * 1000).round();
    final previous = _buildCosts[source] ?? (count: 0, totalUs: 0, maxUs: 0);
    _buildCosts[source] = (
      count: previous.count + 1,
      totalUs: previous.totalUs + us,
      maxUs: us > previous.maxUs ? us : previous.maxUs,
    );
    _print(
      '[ffp] build n=$_builds at=+${_watch.elapsedMilliseconds}ms '
      'source=$source ms=${milliseconds.toStringAsFixed(2)}',
    );
  }

  void recordCodec({
    String? codec,
    String? hwdec,
    String? videoSize,
    String? fps,
    bool? dash,
  }) {
    if (!_collecting) return;
    _codec = codec;
    _hwdec = hwdec;
    _videoSize = videoSize;
    _fps = fps;
    _dash = dash;
    _print(
      '[ffp] codec codec=$codec hwdec=$hwdec size=$videoSize '
      'fps=$fps dash=$dash',
    );
  }

  void finish() {
    if (!_collecting) return;
    _collecting = false;
    _endTimer?.cancel();
    _endTimer = null;
    final binding = _binding;
    final callback = _timingCallback;
    if (binding != null && callback != null) {
      binding.removeTimingsCallback(callback);
    }
    _binding = null;
    _timingCallback = null;
    _print(
      '[ffp] report session=$_session label=$_label '
      'duration=${_watch.elapsedMilliseconds}ms',
    );
    for (final entry in _stages.entries) {
      _print('[ffp] report stage ${entry.key}=${entry.value}ms');
    }
    _print(
      '[ffp] report setSize count=${_setSizeCalls.length} '
      'calls=${_setSizeCalls.join(' | ')}',
    );
    _print('[ffp] report builds count=$_builds sources=$_buildSources');
    for (final entry in _buildCosts.entries) {
      final value = entry.value;
      final average = value.totalUs / value.count / 1000.0;
      final max = value.maxUs / 1000.0;
      _print(
        '[ffp] report build-cost source=${entry.key} '
        'count=${value.count} avg=${average.toStringAsFixed(2)}ms '
        'max=${max.toStringAsFixed(2)}ms',
      );
    }
    _print(
      '[ffp] report frames total=$_frames '
      'ui16=$_ui16 ui33=$_ui33 ui50=$_ui50 '
      'raster16=$_raster16 raster33=$_raster33 raster50=$_raster50',
    );
    _print(
      '[ffp] report maxUi=${_maxUi.toStringAsFixed(2)}ms@+${_maxUiAt}ms '
      'stage=$_maxUiStage '
      'maxRaster=${_maxRaster.toStringAsFixed(2)}ms@+${_maxRasterAt}ms '
      'stage=$_maxRasterStage',
    );
    _print(
      '[ffp] report codec=$_codec hwdec=$_hwdec size=$_videoSize '
      'fps=$_fps dash=$_dash',
    );
    if (_mediaLine != null) _print('[ffp] report media $_mediaLine');
    for (final line in _httpLines) {
      _print('[ffp] report http $line');
    }
    for (final line in _parseLines) {
      _print('[ffp] report parse $line');
    }
    for (final line in _storageLines) {
      _print('[ffp] report storage $line');
    }
    for (final line in _mpvOps) {
      _print('[ffp] report mpv-op $line');
    }
    _print('[ffp] report userMarks=${_userMarks.join(' | ')}');
    for (final spike in _spikes) {
      _print('[ffp] report spike $spike');
    }
  }

  String _stageAt(int atMs) {
    var stage = 'idle';
    for (final entry in _timeline) {
      if (entry.ms > atMs) break;
      stage = entry.stage;
    }
    return stage;
  }

  void _onTimings(List<FrameTiming> timings) {
    if (!_collecting || timings.isEmpty) return;
    // The callback is delivered after the newest frame finished. Anchor its
    // start to the delivery time minus its own build+raster span, then place
    // older batched frames by their vsync delta. Anchoring the first frame to
    // its vsync alone misattributes long frames that finish much later.
    final deliveredMs = _watch.elapsedMicroseconds / 1000.0;
    final newest = timings.last;
    final newestVsync = newest.timestampInMicroseconds(FramePhase.vsyncStart);
    final newestSpanMs =
        (newest.buildDuration + newest.rasterDuration).inMicroseconds / 1000.0;
    final newestStartMs = deliveredMs - newestSpanMs;
    for (final timing in timings) {
      _frames++;
      final timestampUs = timing.timestampInMicroseconds(FramePhase.vsyncStart);
      final at = (newestStartMs - (newestVsync - timestampUs) / 1000.0).round();
      final ui = timing.buildDuration.inMicroseconds / 1000.0;
      final raster = timing.rasterDuration.inMicroseconds / 1000.0;
      final stage = _stageAt(at);
      if (ui > _maxUi) {
        _maxUi = ui;
        _maxUiAt = at;
        _maxUiStage = stage;
      }
      if (raster > _maxRaster) {
        _maxRaster = raster;
        _maxRasterAt = at;
        _maxRasterStage = stage;
      }
      if (ui > 16) _ui16++;
      if (ui > 33) _ui33++;
      if (ui > 50) _ui50++;
      if (raster > 16) _raster16++;
      if (raster > 33) _raster33++;
      if (raster > 50) _raster50++;
      if (ui > 16 || raster > 16) {
        final spike =
            'at=+${at}ms ui=${ui.toStringAsFixed(2)}ms '
            'raster=${raster.toStringAsFixed(2)}ms stage=$stage';
        _spikes.add(spike);
        _print('[ffp] frame $spike');
      }
    }
  }

  void _print(String message) {
    if (kProfileMode || _enabled) debugPrint(message);
  }
}
