import 'dart:math';
import 'dart:ui' as ui;

import 'package:canvas_danmaku/danmaku_controller.dart';
import 'package:canvas_danmaku/models/danmaku_content_item.dart';
import 'package:canvas_danmaku/models/danmaku_item.dart';
import 'package:canvas_danmaku/models/danmaku_option.dart';
import 'package:canvas_danmaku/scroll_danmaku_painter.dart';
import 'package:canvas_danmaku/special_danmaku_painter.dart';
import 'package:canvas_danmaku/static_danmaku_painter.dart';
import 'package:canvas_danmaku/utils/utils.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

class DanmakuScreen<T> extends StatefulWidget {
  // 创建Screen后返回控制器
  final ValueChanged<DanmakuController<T>> createdController;
  final DanmakuOption option;

  /// Optional rect of the actual video picture inside this screen's coordinate
  /// space (letterbox/pillarbox bars excluded). When null the whole view is
  /// treated as the video.
  final Rect? videoRect;

  const DanmakuScreen({
    required this.createdController,
    required this.option,
    this.videoRect,
    super.key,
  });

  @override
  State<DanmakuScreen<T>> createState() => _DanmakuScreenState<T>();
}

class _DanmakuScreenState<T> extends State<DanmakuScreen<T>>
    with SingleTickerProviderStateMixin {
  /// Hard ceiling for simultaneously visible comments. Tracks already bound
  /// scrolling comments, but top/bottom/special comments could stack beyond
  /// that; dropping at 80 keeps a busy scene from saturating the raster thread.
  static const int maxOnScreenDanmaku = 80;

  /// 视图宽度
  double _viewWidth = 0;
  double _viewHeight = 0;
  double devicePixelRatio = 1;

  /// 弹幕配置
  late final ValueNotifier<DanmakuOption> _optionNotifier;
  DanmakuOption get _option => _optionNotifier.value;

  /// 滚动弹幕
  final _scrollDanmakuItems = <DanmakuItem<T>>[];

  /// 静态弹幕
  final _staticDanmakuItems = ListValueNotifier(<DanmakuItem<T>>[]);

  /// 高级弹幕
  final _specialDanmakuItems = <DanmakuItem<T>>[];

  /// Uniform track pitch = measured line height + vertical gap.
  double _trackHeight = 0;

  /// Top breathing room before the first track, keeps ascent/stroke/shadow
  /// from being clipped by the canvas top edge.
  double _topPadding = 0;

  /// Absolute subtitle-safe lower bound in stage coordinates
  /// (`videoRect.bottom - subtitleReserve`). Used by the paint layer as a
  /// final clip guard without touching the smart-mask coordinate space.
  double _safeBottomY = 0;

  /// 弹幕轨道数
  int _trackCount = 0;

  /// 弹幕轨道位置（首次 build 前为空，避免早到的弹幕读取未初始化字段）
  List<double> _trackYPositions = const <double>[];

  /// 底部固定弹幕轨道。与滚动轨道分离，避免防挡字幕时压住底部字幕。
  List<double> _bottomTrackYPositions = const <double>[];

  late final _random = Random();

  late final Ticker _ticker;
  late final ValueNotifier<int> _tickNotifier;
  late final ValueNotifier<int> _specialTickNotifier;
  late final ValueNotifier<double> _opacityNotifier;
  int _lastTickUs = 0;
  int _currentTickUs = 0;
  List<ui.Shadow> _cachedShadows = const [];

  final _bitmapCache = _DanmakuBitmapCache();

  /// 运行状态
  bool _running = true;

  @override
  void initState() {
    super.initState();
    _optionNotifier = ValueNotifier(widget.option);
    _syncCachedShadows(widget.option);
    DmUtils.updateSelfSendPaint(_option.strokeWidth);

    _measureTrackMetrics();

    _ticker = createTicker(_tick);
    _tickNotifier = ValueNotifier(0);
    _specialTickNotifier = ValueNotifier(0);
    _opacityNotifier = ValueNotifier(_option.opacity.clamp(0.05, 1.0));
    _optionNotifier.addListener(_syncOpacity);

    widget.createdController(DanmakuController<T>(
      addDanmaku: _addDanmaku,
      updateOption: _updateOption,
      pause: _pause,
      resume: _resume,
      clear: _clear,
      removeWhere: _removeWhereDanmaku,
      syncHighLikeCounts: _syncHighLikeCounts,
      getOption: () => _option,
      isRunning: () => _running,
      findDanmaku: findDanmaku,
      findSingleDanmaku: findSingleDanmaku,
      getViewWidth: () => _viewWidth,
      getViewHeight: () => _viewHeight,
      tickListenable: _tickNotifier,
      scrollDanmaku: _scrollDanmakuItems,
      staticDanmaku: _staticDanmakuItems.value,
      specialDanmaku: _specialDanmakuItems,
    ));
  }

  double _displayRefreshRate = 60.0;
  int _rasterBudgetPerTick = _defaultRasterBudgetPerTick;
  int _rasterTimeBudgetUs = _defaultRasterTimeBudgetUs;

  static bool _optionValuesDiffer(DanmakuOption a, DanmakuOption b) =>
      a.fontSize != b.fontSize ||
      a.fontWeight != b.fontWeight ||
      a.fontFamily != b.fontFamily ||
      !listEquals(a.fontFamilyFallback, b.fontFamilyFallback) ||
      a.strokeColor != b.strokeColor ||
      a.strokeJoin != b.strokeJoin ||
      a.strokeCap != b.strokeCap ||
      a.shadowColor != b.shadowColor ||
      a.shadowOffset != b.shadowOffset ||
      a.shadowBlurRadius != b.shadowBlurRadius ||
      a.area != b.area ||
      a.duration != b.duration ||
      a.staticDuration != b.staticDuration ||
      a.rate != b.rate ||
      a.opacity != b.opacity ||
      a.hideTop != b.hideTop ||
      a.hideBottom != b.hideBottom ||
      a.hideScroll != b.hideScroll ||
      a.hideSpecial != b.hideSpecial ||
      a.strokeWidth != b.strokeWidth ||
      a.massiveMode != b.massiveMode ||
      a.safeArea != b.safeArea ||
      a.lineHeight != b.lineHeight;

  @override
  void didUpdateWidget(covariant DanmakuScreen<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    final videoRectChanged = widget.videoRect != oldWidget.videoRect;
    final optionChanged = !identical(widget.option, oldWidget.option) &&
        _optionValuesDiffer(widget.option, oldWidget.option);
    if (optionChanged || videoRectChanged) {
      _updateOption(widget.option, forceTrackRecalc: videoRectChanged);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final refreshRate = View.maybeOf(context)?.display.refreshRate ?? 60.0;
    final effectiveHz = refreshRate > 1.0 ? refreshRate : 60.0;
    if (effectiveHz != _displayRefreshRate) {
      _displayRefreshRate = effectiveHz;
      // Keep UI-thread bitmap rasterization within ~20% of the frame interval
      // so a burst of entering comments does not blow a 120Hz/144Hz deadline.
      final frameIntervalUs = (1000000.0 / effectiveHz).round();
      _rasterTimeBudgetUs = (frameIntervalUs * 0.20).round().clamp(1200, 3000);
      _rasterBudgetPerTick = effectiveHz >= 100.0 ? 2 : 3;
    }
    final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
    if (devicePixelRatio != this.devicePixelRatio) {
      this.devicePixelRatio = devicePixelRatio;
      _bitmapCache.clear();
      for (var item in _scrollDanmakuItems) {
        item.dispose();
      }
      for (var item in _staticDanmakuItems.value) {
        item.dispose();
      }
      for (var item in _specialDanmakuItems) {
        item.dispose();
      }
    }
  }

  int _time = 0;

  /// Comments waiting for their offscreen image; drained a few per frame so a
  /// high-energy burst cannot block the UI thread with dozens of
  /// PictureRecorder/TextPainter passes in one tick.
  final _pendingDanmaku = <DanmakuContentItem<T>>[];
  static const int _maxPendingDanmaku = 80;
  static const int _defaultRasterBudgetPerTick = 3;
  static const int _defaultRasterTimeBudgetUs = 2500;

  void _tick(Duration elapsed) {
    _drainPending();
    final nextTickUs = elapsed.inMicroseconds + _lastTickUs;
    _currentTickUs = nextTickUs;
    final nextTickMs = nextTickUs ~/ 1000;
    final rate = _option.rate > 0 ? _option.rate : 1.0;
    // Advance scroll coordinates and timed progress before notifying listeners
    // so both canvas layers and external overlays read identical positions
    // within the same frame. Only delta time is scaled: rate changes never
    // rewind, reorder or clear items already on screen.
    _advanceScrollDanmaku(nextTickUs, nextTickMs, rate);
    _advanceTimedDanmaku(nextTickUs, nextTickMs, rate);
    _tickNotifier.value = nextTickUs;
    if (_specialDanmakuItems.isNotEmpty) {
      _specialTickNotifier.value = nextTickMs;
    }
    if (_time++ > 10) {
      _time = 0;
      _lazyTick();
    }
  }

  void _advanceScrollDanmaku(int nextTickUs, int nextTickMs, double rate) {
    if (!_running || _viewWidth <= 0) return;
    final durationUs = _option.durationInMilliseconds * 1000.0;
    final startPosition = _viewWidth;
    for (final item in _scrollDanmakuItems) {
      if (item.expired) continue;
      if (!item.suspend) {
        final endPosition = -item.width;
        final previousTickUs = item.drawTickUs;
        if (previousTickUs != null && durationUs > 0) {
          // Cap a stalled frame at 50ms so one janky frame cannot teleport the
          // layer across the screen.
          final dtUs = (nextTickUs - previousTickUs).clamp(0, 50000);
          final baseVelocity = (startPosition - endPosition) / durationUs;
          item.xPosition -= baseVelocity * dtUs * rate;
        }
        if (item.xPosition < endPosition || item.xPosition > startPosition) {
          item.expired = true;
          continue;
        }
      }
      item
        ..drawTickUs = nextTickUs
        ..drawTick = nextTickMs;
    }
  }

  void _advanceTimedDanmaku(int nextTickUs, int nextTickMs, double rate) {
    if (!_running) return;
    void advance(DanmakuItem<T> item) {
      final previousTickUs = item.drawTickUs;
      if (previousTickUs != null && !item.suspend) {
        final dtUs = (nextTickUs - previousTickUs).clamp(0, 50000);
        item.elapsedMs += (dtUs / 1000.0) * rate;
      }
      item
        ..drawTickUs = nextTickUs
        ..drawTick = nextTickMs;
    }

    for (final item in _staticDanmakuItems.value) {
      advance(item);
    }
    for (final item in _specialDanmakuItems) {
      advance(item);
    }
  }

  void _drainPending() {
    if (_pendingDanmaku.isEmpty || _viewWidth <= 0 || _viewHeight <= 0) return;
    final tickWatch = Stopwatch()..start();
    final pendingBefore = _pendingDanmaku.length;
    var processed = 0;
    var rasterized = 0;
    var rasterMs = 0.0;
    List<double>? scrollTrackMaxEnd;
    var scrollSaturated = false;
    var topSaturated = false;
    var bottomSaturated = false;

    while (_pendingDanmaku.isNotEmpty && processed < _rasterBudgetPerTick) {
      final peek = _pendingDanmaku.first;
      if (rasterized >= 1 &&
          !peek.selfSend &&
          tickWatch.elapsedMicroseconds >= _rasterTimeBudgetUs) {
        break;
      }
      final content = _pendingDanmaku.removeAt(0);
      processed++;
      if (!content.selfSend && _onScreenCount >= maxOnScreenDanmaku) {
        continue;
      }
      final itemWatch = kProfileMode ? (Stopwatch()..start()) : null;
      var didRasterize = false;
      switch (content.type) {
        case DanmakuItemType.scroll:
          if (_option.hideScroll ||
              (!content.selfSend && !_option.massiveMode && scrollSaturated)) {
            continue;
          }
          scrollTrackMaxEnd ??= _buildScrollTrackMaxEnd();
          final result = _handleAddScrollDanmaku(
            content,
            scrollTrackMaxEnd,
          );
          if (result.saturated) scrollSaturated = true;
          didRasterize = result.rasterized;
          break;
        case DanmakuItemType.top:
          if (_option.hideTop || topSaturated) continue;
          final result = _handleAddStaticDanmaku(content, isBottom: false);
          if (result.saturated) topSaturated = true;
          didRasterize = result.rasterized;
          break;
        case DanmakuItemType.bottom:
          if (_option.hideBottom || bottomSaturated) continue;
          final result = _handleAddStaticDanmaku(content, isBottom: true);
          if (result.saturated) bottomSaturated = true;
          didRasterize = result.rasterized;
          break;
        case DanmakuItemType.special:
          if (_option.hideSpecial) continue;
          _handleAddSpecialDanmaku(content);
          didRasterize = true;
          break;
      }
      if (didRasterize) rasterized++;
      if (itemWatch != null) {
        final itemMs = itemWatch.elapsedMicroseconds / 1000.0;
        rasterMs += itemMs;
        if (itemMs >= 2) {
          debugPrint(
            '[danmaku-probe] item=${itemMs.toStringAsFixed(2)}ms '
            'type=${content.type.name}',
          );
        }
      }
    }
    if (kProfileMode) {
      final tickMs = tickWatch.elapsedMicroseconds / 1000.0;
      if (tickMs >= 8 || processed >= _rasterBudgetPerTick) {
        debugPrint(
          '[danmaku-probe] tick=${tickMs.toStringAsFixed(2)}ms '
          'raster=${rasterMs.toStringAsFixed(2)}ms processed=$processed '
          'pending=$pendingBefore->${_pendingDanmaku.length}',
        );
      }
    }
  }

  List<ui.Shadow> get _shadows => _cachedShadows;

  void _syncCachedShadows(DanmakuOption option) {
    _cachedShadows = option.shadowBlurRadius > 0
        ? [
            ui.Shadow(
              color: option.shadowColor,
              offset: option.shadowOffset,
              blurRadius: option.shadowBlurRadius,
            ),
          ]
        : const [];
  }

  TextPainter get _textPainter => TextPainter(
        text: TextSpan(
          text: '弹幕',
          style: TextStyle(
            fontSize: _option.fontSize,
            height: _option.lineHeight,
            fontWeight: FontWeight.values[_option.fontWeight],
            fontFamily: _option.fontFamily,
            fontFamilyFallback: _option.fontFamilyFallback,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

  void _measureTrackMetrics() {
    final measuredLine = _textPainter.height + _option.strokeWidth;
    final verticalGap = max(4.0, _option.fontSize * 0.16);
    _trackHeight = measuredLine + verticalGap;
    _topPadding = max(6.0, _option.strokeWidth * 2 + 2.0);
  }

  double _centeredYPosition(double trackSlot, double itemHeight) =>
      trackSlot + (_trackHeight - itemHeight) / 2.0;

  double get _minHorizontalGap => max(16.0, _option.fontSize * 0.8);

  int _trackIndexForItem(List<double> tracks, DanmakuItem<T> item) {
    if (tracks.isEmpty || _trackHeight <= 0) return -1;
    final center = item.yPosition + item.height / 2.0;
    final firstCenter = tracks.first + _trackHeight / 2.0;
    final estimate = ((center - firstCenter) / _trackHeight).round();
    if (estimate >= 0 &&
        estimate < tracks.length &&
        (tracks[estimate] + _trackHeight / 2.0 - center).abs() < 0.5) {
      return estimate;
    }
    for (var i = 0; i < tracks.length; i++) {
      if ((tracks[i] + _trackHeight / 2.0 - center).abs() < 0.5) return i;
    }
    return -1;
  }

  int? _itemTrackIndex(DanmakuItem<T> item, List<double> tracks) {
    final stored = item.trackIndex;
    if (stored != null && stored >= 0 && stored < tracks.length) {
      return stored;
    }
    final found = _trackIndexForItem(tracks, item);
    return found >= 0 ? found : null;
  }

  @override
  void dispose() {
    _running = false;
    _ticker.dispose();
    _bitmapCache.clear();
    _clearDanmakus();
    _tickNotifier.dispose();
    _specialTickNotifier.dispose();
    _optionNotifier.removeListener(_syncOpacity);
    _opacityNotifier.dispose();
    _optionNotifier.dispose();
    _staticDanmakuItems.dispose();
    super.dispose();
  }

  List<double> _buildScrollTrackMaxEnd() {
    final tracks = _trackYPositions;
    final maxEnd = List<double>.filled(tracks.length, double.negativeInfinity);
    for (final item in _scrollDanmakuItems) {
      if (item.expired) continue;
      final idx = _itemTrackIndex(item, tracks);
      if (idx == null) continue;
      final end = item.xPosition + item.width;
      if (end > maxEnd[idx]) maxEnd[idx] = end;
    }
    return maxEnd;
  }

  int? _findOpenScrollTrack(
    List<double> tracks,
    List<double> maxEnd,
    double width,
  ) {
    for (var i = 0; i < tracks.length; i++) {
      if (maxEnd[i] >= _viewWidth) continue;
      if (_scrollCanAddToTrack(i, width)) return i;
    }
    return null;
  }

  int? _findOpenStaticTrack(List<double> tracks, {required bool isBottom}) {
    for (var i = 0; i < tracks.length; i++) {
      final open = isBottom
          ? _bottomCanAddToTrack(i)
          : _topCanAddToTrack(i);
      if (open) return i;
    }
    return null;
  }

  _CachedDanmakuBitmap _rasterizeAndCache(
    _DanmakuCacheKey key,
    ui.Paragraph paragraph,
    DanmakuContentItem<T> content,
    double width,
    double height,
    double effectiveFontSize,
  ) {
    final image = DmUtils.recordDanmakuImage(
      contentParagraph: paragraph,
      content: content,
      fontSize: effectiveFontSize,
      fontWeight: _option.fontWeight,
      strokeWidth: _option.strokeWidth,
      devicePixelRatio: devicePixelRatio,
      fontFamily: _option.fontFamily,
      fontFamilyFallback: _option.fontFamilyFallback,
      strokeColor: _option.strokeColor,
      strokeJoin: _option.strokeJoin,
      strokeCap: _option.strokeCap,
    );
    return _bitmapCache.insertAndAcquire(
      key,
      image: image,
      width: width,
      height: height,
    );
  }

  ({bool saturated, bool rasterized}) _handleAddScrollDanmaku(
    DanmakuContentItem<T> content,
    List<double> maxEnd,
  ) {
    if (_viewWidth <= 0 || _viewHeight <= 0) {
      return (saturated: false, rasterized: false);
    }
    final tracks = _trackYPositions;
    if (tracks.isEmpty) return (saturated: true, rasterized: false);

    var anyEntryOpen = false;
    for (var i = 0; i < maxEnd.length; i++) {
      if (maxEnd[i] < _viewWidth) {
        anyEntryOpen = true;
        break;
      }
    }
    if (!anyEntryOpen && !_option.massiveMode && !content.selfSend) {
      return (saturated: true, rasterized: false);
    }

    final key = _DanmakuCacheKey.fromContent(content);
    final cached = _bitmapCache.acquire(key);
    if (cached != null) {
      var trackIndex = _findOpenScrollTrack(tracks, maxEnd, cached.width);
      var fallbackMassive = false;
      var fallbackSelfSend = false;
      if (trackIndex == null && _option.massiveMode) {
        trackIndex = _random.nextInt(tracks.length);
        fallbackMassive = true;
      } else if (trackIndex == null && content.selfSend) {
        trackIndex = _leastOccupiedScrollTrack(maxEnd);
        fallbackSelfSend = true;
      }
      if (trackIndex == null) {
        _bitmapCache.release(cached);
        return (saturated: !anyEntryOpen, rasterized: false);
      }
      final slot = tracks[trackIndex];
      final xPosition = fallbackSelfSend
          ? max(_viewWidth, maxEnd[trackIndex] + _minHorizontalGap)
          : _viewWidth;
      final item = DanmakuItem<T>(
        yPosition: _centeredYPosition(slot, cached.height),
        xPosition: xPosition,
        width: cached.width,
        height: cached.height,
        content: content,
        image: cached.image,
        trackIndex: trackIndex,
        onDisposeImage: () => _bitmapCache.release(cached),
      );
      _scrollDanmakuItems.add(item);
      if (!fallbackMassive) {
        final end = xPosition + cached.width;
        if (end > maxEnd[trackIndex]) maxEnd[trackIndex] = end;
      }
      if (_running && !_ticker.isActive) _ticker.start();
      return (saturated: false, rasterized: false);
    }

    final effectiveFontSize = DmUtils.effectiveFontSize(
      content,
      _option.fontSize,
    );
    final paragraph = DmUtils.generateParagraph(
      content: content,
      fontSize: effectiveFontSize,
      fontWeight: _option.fontWeight,
      fontFamily: _option.fontFamily,
      fontFamilyFallback: _option.fontFamilyFallback,
      shadows: _shadows,
    );
    final layout = DmUtils.measureDanmakuLayout(
      contentParagraph: paragraph,
      content: content,
      fontSize: effectiveFontSize,
      strokeWidth: _option.strokeWidth,
      fontFamily: _option.fontFamily,
      fontFamilyFallback: _option.fontFamilyFallback,
    );
    final danmakuWidth = layout.width;
    final danmakuHeight = layout.height;

    var trackIndex = _findOpenScrollTrack(tracks, maxEnd, danmakuWidth);
    var fallbackMassive = false;
    var fallbackSelfSend = false;
    if (trackIndex == null && _option.massiveMode) {
      trackIndex = _random.nextInt(tracks.length);
      fallbackMassive = true;
    } else if (trackIndex == null && content.selfSend) {
      trackIndex = _leastOccupiedScrollTrack(maxEnd);
      fallbackSelfSend = true;
    }
    if (trackIndex == null) {
      paragraph.dispose();
      return (saturated: !anyEntryOpen, rasterized: false);
    }

    final entry = _rasterizeAndCache(
      key,
      paragraph,
      content,
      danmakuWidth,
      danmakuHeight,
      effectiveFontSize,
    );
    paragraph.dispose();

    final xPosition = fallbackSelfSend
        ? max(_viewWidth, maxEnd[trackIndex] + _minHorizontalGap)
        : _viewWidth;
    _scrollDanmakuItems.add(
      DanmakuItem<T>(
        yPosition: _centeredYPosition(tracks[trackIndex], entry.height),
        xPosition: xPosition,
        width: entry.width,
        height: entry.height,
        content: content,
        image: entry.image,
        trackIndex: trackIndex,
        onDisposeImage: () => _bitmapCache.release(entry),
      ),
    );
    if (!fallbackMassive) {
      final end = xPosition + entry.width;
      if (end > maxEnd[trackIndex]) maxEnd[trackIndex] = end;
    }
    if (_running && !_ticker.isActive) _ticker.start();
    return (saturated: false, rasterized: true);
  }

  int _leastOccupiedScrollTrack(List<double> maxEnd) {
    if (maxEnd.isEmpty) return 0;
    var best = 0;
    for (var i = 1; i < maxEnd.length; i++) {
      if (maxEnd[i] < maxEnd[best]) best = i;
    }
    return best;
  }

  ({bool saturated, bool rasterized}) _handleAddStaticDanmaku(
    DanmakuContentItem<T> content, {
    required bool isBottom,
  }) {
    if (_viewWidth <= 0 || _viewHeight <= 0) {
      return (saturated: false, rasterized: false);
    }
    final tracks = isBottom ? _bottomTrackYPositions : _trackYPositions;
    if (tracks.isEmpty) return (saturated: true, rasterized: false);

    final trackIndex = _findOpenStaticTrack(tracks, isBottom: isBottom);
    if (trackIndex == null) return (saturated: true, rasterized: false);

    final key = _DanmakuCacheKey.fromContent(content);
    final cached = _bitmapCache.acquire(key);
    final _CachedDanmakuBitmap entry;
    var rasterized = false;
    if (cached != null) {
      entry = cached;
    } else {
      final effectiveFontSize = DmUtils.effectiveFontSize(
        content,
        _option.fontSize,
      );
      final paragraph = DmUtils.generateParagraph(
        content: content,
        fontSize: effectiveFontSize,
        fontWeight: _option.fontWeight,
        fontFamily: _option.fontFamily,
        fontFamilyFallback: _option.fontFamilyFallback,
        shadows: _shadows,
      );
      final layout = DmUtils.measureDanmakuLayout(
        contentParagraph: paragraph,
        content: content,
        fontSize: effectiveFontSize,
        strokeWidth: _option.strokeWidth,
        fontFamily: _option.fontFamily,
        fontFamilyFallback: _option.fontFamilyFallback,
      );
      entry = _rasterizeAndCache(
        key,
        paragraph,
        content,
        layout.width,
        layout.height,
        effectiveFontSize,
      );
      paragraph.dispose();
      rasterized = true;
    }

    final item = DanmakuItem<T>(
      yPosition: _centeredYPosition(tracks[trackIndex], entry.height),
      xPosition: (_viewWidth - entry.width) / 2.0,
      width: entry.width,
      height: entry.height,
      content: content,
      image: entry.image,
      trackIndex: trackIndex,
      onDisposeImage: () => _bitmapCache.release(entry),
    );
    if (_running) {
      _staticDanmakuItems.add(item);
      if (!_ticker.isActive) _ticker.start();
    } else {
      _staticDanmakuItems.value.add(item);
    }
    return (saturated: false, rasterized: rasterized);
  }

  void _handleAddSpecialDanmaku(DanmakuContentItem<T> content) {
    _specialDanmakuItems.add(
      DanmakuItem<T>(
        width: 0,
        height: 0,
        content: content,
        image: DmUtils.recordSpecialDanmakuImg(
          content: content as SpecialDanmakuContentItem,
          fontWeight: _option.fontWeight,
          strokeWidth: _option.strokeWidth,
          devicePixelRatio: devicePixelRatio,
          fontFamily: _option.fontFamily,
          fontFamilyFallback: _option.fontFamilyFallback,
        ),
      ),
    );
    _specialTickNotifier.value = _currentTickUs ~/ 1000;
    if (_running && !_ticker.isActive) {
      _ticker.start();
    }
  }

  /// 添加弹幕：先入队，由 ticker 按每帧预算光栅化。
  void _addDanmaku(DanmakuContentItem<T> content) {
    if (!mounted) {
      return;
    }
    final hidden = switch (content.type) {
      DanmakuItemType.scroll => _option.hideScroll,
      DanmakuItemType.top => _option.hideTop,
      DanmakuItemType.bottom => _option.hideBottom,
      DanmakuItemType.special => _option.hideSpecial,
    };
    // A hidden type must not consume a queue slot from visible comments.
    if (hidden) return;
    // Active + pending comments share the same ceiling; self-sent comments
    // still pass so the user always sees their own message.
    if (!content.selfSend &&
        _onScreenCount + _pendingDanmaku.length >= maxOnScreenDanmaku) {
      return;
    }
    if (_pendingDanmaku.length >= _maxPendingDanmaku) {
      _pendingDanmaku.removeAt(0);
    }
    if (content.selfSend) {
      _pendingDanmaku.insert(0, content);
    } else {
      _pendingDanmaku.add(content);
    }
    // Paused screens keep the queue and drain it after resume; comments must
    // never restart the ticker behind a pause.
    if (_running && !_ticker.isActive) _ticker.start();
  }

  /// 暂停
  void _pause() {
    if (!mounted) return;
    _running = false;
    if (_ticker.isActive) {
      _lastTickUs = _currentTickUs;
      _ticker.stop();
    }
  }

  /// 恢复
  void _resume() {
    if (!mounted) return;
    _running = true;
    if (!_ticker.isActive) {
      _ticker.start();
    }
    _staticDanmakuItems.refresh();
  }

  /// 清空弹幕
  void _clear() {
    if (!mounted) return;
    _pendingDanmaku.clear();
    _bitmapCache.clear();
    _clearDanmakus();
    if (_ticker.isActive) {
      // SchedulerBinding.instance.addPostFrameCallback(
      //   (_) => _ticker.stop(),
      // );
    } else {
      _tickNotifier.refresh();
      _specialTickNotifier.refresh();
    }
  }

  /// 更新弹幕设置
  void _updateOption(DanmakuOption option, {bool forceTrackRecalc = false}) {
    if (!mounted) return;
    _syncCachedShadows(option);
    final oldOption = _option;
    final fontSizeChanged = option.fontSize != oldOption.fontSize;
    final lineHeightChanged = option.lineHeight != oldOption.lineHeight;
    final fontFamilyChanged =
        option.fontFamily != oldOption.fontFamily ||
        !listEquals(option.fontFamilyFallback, oldOption.fontFamilyFallback);
    final fontWeightChanged = option.fontWeight != oldOption.fontWeight;
    final strokeWidthChanged = option.strokeWidth != oldOption.strokeWidth;
    final typographyLayoutChanged =
        fontSizeChanged ||
        lineHeightChanged ||
        fontFamilyChanged ||
        fontWeightChanged ||
        strokeWidthChanged;

    final clearScroll = option.hideScroll && !oldOption.hideScroll;
    final clearParagraph =
        typographyLayoutChanged ||
        option.strokeColor != oldOption.strokeColor ||
        option.strokeJoin != oldOption.strokeJoin ||
        option.strokeCap != oldOption.strokeCap ||
        option.shadowColor != oldOption.shadowColor ||
        option.shadowOffset != oldOption.shadowOffset ||
        option.shadowBlurRadius != oldOption.shadowBlurRadius;

    final needRestart = _ticker.isActive && clearScroll && clearParagraph;
    if (needRestart) {
      _lastTickUs = _currentTickUs;
      _ticker.stop();
    }

    /// 需要隐藏弹幕时清理已有弹幕
    if (clearScroll) {
      for (var e in _scrollDanmakuItems) {
        e.dispose();
      }
      _scrollDanmakuItems.clear();
    }

    final clearTop = option.hideTop && !oldOption.hideTop;
    final clearBottom = option.hideBottom && !oldOption.hideBottom;
    final hideTopChanged = option.hideTop != oldOption.hideTop;
    final hideBottomChanged = option.hideBottom != oldOption.hideBottom;
    final hideScrollChanged = option.hideScroll != oldOption.hideScroll;
    final hideSpecialChanged = option.hideSpecial != oldOption.hideSpecial;
    final durationChanged = option.duration != oldOption.duration;
    final staticDurationChanged =
        option.staticDuration != oldOption.staticDuration;
    final massiveModeChanged = option.massiveMode != oldOption.massiveMode;
    if (clearTop || clearBottom) {
      _staticDanmakuItems.removeWhere((e) {
        final needRemove =
            (clearTop && e.content.type == DanmakuItemType.top) ||
                (clearBottom && e.content.type == DanmakuItemType.bottom);
        if (needRemove) {
          e.dispose();
        }
        return needRemove;
      });
    }
    if (option.hideSpecial && !oldOption.hideSpecial) {
      for (var e in _specialDanmakuItems) {
        e.dispose();
      }
      _specialDanmakuItems.clear();
      _specialTickNotifier.refresh();
    }

    /// 清理已经存在的 Paragraph 缓存
    if (clearParagraph) {
      _bitmapCache.clear();
      DmUtils.updateSelfSendPaint(option.strokeWidth);
      if (!typographyLayoutChanged) {
        for (var item in _scrollDanmakuItems) {
          item.dispose();
        }
        for (var item in _staticDanmakuItems.value) {
          item.dispose();
        }
        for (var item in _specialDanmakuItems) {
          item.dispose();
        }
      }
    }

    final areaChanged = option.area != oldOption.area;
    final safeAreaChanged = option.safeArea != oldOption.safeArea;
    final nonOpacityOptionChanged = clearParagraph ||
        hideTopChanged ||
        hideBottomChanged ||
        hideScrollChanged ||
        hideSpecialChanged ||
        durationChanged ||
        staticDurationChanged ||
        massiveModeChanged ||
        areaChanged ||
        safeAreaChanged ||
        forceTrackRecalc;
    _optionNotifier.value = option;
    if (typographyLayoutChanged) {
      _measureTrackMetrics();
      _calcTracks();
      _reflowActiveDanmaku();
    } else if (areaChanged || safeAreaChanged || forceTrackRecalc) {
      _recalculateTracks();
    }

    if (needRestart) {
      _ticker.start();
    } else if (nonOpacityOptionChanged) {
      _tickNotifier.refresh();
      _staticDanmakuItems.refresh();
      if (_specialDanmakuItems.isNotEmpty) {
        _specialTickNotifier.refresh();
      }
    }
  }

  void _reflowActiveDanmaku() {
    final scrollItems = List<DanmakuItem<T>>.of(_scrollDanmakuItems);
    _scrollDanmakuItems.clear();
    for (final item in scrollItems) {
      if (_reflowItem(item)) {
        _scrollDanmakuItems.add(item);
      } else {
        item.dispose();
      }
    }
    _pruneOverlappingScrollItems();

    final staticItems = List<DanmakuItem<T>>.of(_staticDanmakuItems.value);
    final keptStatic = <DanmakuItem<T>>[];
    for (final item in staticItems) {
      if (_reflowItem(item)) {
        keptStatic.add(item);
      } else {
        item.dispose();
      }
    }
    _staticDanmakuItems.value
      ..clear()
      ..addAll(keptStatic);
    if (_specialDanmakuItems.isNotEmpty) {
      for (final item in _specialDanmakuItems) {
        item.dispose();
      }
      _specialDanmakuItems.clear();
      _specialTickNotifier.refresh();
    }
  }

  bool _reflowItem(DanmakuItem<T> item) {
    final content = item.content;
    final isBottom = content.type == DanmakuItemType.bottom;
    final tracks = isBottom ? _bottomTrackYPositions : _trackYPositions;
    final index = item.trackIndex;
    if (index == null || index < 0 || index >= tracks.length) {
      return false;
    }
    final effectiveFontSize = DmUtils.effectiveFontSize(
      content,
      _option.fontSize,
    );
    final paragraph = DmUtils.generateParagraph(
      content: content,
      fontSize: effectiveFontSize,
      fontWeight: _option.fontWeight,
      fontFamily: _option.fontFamily,
      fontFamilyFallback: _option.fontFamilyFallback,
      shadows: _shadows,
    );
    final layout = DmUtils.measureDanmakuLayout(
      contentParagraph: paragraph,
      content: content,
      fontSize: effectiveFontSize,
      strokeWidth: _option.strokeWidth,
      fontFamily: _option.fontFamily,
      fontFamilyFallback: _option.fontFamilyFallback,
    );
    final key = _DanmakuCacheKey.fromContent(content);
    final entry = _rasterizeAndCache(
      key,
      paragraph,
      content,
      layout.width,
      layout.height,
      effectiveFontSize,
    );
    paragraph.dispose();
    item
      ..replaceImage(
        image: entry.image,
        onDisposeImage: () => _bitmapCache.release(entry),
        width: layout.width,
        height: layout.height,
      )
      ..yPosition = _centeredYPosition(tracks[index], layout.height)
      ..xPosition = content.type == DanmakuItemType.top
          ? (_viewWidth - layout.width) / 2.0
          : item.xPosition;
    return true;
  }

  void _pruneOverlappingScrollItems() {
    if (_scrollDanmakuItems.isEmpty) return;
    final byTrack = <int, List<DanmakuItem<T>>>{};
    for (final item in _scrollDanmakuItems) {
      final index = _itemTrackIndex(item, _trackYPositions);
      if (index == null) continue;
      byTrack.putIfAbsent(index, () => <DanmakuItem<T>>[]).add(item);
    }
    final toRemove = <DanmakuItem<T>>{};
    for (final group in byTrack.values) {
      group.sort((a, b) => a.xPosition.compareTo(b.xPosition));
      DanmakuItem<T>? lead;
      for (final item in group) {
        if (lead != null) {
          final minLeft = lead.xPosition + lead.width + _minHorizontalGap;
          if (item.xPosition < minLeft) {
            toRemove.add(item);
            continue;
          }
        }
        lead = item;
      }
    }
    if (toRemove.isEmpty) return;
    _scrollDanmakuItems.removeWhere((item) {
      if (toRemove.remove(item)) {
        item.dispose();
        return true;
      }
      return false;
    });
  }

  void _syncHighLikeCounts(int? Function(T? extra) resolver) {
    var changed = false;
    for (final content in _pendingDanmaku) {
      final next = resolver(content.extra);
      if (next != content.likeCount) {
        content.likeCount = next;
        changed = true;
      }
    }
    final removedScroll = <DanmakuItem<T>>{};
    void refreshItem(DanmakuItem<T> item) {
      final content = item.content;
      final next = resolver(content.extra);
      if (next == content.likeCount) return;
      content.likeCount = next;
      changed = true;
      final oldWidth = item.width;
      final effectiveFontSize = DmUtils.effectiveFontSize(
        content,
        _option.fontSize,
      );
      final paragraph = DmUtils.generateParagraph(
        content: content,
        fontSize: effectiveFontSize,
        fontWeight: _option.fontWeight,
        fontFamily: _option.fontFamily,
        fontFamilyFallback: _option.fontFamilyFallback,
        shadows: _shadows,
      );
      final layout = DmUtils.measureDanmakuLayout(
        contentParagraph: paragraph,
        content: content,
        fontSize: effectiveFontSize,
        strokeWidth: _option.strokeWidth,
        fontFamily: _option.fontFamily,
        fontFamilyFallback: _option.fontFamilyFallback,
      );
      final key = _DanmakuCacheKey.fromContent(content);
      final entry = _rasterizeAndCache(
        key,
        paragraph,
        content,
        layout.width,
        layout.height,
        effectiveFontSize,
      );
      paragraph.dispose();
      item.replaceImage(
        image: entry.image,
        onDisposeImage: () => _bitmapCache.release(entry),
        width: layout.width,
        height: layout.height,
      );
      final isBottom = content.type == DanmakuItemType.bottom;
      final tracks = isBottom ? _bottomTrackYPositions : _trackYPositions;
      final index = item.trackIndex;
      if (index != null && index >= 0 && index < tracks.length) {
        item.yPosition = _centeredYPosition(tracks[index], layout.height);
      }
      if (content.type == DanmakuItemType.top) {
        item.xPosition = (_viewWidth - layout.width) / 2.0;
      }
      if (!isBottom &&
          layout.width > oldWidth &&
          _scrollDanmakuItems.contains(item)) {
        final trackIndex = _itemTrackIndex(item, _trackYPositions);
        if (trackIndex != null) {
          final minLeft = item.xPosition + item.width + _minHorizontalGap;
          for (final other in _scrollDanmakuItems) {
            if (identical(other, item)) continue;
            if (_itemTrackIndex(other, _trackYPositions) != trackIndex) {
              continue;
            }
            if (other.xPosition <= item.xPosition) continue;
            if (other.xPosition >= minLeft) continue;
            if (minLeft > _viewWidth) {
              removedScroll.add(other);
            } else {
              other.xPosition = minLeft;
            }
          }
        }
      }
    }

    for (final item in _scrollDanmakuItems) {
      refreshItem(item);
    }
    for (final item in _staticDanmakuItems.value) {
      refreshItem(item);
    }
    if (removedScroll.isNotEmpty) {
      _scrollDanmakuItems.removeWhere((item) {
        if (removedScroll.remove(item)) {
          item.dispose();
          return true;
        }
        return false;
      });
    }
    if (changed) {
      _tickNotifier.refresh();
      _staticDanmakuItems.refresh();
      if (_specialDanmakuItems.isNotEmpty) {
        _specialTickNotifier.refresh();
      }
    }
  }

  int get _onScreenCount =>
      _scrollDanmakuItems.length +
      _staticDanmakuItems.value.length +
      _specialDanmakuItems.length;

  void _syncOpacity() {
    final opacity = _option.opacity.clamp(0.05, 1.0);
    if (opacity != _opacityNotifier.value) {
      _opacityNotifier.value = opacity;
    }
  }

  void _clearDanmakus() {
    for (var e in _scrollDanmakuItems) {
      e.dispose();
    }
    _scrollDanmakuItems.clear();
    for (var e in _staticDanmakuItems.value) {
      e.dispose();
    }
    _staticDanmakuItems.clear();
    for (var e in _specialDanmakuItems) {
      e.dispose();
    }
    _specialDanmakuItems.clear();
  }

  /// 确定滚动弹幕是否可以添加
  bool _scrollCanAddToTrack(int trackIndex, double newDanmakuWidth) {
    for (final item in _staticDanmakuItems.value) {
      if (item.content.type == DanmakuItemType.top &&
          _itemTrackIndex(item, _trackYPositions) == trackIndex) {
        return false;
      }
    }
    final minGap = _minHorizontalGap;
    for (final item in _scrollDanmakuItems) {
      if (_itemTrackIndex(item, _trackYPositions) != trackIndex) continue;
      final existingEnd = item.xPosition + item.width;
      if (existingEnd + minGap > _viewWidth) {
        return false;
      }
      if (newDanmakuWidth > item.width) {
        final prevExitFraction = existingEnd / (_viewWidth + item.width);
        final newGapFraction =
            (_viewWidth - minGap) / (_viewWidth + newDanmakuWidth);
        if (newGapFraction <= 0 || prevExitFraction > newGapFraction) {
          return false;
        }
      }
    }
    return true;
  }

  /// 确定顶部弹幕是否可以添加
  bool _topCanAddToTrack(int trackIndex) {
    for (final item in _staticDanmakuItems.value) {
      if (item.content.type == DanmakuItemType.top &&
          _itemTrackIndex(item, _trackYPositions) == trackIndex) {
        return false;
      }
    }
    for (final item in _scrollDanmakuItems) {
      if (_itemTrackIndex(item, _trackYPositions) == trackIndex) {
        return false;
      }
    }
    return true;
  }

  /// 确定底部弹幕是否可以添加
  bool _bottomCanAddToTrack(int trackIndex) {
    for (final item in _staticDanmakuItems.value) {
      if (item.content.type == DanmakuItemType.bottom &&
          _itemTrackIndex(item, _bottomTrackYPositions) == trackIndex) {
        return false;
      }
    }
    return true;
  }

  @pragma("vm:prefer-inline")
  void _lazyTick() {
    // 移除屏幕外滚动弹幕
    _scrollDanmakuItems.removeWhere((item) => item.needRemove(item.expired));
    // 移除达到累计显示时长的固定弹幕（elapsedMs 已按当前倍速逐帧累计）
    _staticDanmakuItems.removeWhere((item) => item.needRemove(
        !item.suspend &&
            item.drawTickUs != null &&
            item.elapsedMs >= _option.staticDurationInMilliseconds));
    // 移除高级弹幕
    _specialDanmakuItems.removeWhere((item) => item.needRemove(item.expired));
    // 暂停动画
    if (_scrollDanmakuItems.isEmpty &&
        _specialDanmakuItems.isEmpty &&
        _staticDanmakuItems.value.isEmpty &&
        _pendingDanmaku.isEmpty &&
        _ticker.isActive) {
      _lastTickUs = _currentTickUs;
      _ticker.stop();
    }
  }

  Rect _contentRect() {
    final stage = Offset.zero & Size(_viewWidth, _viewHeight);
    final provided = widget.videoRect;
    if (provided == null || provided.isEmpty) return stage;
    final clipped = provided.intersect(stage);
    if (clipped.isEmpty) return stage;
    return clipped;
  }

  void _calcTracks() {
    if (_viewWidth <= 0 || _viewHeight <= 0 || _trackHeight <= 0) {
      _trackCount = 0;
      _trackYPositions = const <double>[];
      _bottomTrackYPositions = const <double>[];
      _safeBottomY = 0;
      return;
    }

    final content = _contentRect();
    final videoHeight = content.height;
    final area = _option.area.clamp(0.0, 1.0);
    final double subtitleReserve;
    if (_option.safeArea) {
      // 18% of the actual video picture, never less than two full rows plus
      // breathing room, so single/double-line subtitles stay clear.
      subtitleReserve = max(videoHeight * 0.18, _trackHeight * 2.2)
          .clamp(0.0, videoHeight)
          .toDouble();
    } else {
      subtitleReserve = 0.0;
    }
    final safeBottomY = content.bottom - subtitleReserve;
    _safeBottomY = safeBottomY;

    // Area display bound and subtitle-safe bound share the same lower limit:
    // effectiveBottomY = min(displayAreaBottomY, safeBottomY) when safeArea is
    // enabled; otherwise the display-area bound alone.
    final displayAreaBottomY = content.top + videoHeight * area;
    final effectiveBottomY = _option.safeArea
        ? min(displayAreaBottomY, safeBottomY)
        : displayAreaBottomY;

    // Scrolling/top danmaku stay inside `[content.top + topPadding,
    // effectiveBottomY]`; every track must satisfy
    // `trackTop + trackHeight <= effectiveBottomY`.
    final availableScroll = effectiveBottomY - content.top - _topPadding;
    var scrollCount = availableScroll <= 0
        ? 0
        : (availableScroll / _trackHeight).floor().clamp(0, 10000);
    while (scrollCount > 0 &&
        content.top +
                _topPadding +
                scrollCount * _trackHeight >
            effectiveBottomY + 1e-6) {
      scrollCount--;
    }
    _trackCount = scrollCount;
    _trackYPositions = List<double>.generate(
      _trackCount,
      (i) => content.top + _topPadding + i * _trackHeight,
      growable: false,
    );

    // Bottom-fixed danmaku use `StaticDanmakuPainter`'s reversed y axis:
    // increasing yPosition moves the row upwards from the bottom edge.
    if (_option.safeArea) {
      // Anchor the bottom edge at effectiveBottomY and cap the stack at two
      // rows; overflow is dropped instead of falling back into the subtitles
      // or climbing into the middle of the picture.
      final stackSpace = effectiveBottomY - content.top;
      final maxByHeight = stackSpace <= 0
          ? 0
          : (stackSpace / _trackHeight).floor();
      final bottomCount = maxByHeight.clamp(0, 2);
      final bottomOrigin = _viewHeight - effectiveBottomY;
      _bottomTrackYPositions = List<double>.generate(
        bottomCount,
        (i) => bottomOrigin + i * _trackHeight,
        growable: false,
      );
    } else {
      final bottomOrigin = _viewHeight - content.bottom;
      final bottomCount = (videoHeight / _trackHeight).floor().clamp(0, 10000);
      _bottomTrackYPositions = List<double>.generate(
        bottomCount,
        (i) => bottomOrigin + i * _trackHeight,
        growable: false,
      );
    }
  }

  void _recalculateTracks() {
    _calcTracks();
    for (final item in _scrollDanmakuItems) {
      final idx = item.trackIndex;
      if (idx != null && idx >= 0 && idx < _trackYPositions.length) {
        item.yPosition = _centeredYPosition(
          _trackYPositions[idx],
          item.height,
        );
      }
    }
    for (final item in _staticDanmakuItems.value) {
      final isBottom = item.content.type == DanmakuItemType.bottom;
      final tracks = isBottom ? _bottomTrackYPositions : _trackYPositions;
      final idx = item.trackIndex;
      if (idx != null && idx >= 0 && idx < tracks.length) {
        item.yPosition = _centeredYPosition(tracks[idx], item.height);
        if (item.content.type == DanmakuItemType.top) {
          item.xPosition = (_viewWidth - item.width) / 2.0;
        }
      }
    }
    _pruneOutsideTracks();
  }

  /// Removes in-flight items that no longer fit the selected display area or
  /// the subtitle-safe band. Called synchronously so a settings change is
  /// visible on the very next frame instead of waiting for old danmaku to fly
  /// out of the screen.
  void _pruneOutsideTracks() {
    _scrollDanmakuItems.removeWhere((item) {
      final idx = item.trackIndex;
      final keep = idx != null && idx >= 0 && idx < _trackYPositions.length;
      if (!keep) item.dispose();
      return !keep;
    });
    _staticDanmakuItems.removeWhere((item) {
      final tracks = item.content.type == DanmakuItemType.bottom
          ? _bottomTrackYPositions
          : _trackYPositions;
      final idx = item.trackIndex;
      final keep = idx != null && idx >= 0 && idx < tracks.length;
      if (!keep) item.dispose();
      return !keep;
    });
  }

  bool _removeWhereDanmaku(bool Function(DanmakuContentItem<T>) test) {
    var removed = false;
    bool shouldRemove(DanmakuItem<T> item) {
      final match = test(item.content);
      if (match) {
        item.dispose();
        removed = true;
      }
      return match;
    }

    _scrollDanmakuItems.removeWhere(shouldRemove);
    final beforeSpecial = _specialDanmakuItems.length;
    _specialDanmakuItems.removeWhere(shouldRemove);
    final before = _staticDanmakuItems.value.length;
    _staticDanmakuItems.removeWhere(shouldRemove);
    if (_staticDanmakuItems.value.length != before) removed = true;
    if (removed) _tickNotifier.refresh();
    if (_specialDanmakuItems.length != beforeSpecial) {
      _specialTickNotifier.refresh();
    }
    return removed;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        /// 计算视图宽度
        _viewWidth = constraints.maxWidth;
        final viewHeight = constraints.maxHeight;
        if (_viewHeight != viewHeight) {
          _viewHeight = viewHeight;
          _calcTracks();
        }

        return ClipRect(
          child: ValueListenableBuilder<DanmakuOption>(
            valueListenable: _optionNotifier,
            builder: (context, option, child) {
              final opacity = option.opacity.clamp(0.05, 1.0);
              return IgnorePointer(
                child: Stack(
                  children: [
                    RepaintBoundary.wrap(
                      CustomPaint(
                        willChange: _running,
                        painter: ScrollDanmakuPainter(
                          repaint: _tickNotifier,
                          length: _scrollDanmakuItems.length,
                          danmakuItems: _scrollDanmakuItems,
                          durationInMilliseconds:
                              option.durationInMilliseconds,
                          rate: option.rate,
                          fontSize: option.fontSize,
                          fontWeight: option.fontWeight,
                          strokeWidth: option.strokeWidth,
                          devicePixelRatio: devicePixelRatio,
                          running: _running,
                          tick: _currentTickUs ~/ 1000,
                          opacity: opacity,
                          fontFamily: option.fontFamily,
                          fontFamilyFallback: option.fontFamilyFallback,
                          shadows: _shadows,
                          strokeColor: option.strokeColor,
                          strokeJoin: option.strokeJoin,
                          strokeCap: option.strokeCap,
                          safeBottomY: option.safeArea
                              ? _safeBottomY
                              : double.infinity,
                          positionsManagedExternally: true,
                        ),
                        size: Size.infinite,
                      ),
                      0,
                    ),
                    RepaintBoundary.wrap(
                      ValueListenableBuilder(
                        valueListenable: _staticDanmakuItems,
                        builder: (context, value, child) {
                          return CustomPaint(
                            painter: StaticDanmakuPainter(
                              length: value.length,
                              danmakuItems: value,
                              staticDurationInMilliseconds:
                                  option.staticDurationInMilliseconds,
                              fontSize: option.fontSize,
                              fontWeight: option.fontWeight,
                              strokeWidth: option.strokeWidth,
                              devicePixelRatio: devicePixelRatio,
                              tick: _currentTickUs ~/ 1000,
                              opacity: opacity,
                              fontFamily: option.fontFamily,
                              fontFamilyFallback: option.fontFamilyFallback,
                              shadows: _shadows,
                              strokeColor: option.strokeColor,
                              strokeJoin: option.strokeJoin,
                              strokeCap: option.strokeCap,
                              safeBottomY: option.safeArea
                                  ? _safeBottomY
                                  : double.infinity,
                            ),
                            size: Size.infinite,
                          );
                        },
                      ),
                      1,
                    ),
                    RepaintBoundary.wrap(
                      IgnorePointer(
                        child: CustomPaint(
                          willChange: _running,
                          painter: SpecialDanmakuPainter(
                            repaint: _specialTickNotifier,
                            tickMsListenable: _specialTickNotifier,
                            length: _specialDanmakuItems.length,
                            danmakuItems: _specialDanmakuItems,
                            fontSize: option.fontSize,
                            fontWeight: option.fontWeight,
                            strokeWidth: option.strokeWidth,
                            devicePixelRatio: devicePixelRatio,
                            running: _running,
                            tick: _currentTickUs ~/ 1000,
                            opacity: opacity,
                            fontFamily: option.fontFamily,
                            fontFamilyFallback: option.fontFamilyFallback,
                            shadows: _shadows,
                            strokeColor: option.strokeColor,
                            strokeJoin: option.strokeJoin,
                            strokeCap: option.strokeCap,
                            safeBottomY: option.safeArea
                                ? _safeBottomY
                                : double.infinity,
                          ),
                          size: Size.infinite,
                        ),
                      ),
                      2,
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  Iterable<DanmakuItem<T>> hitDanmaku(
      List<DanmakuItem<T>> danmakuItems, Offset position) sync* {
    if (danmakuItems.isNotEmpty) {
      final dy = position.dy;
      for (var i in danmakuItems.reversed) {
        final double danmakuY0;
        final double danmakuY1;
        if (i.content.type == DanmakuItemType.bottom) {
          danmakuY1 = _viewHeight - i.yPosition;
          danmakuY0 = danmakuY1 - i.height;
        } else {
          assert(i.content.type != DanmakuItemType.special);
          danmakuY0 = i.yPosition;
          danmakuY1 = danmakuY0 + i.height;
        }

        if (danmakuY0 <= dy && dy <= danmakuY1) {
          final dx = position.dx;
          if (i.xPosition <= dx && dx <= i.xPosition + i.width) {
            yield i;
          }
        }
      }
    }
  }

  DanmakuItem<T>? hitSingleDanmaku(
      List<DanmakuItem<T>> danmakuItems, Offset position) {
    if (danmakuItems.isNotEmpty) {
      final dy = position.dy;
      for (var i in danmakuItems.reversed) {
        final double danmakuY0;
        final double danmakuY1;
        if (i.content.type == DanmakuItemType.bottom) {
          danmakuY1 = _viewHeight - i.yPosition;
          danmakuY0 = danmakuY1 - i.height;
        } else {
          assert(i.content.type != DanmakuItemType.special);
          danmakuY0 = i.yPosition;
          danmakuY1 = danmakuY0 + i.height;
        }

        if (danmakuY0 <= dy && dy <= danmakuY1) {
          final dx = position.dx;
          if (i.xPosition <= dx && dx <= i.xPosition + i.width) {
            return i;
          }
        }
      }
    }
    return null;
  }

  Iterable<DanmakuItem<T>> findDanmaku(Offset pos) =>
      hitDanmaku(_staticDanmakuItems.value, pos)
          .followedBy(hitDanmaku(_scrollDanmakuItems, pos));

  DanmakuItem<T>? findSingleDanmaku(Offset pos) =>
      hitSingleDanmaku(_staticDanmakuItems.value, pos) ??
      hitSingleDanmaku(_scrollDanmakuItems, pos);
}

class ListValueNotifier<T> extends ValueNotifier<List<T>> {
  ListValueNotifier(super.value);

  void add(T item) {
    value.add(item);
    notifyListeners();
  }

  void clear() {
    if (value.isNotEmpty) {
      value.clear();
      notifyListeners();
    }
  }

  void removeWhere(bool Function(T element) test) {
    if (value.removeWhereUnsafe(test)) {
      notifyListeners();
    }
  }
}

extension ValueNotifierExt<T> on ValueNotifier<T> {
  @pragma("vm:prefer-inline")
  void refresh() {
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    notifyListeners();
  }
}

extension<E> on List<E> {
  bool removeWhereUnsafe(bool Function(E) test) {
    int write = 0;
    final length = this.length;
    for (int read = 0; read < length; read++) {
      final element = this[read];
      if (!test(element)) {
        if (write < read) this[write] = element;
        write++;
      }
    }
    if (length != write) {
      this.length = write;
      return true;
    }
    return false;
  }
}

class _DanmakuCacheKey {
  const _DanmakuCacheKey({
    required this.text,
    required this.colorArgb,
    required this.count,
    required this.selfSend,
    required this.isColorful,
    required this.emotesSignature,
    required this.protocolFontSize,
    required this.badgeCount,
  });

  factory _DanmakuCacheKey.fromContent(DanmakuContentItem content) {
    final emotes = content.emotes;
    String? emotesSignature;
    if (emotes != null && emotes.isNotEmpty) {
      final parts = <String>[
        for (final entry in emotes.entries)
          if (entry.value.image != null) '${entry.key}\u0000${entry.value.url}',
      ]..sort();
      if (parts.isNotEmpty) emotesSignature = parts.join('\u0001');
    }
    return _DanmakuCacheKey(
      text: content.text,
      colorArgb: content.color.toARGB32(),
      count: content.count,
      selfSend: content.selfSend,
      isColorful: content.isColorful,
      emotesSignature: emotesSignature,
      protocolFontSize: content.protocolFontSize,
      badgeCount: content.hasHighLikeBadge ? content.likeCount : null,
    );
  }

  final String text;
  final int colorArgb;
  final int? count;
  final bool selfSend;
  final bool isColorful;
  final String? emotesSignature;
  final double protocolFontSize;
  final int? badgeCount;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _DanmakuCacheKey &&
          text == other.text &&
          colorArgb == other.colorArgb &&
          count == other.count &&
          selfSend == other.selfSend &&
          isColorful == other.isColorful &&
          emotesSignature == other.emotesSignature &&
          protocolFontSize == other.protocolFontSize &&
          badgeCount == other.badgeCount;

  @override
  int get hashCode => Object.hash(
    text,
    colorArgb,
    count,
    selfSend,
    isColorful,
    emotesSignature,
    protocolFontSize,
    badgeCount,
  );
}

class _CachedDanmakuBitmap {
  _CachedDanmakuBitmap({
    required this.image,
    required this.width,
    required this.height,
  });

  final ui.Image image;
  final double width;
  final double height;
  int refCount = 1;
  bool _disposed = false;
}

class _DanmakuBitmapCache {
  static const int maxEntries = 128;

  final _entries = <_DanmakuCacheKey, _CachedDanmakuBitmap>{};

  _CachedDanmakuBitmap? acquire(_DanmakuCacheKey key) {
    final entry = _entries.remove(key);
    if (entry == null) return null;
    _entries[key] = entry;
    entry.refCount++;
    return entry;
  }

  _CachedDanmakuBitmap insertAndAcquire(
    _DanmakuCacheKey key, {
    required ui.Image image,
    required double width,
    required double height,
  }) {
    final previous = _entries.remove(key);
    if (previous != null) _decrement(previous);
    final entry = _CachedDanmakuBitmap(
      image: image,
      width: width,
      height: height,
    )..refCount = 2;
    _entries[key] = entry;
    while (_entries.length > maxEntries) {
      final oldestKey = _entries.keys.first;
      final evicted = _entries.remove(oldestKey);
      if (evicted != null) _decrement(evicted);
    }
    return entry;
  }

  void release(_CachedDanmakuBitmap entry) => _decrement(entry);

  void clear() {
    if (_entries.isEmpty) return;
    for (final entry in _entries.values) {
      _decrement(entry);
    }
    _entries.clear();
  }

  void _decrement(_CachedDanmakuBitmap entry) {
    if (entry._disposed) return;
    entry.refCount--;
    if (entry.refCount <= 0) {
      entry._disposed = true;
      DanmakuImageDisposer.enqueue(entry.image);
    }
  }
}
