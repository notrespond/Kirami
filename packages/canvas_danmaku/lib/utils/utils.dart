import 'dart:math';
import 'dart:ui' as ui;

import 'package:canvas_danmaku/models/danmaku_content_item.dart';
import 'package:flutter/material.dart';

class _DanmakuTextSegment {
  const _DanmakuTextSegment.text(this.text) : emote = null;
  const _DanmakuTextSegment.emote(this.emote) : text = null;

  final String? text;
  final DanmakuEmote? emote;
}

const double kDanmakuBadgeGap = 6.0;
const double _kBadgeHeightRatio = 0.78;
const double _kBadgeHorizontalPaddingRatio = 0.32;
const double _kBadgeIconGapRatio = 0.16;
const double _kBadgeIconSizeRatio = 0.52;
const double _kBadgeCountSizeRatio = 0.50;

/// Precomputed inline high-like badge geometry, in the same coordinate space
/// as the danmaku bitmap.
class DanmakuBadgeLayout {
  const DanmakuBadgeLayout({
    required this.likes,
    required this.left,
    required this.top,
    required this.width,
    required this.height,
    required this.horizontalPadding,
    required this.iconGap,
    required this.iconFontSize,
    required this.countFontSize,
    required this.iconWidth,
    required this.iconHeight,
    required this.countWidth,
    required this.countHeight,
  });

  final int likes;
  final double left;
  final double top;
  final double width;
  final double height;
  final double horizontalPadding;
  final double iconGap;
  final double iconFontSize;
  final double countFontSize;
  final double iconWidth;
  final double iconHeight;
  final double countWidth;
  final double countHeight;
}

class DanmakuLayoutMetrics {
  const DanmakuLayoutMetrics({
    required this.width,
    required this.height,
    required this.textWidth,
    required this.textHeight,
    required this.fontSize,
    required this.badge,
  });

  final double width;
  final double height;
  final double textWidth;
  final double textHeight;
  final double fontSize;
  final DanmakuBadgeLayout? badge;
}

abstract final class DmUtils {
  static final Random random = Random();

  static const maxRasterizeSize = 8192.0;

  static List<_DanmakuTextSegment> _contentSegments(
    DanmakuContentItem content,
  ) {
    final emotes = content.emotes;
    if (emotes == null || emotes.isEmpty) {
      return [_DanmakuTextSegment.text(content.text)];
    }
    final usable = <String, DanmakuEmote>{
      for (final entry in emotes.entries)
        if (entry.key.isNotEmpty && entry.value.image != null)
          entry.key: entry.value,
    };
    if (usable.isEmpty) {
      return [_DanmakuTextSegment.text(content.text)];
    }
    final keys = usable.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    if (keys.isEmpty) {
      return [_DanmakuTextSegment.text(content.text)];
    }
    final segments = <_DanmakuTextSegment>[];
    var index = 0;
    while (index < content.text.length) {
      String? matched;
      for (final key in keys) {
        if (content.text.startsWith(key, index)) {
          matched = key;
          break;
        }
      }
      if (matched != null) {
        segments.add(_DanmakuTextSegment.emote(usable[matched]!));
        index += matched.length;
        continue;
      }
      var next = index + 1;
      while (next < content.text.length &&
          !keys.any((key) => content.text.startsWith(key, next))) {
        next++;
      }
      segments.add(
        _DanmakuTextSegment.text(content.text.substring(index, next)),
      );
      index = next;
    }
    return segments;
  }

  static bool _hasUsableEmotes(List<_DanmakuTextSegment> segments) =>
      segments.any((segment) => segment.emote != null);

  static Size emoteDisplaySize(DanmakuEmote emote, double fontSize) {
    final naturalWidth = emote.width > 0 ? emote.width.toDouble() : 24.0;
    final naturalHeight = emote.height > 0 ? emote.height.toDouble() : naturalWidth;
    final large = naturalWidth >= 64 || naturalHeight >= 64;
    final height = (fontSize * (large ? 1.8 : 1.25)).clamp(12.0, fontSize * 2.4);
    final aspect = naturalHeight > 0
        ? (naturalWidth / naturalHeight).clamp(0.5, 2.5)
        : 1.0;
    return Size(height * aspect, height);
  }

  static double effectiveFontSize(
    DanmakuContentItem content,
    double baseFontSize,
  ) {
    final protocol = content.protocolFontSize;
    if (protocol <= 0) return baseFontSize;
    return baseFontSize * (protocol / 25.0);
  }

  static ui.Paragraph _badgePartParagraph({
    required String text,
    required double fontSize,
    required Color color,
    String? fontFamily,
    List<String> fontFamilyFallback = const [],
    bool icon = false,
    bool tabularFigures = false,
  }) {
    final iconFontFamily = Icons.thumb_up_rounded.fontFamily;
    final builder = ui.ParagraphBuilder(ui.ParagraphStyle(
      textAlign: TextAlign.left,
      textDirection: TextDirection.ltr,
      maxLines: 1,
      fontFamily: icon ? iconFontFamily : fontFamily,
    ))
      ..pushStyle(ui.TextStyle(
        color: color,
        fontSize: fontSize,
        height: 1.0,
        leadingDistribution: ui.TextLeadingDistribution.even,
        fontFeatures: tabularFigures
            ? const [ui.FontFeature.tabularFigures()]
            : null,
        fontFamily: icon ? iconFontFamily : fontFamily,
        fontFamilyFallback: icon ? const [] : fontFamilyFallback,
      ))
      ..addText(text);
    return builder.build()
      ..layout(const ui.ParagraphConstraints(width: double.infinity));
  }

  static DanmakuBadgeLayout? _measureBadgeLayout({
    required int likes,
    required double textWidth,
    required double textHeight,
    required double strokeWidth,
    required bool selfSend,
    String? fontFamily,
    List<String> fontFamilyFallback = const [],
  }) {
    if (likes < DanmakuContentItem.highLikeThreshold || textHeight <= 0) {
      return null;
    }
    final badgeHeight = textHeight * _kBadgeHeightRatio;
    final horizontalPadding = badgeHeight * _kBadgeHorizontalPaddingRatio;
    final iconGap = badgeHeight * _kBadgeIconGapRatio;
    final iconFontSize = badgeHeight * _kBadgeIconSizeRatio;
    final countFontSize = badgeHeight * _kBadgeCountSizeRatio;

    final iconParagraph = _badgePartParagraph(
      text: String.fromCharCode(Icons.thumb_up_rounded.codePoint),
      fontSize: iconFontSize,
      color: Colors.white,
      icon: true,
    );
    final iconWidth = iconParagraph.maxIntrinsicWidth;
    final iconHeight = iconParagraph.height;
    iconParagraph.dispose();

    final countParagraph = _badgePartParagraph(
      text: '$likes',
      fontSize: countFontSize,
      color: Colors.white,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFamilyFallback,
      tabularFigures: true,
    );
    final countWidth = countParagraph.maxIntrinsicWidth;
    final countHeight = countParagraph.height;
    countParagraph.dispose();

    final badgeWidth =
        horizontalPadding * 2 + iconWidth + iconGap + countWidth;
    final textLeft = strokeWidth / 2.0 + (selfSend ? 2.0 : 0.0);
    final textTop = strokeWidth / 2.0;
    final left = textLeft + textWidth + kDanmakuBadgeGap;
    final top = textTop + (textHeight - badgeHeight) / 2.0;
    return DanmakuBadgeLayout(
      likes: likes,
      left: left,
      top: top,
      width: badgeWidth,
      height: badgeHeight,
      horizontalPadding: horizontalPadding,
      iconGap: iconGap,
      iconFontSize: iconFontSize,
      countFontSize: countFontSize,
      iconWidth: iconWidth,
      iconHeight: iconHeight,
      countWidth: countWidth,
      countHeight: countHeight,
    );
  }

  static DanmakuLayoutMetrics measureDanmakuLayout({
    required ui.Paragraph contentParagraph,
    required DanmakuContentItem content,
    required double fontSize,
    required double strokeWidth,
    String? fontFamily,
    List<String> fontFamilyFallback = const [],
  }) {
    final textWidth = contentParagraph.maxIntrinsicWidth;
    final textHeight = contentParagraph.height;
    final baseWidth =
        textWidth + strokeWidth + (content.selfSend ? 4.0 : 0.0);
    final height = textHeight + strokeWidth;
    final badge = _measureBadgeLayout(
      likes: content.likeCount ?? 0,
      textWidth: textWidth,
      textHeight: textHeight,
      strokeWidth: strokeWidth,
      selfSend: content.selfSend,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFamilyFallback,
    );
    var width = baseWidth;
    if (badge != null) {
      final rightMargin = max(strokeWidth / 2.0, 1.0);
      width = max(width, badge.left + badge.width + rightMargin);
    }
    return DanmakuLayoutMetrics(
      width: width,
      height: height,
      textWidth: textWidth,
      textHeight: textHeight,
      fontSize: fontSize,
      badge: badge,
    );
  }

  static String generateRandomString(int length) {
    const characters = '0123456789abcdefghijklmnopqrstuvwxyz';

    return String.fromCharCodes(
      Iterable.generate(
        length,
        (_) => characters.codeUnitAt(random.nextInt(characters.length)),
      ),
    );
  }

  static final Paint _selfSendPaint = Paint()
    ..style = PaintingStyle.stroke
    ..color = Colors.green;

  static void updateSelfSendPaint(double strokeWidth) {
    _selfSendPaint.strokeWidth = strokeWidth;
  }

  static ui.Paragraph generateParagraph({
    required DanmakuContentItem content,
    required double fontSize,
    required int fontWeight,
    String? fontFamily,
    List<String> fontFamilyFallback = const [],
    List<ui.Shadow> shadows = const [],
  }) {
    final segments = _contentSegments(content);
    final hasEmotes = _hasUsableEmotes(segments);
    final builder = ui.ParagraphBuilder(ui.ParagraphStyle(
      textAlign: TextAlign.left,
      fontWeight: FontWeight.values[fontWeight],
      textDirection: TextDirection.ltr,
      maxLines: 1,
      fontFamily: fontFamily,
    ))
      ..pushStyle(ui.TextStyle(
        color: content.color,
        fontSize: fontSize,
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
        shadows: shadows,
      ));
    if (hasEmotes) {
      for (final segment in segments) {
        final emote = segment.emote;
        if (emote != null) {
          final size = emoteDisplaySize(emote, fontSize);
          builder.addPlaceholder(
            size.width,
            size.height,
            ui.PlaceholderAlignment.middle,
          );
        } else {
          builder.addText(segment.text!);
        }
      }
    } else {
      builder.addText(content.text);
    }

    if (content.count case final count? when count > 1) {
      builder
        ..pop()
        ..pushStyle(ui.TextStyle(
          color: content.color.withValues(alpha: 0.92),
          fontSize: fontSize * 0.72,
          fontFamily: fontFamily,
          fontFamilyFallback: fontFamilyFallback,
          fontFeatures: const [ui.FontFeature.tabularFigures()],
          shadows: shadows,
        ))
        ..addText(' ×$count')
        ..pop();
    }

    return builder.build()
      ..layout(const ui.ParagraphConstraints(width: double.infinity));
  }

  static ui.Image recordDanmakuImage({
    required ui.Paragraph contentParagraph,
    required DanmakuContentItem content,
    required double fontSize,
    required int fontWeight,
    required double strokeWidth,
    required double devicePixelRatio,
    String? fontFamily,
    List<String> fontFamilyFallback = const [],
    Color strokeColor = Colors.black,
    StrokeJoin strokeJoin = StrokeJoin.round,
    StrokeCap strokeCap = StrokeCap.round,
  }) {
    final segments = _contentSegments(content);
    final hasEmotes = _hasUsableEmotes(segments);
    final layout = measureDanmakuLayout(
      contentParagraph: contentParagraph,
      content: content,
      fontSize: fontSize,
      strokeWidth: strokeWidth,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFamilyFallback,
    );
    final double w = layout.width;
    final double h = layout.height;

    final offset = Offset(
      (strokeWidth / 2.0) + (content.selfSend ? 2.0 : 0.0),
      strokeWidth / 2.0,
    );

    final rec = ui.PictureRecorder();
    final canvas = ui.Canvas(rec)..scale(devicePixelRatio);

    if (strokeWidth != 0) {
      final builder = ui.ParagraphBuilder(ui.ParagraphStyle(
        textAlign: TextAlign.left,
        fontWeight: FontWeight.values[fontWeight],
        textDirection: TextDirection.ltr,
        maxLines: 1,
        fontFamily: fontFamily,
      ));
      final Paint strokePaint = Paint()
        ..shader = content.isColorful
            ? const LinearGradient(
                    colors: [Color(0xFFF2509E), Color(0xFF308BCD)])
                .createShader(Rect.fromLTWH(0, 0, w, h))
            : null
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeJoin = strokeJoin
        ..strokeCap = strokeCap;

      if (!content.isColorful) {
        strokePaint.color = strokeColor;
      }

      builder.pushStyle(ui.TextStyle(
        fontSize: fontSize,
        foreground: strokePaint,
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
      ));
      if (hasEmotes) {
        for (final segment in segments) {
          final emote = segment.emote;
          if (emote != null) {
            final size = emoteDisplaySize(emote, fontSize);
            builder.addPlaceholder(
              size.width,
              size.height,
              ui.PlaceholderAlignment.middle,
            );
          } else {
            builder.addText(segment.text!);
          }
        }
      } else {
        builder.addText(content.text);
      }

      if (content.count case final count? when count > 1) {
        builder
          ..pop()
          ..pushStyle(ui.TextStyle(
            fontSize: fontSize * 0.72,
            foreground: strokePaint,
            fontFamily: fontFamily,
            fontFamilyFallback: fontFamilyFallback,
            fontFeatures: const [ui.FontFeature.tabularFigures()],
          ))
          ..addText(' ×$count')
          ..pop();
      }

      final strokeParagraph = builder.build()
        ..layout(const ui.ParagraphConstraints(width: double.infinity));

      canvas.drawParagraph(strokeParagraph, offset);
      strokeParagraph.dispose();
    }

    canvas.drawParagraph(contentParagraph, offset);

    if (hasEmotes) {
      final emoteImages = <DanmakuEmote>[
        for (final segment in segments)
          if (segment.emote?.image != null) segment.emote!,
      ];
      final boxes = contentParagraph.getBoxesForPlaceholders();
      final imagePaint = Paint()..filterQuality = FilterQuality.medium;
      for (
        var i = 0;
        i < boxes.length && i < emoteImages.length;
        i++
      ) {
        final image = emoteImages[i].image;
        if (image == null) continue;
        final box = boxes[i];
        final dst = Rect.fromLTRB(
          offset.dx + box.left,
          offset.dy + box.top,
          offset.dx + box.right,
          offset.dy + box.bottom,
        );
        final iw = image.width.toDouble();
        final ih = image.height.toDouble();
        if (iw <= 0 || ih <= 0) continue;
        final scale = min(dst.width / iw, dst.height / ih);
        final dw = iw * scale;
        final dh = ih * scale;
        final fitted = Rect.fromLTWH(
          dst.left + (dst.width - dw) / 2,
          dst.top + (dst.height - dh) / 2,
          dw,
          dh,
        );
        canvas.drawImageRect(
          image,
          Rect.fromLTWH(0, 0, iw, ih),
          fitted,
          imagePaint,
        );
      }
    }

    if (layout.badge case final badge?) {
      _paintBadge(
        canvas,
        badge,
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
      );
    }

    if (content.selfSend) {
      canvas.drawRect(Rect.fromLTRB(0, 0, w, h), _selfSendPaint);
    }

    final pic = rec.endRecording();
    final img = pic.toImageSync(
      (w * devicePixelRatio).ceil(),
      (h * devicePixelRatio).ceil(),
    );
    pic.dispose();
    return img;
  }

  static void _paintBadge(
    ui.Canvas canvas,
    DanmakuBadgeLayout badge, {
    String? fontFamily,
    List<String> fontFamilyFallback = const [],
  }) {
    final fillPaint = Paint()
      ..style = PaintingStyle.fill
      ..color = Colors.white.withValues(alpha: 0.16);
    final borderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = Colors.white.withValues(alpha: 0.22);
    final rect = Rect.fromLTWH(
      badge.left,
      badge.top,
      badge.width,
      badge.height,
    );
    final radius = badge.height / 2.0;
    canvas
      ..drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(radius)),
        fillPaint,
      )
      ..drawRRect(
        RRect.fromRectAndRadius(
          rect.deflate(0.5),
          Radius.circular(max(0.0, radius - 0.5)),
        ),
        borderPaint,
      );

    final iconParagraph = _badgePartParagraph(
      text: String.fromCharCode(Icons.thumb_up_rounded.codePoint),
      fontSize: badge.iconFontSize,
      color: Colors.white.withValues(alpha: 0.72),
      icon: true,
    );
    canvas.drawParagraph(
      iconParagraph,
      Offset(
        badge.left + badge.horizontalPadding,
        badge.top + (badge.height - badge.iconHeight) / 2.0,
      ),
    );
    iconParagraph.dispose();

    final countParagraph = _badgePartParagraph(
      text: '${badge.likes}',
      fontSize: badge.countFontSize,
      color: Colors.white.withValues(alpha: 0.92),
      fontFamily: fontFamily,
      fontFamilyFallback: fontFamilyFallback,
      tabularFigures: true,
    );
    canvas.drawParagraph(
      countParagraph,
      Offset(
        badge.left + badge.horizontalPadding + badge.iconWidth + badge.iconGap,
        badge.top + (badge.height - badge.countHeight) / 2.0,
      ),
    );
    countParagraph.dispose();
  }

  static ui.Image recordSpecialDanmakuImg({
    required SpecialDanmakuContentItem content,
    required int fontWeight,
    required double strokeWidth,
    required double devicePixelRatio,
    String? fontFamily,
    List<String> fontFamilyFallback = const [],
  }) {
    final builder = ui.ParagraphBuilder(ui.ParagraphStyle(
      textAlign: TextAlign.left,
      fontWeight: FontWeight.values[fontWeight],
      textDirection: TextDirection.ltr,
      fontSize: content.fontSize,
      fontFamily: fontFamily,
    ))
      ..pushStyle(ui.TextStyle(
        color: content.color,
        fontSize: content.fontSize,
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
        shadows: content.hasStroke
            ? [Shadow(color: Colors.black, blurRadius: strokeWidth)]
            : null,
      ))
      ..addText(content.text);

    final paragraph = builder.build()
      ..layout(const ui.ParagraphConstraints(width: double.infinity));

    final strokeOffset = strokeWidth / 2;
    final totalWidth = paragraph.maxIntrinsicWidth + strokeWidth;
    final totalHeight = paragraph.height + strokeWidth;

    final rec = ui.PictureRecorder();
    final canvas = ui.Canvas(rec);

    final Rect rect;
    double adjustDevicePixelRatio = devicePixelRatio;

    if (content.rotateZ != 0 || content.matrix != null) {
      rect = _calculateRotatedBounds(
        totalWidth,
        totalHeight,
        content.rotateZ,
        content.matrix,
      );

      final imgLongestSide = rect.size.longestSide * devicePixelRatio;
      if (imgLongestSide > maxRasterizeSize) {
        // force resize
        adjustDevicePixelRatio = maxRasterizeSize / imgLongestSide;
      }
      canvas
        ..scale(adjustDevicePixelRatio)
        ..translate(strokeOffset - rect.left, strokeOffset - rect.top);

      if (content.matrix case final matrix?) {
        canvas.transform(matrix.storage);
      } else {
        canvas.rotate(content.rotateZ);
      }
      canvas.drawParagraph(paragraph, Offset.zero);
    } else {
      rect = Rect.fromLTRB(0, 0, totalWidth, totalHeight);

      final imgLongestSide = max(totalWidth, totalHeight) * devicePixelRatio;
      if (imgLongestSide > maxRasterizeSize) {
        final scale = maxRasterizeSize / imgLongestSide;
        adjustDevicePixelRatio = scale;
      }
      canvas
        ..scale(adjustDevicePixelRatio)
        ..drawParagraph(paragraph, Offset(strokeOffset, strokeOffset));
    }

    content.rect = rect;

    final imgSize = rect.size * adjustDevicePixelRatio;
    final pic = rec.endRecording();
    final img = pic.toImageSync(imgSize.width.ceil(), imgSize.height.ceil());
    pic.dispose();
    paragraph.dispose();

    return img;
  }

  static Rect _calculateRotatedBounds(
    double w,
    double h,
    double rotateZ,
    Matrix4? matrix,
  ) {
    final double cosZ;
    final double cosY;
    final double sinZ;
    if (matrix == null) {
      cosZ = cos(rotateZ);
      sinZ = sin(rotateZ);
      cosY = 1;
    } else {
      cosZ = matrix[5];
      sinZ = matrix[1];
      cosY = matrix[10];
    }

    final wx = w * cosZ * cosY;
    final wy = w * sinZ;
    final hx = -h * sinZ * cosY;
    final hy = h * cosZ;

    final minX = _min4(0.0, wx, hx, wx + hx);
    final maxX = _max4(0.0, wx, hx, wx + hx);
    final minY = _min4(0.0, wy, hy, wy + hy);
    final maxY = _max4(0.0, wy, hy, wy + hy);

    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }

  @pragma("vm:prefer-inline")
  static double _min4(double a, double b, double c, double d) {
    final ab = a < b ? a : b;
    final cd = c < d ? c : d;
    return ab < cd ? ab : cd;
  }

  @pragma("vm:prefer-inline")
  static double _max4(double a, double b, double c, double d) {
    final ab = a > b ? a : b;
    final cd = c > d ? c : d;
    return ab > cd ? ab : cd;
  }
}
