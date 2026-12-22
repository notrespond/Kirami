import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/asr/local_caption_layout.dart';
import '../../core/player/bili_subtitle_controller.dart';

import 'bili_motion.dart' show kCurveM3, kDockHide, kDockWake;

/// Displays active Bilibili CC / AI subtitles (single or bilingual stacked)
/// or streamed local captions with zero `BackdropFilter` overhead and
/// dock-aware bottom avoidance.
class BiliSubtitleOverlay extends StatefulWidget {
  const BiliSubtitleOverlay({
    super.key,
    required this.controller,
    required this.controlsVisible,
  });

  /// Clears the floating dock height (12 margin + 8 pad + 36 controls + 4 gap
  /// + 36 progress bar incl. waveform + 6 pad = 102px; hovered wave peaks at
  /// 106px) with comfortable vertical breathing room.
  static const double dockVisibleBottomPadding = 114.0;
  static const double hiddenBottomPadding = 22.0;

  /// Streaming captions hug the measured text width (with comfortable inner
  /// padding and a small minimum), while the pill is capped at 76% of the
  /// player width (within the 72%–78% target range) and then wraps at word
  /// boundaries to at most two visual lines.
  static const double streamingWidthFactor = 0.76;
  static const double streamingMinWidth = 96.0;
  static const double streamingMaxWidth = 1400.0;
  static const double streamingHorizontalPadding = 12.0;
  static const double streamingSettledOpacity = 0.78;
  static const double streamingWidthSlack = 6.0;

  /// Smooth, overshoot-free pill resize and gentle tail/line opacity motion.
  static const Duration streamingResizeDuration = Duration(milliseconds: 180);
  static const Curve streamingResizeCurve = Curves.easeOutCubic;
  static const Duration streamingTailFadeDuration = Duration(milliseconds: 140);
  static const Curve streamingTailFadeCurve = Curves.easeOut;
  static const Duration streamingLineFadeDuration = Duration(milliseconds: 140);
  static const Curve streamingLineFadeCurve = Curves.easeOut;

  final SubtitleOverlaySource controller;
  final bool controlsVisible;

  /// Maximum pill width for a given player width. This is an upper bound only:
  /// the rendered pill shrinks to fit its measured text.
  static double streamingPillWidth(double viewportWidth) {
    if (viewportWidth <= 0) return 0;
    // The overlay's AnimatedPadding reserves 24px on each horizontal side.
    final available = viewportWidth - 48.0;
    if (available <= 0) return 0;
    final target = viewportWidth * streamingWidthFactor;
    final capped = math.min(target, streamingMaxWidth);
    return math.max(0.0, math.min(capped, available));
  }

  @override
  State<BiliSubtitleOverlay> createState() => _BiliSubtitleOverlayState();
}

class _BiliSubtitleOverlayState extends State<BiliSubtitleOverlay> {
  static TextStyle _primaryStyle(double fontSize, double bgOpacity) =>
      TextStyle(
        color: Colors.white,
        fontSize: fontSize,
        fontWeight: FontWeight.w500,
        height: 1.32,
        shadows: bgOpacity < 0.2
            ? const [
                Shadow(
                  color: Colors.black87,
                  blurRadius: 4,
                  offset: Offset(0, 1),
                ),
              ]
            : null,
      );

  static TextStyle _hintStyle() => TextStyle(
    color: Colors.white.withValues(alpha: 0.84),
    fontSize: 12,
    fontWeight: FontWeight.w400,
    height: 1.25,
  );

  static Widget _hintText(ActiveSubtitleFrame frame, TextStyle style) {
    return Text(
      frame.hint,
      key: const Key('bili-subtitle-hint'),
      textAlign: TextAlign.center,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
  }

  static double _measureText(
    String text,
    TextStyle style,
    TextScaler textScaler,
  ) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      maxLines: 1,
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: LayoutBuilder(
          builder: (context, constraints) => ListenableBuilder(
            listenable: widget.controller,
            builder: (context, _) {
              final controller = widget.controller;
              final fontSize = controller.fontSize;
              final bgOpacity = controller.bgOpacity.clamp(0.0, 0.9);
              return ValueListenableBuilder<ActiveSubtitleFrame>(
                valueListenable: controller.activeFrame,
                builder: (context, frame, _) {
                  if (frame.isEmpty) return const SizedBox.shrink();
                  final maxLines = controller.maxPrimaryLines;
                  final defaultStyle = DefaultTextStyle.of(context).style;
                  final primaryStyle = defaultStyle.merge(
                    _primaryStyle(fontSize, bgOpacity),
                  );
                  final hintStyle = defaultStyle.merge(_hintStyle());
                  final textScaler = MediaQuery.textScalerOf(context);
                  final isStreaming =
                      maxLines != null && frame.primary.isNotEmpty;

                  final Widget pill;
                  if (isStreaming) {
                    final maxPillWidth = BiliSubtitleOverlay.streamingPillWidth(
                      constraints.maxWidth,
                    );
                    if (maxPillWidth <= 0) return const SizedBox.shrink();
                    const padding =
                        BiliSubtitleOverlay.streamingHorizontalPadding;
                    const slack = BiliSubtitleOverlay.streamingWidthSlack;
                    final textMaxWidth = math.max(
                      0.0,
                      maxPillWidth - padding * 2 - slack,
                    );
                    final widthCache = <String, double>{};
                    double measureWidth(String text) => widthCache.putIfAbsent(
                      text,
                      () => _measureText(text, primaryStyle, textScaler),
                    );
                    final layout = layoutLocalCaptionText(
                      frame.primary,
                      maxWidth: textMaxWidth,
                      measureWidth: measureWidth,
                    );
                    var contentWidth = 0.0;
                    if (layout.settledLine.isNotEmpty) {
                      contentWidth = math.max(
                        contentWidth,
                        measureWidth(layout.settledLine),
                      );
                    }
                    if (layout.activeLine.isNotEmpty) {
                      contentWidth = math.max(
                        contentWidth,
                        measureWidth(layout.activeLine),
                      );
                    }
                    if (frame.hint.isNotEmpty) {
                      final hintWidth = _measureText(
                        frame.hint,
                        hintStyle,
                        textScaler,
                      );
                      contentWidth = math.max(
                        contentWidth,
                        math.min(hintWidth, textMaxWidth),
                      );
                    }
                    final secondaryStyle = defaultStyle.merge(
                      TextStyle(
                        color: Colors.white.withValues(alpha: 0.88),
                        fontSize: (fontSize * 0.85).clamp(11.0, 20.0),
                        fontWeight: FontWeight.w400,
                        height: 1.28,
                        shadows: bgOpacity < 0.2
                            ? const [
                                Shadow(
                                  color: Colors.black87,
                                  blurRadius: 4,
                                  offset: Offset(0, 1),
                                ),
                              ]
                            : null,
                      ),
                    );
                    if (frame.secondary.isNotEmpty) {
                      final secPainter = TextPainter(
                        text: TextSpan(
                          text: frame.secondary,
                          style: secondaryStyle,
                        ),
                        maxLines: 2,
                        textDirection: TextDirection.ltr,
                        textScaler: textScaler,
                      )..layout(maxWidth: textMaxWidth);
                      contentWidth = math.max(
                        contentWidth,
                        secPainter.width,
                      );
                      secPainter.dispose();
                    }
                    final minComfortWidth = math.min(
                      BiliSubtitleOverlay.streamingMinWidth,
                      maxPillWidth,
                    );
                    final targetWidth = math.min(
                      maxPillWidth,
                      math.max(
                        minComfortWidth,
                        contentWidth.ceilToDouble() + padding * 2 + slack,
                      ),
                    );
                    pill = _StreamingCaptionPill(
                      key: ObjectKey(controller),
                      fullText: frame.primary.trim(),
                      secondaryText: frame.secondary.trim(),
                      layout: layout,
                      targetWidth: targetWidth,
                      maxWidth: maxPillWidth,
                      primaryStyle: primaryStyle,
                      secondaryStyle: secondaryStyle,
                      bgOpacity: bgOpacity,
                      hint: frame.hint.isNotEmpty
                          ? _hintText(frame, hintStyle)
                          : null,
                    );
                  } else {
                    // Official static subtitles keep the legacy centered
                    // auto-width pill with no line limit.
                    pill = Container(
                      key: const Key('bili-subtitle-pill'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: bgOpacity),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (frame.primary.isNotEmpty)
                            Text(
                              frame.primary,
                              key: const Key('bili-subtitle-primary'),
                              textAlign: TextAlign.center,
                              maxLines: maxLines,
                              overflow: maxLines != null
                                  ? TextOverflow.ellipsis
                                  : null,
                              style: primaryStyle,
                            ),
                          if (frame.secondary.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              frame.secondary,
                              key: const Key('bili-subtitle-secondary'),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.88),
                                fontSize: (fontSize * 0.85).clamp(11.0, 20.0),
                                fontWeight: FontWeight.w400,
                                height: 1.28,
                                shadows: bgOpacity < 0.2
                                    ? const [
                                        Shadow(
                                          color: Colors.black87,
                                          blurRadius: 4,
                                          offset: Offset(0, 1),
                                        ),
                                      ]
                                    : null,
                              ),
                            ),
                          ],
                          if (frame.hint.isNotEmpty) ...[
                            if (frame.primary.isNotEmpty)
                              const SizedBox(height: 2),
                            _hintText(frame, hintStyle),
                          ],
                        ],
                      ),
                    );
                  }

                  return AnimatedPadding(
                    key: const Key('bili-subtitle-padding'),
                    duration: widget.controlsVisible ? kDockWake : kDockHide,
                    curve: kCurveM3,
                    padding: EdgeInsets.fromLTRB(
                      24,
                      0,
                      24,
                      widget.controlsVisible
                          ? BiliSubtitleOverlay.dockVisibleBottomPadding
                          : BiliSubtitleOverlay.hiddenBottomPadding,
                    ),
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: pill,
                    ),
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Local streaming pill with a content-hugging, smoothly animated width and
/// a restrained opacity-only reveal for newly appended caption tails.
class _StreamingCaptionPill extends StatefulWidget {
  const _StreamingCaptionPill({
    super.key,
    required this.fullText,
    required this.secondaryText,
    required this.layout,
    required this.targetWidth,
    required this.maxWidth,
    required this.primaryStyle,
    required this.secondaryStyle,
    required this.bgOpacity,
    required this.hint,
  });

  final String fullText;
  final String secondaryText;
  final LocalCaptionLayout layout;
  final double targetWidth;
  final double maxWidth;
  final TextStyle primaryStyle;
  final TextStyle secondaryStyle;
  final double bgOpacity;
  final Widget? hint;

  @override
  State<_StreamingCaptionPill> createState() => _StreamingCaptionPillState();
}

class _StreamingCaptionPillState extends State<_StreamingCaptionPill> {
  String _stablePrefix = '';
  String _fadeTail = '';
  double _tailFadeBegin = 0.0;
  int _fadeGeneration = 0;
  int _animatingGeneration = 0;
  bool _tailAnimating = false;

  String _secondaryStablePrefix = '';
  String _secondaryFadeTail = '';
  double _secondaryTailFadeBegin = 0.35;
  int _secondaryFadeGeneration = 0;
  int _secondaryAnimatingGeneration = 0;
  bool _secondaryTailAnimating = false;

  static int _commonPrefixLength(String a, String b) {
    final limit = math.min(a.length, b.length);
    var len = 0;
    while (len < limit && a.codeUnitAt(len) == b.codeUnitAt(len)) {
      len++;
    }
    // Never split a UTF-16 surrogate pair at the prefix boundary.
    if (len > 0 && len < limit) {
      final cu = a.codeUnitAt(len - 1);
      if (cu >= 0xD800 && cu <= 0xDBFF) len--;
    }
    return len;
  }

  @override
  void initState() {
    super.initState();
    _startWholeLineFade(beginOpacity: 0.35);
    if (widget.secondaryText.isNotEmpty) {
      _updateSecondaryFade('', widget.secondaryText);
    }
  }

  void _updateSecondaryFade(String oldText, String newText) {
    if (newText.isEmpty) {
      _secondaryStablePrefix = '';
      _secondaryFadeTail = '';
      _secondaryTailAnimating = false;
      return;
    }
    if (oldText == newText) return;
    if (oldText.isNotEmpty &&
        newText.startsWith(oldText) &&
        newText.length > oldText.length) {
      _secondaryStablePrefix = oldText;
      _secondaryFadeTail = newText.substring(oldText.length);
      _secondaryTailFadeBegin = 0.0;
    } else if (oldText.isNotEmpty) {
      final lcp = _commonPrefixLength(oldText, newText);
      if (lcp > 0) {
        _secondaryStablePrefix = newText.substring(0, lcp);
        _secondaryFadeTail = newText.substring(lcp);
        _secondaryTailFadeBegin = 0.55;
      } else {
        _secondaryStablePrefix = '';
        _secondaryFadeTail = newText;
        _secondaryTailFadeBegin = 0.35;
      }
    } else {
      _secondaryStablePrefix = '';
      _secondaryFadeTail = newText;
      _secondaryTailFadeBegin = 0.35;
    }
    _secondaryFadeGeneration++;
    _secondaryAnimatingGeneration = _secondaryFadeGeneration;
    _secondaryTailAnimating = _secondaryFadeTail.isNotEmpty;
  }

  void _onSecondaryFadeEnd(int generation) {
    if (!mounted ||
        generation != _secondaryAnimatingGeneration ||
        !_secondaryTailAnimating) {
      return;
    }
    setState(() => _secondaryTailAnimating = false);
  }

  void _startWholeLineFade({double beginOpacity = 0.35}) {
    _fadeGeneration++;
    _animatingGeneration = _fadeGeneration;
    _stablePrefix = '';
    _fadeTail = widget.layout.activeLine;
    _tailFadeBegin = beginOpacity;
    _tailAnimating = _fadeTail.isNotEmpty;
  }

  @override
  void didUpdateWidget(covariant _StreamingCaptionPill oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.secondaryText != widget.secondaryText) {
      _updateSecondaryFade(oldWidget.secondaryText, widget.secondaryText);
    }
    if (oldWidget.fullText == widget.fullText) {
      if (oldWidget.layout.activeLine != widget.layout.activeLine) {
        _stablePrefix = widget.layout.activeLine;
        _fadeTail = '';
        _tailAnimating = false;
      }
      return;
    }
    final oldText = oldWidget.fullText;
    final newText = widget.fullText;
    final activeLine = widget.layout.activeLine;
    if (oldText.isNotEmpty &&
        newText.startsWith(oldText) &&
        newText.length > oldText.length) {
      // Only the newly appended suffix fades in; everything that was already
      // visible stays at opacity 1.0, even if a line break carried an older
      // word down to the active line.
      final activeStart = activeLine.isEmpty
          ? -1
          : newText.lastIndexOf(activeLine);
      final stableCount = activeStart >= 0
          ? math.min(
              math.max(oldText.length - activeStart, 0),
              activeLine.length,
            )
          : 0;
      _fadeGeneration++;
      _animatingGeneration = _fadeGeneration;
      _stablePrefix = activeLine.substring(0, stableCount);
      _fadeTail = activeLine.substring(stableCount);
      _tailFadeBegin = 0.0;
      _tailAnimating = _fadeTail.isNotEmpty;
      return;
    }
    // Non-monotonic sliding-window revision (e.g. SenseVoice correcting a
    // homophone or punctuation mid-sentence): keep the shared prefix fully
    // opaque and gently settle only the changed suffix so text never blinks.
    if (oldText.isNotEmpty && newText.isNotEmpty) {
      final lcp = _commonPrefixLength(oldText, newText);
      if (lcp > 0) {
        final activeStart = activeLine.isEmpty
            ? -1
            : newText.lastIndexOf(activeLine);
        if (activeStart >= 0) {
          final stableCount = math.min(
            math.max(lcp - activeStart, 0),
            activeLine.length,
          );
          if (stableCount > 0) {
            _fadeGeneration++;
            _animatingGeneration = _fadeGeneration;
            _stablePrefix = activeLine.substring(0, stableCount);
            _fadeTail = activeLine.substring(stableCount);
            _tailFadeBegin = 0.55;
            _tailAnimating = _fadeTail.isNotEmpty;
            return;
          }
        }
      }
    }
    // Brand-new sentence: soften the swap instead of blinking from zero alpha.
    _startWholeLineFade(beginOpacity: 0.35);
  }

  void _onTailFadeEnd(int generation) {
    if (!mounted || generation != _animatingGeneration || !_tailAnimating) {
      return;
    }
    setState(() => _tailAnimating = false);
  }

  @override
  Widget build(BuildContext context) {
    final primaryStyle = widget.primaryStyle;
    final settledStyle = primaryStyle.copyWith(
      color: Colors.white.withValues(
        alpha: BiliSubtitleOverlay.streamingSettledOpacity,
      ),
    );
    final contentChildren = <Widget>[];
    if (widget.layout.settledLine.isNotEmpty) {
      final settledLine = widget.layout.settledLine;
      contentChildren.add(
        TweenAnimationBuilder<double>(
          key: ValueKey<String>('settled-$settledLine'),
          tween: Tween<double>(begin: 0.88, end: 1.0),
          duration: BiliSubtitleOverlay.streamingLineFadeDuration,
          curve: BiliSubtitleOverlay.streamingLineFadeCurve,
          builder: (context, opacity, child) =>
              Opacity(opacity: opacity, child: child),
          child: Text(
            settledLine,
            key: const Key('bili-subtitle-settled-line'),
            textAlign: TextAlign.left,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.clip,
            style: settledStyle,
          ),
        ),
      );
    }
    if (widget.layout.activeLine.isNotEmpty) {
      if (_tailAnimating && _fadeTail.isNotEmpty) {
        final generation = _fadeGeneration;
        contentChildren.add(
          TweenAnimationBuilder<double>(
            key: ValueKey<String>('active-tail-$generation'),
            tween: Tween<double>(begin: _tailFadeBegin, end: 1.0),
            duration: BiliSubtitleOverlay.streamingTailFadeDuration,
            curve: BiliSubtitleOverlay.streamingTailFadeCurve,
            onEnd: () => _onTailFadeEnd(generation),
            builder: (context, opacity, _) => Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: _stablePrefix,
                    style: const TextStyle(color: Colors.white),
                  ),
                  TextSpan(
                    text: _fadeTail,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: opacity),
                    ),
                  ),
                ],
              ),
              key: const Key('bili-subtitle-primary'),
              textAlign: TextAlign.left,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.clip,
              style: primaryStyle,
            ),
          ),
        );
      } else {
        contentChildren.add(
          Text(
            widget.layout.activeLine,
            key: const Key('bili-subtitle-primary'),
            textAlign: TextAlign.left,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.clip,
            style: primaryStyle,
          ),
        );
      }
    }
    if (widget.secondaryText.isNotEmpty) {
      if (contentChildren.isNotEmpty) {
        contentChildren.add(const SizedBox(height: 2));
      }
      final secondaryBase = widget.secondaryStyle.color ?? Colors.white;
      if (_secondaryTailAnimating && _secondaryFadeTail.isNotEmpty) {
        final generation = _secondaryFadeGeneration;
        contentChildren.add(
          TweenAnimationBuilder<double>(
            key: ValueKey<String>('secondary-tail-$generation'),
            tween: Tween<double>(begin: _secondaryTailFadeBegin, end: 1.0),
            duration: BiliSubtitleOverlay.streamingTailFadeDuration,
            curve: BiliSubtitleOverlay.streamingTailFadeCurve,
            onEnd: () => _onSecondaryFadeEnd(generation),
            builder: (context, opacity, _) => Text.rich(
              TextSpan(
                children: [
                  if (_secondaryStablePrefix.isNotEmpty)
                    TextSpan(
                      text: _secondaryStablePrefix,
                      style: TextStyle(color: secondaryBase),
                    ),
                  TextSpan(
                    text: _secondaryFadeTail,
                    style: TextStyle(
                      color: secondaryBase.withValues(
                        alpha: secondaryBase.a * opacity,
                      ),
                    ),
                  ),
                ],
              ),
              key: const Key('bili-subtitle-secondary'),
              textAlign: TextAlign.left,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: widget.secondaryStyle,
            ),
          ),
        );
      } else {
        contentChildren.add(
          Text(
            widget.secondaryText,
            key: const Key('bili-subtitle-secondary'),
            textAlign: TextAlign.left,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: widget.secondaryStyle,
          ),
        );
      }
    }
    if (widget.hint != null) {
      if (contentChildren.isNotEmpty) {
        contentChildren.add(const SizedBox(height: 2));
      }
      contentChildren.add(widget.hint!);
    }

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: contentChildren,
    );

    return Align(
      alignment: Alignment.bottomCenter,
      child: AnimatedSize(
        key: const Key('bili-subtitle-pill-size'),
        duration: BiliSubtitleOverlay.streamingResizeDuration,
        curve: BiliSubtitleOverlay.streamingResizeCurve,
        alignment: Alignment.bottomCenter,
        child: SizedBox(
          width: widget.maxWidth,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              TweenAnimationBuilder<double>(
                tween: Tween<double>(
                  begin: widget.targetWidth,
                  end: widget.targetWidth,
                ),
                duration: BiliSubtitleOverlay.streamingResizeDuration,
                curve: BiliSubtitleOverlay.streamingResizeCurve,
                builder: (context, animatedWidth, child) => Container(
                  key: const Key('bili-subtitle-pill'),
                  width: animatedWidth,
                  padding: const EdgeInsets.symmetric(
                    horizontal: BiliSubtitleOverlay.streamingHorizontalPadding,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: widget.bgOpacity),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: child,
                ),
                child: content,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
