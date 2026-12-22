import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../../../core/player/danmaku_merger.dart';
import '../../../models/app_settings.dart';
import '../../../models/danmaku_comment.dart';
import '../../../models/danmaku_filter.dart';
import '../../../models/danmaku_style.dart';

/// Drives the shared [DanmakuScreen] for third-party anime playback.
///
/// It mirrors the Bilibili player's launch rules: comments fire as playback
/// advances, a backward seek or a jump forward clears the screen and rebuilds
/// the index, and blocked comments are filtered before launch.
class AnimeDanmakuController extends ChangeNotifier {
  static const _baseOption = DanmakuOption(
    fontSize: kDanmakuFontStandard,
    area: 1.0,
    strokeWidth: 2.0,
    fontWeight: 5,
    fontFamily: 'HarmonyOSSansSC',
    fontFamilyFallback: [
      'Yu Gothic UI',
      'Microsoft YaHei UI',
      'Segoe UI Emoji',
    ],
    strokeColor: Color(0xBF000000),
    strokeJoin: StrokeJoin.round,
    strokeCap: StrokeCap.round,
    shadowColor: Color(0x8C000000),
    shadowOffset: Offset(0, 1),
    shadowBlurRadius: 2.2,
  );

  List<DanmakuComment> _comments = const [];
  List<MergedDanmakuEntry> _playbackEntries = const [];
  DanmakuController<DanmakuComment>? _controller;
  DanmakuFilter filter = DanmakuFilter();
  DanmakuOption option = _baseOption;
  bool visible = true;
  bool playing = false;
  bool mergeDuplicates = true;
  double rate = 1.0;
  String? providerLabel;
  Duration offset = Duration.zero;
  int _index = 0;
  Duration _lastPosition = Duration.zero;

  int get count => _comments.length;

  int get activeCount {
    final controller = _controller;
    if (controller == null) return 0;
    return controller.scrollDanmaku.length + controller.staticDanmaku.length;
  }

  bool get hasComments => _comments.isNotEmpty;

  void applySettings(AppSettings settings) {
    final previousFilter = filter;
    final previousMerge = mergeDuplicates;
    filter = settings.filter;
    mergeDuplicates = settings.danmakuMergeDuplicates;
    option = _baseOption.copyWith(
      opacity: settings.danmakuOpacity,
      area: settings.danmakuArea,
      safeArea: settings.danmakuSafeArea,
      fontSize: settings.danmakuFontSize,
      strokeWidth: danmakuStrokeWidthForFontSize(settings.danmakuFontSize),
      shadowBlurRadius: settings.danmakuPerformanceMode ? 0 : 2.2,
      rate: rate,
    );
    if (previousMerge != mergeDuplicates ||
        _filterDiffers(previousFilter, filter)) {
      _rebuildPlaybackEntries();
    }
    final controller = _controller;
    if (controller == null) return;
    controller.updateOption(option);
    controller.removeWhere((item) {
      final comment = item.extra;
      return comment != null && filter.blocks(comment);
    });
  }

  void _rebuildPlaybackEntries() {
    _playbackEntries = DanmakuMerger.merge(
      _comments,
      filter: filter,
      enabled: mergeDuplicates,
    );
    if (_comments.isEmpty || _playbackEntries.isEmpty) {
      _index = 0;
      return;
    }
    _index = _lowerBound(_lastPosition + offset);
  }

  bool _filterDiffers(DanmakuFilter a, DanmakuFilter b) {
    return !listEquals(a.textRules, b.textRules) ||
        !listEquals(a.regexRules, b.regexRules) ||
        !listEquals(a.userRules, b.userRules);
  }

  void attach(DanmakuController<DanmakuComment> controller) {
    _controller = controller;
    controller.updateOption(option);
    _index = _lowerBound(_lastPosition + offset);
    if (!visible) {
      controller.clear();
      return;
    }
    if (playing) {
      controller.resume();
    } else {
      controller.pause();
    }
  }

  void detach(DanmakuController<DanmakuComment> controller) {
    if (identical(_controller, controller)) _controller = null;
  }

  void setComments(
    List<DanmakuComment> comments, {
    required Duration position,
    String? label,
  }) {
    if (comments.isEmpty) {
      _comments = const [];
    } else if (_isSortedByTime(comments)) {
      _comments = comments;
    } else {
      _comments = List<DanmakuComment>.of(comments)
        ..sort((a, b) => a.time.compareTo(b.time));
    }
    _rebuildPlaybackEntries();
    providerLabel = label;
    _lastPosition = position;
    _index = _lowerBound(position + offset);
    if (visible) _controller?.clear();
    notifyListeners();
  }

  static bool _isSortedByTime(List<DanmakuComment> comments) {
    for (var i = 1; i < comments.length; i++) {
      if (comments[i].time < comments[i - 1].time) return false;
    }
    return true;
  }

  /// Positive values make comments appear earlier relative to the video.
  void setOffset(Duration value) {
    final clamped = value > const Duration(seconds: 10)
        ? const Duration(seconds: 10)
        : value < const Duration(seconds: -10)
        ? const Duration(seconds: -10)
        : value;
    if (clamped == offset) return;
    offset = clamped;
    _controller?.clear();
    _index = _lowerBound(_lastPosition + offset);
    notifyListeners();
  }

  void clear({bool notify = true}) {
    _comments = const [];
    _playbackEntries = const [];
    providerLabel = null;
    _index = 0;
    _lastPosition = Duration.zero;
    _controller?.clear();
    if (notify) notifyListeners();
  }

  void setVisible(bool value) {
    if (visible == value) return;
    visible = value;
    final controller = _controller;
    if (controller == null) {
      notifyListeners();
      return;
    }
    if (!value) {
      controller.clear();
    } else {
      _index = _lowerBound(_lastPosition + offset);
      if (playing) {
        controller.resume();
      } else {
        controller.pause();
      }
    }
    notifyListeners();
  }

  void setRate(double value) {
    final next = value.clamp(0.5, 3.0).toDouble();
    if ((rate - next).abs() < 0.001) return;
    rate = next;
    option = option.copyWith(rate: next);
    _controller?.updateOption(option);
  }

  void setPlaying(bool value) {
    if (playing == value) return;
    playing = value;
    final controller = _controller;
    if (controller == null || !visible) return;
    if (value) {
      controller.resume();
    } else {
      controller.pause();
    }
  }

  void advance(Duration value) {
    final controller = _controller;
    if (controller == null || !visible || _playbackEntries.isEmpty) {
      _lastPosition = value;
      return;
    }
    final effective = value + offset;
    final lastEffective = _lastPosition + offset;
    if (effective < lastEffective - const Duration(milliseconds: 800) ||
        effective > lastEffective + const Duration(seconds: 3)) {
      controller.clear();
      _index = _lowerBound(effective);
    }
    _lastPosition = value;
    var added = 0;
    while (_index < _playbackEntries.length &&
        _playbackEntries[_index].comment.time <= effective &&
        added < 80) {
      final entry = _playbackEntries[_index];
      if (!filter.blocks(entry.comment)) {
        controller.addDanmaku(_content(entry));
        added++;
      }
      _index++;
    }
  }

  DanmakuContentItem<DanmakuComment> _content(MergedDanmakuEntry entry) {
    final comment = entry.comment;
    return DanmakuContentItem<DanmakuComment>(
      comment.text,
      color: comment.color,
      protocolFontSize: comment.fontSize,
      count: entry.repeatCount > 1 ? entry.repeatCount : null,
      type: switch (comment.mode) {
        DanmakuCommentMode.top => DanmakuItemType.top,
        DanmakuCommentMode.bottom => DanmakuItemType.bottom,
        DanmakuCommentMode.scroll => DanmakuItemType.scroll,
      },
      extra: comment,
    );
  }

  int _lowerBound(Duration time) {
    var low = 0;
    var high = _playbackEntries.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (_playbackEntries[middle].comment.time < time) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }

  @override
  void dispose() {
    // The screen owns its controller and is disposed with the subtree; never
    // call back into it after the page is gone.
    _comments = const [];
    _playbackEntries = const [];
    _index = 0;
    providerLabel = null;
    _controller = null;
    super.dispose();
  }
}
