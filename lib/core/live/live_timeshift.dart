import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show debugPrint;

/// HLS/FLV segment arrival makes `seekableEnd` step forward by a whole
/// segment (4-6s in the worst case) while `time-pos` advances continuously.
/// Measured HLS TS playback sits 7-11s behind `seekableEnd` with ~3s segment
/// steps; this 15s hysteresis window leaves headroom for 4-6s segments so
/// normal forward buffering is never mistaken for a user rewind.
const double kLiveEdgeStallEnterSeconds = 15.0;

/// While the user explicitly paused, entering timeshifted once the frozen
/// playback position lags the latest live edge by more than this much.
const double kLiveEdgePauseEnterSeconds = 4.0;

/// Recentered/backward seeks that land within this many seconds of the latest
/// seekable end snap back to the live edge instead of showing a tiny offset.
const double kLiveEdgeSnapSeconds = 2.0;

/// Dragging to this fraction of the timeline (right-edge snap zone) jumps
/// directly back to live edge.
const double kLiveEdgeSnapFraction = 0.98;

/// One-time initial seek alignment threshold after a fresh stream open.
const double kLiveEdgeStartupAlignSeconds = 4.0;

/// Retained for callers that referenced the earlier single 4s threshold; the
/// state machine now uses the explicit pause/stall thresholds above.
const double kLiveEdgeThresholdSeconds = kLiveEdgePauseEnterSeconds;

/// Maximum normal HLS/FLV segment interval before an extrapolated live edge is
/// considered stale. While raw seekable-end lags the monotonic edge within this
/// tolerance the displayed edge keeps advancing; beyond it extrapolation stops
/// and converges back to the physical raw end.
const double kLiveEdgeExtrapolationToleranceSeconds = 8.0;

/// Position arrival tolerance for a pending seek target.
const double kLiveSeekArrivalToleranceSeconds = 1.5;

/// Safety margin kept inside `seekableStart` once `bof-cached` is false
/// (ring-buffer eviction active), so a backward seek near the left edge does
/// not miss an advancing GOP boundary and trigger libmpv's fatal linear seek
/// fallback (`Cannot seek backward in linear streams!`).
const double kLiveSeekEvictionMarginSeconds = 4.0;

/// Maximum time `_onPositionChanged` keeps holding a pending seek target
/// before resynchronizing to libmpv's actual reported playback position.
/// Evaluated on incoming position events (no timer).
const Duration kLiveSeekPendingTimeout = Duration(seconds: 3);

/// A cached window smaller than this is not useful for dragging/rewinding yet,
/// so the timeshift progress bar stays hidden.
const double kMinTimeshiftWindowSeconds = 2.0;

/// Monotonic elapsed-time source used by the live-edge timeline model.
typedef LiveMonotonicNow = Duration Function();

const double kLiveSeekSmallStepSeconds = 5.0;
const double kLiveSeekLargeStepSeconds = 10.0;

/// User-selectable bounded back-buffer tiers for live timeshift playback.
///
/// Estimated durations assume a ~64 MB/min (about 8.5 Mbps) original-quality
/// live bitrate; all labels/estimates come from this single enum mapping.
enum LiveTimeshiftCacheTier {
  off(0, 0, '关闭'),
  mb64(64, 1, '64 MB'),
  mb128(128, 2, '128 MB'),
  mb256(256, 4, '256 MB'),
  mb512(512, 8, '512 MB');

  const LiveTimeshiftCacheTier(
    this.megabytes,
    this.estimatedMinutes,
    this.label,
  );

  final int megabytes;
  final int estimatedMinutes;
  final String label;

  static const LiveTimeshiftCacheTier defaultTier = LiveTimeshiftCacheTier.mb128;

  /// `settings.json` key storing the selected tier in megabytes.
  static const String settingsKey = 'liveTimeshiftCacheMb';

  int get bytes => megabytes * 1024 * 1024;

  int get estimatedSeconds => estimatedMinutes * 60;

  String get estimateLabel =>
      this == LiveTimeshiftCacheTier.off ? '关闭（不回看）' : '约 $estimatedMinutes 分钟';

  /// Safe JSON decoder: missing, non-numeric, fractional, negative or
  /// out-of-range values fall back to the default 128 MB tier.
  static LiveTimeshiftCacheTier fromJsonValue(Object? value) {
    if (value is num && value.isFinite && value == value.roundToDouble()) {
      final mb = value.toInt();
      for (final tier in LiveTimeshiftCacheTier.values) {
        if (tier.megabytes == mb) return tier;
      }
    }
    return defaultTier;
  }
}

/// Single mpv option mapping for the current live timeshift tier.
class LiveTimeshiftPolicy {
  const LiveTimeshiftPolicy._({required this.enabled, required this.mpvOptions});

  final bool enabled;
  final Map<String, String> mpvOptions;

  /// Forward demuxer budget kept bounded regardless of the back-buffer tier.
  static const int forwardBufferBytes = 32 * 1024 * 1024;

  /// Low-latency fallback when timeshift is disabled or lower memory is needed.
  static const int lowLatencyReadaheadSeconds = 10;

  /// Extra ahead-window headroom so a paused live stream keeps buffering up to
  /// the byte cap instead of stopping at the configured estimated duration.
  static const int readaheadHeadroomSeconds = 120;

  static LiveTimeshiftPolicy forTier(
    LiveTimeshiftCacheTier tier, {
    bool lowMemory = false,
  }) {
    if (lowMemory || tier == LiveTimeshiftCacheTier.off) {
      return LiveTimeshiftPolicy._(
        enabled: false,
        mpvOptions: Map.unmodifiable(<String, String>{
          'cache': 'no',
          'cache-on-disk': 'no',
          'force-seekable': 'no',
          'demuxer-max-back-bytes': '0',
          'demuxer-max-bytes': '$forwardBufferBytes',
          'demuxer-readahead-secs': '$lowLatencyReadaheadSeconds',
        }),
      );
    }
    final readaheadSeconds = tier.estimatedSeconds + readaheadHeadroomSeconds;
    return LiveTimeshiftPolicy._(
      enabled: true,
      mpvOptions: Map.unmodifiable(<String, String>{
        'cache': 'yes',
        'cache-on-disk': 'no',
        'force-seekable': 'yes',
        'demuxer-max-back-bytes': '${tier.bytes}',
        'demuxer-max-bytes': '$forwardBufferBytes',
        'demuxer-readahead-secs': '$readaheadSeconds',
      }),
    );
  }
}

class LiveSeekableRange {
  const LiveSeekableRange({required this.start, required this.end});

  final double start;
  final double end;

  double get duration => end > start ? end - start : 0;
}

/// Parsed `demuxer-cache-state` map from libmpv.
class LiveDemuxerCacheState {
  const LiveDemuxerCacheState({
    this.seekableRanges = const [],
    this.cacheEnd = 0,
    this.cacheDuration = 0,
    this.eof = false,
    this.idle = false,
    this.bofCached = true,
  });

  final List<LiveSeekableRange> seekableRanges;
  final double cacheEnd;
  final double cacheDuration;
  final bool eof;
  final bool idle;
  final bool bofCached;

  /// Deterministically picks the range containing [positionSeconds], falling
  /// back to the main continuous back-buffer segment (largest duration, then
  /// latest end). Never depends on the order mpv lists temporary split ranges.
  LiveSeekableRange? selectRange(double positionSeconds) {
    if (seekableRanges.isEmpty) return null;
    final sorted = List<LiveSeekableRange>.of(seekableRanges)
      ..sort((a, b) {
        final start = a.start.compareTo(b.start);
        return start != 0 ? start : a.end.compareTo(b.end);
      });
    LiveSeekableRange? containing;
    for (final range in sorted) {
      final contains =
          positionSeconds >= range.start - 0.05 &&
          positionSeconds <= range.end + 0.05;
      if (!contains) continue;
      if (containing == null ||
          range.duration > containing.duration ||
          (range.duration == containing.duration &&
              (range.end > containing.end ||
                  (range.end == containing.end &&
                      range.start < containing.start)))) {
        containing = range;
      }
    }
    if (containing != null) return containing;
    var main = sorted.first;
    for (final range in sorted.skip(1)) {
      if (range.duration > main.duration ||
          (range.duration == main.duration &&
              (range.end > main.end ||
                  (range.end == main.end && range.start < main.start)))) {
        main = range;
      }
    }
    return main;
  }

  /// Returns null for unavailable/malformed values; callers must surface a
  /// degraded `LiveTimeshiftUnavailable` state instead of crashing or silently
  /// pretending timeshift works.
  static LiveDemuxerCacheState? tryParse(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } catch (error) {
      debugPrint('[live-timeshift] demuxer-cache-state parse failed: $error');
      return null;
    }
    if (decoded is! Map) {
      debugPrint('[live-timeshift] demuxer-cache-state is not a map');
      return null;
    }
    final ranges = <LiveSeekableRange>[];
    final rawRanges = decoded['seekable-ranges'];
    if (rawRanges is List) {
      for (final item in rawRanges) {
        if (item is! Map) continue;
        final start = _asDouble(item['start']);
        final end = _asDouble(item['end']);
        if (start != null &&
            end != null &&
            start.isFinite &&
            end.isFinite &&
            end > start) {
          ranges.add(LiveSeekableRange(start: start, end: end));
        }
      }
    }
    return LiveDemuxerCacheState(
      seekableRanges: List.unmodifiable(ranges),
      cacheEnd: _asDouble(decoded['cache-end']) ?? 0,
      cacheDuration: _asDouble(decoded['cache-duration']) ?? 0,
      eof: decoded['eof'] == true,
      idle: decoded['idle'] == true,
      bofCached: decoded['bof-cached'] is bool
          ? decoded['bof-cached'] as bool
          : true,
    );
  }

  static double? _asDouble(Object? value) =>
      value is num && value.isFinite ? value.toDouble() : null;
}

/// Pure PTS-relative math for a live cache window. Works with any non-zero
/// starting PTS (for example HLS fMP4 starts at 3.06s or 14500s).
class LiveTimeshiftWindow {
  const LiveTimeshiftWindow({
    required this.seekableStart,
    required this.seekableEnd,
    required this.positionSeconds,
  });

  final double seekableStart;
  final double seekableEnd;
  final double positionSeconds;

  double get cachedWindowSeconds =>
      seekableStart.isFinite &&
          seekableEnd.isFinite &&
          seekableEnd > seekableStart
      ? seekableEnd - seekableStart
      : 0;

  double get clampedPosition {
    if (cachedWindowSeconds <= 0 || !positionSeconds.isFinite) {
      return seekableStart;
    }
    return positionSeconds
        .clamp(seekableStart, seekableEnd)
        .toDouble();
  }

  double get behindLiveSeconds =>
      cachedWindowSeconds <= 0
      ? 0.0
      : math.max(0.0, seekableEnd - clampedPosition);

  double get progress {
    if (cachedWindowSeconds <= 0) return 1.0;
    return ((clampedPosition - seekableStart) / cachedWindowSeconds)
        .clamp(0.0, 1.0)
        .toDouble();
  }

  double targetForBehind(double behindSeconds) {
    if (cachedWindowSeconds <= 0) return seekableStart;
    final safeBehind = behindSeconds.isFinite
        ? math.max(0.0, behindSeconds)
        : 0.0;
    return (seekableEnd - safeBehind)
        .clamp(seekableStart, seekableEnd)
        .toDouble();
  }

  /// Lower seek bound inside the live cache window. When ring-buffer eviction
  /// is active (`bofCached == false`), keeps a bounded safety margin ahead of
  /// the advancing `seekableStart` GOP boundary.
  double safeSeekStart({required bool bofCached}) {
    if (bofCached || cachedWindowSeconds <= kMinTimeshiftWindowSeconds) {
      return seekableStart;
    }
    final margin = math.min(
      kLiveSeekEvictionMarginSeconds,
      cachedWindowSeconds * 0.15,
    );
    return (seekableStart + margin)
        .clamp(seekableStart, seekableEnd)
        .toDouble();
  }

  double safeTargetForProgress(double progress, {required bool bofCached}) {
    final safeStart = safeSeekStart(bofCached: bofCached);
    final span = seekableEnd > safeStart ? seekableEnd - safeStart : 0.0;
    final fraction = progress.isFinite
        ? progress.clamp(0.0, 1.0).toDouble()
        : 0.0;
    return safeStart + span * fraction;
  }

  double targetForProgress(double progress) {
    final fraction = progress.isFinite
        ? progress.clamp(0.0, 1.0).toDouble()
        : 0.0;
    return seekableStart + cachedWindowSeconds * fraction;
  }

  double behindForProgress(double progress) =>
      cachedWindowSeconds <= 0
      ? 0.0
      : math.min(
          cachedWindowSeconds,
          math.max(0.0, seekableEnd - targetForProgress(progress)),
        );

  double behindForTarget(double target) {
    if (cachedWindowSeconds <= 0 || !target.isFinite) {
      return cachedWindowSeconds <= 0 ? 0.0 : cachedWindowSeconds;
    }
    final clamped = target.clamp(seekableStart, seekableEnd).toDouble();
    return math.max(0.0, seekableEnd - clamped);
  }
}

/// One observation of raw physical bounds plus the smoothed display timeline.
class LiveTimeshiftTimelineFrame {
  const LiveTimeshiftTimelineFrame({
    required this.rawWindow,
    required this.displayWindow,
    required this.estimatedLiveEdge,
    required this.displayStart,
    required this.eof,
    required this.idle,
  });

  /// Unmodified cache bounds for safe seek clamping and buffer validity checks.
  final LiveTimeshiftWindow rawWindow;

  /// Continuous display window: smoothed left boundary and monotonic live edge.
  final LiveTimeshiftWindow displayWindow;
  final double estimatedLiveEdge;
  final double displayStart;
  final bool eof;
  final bool idle;
}

/// Continuous monotonic-clock timeline for live timeshift display.
///
/// The physical `demuxer-cache-state` bounds step forward in segment blocks.
/// This model separates them from the display timeline:
/// - [estimatedLiveEdge] advances continuously at 1.0x monotonic time from the
///   last observed edge, calibrating forward when a new raw end arrives and
///   never moving backward inside the segment tolerance.
/// - [displayStart] advances continuously once full-capacity eviction starts,
///   instead of jumping with every evicted segment block.
/// - Raw bounds remain the only source for seek clamping in [rawWindow].
class LiveTimeshiftTimeline {
  LiveTimeshiftTimeline({LiveMonotonicNow? now})
    : _now = now ?? _createStopwatchNow();

  static LiveMonotonicNow _createStopwatchNow() {
    final stopwatch = Stopwatch()..start();
    return () => stopwatch.elapsed;
  }

  final LiveMonotonicNow _now;
  LiveSeekableRange? _selectedRange;
  double? _estimatedLiveEdge;
  Duration? _lastObservationAt;
  Duration? _lastDataAt;
  double? _lastObservedRawEnd;
  double? _displayStart;
  Duration? _lastStartObservationAt;
  double? _lastRawStart;
  bool _evicting = false;

  double? get estimatedLiveEdge => _estimatedLiveEdge;
  double? get displayStart => _displayStart;
  LiveSeekableRange? get selectedRange => _selectedRange;

  void reset() {
    _selectedRange = null;
    _estimatedLiveEdge = null;
    _lastObservationAt = null;
    _lastDataAt = null;
    _lastObservedRawEnd = null;
    _displayStart = null;
    _lastStartObservationAt = null;
    _lastRawStart = null;
    _evicting = false;
  }

  LiveTimeshiftTimelineFrame? observe({
    required LiveDemuxerCacheState cache,
    required double positionSeconds,
  }) {
    if (!positionSeconds.isFinite) return null;
    final range = _selectRange(cache, positionSeconds);
    if (range == null) return null;
    final now = _now();
    _observeEdge(range, now, eof: cache.eof, idle: cache.idle);
    _observeStart(range, now);
    final edge = _estimatedLiveEdge!;
    final displayStart = math.min(
      math.min(_displayStart ?? range.start, positionSeconds),
      edge,
    );
    final rawWindow = LiveTimeshiftWindow(
      seekableStart: range.start,
      seekableEnd: range.end,
      positionSeconds: positionSeconds,
    );
    final displayWindow = LiveTimeshiftWindow(
      seekableStart: displayStart,
      seekableEnd: edge,
      positionSeconds: positionSeconds,
    );
    return LiveTimeshiftTimelineFrame(
      rawWindow: rawWindow,
      displayWindow: displayWindow,
      estimatedLiveEdge: edge,
      displayStart: displayStart,
      eof: cache.eof,
      idle: cache.idle,
    );
  }

  void _observeEdge(
    LiveSeekableRange range,
    Duration now, {
    required bool eof,
    required bool idle,
  }) {
    final rawEnd = range.end;
    final previousEdge = _estimatedLiveEdge;
    if (previousEdge == null) {
      _estimatedLiveEdge = rawEnd;
      _lastObservationAt = now;
      _lastDataAt = now;
      _lastObservedRawEnd = rawEnd;
      return;
    }
    final previousObservation = _lastObservationAt ?? now;
    final elapsedSeconds =
        math.max(0, (now - previousObservation).inMicroseconds) /
        Duration.microsecondsPerSecond;
    final previousRawEnd = _lastObservedRawEnd ?? rawEnd;
    if (rawEnd > previousRawEnd + 0.001) {
      _lastObservedRawEnd = rawEnd;
      _lastDataAt = now;
    }
    _lastObservationAt = now;
    final candidate = previousEdge + elapsedSeconds;
    final lastDataAt = _lastDataAt ?? now;
    final sinceDataSeconds =
        math.max(0, (now - lastDataAt).inMicroseconds) /
        Duration.microsecondsPerSecond;
    final stale =
        eof ||
        idle ||
        sinceDataSeconds > kLiveEdgeExtrapolationToleranceSeconds ||
        candidate - rawEnd > kLiveEdgeExtrapolationToleranceSeconds;
    if (stale) {
      // Stop extrapolating and converge to the authoritative physical end.
      _estimatedLiveEdge = rawEnd;
      return;
    }
    _estimatedLiveEdge = rawEnd > candidate ? rawEnd : candidate;
  }

  void _observeStart(LiveSeekableRange range, Duration now) {
    final rawStart = range.start;
    if (_displayStart == null) {
      _displayStart = rawStart;
      _lastRawStart = rawStart;
      _lastStartObservationAt = now;
      return;
    }
    final previousObservation = _lastStartObservationAt ?? now;
    var elapsedSeconds =
        math.max(0, (now - previousObservation).inMicroseconds) /
        Duration.microsecondsPerSecond;
    final previousRawStart = _lastRawStart ?? rawStart;
    if (rawStart > previousRawStart + 0.001) {
      if (!_evicting) {
        _evicting = true;
        // Start continuous left-edge motion from the currently displayed
        // boundary instead of jumping with the first evicted segment block.
        elapsedSeconds = 0;
      }
      _lastRawStart = rawStart;
    }
    _lastStartObservationAt = now;
    if (!_evicting) return;
    final candidate = _displayStart! + elapsedSeconds;
    final capped = math.min(candidate, rawStart);
    if (capped > _displayStart!) _displayStart = capped;
  }

  LiveSeekableRange? _selectRange(
    LiveDemuxerCacheState cache,
    double positionSeconds,
  ) {
    final ranges = cache.seekableRanges;
    if (ranges.isEmpty) return null;
    final sorted = List<LiveSeekableRange>.of(ranges)
      ..sort((a, b) {
        final start = a.start.compareTo(b.start);
        return start != 0 ? start : a.end.compareTo(b.end);
      });
    final previous = _selectedRange;
    LiveSeekableRange? familyContaining;
    LiveSeekableRange? bestContaining;
    for (final range in sorted) {
      final contains =
          positionSeconds >= range.start - 0.05 &&
          positionSeconds <= range.end + 0.05;
      if (!contains) continue;
      if (previous != null && _sameRangeFamily(range, previous)) {
        if (familyContaining == null ||
            range.end >= familyContaining.end) {
          familyContaining = range;
        }
      }
      if (bestContaining == null ||
          _isBetterRange(range, bestContaining)) {
        bestContaining = range;
      }
    }
    LiveSeekableRange? chosen = familyContaining ?? bestContaining;
    if (chosen == null && previous != null) {
      LiveSeekableRange? family;
      for (final range in sorted) {
        if (_sameRangeFamily(range, previous)) {
          if (family == null || range.end >= family.end) family = range;
        }
      }
      chosen = family;
    }
    if (chosen == null) {
      var main = sorted.first;
      for (final range in sorted.skip(1)) {
        if (_isBetterRange(range, main)) main = range;
      }
      chosen = main;
    }
    _selectedRange = chosen;
    return chosen;
  }

  bool _sameRangeFamily(LiveSeekableRange a, LiveSeekableRange b) =>
      (a.start - b.start).abs() <= 0.75;

  bool _isBetterRange(LiveSeekableRange a, LiveSeekableRange b) {
    if (a.duration != b.duration) return a.duration > b.duration;
    if (a.end != b.end) return a.end > b.end;
    return a.start < b.start;
  }
}

/// Formats a live lag as a negative `-MM:SS` offset (e.g. `-00:34`).
String formatLiveTimeshiftOffset(double behindSeconds) {
  final totalSeconds = (!behindSeconds.isFinite || behindSeconds <= 0)
      ? 0
      : behindSeconds.round();
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  String twoDigits(int value) => value.toString().padLeft(2, '0');
  if (hours > 0) {
    return '-$hours:${twoDigits(minutes)}:${twoDigits(seconds)}';
  }
  return '-${twoDigits(minutes)}:${twoDigits(seconds)}';
}

sealed class LiveTimeshiftState {
  const LiveTimeshiftState();

  bool get isTimeshifted => false;
}

final class LiveTimeshiftDisabled extends LiveTimeshiftState {
  const LiveTimeshiftDisabled();

  @override
  bool operator ==(Object other) => other is LiveTimeshiftDisabled;

  @override
  int get hashCode => runtimeType.hashCode;
}

final class LiveTimeshiftUnavailable extends LiveTimeshiftState {
  const LiveTimeshiftUnavailable(this.reason);

  final String reason;

  @override
  bool operator ==(Object other) =>
      other is LiveTimeshiftUnavailable && other.reason == reason;

  @override
  int get hashCode => Object.hash(runtimeType, reason);
}

final class LiveTimeshiftAtEdge extends LiveTimeshiftState {
  const LiveTimeshiftAtEdge();

  @override
  bool operator ==(Object other) => other is LiveTimeshiftAtEdge;

  @override
  int get hashCode => runtimeType.hashCode;
}

final class LiveTimeshiftBehind extends LiveTimeshiftState {
  const LiveTimeshiftBehind(this.behindSeconds);

  final double behindSeconds;

  @override
  bool get isTimeshifted => true;

  @override
  bool operator ==(Object other) =>
      other is LiveTimeshiftBehind && other.behindSeconds == behindSeconds;

  @override
  int get hashCode => Object.hash(runtimeType, behindSeconds);
}

final class LiveTimeshiftSeeking extends LiveTimeshiftState {
  const LiveTimeshiftSeeking(this.targetBehindSeconds);

  final double targetBehindSeconds;

  @override
  bool get isTimeshifted => true;

  @override
  bool operator ==(Object other) =>
      other is LiveTimeshiftSeeking &&
      other.targetBehindSeconds == targetBehindSeconds;

  @override
  int get hashCode => Object.hash(runtimeType, targetBehindSeconds);
}

/// Pure timeshift engagement state machine.
///
/// - At the live edge the UI is pinned to 100% / LIVE regardless of forward
///   segment steps; only an explicit user pause beyond the pause threshold or
///   a non-user stall beyond [kLiveEdgeStallEnterSeconds] enters timeshifted.
/// - Once timeshifted, the lag comes directly from the continuous display
///   window supplied by [LiveTimeshiftTimeline], so a 1.0x playback keeps a
///   steady offset while the monotonic live edge advances.
/// - [returnToLiveEdge] clears the engagement immediately; only an explicit
///   return/snap or a reset leaves timeshifted mode.
class LiveTimeshiftTracker {
  bool _engaged = false;
  double? _displayBehindSeconds;

  bool get isEngaged => _engaged;
  double? get displayBehindSeconds => _displayBehindSeconds;

  void reset() {
    _engaged = false;
    _displayBehindSeconds = null;
  }

  /// Locks timeshifted mode for an explicit backward drag/shortcut and anchors
  /// the displayed lag at the requested target.
  void anchorSeek(double targetBehindSeconds) {
    _engaged = true;
    _displayBehindSeconds = targetBehindSeconds.isFinite
        ? math.max(0.0, targetBehindSeconds)
        : 0.0;
  }

  /// Immediately drops timeshifted mode when the user returns to live edge or
  /// drags into the right-edge snap zone.
  void returnToLiveEdge() => reset();

  LiveTimeshiftState update({
    required LiveTimeshiftWindow window,
    required bool userPaused,
    required bool playing,
    required bool alignmentPending,
  }) {
    final duration = window.cachedWindowSeconds;
    if (duration <= 0) {
      return _engaged ? const LiveTimeshiftBehind(0) : const LiveTimeshiftAtEdge();
    }
    final displayBehind = window.behindLiveSeconds;
    if (_engaged) {
      final behind = displayBehind.clamp(0.0, duration).toDouble();
      _displayBehindSeconds = behind;
      return LiveTimeshiftBehind(behind);
    }
    _displayBehindSeconds = null;
    if (alignmentPending) return const LiveTimeshiftAtEdge();
    final shouldEngage = userPaused
        ? displayBehind > kLiveEdgePauseEnterSeconds
        : displayBehind > kLiveEdgeStallEnterSeconds;
    if (!shouldEngage) return const LiveTimeshiftAtEdge();
    _engaged = true;
    _displayBehindSeconds = displayBehind.clamp(0.0, duration).toDouble();
    return LiveTimeshiftBehind(_displayBehindSeconds!);
  }
}

/// Complete immutable UI/state snapshot for live timeshift. The session keeps
/// one `ValueNotifier<LiveTimeshiftSnapshot>` so only the small dock pieces
/// rebuild as cache state/position change.
class LiveTimeshiftSnapshot {
  const LiveTimeshiftSnapshot({
    required this.tier,
    required this.state,
    this.seekableStart = 0,
    this.seekableEnd = 0,
    this.positionSeconds = 0,
    double? estimatedLiveEdge,
    double? displayStart,
  }) :
       // ignore: prefer_initializing_formals
       _estimatedLiveEdge = estimatedLiveEdge,
       // ignore: prefer_initializing_formals
       _displayStart = displayStart;

  final LiveTimeshiftCacheTier tier;
  final LiveTimeshiftState state;
  final double seekableStart;
  final double seekableEnd;
  final double positionSeconds;
  final double? _estimatedLiveEdge;
  final double? _displayStart;

  /// Continuous display live edge; defaults to the physical end for
  /// directly-constructed snapshots.
  double get estimatedLiveEdge => _estimatedLiveEdge ?? seekableEnd;

  /// Continuous display left boundary; defaults to the physical start.
  double get displayStart => _displayStart ?? seekableStart;

  double get cachedWindowSeconds =>
      math.max(0.0, seekableEnd - seekableStart);

  double get displayWindowSeconds =>
      math.max(0.0, estimatedLiveEdge - displayStart);

  LiveTimeshiftWindow get window => LiveTimeshiftWindow(
    seekableStart: seekableStart,
    seekableEnd: seekableEnd,
    positionSeconds: positionSeconds,
  );

  LiveTimeshiftWindow get displayWindow => LiveTimeshiftWindow(
    seekableStart: displayStart,
    seekableEnd: estimatedLiveEdge,
    positionSeconds: positionSeconds,
  );

  double get behindLiveSeconds => switch (state) {
    LiveTimeshiftBehind(:final behindSeconds) =>
      behindSeconds.isFinite ? math.max(0.0, behindSeconds) : 0.0,
    LiveTimeshiftSeeking(:final targetBehindSeconds) =>
      targetBehindSeconds.isFinite ? math.max(0.0, targetBehindSeconds) : 0.0,
    LiveTimeshiftAtEdge() => 0.0,
    _ => displayWindow.behindLiveSeconds,
  };

  double get progress {
    if (state is LiveTimeshiftAtEdge) return 1.0;
    final display = displayWindow;
    final duration = display.cachedWindowSeconds;
    if (!duration.isFinite || duration <= 0) return 0.0;
    final behind = behindLiveSeconds;
    if (!behind.isFinite) return 0.0;
    final safeBehind = behind.clamp(0.0, duration).toDouble();
    return (1.0 - safeBehind / duration).clamp(0.0, 1.0).toDouble();
  }

  bool get enabled => tier != LiveTimeshiftCacheTier.off;

  bool get isTimeshifted => state.isTimeshifted;

  bool get isSeeking => state is LiveTimeshiftSeeking;

  bool get showProgressBar =>
      enabled &&
      cachedWindowSeconds >= kMinTimeshiftWindowSeconds &&
      (state is LiveTimeshiftAtEdge ||
          state is LiveTimeshiftBehind ||
          state is LiveTimeshiftSeeking);

  double? get badgeBehindSeconds => switch (state) {
    LiveTimeshiftBehind(:final behindSeconds) => behindSeconds,
    LiveTimeshiftSeeking(:final targetBehindSeconds) => targetBehindSeconds,
    _ => null,
  };

  String get badgeLabel => isTimeshifted
      ? '${formatLiveTimeshiftOffset(badgeBehindSeconds ?? behindLiveSeconds)} · 回到直播'
      : 'LIVE';

  double behindForFraction(double fraction) =>
      displayWindow.behindForProgress(fraction);

  double targetForFraction(double fraction) =>
      displayWindow.targetForProgress(fraction);

  String? get unavailableReason =>
      state is LiveTimeshiftUnavailable ? (state as LiveTimeshiftUnavailable).reason : null;

  static LiveTimeshiftSnapshot initial(LiveTimeshiftCacheTier tier) {
    if (tier == LiveTimeshiftCacheTier.off) return disabled(tier);
    return unavailable(tier, '等待直播流...');
  }

  static LiveTimeshiftSnapshot disabled(LiveTimeshiftCacheTier tier) =>
      LiveTimeshiftSnapshot(tier: tier, state: const LiveTimeshiftDisabled());

  static LiveTimeshiftSnapshot unavailable(
    LiveTimeshiftCacheTier tier,
    String reason,
  ) => LiveTimeshiftSnapshot(
    tier: tier,
    state: LiveTimeshiftUnavailable(reason),
  );

  @override
  bool operator ==(Object other) =>
      other is LiveTimeshiftSnapshot &&
      other.tier == tier &&
      other.state == state &&
      other.seekableStart == seekableStart &&
      other.seekableEnd == seekableEnd &&
      other.positionSeconds == positionSeconds &&
      other.estimatedLiveEdge == estimatedLiveEdge &&
      other.displayStart == displayStart;

  @override
  int get hashCode => Object.hash(
    tier,
    state,
    seekableStart,
    seekableEnd,
    positionSeconds,
    estimatedLiveEdge,
    displayStart,
  );
}
