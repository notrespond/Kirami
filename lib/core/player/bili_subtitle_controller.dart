import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/bili_subtitle.dart';
import 'bili_playback_service.dart';

@immutable
class ActiveSubtitleFrame {
  const ActiveSubtitleFrame({
    this.primary = '',
    this.secondary = '',
    this.hint = '',
  });

  static const ActiveSubtitleFrame empty = ActiveSubtitleFrame();

  final String primary;
  final String secondary;

  /// Optional non-caption status hint (loading / muted / error). When set,
  /// the overlay renders a compact hint instead of a subtitle.
  final String hint;

  bool get isEmpty => primary.isEmpty && secondary.isEmpty && hint.isEmpty;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ActiveSubtitleFrame &&
          primary == other.primary &&
          secondary == other.secondary &&
          hint == other.hint;

  @override
  int get hashCode => Object.hash(primary, secondary, hint);
}

/// Minimal presentation contract consumed by [BiliSubtitleOverlay] so official
/// Bilibili tracks and the local streaming caption source share one renderer.
abstract class SubtitleOverlaySource implements Listenable {
  ValueListenable<ActiveSubtitleFrame> get activeFrame;
  double get fontSize;
  double get bgOpacity;

  /// `null` preserves legacy unbounded official captions; local streaming
  /// captions return `2` to guarantee at most two visual lines.
  int? get maxPrimaryLines;
}

/// Manages Bilibili CC / AI subtitle tracks, lazy cue loading, bilingual
/// secondary track overlay, and zero-rebuild cue lookup against playback time.
class BiliSubtitleController extends ChangeNotifier
    implements SubtitleOverlaySource {
  BiliSubtitleController({required this.service});

  final BiliPlaybackService service;

  @override
  final ValueNotifier<ActiveSubtitleFrame> activeFrame = ValueNotifier(
    ActiveSubtitleFrame.empty,
  );

  @override
  int? get maxPrimaryLines => null;

  List<BiliSubtitleTrack> _tracks = const [];
  final Map<String, List<BiliSubtitleCue>> _cueCache = {};
  final Set<String> _loadingUrls = {};
  BiliSubtitleTrack? _primaryTrack;
  BiliSubtitleTrack? _secondaryTrack;
  CancelToken? _loadCancel;
  int _generation = 0;
  bool _disposed = false;
  bool _loginRequiredForAi = false;
  String? _error;
  Duration _lastPosition = Duration.zero;

  @override
  double fontSize = 18.0;
  @override
  double bgOpacity = 0.65;
  String preferredLang = '';

  List<BiliSubtitleTrack> get tracks => _tracks;
  BiliSubtitleTrack? get primaryTrack => _primaryTrack;
  BiliSubtitleTrack? get secondaryTrack => _secondaryTrack;
  bool get hasActiveTrack => _primaryTrack != null || _secondaryTrack != null;
  bool get loading => _loadingUrls.isNotEmpty;
  bool get loginRequiredForAi => _loginRequiredForAi;
  String? get error => _error;

  void Function({double? fontSize, double? bgOpacity, String? preferredLang})?
  onPreferencesChanged;

  void applyPreferences({
    required double fontSize,
    required double bgOpacity,
    required String preferredLang,
  }) {
    final nextSize = _normalizeFontSize(fontSize);
    final nextOpacity = bgOpacity.clamp(0.0, 0.9).toDouble();
    final changed =
        this.fontSize != nextSize ||
        this.bgOpacity != nextOpacity ||
        this.preferredLang != preferredLang;
    this.fontSize = nextSize;
    this.bgOpacity = nextOpacity;
    this.preferredLang = preferredLang;
    if (changed) _notify();
  }

  void setFontSize(double value) {
    final next = _normalizeFontSize(value);
    if (fontSize == next) return;
    fontSize = next;
    onPreferencesChanged?.call(fontSize: next);
    _notify();
  }

  void setBgOpacity(double value) {
    final next = value.clamp(0.0, 0.9).toDouble();
    if ((bgOpacity - next).abs() < 0.001) return;
    bgOpacity = next;
    onPreferencesChanged?.call(bgOpacity: next);
    _notify();
  }

  void reset() {
    _generation++;
    _loadCancel?.cancel('subtitle_reset');
    _loadCancel = null;
    _tracks = const [];
    _cueCache.clear();
    _loadingUrls.clear();
    _primaryTrack = null;
    _secondaryTrack = null;
    _loginRequiredForAi = false;
    _error = null;
    _lastPosition = Duration.zero;
    activeFrame.value = ActiveSubtitleFrame.empty;
    _notify();
  }

  void setTracks(
    List<BiliSubtitleTrack> tracks, {
    required bool loginRequiredForAi,
  }) {
    if (_disposed) return;
    _tracks = List.unmodifiable(tracks);
    _loginRequiredForAi = loginRequiredForAi;
    _error = null;
    // Keep manual-off default; auto-select only if user persisted a preferred
    // language that exists in this video.
    if (_primaryTrack == null && preferredLang.isNotEmpty) {
      for (final track in _tracks) {
        if (track.lan == preferredLang) {
          unawaited(selectPrimary(track, persist: false));
          break;
        }
      }
    }
    _notify();
  }

  Future<void> selectPrimary(
    BiliSubtitleTrack? track, {
    bool persist = true,
  }) async {
    if (_disposed) return;
    if (track == null) {
      _primaryTrack = null;
      _secondaryTrack = null;
      if (persist) {
        preferredLang = '';
        onPreferencesChanged?.call(preferredLang: '');
      }
      _refreshFrame();
      _notify();
      return;
    }
    _primaryTrack = track;
    if (_secondaryTrack?.lan == track.lan &&
        _secondaryTrack?.subtitleUrl == track.subtitleUrl) {
      _secondaryTrack = null;
    }
    if (persist) {
      preferredLang = track.lan;
      onPreferencesChanged?.call(preferredLang: track.lan);
    }
    _error = null;
    _notify();
    final generation = _generation;
    await _ensureTrackLoaded(track);
    if (_disposed || generation != _generation) return;
    _refreshFrame();
  }

  Future<void> selectSecondary(BiliSubtitleTrack? track) async {
    if (_disposed) return;
    if (track != null &&
        _primaryTrack != null &&
        track.lan == _primaryTrack!.lan &&
        track.subtitleUrl == _primaryTrack!.subtitleUrl) {
      return;
    }
    _secondaryTrack = track;
    _error = null;
    _notify();
    final generation = _generation;
    if (track != null) {
      await _ensureTrackLoaded(track);
    }
    if (_disposed || generation != _generation) return;
    _refreshFrame();
  }

  Future<void> _ensureTrackLoaded(BiliSubtitleTrack track) async {
    final url = track.subtitleUrl;
    if (url.isEmpty || _cueCache.containsKey(url)) return;
    if (!_loadingUrls.add(url)) return;
    final generation = _generation;
    final cancel = _loadCancel ??= CancelToken();
    _notify();
    try {
      final cues = await service.fetchSubtitleCues(url, cancelToken: cancel);
      if (_disposed || generation != _generation || cancel.isCancelled) return;
      _cueCache[url] = cues;
      _error = null;
    } catch (error) {
      if (_disposed || generation != _generation || cancel.isCancelled) return;
      _error = '字幕加载失败';
      debugPrint('[subtitle] load failed url=$url: $error');
    } finally {
      if (!_disposed && generation == _generation) {
        _loadingUrls.remove(url);
        _notify();
      }
    }
  }

  void updatePosition(Duration position) {
    _lastPosition = position;
    if (_primaryTrack == null && _secondaryTrack == null) {
      if (!activeFrame.value.isEmpty) {
        activeFrame.value = ActiveSubtitleFrame.empty;
      }
      return;
    }
    _refreshFrame();
  }

  void _refreshFrame() {
    if (_disposed) return;
    final primaryCues = _primaryTrack == null
        ? null
        : _cueCache[_primaryTrack!.subtitleUrl];
    final secondaryCues = _secondaryTrack == null
        ? null
        : _cueCache[_secondaryTrack!.subtitleUrl];
    final next = ActiveSubtitleFrame(
      primary: primaryCues == null ? '' : cueTextAt(primaryCues, _lastPosition),
      secondary: secondaryCues == null
          ? ''
          : cueTextAt(secondaryCues, _lastPosition),
    );
    if (activeFrame.value != next) {
      activeFrame.value = next;
    }
  }

  /// Binary-searches sorted subtitle cues and returns joined text active at
  /// [position], or `''` if none match.
  static String cueTextAt(List<BiliSubtitleCue> cues, Duration position) {
    if (cues.isEmpty) return '';
    var low = 0;
    var high = cues.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (cues[mid].from <= position) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    // Check a tiny window backwards in case cues overlap slightly.
    final startIdx = (low - 1).clamp(0, cues.length - 1);
    final hits = <String>[];
    for (var i = startIdx; i >= 0 && startIdx - i < 4; i--) {
      final cue = cues[i];
      if (position >= cue.from && position <= cue.to) {
        hits.add(cue.content);
      } else if (position - cue.from > const Duration(seconds: 20)) {
        break;
      }
    }
    if (hits.isEmpty) return '';
    if (hits.length == 1) return hits.first;
    return hits.reversed.join('\n');
  }

  static double _normalizeFontSize(double size) {
    if (size <= 15.0) return 14.0;
    if (size >= 20.0) return 22.0;
    return 18.0;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _loadCancel?.cancel('subtitle_dispose');
    _loadCancel = null;
    onPreferencesChanged = null;
    activeFrame.dispose();
    super.dispose();
  }
}
