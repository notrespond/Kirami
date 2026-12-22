import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/bili_subtitle.dart';
import '../constants/api_constants.dart';
import 'danmaku_mask_parser.dart';

enum DanmakuMaskStatus { unavailable, idle, loading, active, error }

extension DanmakuMaskStatusInfo on DanmakuMaskStatus {
  String get label => switch (this) {
    DanmakuMaskStatus.unavailable => '当前视频无蒙版',
    DanmakuMaskStatus.idle => '已就绪',
    DanmakuMaskStatus.loading => '加载中',
    DanmakuMaskStatus.active => '已生效',
    DanmakuMaskStatus.error => '蒙版加载失败',
  };
}

/// Fetches Bilibili `.webmask` index + active 10-second segments on demand via
/// HTTP Range requests, decodes frames inside `Isolate.run`, and bounds memory
/// to at most 3 decoded segments.
class DanmakuMaskController extends ChangeNotifier {
  DanmakuMaskController({Dio? dio, int Function()? nowMs})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 6),
              receiveTimeout: const Duration(seconds: 10),
              responseType: ResponseType.bytes,
            ),
          ),
      _nowMsOverride = nowMs {
    _clock.start();
  }

  static const int maxCachedSegments = 3;
  static const int _prefetchLeadMs = 2500;

  /// Maximum forward lead of the local prediction clock relative to the last
  /// real player position sample, so a stalled player never lets the mask run
  /// far ahead of the picture.
  static const int maxPredictionAheadMs = 250;

  /// Prediction refresh cap, independent of the mask metadata `fps`.
  static const int maxPredictionHz = 30;

  /// First probe covers the 16-byte header plus up to 255 segment index
  /// entries (16 + 255 * 16 = 4096 bytes), avoiding a second RTT for the vast
  /// majority of `.webmask` files.
  static const int initialProbeBytes = 4096;

  /// Cooldowns applied after consecutive failures of the same segment; after
  /// the third retry still fails, the segment is abandoned until `reset` or
  /// the mask toggle is re-enabled.
  static const List<int> _segmentRetryDelaysMs = [2000, 6000, 15000];

  final Dio _dio;
  final int Function()? _nowMsOverride;
  final Stopwatch _clock = Stopwatch();
  final ValueNotifier<DanmakuMaskFrame?> currentFrame = ValueNotifier(null);

  BiliDanmakuMaskMeta? _meta;
  bool _enabled = false;
  DanmakuMaskStatus _status = DanmakuMaskStatus.unavailable;
  List<WebmaskSegmentEntry> _index = const [];
  final Map<int, List<DanmakuMaskFrame>> _segmentCache = {};
  final Set<int> _loadingSegments = {};
  final Map<int, int> _failedSegmentAttempts = {};
  final Map<int, int> _failedSegmentRetryAtMs = {};
  CancelToken? _cancel;
  int _generation = 0;
  bool _indexLoaded = false;
  bool _indexLoading = false;
  bool _disposed = false;
  Duration _lastPosition = Duration.zero;
  int _lastAccessedSegIdx = -1;
  bool _playing = false;
  bool _buffering = false;
  double _playbackRate = 1.0;
  int? _anchorPosMs;
  int _anchorClockMs = 0;
  int? _lastPredictionMs;
  Timer? _predictionTimer;

  DanmakuMaskStatus get status => _status;
  bool get enabled => _enabled;
  bool get hasMetadata => _meta != null;
  int get cachedSegmentCount => _segmentCache.length;

  /// Prediction tick interval: bounded by metadata `fps` and never faster
  /// than [maxPredictionHz].
  int get predictionIntervalMs {
    final rawFps = _meta?.fps ?? 0;
    final effectiveFps = rawFps > 0
        ? math.min(rawFps, maxPredictionHz)
        : maxPredictionHz;
    return (1000 / effectiveFps).ceil();
  }

  int _nowMs() => _nowMsOverride?.call() ?? _clock.elapsedMilliseconds;

  bool get _canApplyPosition =>
      _enabled && _meta != null && _indexLoaded && _index.isNotEmpty;

  bool get _canPredict =>
      _canApplyPosition &&
      !_disposed &&
      _status == DanmakuMaskStatus.active &&
      _playing &&
      !_buffering;

  int _predictedMsNow() {
    final anchor = _anchorPosMs ?? _lastPosition.inMilliseconds;
    final elapsed = math.max(0, _nowMs() - _anchorClockMs);
    final delta = (elapsed * _playbackRate).floor();
    return anchor + math.min(delta, maxPredictionAheadMs);
  }

  void _reanchorToPredictedNow() {
    _anchorPosMs = _predictedMsNow();
    _anchorClockMs = _nowMs();
  }

  void _freezeAnchor() {
    if (_anchorPosMs == null) return;
    _anchorPosMs = _predictedMsNow();
    _anchorClockMs = _nowMs();
  }

  /// Keeps the prediction ticker in sync with playback state; stops and
  /// freezes the anchor immediately on pause, buffering, seek/loading or exit.
  void _syncPredictionTimer() {
    if (_canPredict) {
      if (_predictionTimer == null) {
        _anchorPosMs ??= _lastPosition.inMilliseconds;
        _anchorClockMs = _nowMs();
        _lastPredictionMs = null;
        _predictionTimer = Timer.periodic(
          Duration(milliseconds: predictionIntervalMs),
          (_) => _onPredictionTick(),
        );
      }
      return;
    }
    final timer = _predictionTimer;
    if (timer != null) {
      _freezeAnchor();
      timer.cancel();
      _predictionTimer = null;
      _lastPredictionMs = null;
    }
  }

  void _onPredictionTick() {
    if (!_canPredict) {
      _syncPredictionTimer();
      return;
    }
    final predictedMs = _predictedMsNow();
    if (predictedMs == _lastPredictionMs) return;
    _lastPredictionMs = predictedMs;
    _lastPosition = Duration(milliseconds: predictedMs);
    _renderPosition(predictedMs);
  }

  /// Syncs player playback flags and rate used by the local prediction clock.
  void setPlaybackState({
    required bool playing,
    required bool buffering,
    double? rate,
  }) {
    if (_disposed) return;
    final wasPredicting = _predictionTimer != null;
    final nextRate = rate != null && rate.isFinite && rate > 0
        ? rate
        : _playbackRate;
    if (wasPredicting && nextRate != _playbackRate) {
      _reanchorToPredictedNow();
    }
    _playing = playing;
    _buffering = buffering;
    _playbackRate = nextRate;
    if (!_canPredict && wasPredicting) {
      _freezeAnchor();
    } else if (_anchorPosMs == null) {
      _anchorPosMs = _lastPosition.inMilliseconds;
      _anchorClockMs = _nowMs();
    }
    _syncPredictionTimer();
  }

  void setMetadata(BiliDanmakuMaskMeta? meta) {
    if (_disposed) return;
    if (_meta?.maskUrl == meta?.maskUrl && _meta?.cid == meta?.cid) return;
    _clearData();
    _meta = meta;
    if (meta == null) {
      _setStatus(DanmakuMaskStatus.unavailable);
      return;
    }
    if (!_enabled) {
      _setStatus(DanmakuMaskStatus.idle);
      return;
    }
    unawaited(_ensureIndexLoaded());
  }

  void setEnabled(bool value) {
    if (_disposed || _enabled == value) return;
    _enabled = value;
    if (!value) {
      _syncPredictionTimer();
      _cancel?.cancel('mask_disabled');
      _cancel = null;
      _loadingSegments.clear();
      _indexLoading = false;
      currentFrame.value = null;
      _setStatus(
        _meta == null ? DanmakuMaskStatus.unavailable : DanmakuMaskStatus.idle,
      );
      return;
    }
    _resetSegmentFailures();
    if (_meta == null) {
      _setStatus(DanmakuMaskStatus.unavailable);
      return;
    }
    if (_indexLoaded) {
      _setStatus(DanmakuMaskStatus.active);
      updatePosition(_lastPosition);
    } else {
      unawaited(_ensureIndexLoaded());
    }
  }

  void reset() {
    _clearData();
    _meta = null;
    _setStatus(DanmakuMaskStatus.unavailable);
  }

  void _clearData() {
    _generation++;
    _predictionTimer?.cancel();
    _predictionTimer = null;
    _lastPredictionMs = null;
    _anchorPosMs = null;
    _anchorClockMs = 0;
    _cancel?.cancel('mask_reset');
    _cancel = null;
    _index = const [];
    _segmentCache.clear();
    _loadingSegments.clear();
    _resetSegmentFailures();
    _lastAccessedSegIdx = -1;
    _indexLoaded = false;
    _indexLoading = false;
    currentFrame.value = null;
  }

  void _resetSegmentFailures() {
    _failedSegmentAttempts.clear();
    _failedSegmentRetryAtMs.clear();
  }

  void updatePosition(Duration position) {
    _lastPosition = position;
    _anchorPosMs = position.inMilliseconds;
    _anchorClockMs = _nowMs();
    _lastPredictionMs = null;
    if (!_canApplyPosition) {
      if (currentFrame.value != null) currentFrame.value = null;
      _syncPredictionTimer();
      return;
    }
    _renderPosition(position.inMilliseconds);
    _syncPredictionTimer();
  }

  void _renderPosition(int posMs) {
    final segIdx = _segmentIndexFor(posMs);
    if (segIdx < 0) return;

    final frames = _segmentCache[segIdx];
    if (frames != null) {
      if (segIdx != _lastAccessedSegIdx) {
        _segmentCache.remove(segIdx);
        _segmentCache[segIdx] = frames;
        _lastAccessedSegIdx = segIdx;
      }
      final frame = _frameAt(frames, posMs);
      if (!identical(currentFrame.value, frame)) {
        currentFrame.value = frame;
      }
      if (_status != DanmakuMaskStatus.active) {
        _setStatus(DanmakuMaskStatus.active);
      }
      // Prefetch next segment shortly before crossing the segment boundary.
      final nextIdx = segIdx + 1;
      if (nextIdx < _index.length &&
          _index[nextIdx].timeMs - posMs <= _prefetchLeadMs &&
          !_segmentCache.containsKey(nextIdx)) {
        _tryLoadSegment(nextIdx);
      }
    } else {
      // Seeked into an uncached segment: immediately drop the stale previous
      // frame so the old silhouette does not keep clipping the new position.
      if (currentFrame.value != null) currentFrame.value = null;
      if (!_isSegmentExhausted(segIdx)) {
        _setStatus(DanmakuMaskStatus.loading);
        _tryLoadSegment(segIdx);
      } else {
        _setStatus(DanmakuMaskStatus.error);
      }
    }
  }

  bool _isSegmentExhausted(int segIdx) {
    return (_failedSegmentAttempts[segIdx] ?? 0) > _segmentRetryDelaysMs.length;
  }

  void _tryLoadSegment(int segIdx) {
    if (!_enabled || _isSegmentExhausted(segIdx)) return;
    final retryAt = _failedSegmentRetryAtMs[segIdx];
    if (retryAt != null && _nowMs() < retryAt) return;
    unawaited(_loadSegment(segIdx));
  }

  void _recordSegmentFailure(int segIdx) {
    final attempts = (_failedSegmentAttempts[segIdx] ?? 0) + 1;
    _failedSegmentAttempts[segIdx] = attempts;
    if (attempts > _segmentRetryDelaysMs.length) {
      _failedSegmentRetryAtMs.remove(segIdx);
      if (_segmentIndexFor(_lastPosition.inMilliseconds) == segIdx) {
        _setStatus(DanmakuMaskStatus.error);
      }
      return;
    }
    _failedSegmentRetryAtMs[segIdx] =
        _nowMs() + _segmentRetryDelaysMs[attempts - 1];
  }

  Future<void> _ensureIndexLoaded() async {
    final meta = _meta;
    if (!_enabled || meta == null || _indexLoaded || _indexLoading) return;
    final gen = _generation;
    final cancel = _cancel ??= CancelToken();
    _indexLoading = true;
    _setStatus(DanmakuMaskStatus.loading);
    try {
      final headerResp = await _dio.get<List<int>>(
        meta.maskUrl,
        options: Options(
          responseType: ResponseType.bytes,
          headers: {
            ...ApiConstants.headers,
            'Range': 'bytes=0-${initialProbeBytes - 1}',
          },
          validateStatus: (s) => s == 200 || s == 206,
        ),
        cancelToken: cancel,
      );
      if (_disposed || gen != _generation || cancel.isCancelled) return;
      final raw = Uint8List.fromList(headerResp.data ?? const []);
      final header = WebmaskHeader.tryParse(raw);
      if (header == null || header.segmentCount <= 0) {
        _setStatus(DanmakuMaskStatus.error);
        return;
      }

      // Some servers ignore Range and return 200 with the full file, in which
      // case the probe already contains the index table.
      final totalLength =
          _parseTotalLength(headerResp.headers.value('content-range')) ??
          (headerResp.statusCode == 200 ? raw.length : null);
      final Uint8List indexBytes;
      if (raw.length >= header.indexEndOffset) {
        indexBytes = Uint8List.sublistView(
          raw,
          WebmaskHeader.byteLength,
          header.indexEndOffset,
        );
      } else {
        final idxResp = await _dio.get<List<int>>(
          meta.maskUrl,
          options: Options(
            responseType: ResponseType.bytes,
            headers: {
              ...ApiConstants.headers,
              'Range':
                  'bytes=${WebmaskHeader.byteLength}-${header.indexEndOffset - 1}',
            },
            validateStatus: (s) => s == 200 || s == 206,
          ),
          cancelToken: cancel,
        );
        if (_disposed || gen != _generation || cancel.isCancelled) return;
        indexBytes = Uint8List.fromList(idxResp.data ?? const []);
      }

      final entries = WebmaskParser.parseIndexTable(
        indexBytes,
        segmentCount: header.segmentCount,
        totalFileLength: totalLength,
      );
      if (entries.isEmpty) {
        _setStatus(DanmakuMaskStatus.error);
        return;
      }
      _index = entries;
      _indexLoaded = true;
      _setStatus(DanmakuMaskStatus.loading);
      updatePosition(_lastPosition);
    } catch (error) {
      if (_disposed || gen != _generation || cancel.isCancelled) return;
      debugPrint('[danmaku-mask] index load failed: $error');
      _setStatus(DanmakuMaskStatus.error);
    } finally {
      if (!_disposed && gen == _generation) {
        _indexLoading = false;
      }
    }
  }

  Future<void> _loadSegment(int segIdx) async {
    final meta = _meta;
    if (!_enabled ||
        meta == null ||
        segIdx < 0 ||
        segIdx >= _index.length ||
        _segmentCache.containsKey(segIdx) ||
        !_loadingSegments.add(segIdx)) {
      return;
    }
    final entry = _index[segIdx];
    final gen = _generation;
    final cancel = _cancel ??= CancelToken();
    try {
      final rangeHeader =
          entry.endOffset != null && entry.endOffset! > entry.offset
          ? 'bytes=${entry.offset}-${entry.endOffset! - 1}'
          : 'bytes=${entry.offset}-';
      final resp = await _dio.get<List<int>>(
        meta.maskUrl,
        options: Options(
          responseType: ResponseType.bytes,
          headers: {...ApiConstants.headers, 'Range': rangeHeader},
          validateStatus: (s) => s == 200 || s == 206,
        ),
        cancelToken: cancel,
      );
      if (_disposed || gen != _generation || cancel.isCancelled) return;
      final bytes = Uint8List.fromList(resp.data ?? const []);
      final frames = await Isolate.run(
        () => WebmaskParser.decodeSegment(bytes),
      );
      if (_disposed || gen != _generation || cancel.isCancelled) return;
      if (frames.isEmpty) {
        _recordSegmentFailure(segIdx);
        return;
      }

      _failedSegmentAttempts.remove(segIdx);
      _failedSegmentRetryAtMs.remove(segIdx);
      _segmentCache.remove(segIdx);
      _segmentCache[segIdx] = frames;
      _lastAccessedSegIdx = segIdx;
      while (_segmentCache.length > maxCachedSegments) {
        final evicted = _segmentCache.keys.first;
        _segmentCache.remove(evicted);
        if (_lastAccessedSegIdx == evicted) _lastAccessedSegIdx = -1;
      }
      _setStatus(DanmakuMaskStatus.active);
      final posMs = _lastPosition.inMilliseconds;
      if (_segmentIndexFor(posMs) == segIdx) {
        final frame = _frameAt(frames, posMs);
        if (!identical(currentFrame.value, frame)) {
          currentFrame.value = frame;
        }
      }
    } catch (error) {
      if (_disposed || gen != _generation || cancel.isCancelled) return;
      debugPrint('[danmaku-mask] segment $segIdx load failed: $error');
      _recordSegmentFailure(segIdx);
    } finally {
      if (!_disposed && gen == _generation) {
        _loadingSegments.remove(segIdx);
      }
    }
  }

  int _segmentIndexFor(int posMs) {
    if (_index.isEmpty) return -1;
    var low = 0;
    var high = _index.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (_index[mid].timeMs <= posMs) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return (low - 1).clamp(0, _index.length - 1);
  }

  static DanmakuMaskFrame? _frameAt(List<DanmakuMaskFrame> frames, int posMs) {
    if (frames.isEmpty) return null;
    var low = 0;
    var high = frames.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (frames[mid].ptsMs <= posMs) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    final idx = (low - 1).clamp(0, frames.length - 1);
    return frames[idx];
  }

  static int? _parseTotalLength(String? contentRange) {
    if (contentRange == null) return null;
    final slash = contentRange.lastIndexOf('/');
    if (slash < 0 || slash + 1 >= contentRange.length) return null;
    return int.tryParse(contentRange.substring(slash + 1).trim());
  }

  void _setStatus(DanmakuMaskStatus next) {
    if (_status == next) return;
    _status = next;
    _syncPredictionTimer();
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _clearData();
    _clock.stop();
    currentFrame.dispose();
    super.dispose();
  }
}
