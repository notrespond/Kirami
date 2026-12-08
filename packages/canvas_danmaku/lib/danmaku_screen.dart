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

  const DanmakuScreen({
    required this.createdController,
    required this.option,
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

  /// 弹幕高度
  late double _danmakuHeight;

  /// 弹幕轨道数
  int _trackCount = 0;

  /// 弹幕轨道位置（首次 build 前为空，避免早到的弹幕读取未初始化字段）
  List<double> _trackYPositions = const <double>[];

  /// 底部固定弹幕轨道。与滚动轨道分离，避免防挡字幕时压住底部字幕。
  List<double> _bottomTrackYPositions = const <double>[];

  /// 底部字幕安全区起始 y（开启防挡字幕时为画面高度的 18%）。
  double _safeBottomStart = 0;

  late final _random = Random();

  late final Ticker _ticker;
  late final ValueNotifier<int> _tickNotifier;
  late final ValueNotifier<int> _specialTickNotifier;
  late final ValueNotifier<double> _opacityNotifier;
  late int _lastTick = 0;

  final _bitmapCache = _DanmakuBitmapCache();

  /// 运行状态
  bool _running = true;

  @override
  void initState() {
    super.initState();
    _optionNotifier = ValueNotifier(widget.option);
    DmUtils.updateSelfSendPaint(_option.strokeWidth);

    _danmakuHeight = _textPainter.height;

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
      getOption: () => _option,
      isRunning: () => _running,
      findDanmaku: findDanmaku,
      findSingleDanmaku: findSingleDanmaku,
      getViewWidth: () => _viewWidth,
      getViewHeight: () => _viewHeight,
      scrollDanmaku: _scrollDanmakuItems,
      staticDanmaku: _staticDanmakuItems.value,
      specialDanmaku: _specialDanmakuItems,
    ));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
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
  static const int _rasterBudgetPerTick = 3;
  static const int _rasterTimeBudgetUs = 8000;

  void _tick(Duration elapsed) {
    _drainPending();
    final nextTick = elapsed.inMilliseconds + _lastTick;
    _tickNotifier.value = nextTick;
    if (_specialDanmakuItems.isNotEmpty) {
      _specialTickNotifier.value = nextTick;
    }
    if (_time++ > 10) {
      _time = 0;
      _lazyTick(nextTick);
    }
  }

  void _drainPending() {
    if (_pendingDanmaku.isEmpty) return;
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

  List<ui.Shadow> get _shadows => _option.shadowBlurRadius > 0
      ? [
          ui.Shadow(
            color: _option.shadowColor,
            offset: _option.shadowOffset,
            blurRadius: _option.shadowBlurRadius,
          ),
        ]
      : const [];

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

  int _trackIndexFor(List<double> tracks, double yPosition) {
    if (tracks.isEmpty) return -1;
    if (_danmakuHeight > 0) {
      final estimate = (yPosition / _danmakuHeight).round();
      if (estimate >= 0 &&
          estimate < tracks.length &&
          (tracks[estimate] - yPosition).abs() < 0.01) {
        return estimate;
      }
    }
    for (var i = 0; i < tracks.length; i++) {
      if ((tracks[i] - yPosition).abs() < 0.01) return i;
    }
    return -1;
  }

  List<double> _buildScrollTrackMaxEnd() {
    final tracks = _trackYPositions;
    final maxEnd = List<double>.filled(tracks.length, double.negativeInfinity);
    for (final item in _scrollDanmakuItems) {
      if (item.expired) continue;
      final idx = _trackIndexFor(tracks, item.yPosition);
      if (idx < 0) continue;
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
      if (_scrollCanAddToTrack(tracks[i], width)) return i;
    }
    return null;
  }

  double? _findOpenStaticTrack(List<double> tracks, {required bool isBottom}) {
    for (var i = 0; i < tracks.length; i++) {
      final yPosition = tracks[i];
      final open = isBottom
          ? _bottomCanAddToTrack(yPosition)
          : _topCanAddToTrack(yPosition);
      if (open) return yPosition;
    }
    return null;
  }

  _CachedDanmakuBitmap _rasterizeAndCache(
    _DanmakuCacheKey key,
    ui.Paragraph paragraph,
    DanmakuContentItem<T> content,
    double width,
    double height,
  ) {
    final image = DmUtils.recordDanmakuImage(
      contentParagraph: paragraph,
      content: content,
      fontSize: _option.fontSize,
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
    if (!anyEntryOpen && !content.selfSend && !_option.massiveMode) {
      return (saturated: true, rasterized: false);
    }

    final key = _DanmakuCacheKey.fromContent(content);
    final cached = _bitmapCache.acquire(key);
    if (cached != null) {
      var trackIndex = _findOpenScrollTrack(tracks, maxEnd, cached.width);
      var fallbackMassive = false;
      if (trackIndex == null) {
        if (content.selfSend) {
          trackIndex = 0;
        } else if (_option.massiveMode) {
          trackIndex = _random.nextInt(tracks.length);
          fallbackMassive = true;
        }
      }
      if (trackIndex == null) {
        _bitmapCache.release(cached);
        return (saturated: !anyEntryOpen, rasterized: false);
      }
      final yPosition = tracks[trackIndex];
      final item = DanmakuItem<T>(
        yPosition: yPosition,
        xPosition: _viewWidth,
        width: cached.width,
        height: cached.height,
        content: content,
        image: cached.image,
        onDisposeImage: () => _bitmapCache.release(cached),
      );
      _scrollDanmakuItems.add(item);
      if (!fallbackMassive) {
        final end = _viewWidth + cached.width;
        if (end > maxEnd[trackIndex]) maxEnd[trackIndex] = end;
      }
      if (_running && !_ticker.isActive) _ticker.start();
      return (saturated: false, rasterized: false);
    }

    final paragraph = DmUtils.generateParagraph(
      content: content,
      fontSize: _option.fontSize,
      fontWeight: _option.fontWeight,
      fontFamily: _option.fontFamily,
      fontFamilyFallback: _option.fontFamilyFallback,
      shadows: _shadows,
    );
    final danmakuWidth = (content.selfSend
            ? paragraph.maxIntrinsicWidth + 4
            : paragraph.maxIntrinsicWidth) +
        _option.strokeWidth;
    final danmakuHeight = paragraph.height + _option.strokeWidth;

    var trackIndex = _findOpenScrollTrack(tracks, maxEnd, danmakuWidth);
    var fallbackMassive = false;
    if (trackIndex == null) {
      if (content.selfSend) {
        trackIndex = 0;
      } else if (_option.massiveMode) {
        trackIndex = _random.nextInt(tracks.length);
        fallbackMassive = true;
      }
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
    );
    paragraph.dispose();

    final yPosition = tracks[trackIndex];
    _scrollDanmakuItems.add(
      DanmakuItem<T>(
        yPosition: yPosition,
        xPosition: _viewWidth,
        width: entry.width,
        height: entry.height,
        content: content,
        image: entry.image,
        onDisposeImage: () => _bitmapCache.release(entry),
      ),
    );
    if (!fallbackMassive) {
      final end = _viewWidth + entry.width;
      if (end > maxEnd[trackIndex]) maxEnd[trackIndex] = end;
    }
    if (_running && !_ticker.isActive) _ticker.start();
    return (saturated: false, rasterized: true);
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

    final yPosition = _findOpenStaticTrack(tracks, isBottom: isBottom);
    if (yPosition == null) return (saturated: true, rasterized: false);

    final key = _DanmakuCacheKey.fromContent(content);
    final cached = _bitmapCache.acquire(key);
    final _CachedDanmakuBitmap entry;
    var rasterized = false;
    if (cached != null) {
      entry = cached;
    } else {
      final paragraph = DmUtils.generateParagraph(
        content: content,
        fontSize: _option.fontSize,
        fontWeight: _option.fontWeight,
        fontFamily: _option.fontFamily,
        fontFamilyFallback: _option.fontFamilyFallback,
        shadows: _shadows,
      );
      final danmakuWidth = (content.selfSend
              ? paragraph.maxIntrinsicWidth + 4
              : paragraph.maxIntrinsicWidth) +
          _option.strokeWidth;
      final danmakuHeight = paragraph.height + _option.strokeWidth;
      entry = _rasterizeAndCache(
        key,
        paragraph,
        content,
        danmakuWidth,
        danmakuHeight,
      );
      paragraph.dispose();
      rasterized = true;
    }

    final item = DanmakuItem<T>(
      yPosition: yPosition,
      xPosition: _viewWidth,
      width: entry.width,
      height: entry.height,
      content: content,
      image: entry.image,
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
    _specialTickNotifier.value = _tickNotifier.value;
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
      _lastTick = _tickNotifier.value;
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
  void _updateOption(DanmakuOption option) {
    final oldSafeBottomStart = _safeBottomStart;
    final lineHeightChanged = option.lineHeight != _option.lineHeight;
    if (lineHeightChanged) {
      _optionNotifier.value = option;
      _danmakuHeight = _textPainter.height;
      _recalculateTracks(oldSafeBottomStart);
      return;
    }

    final fontSizeChanged = option.fontSize != _option.fontSize;
    final fontFamilyChanged = option.fontFamily != _option.fontFamily ||
        !listEquals(option.fontFamilyFallback, _option.fontFamilyFallback);

    final clearScroll = option.hideScroll && !_option.hideScroll;

    final clearParagraph = fontSizeChanged ||
        fontFamilyChanged ||
        option.fontWeight != _option.fontWeight ||
        option.strokeWidth != _option.strokeWidth ||
        option.strokeColor != _option.strokeColor ||
        option.strokeJoin != _option.strokeJoin ||
        option.strokeCap != _option.strokeCap ||
        option.shadowColor != _option.shadowColor ||
        option.shadowOffset != _option.shadowOffset ||
        option.shadowBlurRadius != _option.shadowBlurRadius;

    final needRestart = _ticker.isActive && clearScroll && clearParagraph;
    if (needRestart) {
      _lastTick = _tickNotifier.value;
      _ticker.stop();
    }

    /// 需要隐藏弹幕时清理已有弹幕
    if (clearScroll) {
      for (var e in _scrollDanmakuItems) {
        e.dispose();
      }
      _scrollDanmakuItems.clear();
    }

    final clearTop = option.hideTop && !_option.hideTop;
    final clearBottom = option.hideBottom && !_option.hideBottom;
    final hideTopChanged = option.hideTop != _option.hideTop;
    final hideBottomChanged = option.hideBottom != _option.hideBottom;
    final hideScrollChanged = option.hideScroll != _option.hideScroll;
    final hideSpecialChanged = option.hideSpecial != _option.hideSpecial;
    final durationChanged = option.duration != _option.duration;
    final staticDurationChanged =
        option.staticDuration != _option.staticDuration;
    final massiveModeChanged = option.massiveMode != _option.massiveMode;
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
    if (option.hideSpecial && !_option.hideSpecial) {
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

    final areaChanged = option.area != _option.area;
    final safeAreaChanged = option.safeArea != _option.safeArea;
    final nonOpacityOptionChanged = clearParagraph ||
        hideTopChanged ||
        hideBottomChanged ||
        hideScrollChanged ||
        hideSpecialChanged ||
        durationChanged ||
        staticDurationChanged ||
        massiveModeChanged ||
        areaChanged ||
        safeAreaChanged;
    _optionNotifier.value = option;
    if (fontSizeChanged) {
      _danmakuHeight = _textPainter.height;
    }
    if (fontSizeChanged || areaChanged || safeAreaChanged) {
      _recalculateTracks(oldSafeBottomStart);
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
  bool _scrollCanAddToTrack(double yPosition, double newDanmakuWidth) {
    for (DanmakuItem item in _scrollDanmakuItems) {
      if (item.yPosition == yPosition) {
        final existingEndPosition = item.xPosition + item.width;
        // 首先保证进入屏幕时不发生重叠，其次保证知道移出屏幕前不与速度慢的弹幕(弹幕宽度较小)发生重叠
        if (_viewWidth - existingEndPosition < 0) {
          return false;
        }
        if (item.width < newDanmakuWidth) {
          if ((1 -
                  ((_viewWidth - item.xPosition) / (item.width + _viewWidth))) >
              ((_viewWidth) / (_viewWidth + newDanmakuWidth))) {
            return false;
          }
        }
      }
    }
    return true;
  }

  /// 确定顶部弹幕是否可以添加
  bool _topCanAddToTrack(double yPosition) {
    for (DanmakuItem item in _staticDanmakuItems.value) {
      if (item.content.type == DanmakuItemType.top &&
          item.yPosition == yPosition) {
        return false;
      }
    }
    return true;
  }

  /// 确定底部弹幕是否可以添加
  bool _bottomCanAddToTrack(double yPosition) {
    for (DanmakuItem item in _staticDanmakuItems.value) {
      if (item.content.type == DanmakuItemType.bottom &&
          item.yPosition == yPosition) {
        return false;
      }
    }
    return true;
  }

  @pragma("vm:prefer-inline")
  void _lazyTick(int tick) {
    // 移除屏幕外滚动弹幕
    _scrollDanmakuItems.removeWhere((item) => item.needRemove(item.expired));
    // 移除静态弹幕
    _staticDanmakuItems.removeWhere((item) => item.needRemove(!item.suspend &&
        item.drawTick != null &&
        (tick - item.drawTick!) >= _option.staticDurationInMilliseconds));
    // 移除高级弹幕
    _specialDanmakuItems.removeWhere((item) => item.needRemove(item.expired));
    // 暂停动画
    if (_scrollDanmakuItems.isEmpty &&
        _specialDanmakuItems.isEmpty &&
        _staticDanmakuItems.value.isEmpty &&
        _pendingDanmaku.isEmpty &&
        _ticker.isActive) {
      _lastTick = tick;
      _ticker.stop();
    }
  }

  void _calcTracks() {
    if (_viewHeight <= 0 || _danmakuHeight <= 0) {
      _trackCount = 0;
      _trackYPositions = const <double>[];
      _bottomTrackYPositions = const <double>[];
      _safeBottomStart = 0;
      return;
    }

    final area = _option.area.clamp(0.0, 1.0);
    final safeHeight = _option.safeArea ? _viewHeight * 0.18 : 0.0;
    // Scrolling/top danmaku stop above the 18% subtitle band. A smaller
    // display area already sits above that band, so it keeps its own limit.
    final areaHeight = _viewHeight * area;
    final scrollHeight = _option.safeArea
        ? areaHeight.clamp(0.0, _viewHeight * 0.82)
        : areaHeight;
    _trackCount = (scrollHeight / _danmakuHeight).floor().clamp(0, 10000);
    _trackYPositions = List<double>.generate(
      _trackCount,
      (i) => i * _danmakuHeight,
      growable: false,
    );

    // Bottom-fixed danmaku are laid out from the safe line upwards, so they
    // never cover hard/soft subtitles. With the switch off they use the full
    // screen height.
    _safeBottomStart = safeHeight;
    final bottomHeight = (_viewHeight - safeHeight).clamp(0.0, _viewHeight);
    final bottomCount = (bottomHeight / _danmakuHeight).floor().clamp(0, 10000);
    _bottomTrackYPositions = List<double>.generate(
      bottomCount,
      (i) => safeHeight + i * _danmakuHeight,
      growable: false,
    );
  }

  void _recalculateTracks(double oldSafeBottomStart) {
    _calcTracks();
    final delta = _safeBottomStart - oldSafeBottomStart;
    if (delta > 0) {
      for (final item in _staticDanmakuItems.value) {
        if (item.content.type != DanmakuItemType.bottom) continue;
        final maxY = max(0.0, _viewHeight - item.height);
        item.yPosition = (item.yPosition + delta).clamp(0.0, maxY);
      }
    }
    _pruneOutsideTracks();
  }

  /// Removes in-flight items that no longer fit the selected display area or
  /// the subtitle-safe band. Called synchronously so a settings change is
  /// visible on the very next frame instead of waiting for old danmaku to fly
  /// out of the screen.
  void _pruneOutsideTracks() {
    final scrollLimit =
        _trackYPositions.isEmpty ? 0.0 : _trackYPositions.last + _danmakuHeight;
    final bottomLimit = _bottomTrackYPositions.isEmpty
        ? 0.0
        : _bottomTrackYPositions.last + _danmakuHeight;
    bool removeScroll(DanmakuItem<T> item) {
      final keep = item.yPosition < scrollLimit - 0.01;
      if (!keep) item.dispose();
      return !keep;
    }

    _scrollDanmakuItems.removeWhere(removeScroll);
    _staticDanmakuItems.removeWhere((item) {
      final keep = item.content.type == DanmakuItemType.bottom
          ? item.yPosition >= _safeBottomStart - 0.01 &&
              item.yPosition < bottomLimit - 0.01
          : item.yPosition < scrollLimit - 0.01;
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
          child: ValueListenableBuilder<double>(
            valueListenable: _opacityNotifier,
            builder: (context, opacity, child) => IgnorePointer(
              child: Stack(
                children: [
                  RepaintBoundary.wrap(
                    ValueListenableBuilder(
                      valueListenable: _tickNotifier,
                      builder: (context, value, child) {
                        return CustomPaint(
                          willChange: _running,
                          painter: ScrollDanmakuPainter(
                            length: _scrollDanmakuItems.length,
                            danmakuItems: _scrollDanmakuItems,
                            durationInMilliseconds:
                                _option.durationInMilliseconds,
                            fontSize: _option.fontSize,
                            fontWeight: _option.fontWeight,
                            strokeWidth: _option.strokeWidth,
                            devicePixelRatio: devicePixelRatio,
                            running: _running,
                            tick: value,
                            opacity: opacity,
                            fontFamily: _option.fontFamily,
                            fontFamilyFallback: _option.fontFamilyFallback,
                            shadows: _shadows,
                            strokeColor: _option.strokeColor,
                            strokeJoin: _option.strokeJoin,
                            strokeCap: _option.strokeCap,
                          ),
                          size: Size.infinite,
                        );
                      },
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
                                _option.staticDurationInMilliseconds,
                            fontSize: _option.fontSize,
                            fontWeight: _option.fontWeight,
                            strokeWidth: _option.strokeWidth,
                            devicePixelRatio: devicePixelRatio,
                            tick: _tickNotifier.value,
                            opacity: opacity,
                            fontFamily: _option.fontFamily,
                            fontFamilyFallback: _option.fontFamilyFallback,
                            shadows: _shadows,
                            strokeColor: _option.strokeColor,
                            strokeJoin: _option.strokeJoin,
                            strokeCap: _option.strokeCap,
                          ),
                          size: Size.infinite,
                        );
                      },
                    ),
                    1,
                  ),
                  RepaintBoundary.wrap(
                    IgnorePointer(
                        child: ValueListenableBuilder(
                      valueListenable: _specialTickNotifier,
                      builder: (context, value, child) {
                        return CustomPaint(
                          willChange: _running,
                          painter: SpecialDanmakuPainter(
                            length: _specialDanmakuItems.length,
                            danmakuItems: _specialDanmakuItems,
                            fontSize: _option.fontSize,
                            fontWeight: _option.fontWeight,
                            strokeWidth: _option.strokeWidth,
                            devicePixelRatio: devicePixelRatio,
                            running: _running,
                            tick: value,
                            opacity: opacity,
                            fontFamily: _option.fontFamily,
                            fontFamilyFallback: _option.fontFamilyFallback,
                            shadows: _shadows,
                            strokeColor: _option.strokeColor,
                            strokeJoin: _option.strokeJoin,
                            strokeCap: _option.strokeCap,
                          ),
                          size: Size.infinite,
                        );
                      },
                    )),
                    2,
                  ),
                ],
              ),
            ),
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
  });

  factory _DanmakuCacheKey.fromContent(DanmakuContentItem content) =>
      _DanmakuCacheKey(
        text: content.text,
        colorArgb: content.color.toARGB32(),
        count: content.count,
        selfSend: content.selfSend,
        isColorful: content.isColorful,
      );

  final String text;
  final int colorArgb;
  final int? count;
  final bool selfSend;
  final bool isColorful;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _DanmakuCacheKey &&
          text == other.text &&
          colorArgb == other.colorArgb &&
          count == other.count &&
          selfSend == other.selfSend &&
          isColorful == other.isColorful;

  @override
  int get hashCode => Object.hash(text, colorArgb, count, selfSend, isColorful);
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
