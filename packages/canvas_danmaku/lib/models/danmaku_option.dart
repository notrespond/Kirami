import 'package:flutter/material.dart';

class DanmakuOption {
  /// 默认的字体大小
  final double fontSize;

  /// 字体粗细
  final int fontWeight;

  /// 字体名称
  final String? fontFamily;

  /// 字体回退列表
  final List<String> fontFamilyFallback;

  /// 描边颜色
  final Color strokeColor;

  /// 描边转角
  final StrokeJoin strokeJoin;

  /// 描边端点
  final StrokeCap strokeCap;

  /// 填充层阴影
  final Color shadowColor;
  final Offset shadowOffset;
  final double shadowBlurRadius;

  /// 是否启用阴影（blurRadius > 0 时生效）
  bool get hasShadow => shadowBlurRadius > 0;

  /// 显示区域，0.1-1.0
  final double area;

  /// 滚动弹幕运行时间，秒（1.0x 基准速度）
  final double duration;

  /// 在屏弹幕的播放倍速倍率。基准 [duration] / [staticDuration] 保持
  /// 1.0x 语义，每帧按增量时间 `dt * rate` 推进，切倍速不会重算或重排
  /// 当前在屏弹幕。
  final double rate;

  /// 弹幕透明度
  final double opacity;

  final double durationInMilliseconds;

  /// 静态弹幕运行时间，秒
  final double staticDuration;

  final double staticDurationInMilliseconds;

  /// 隐藏顶部弹幕
  final bool hideTop;

  /// 隐藏底部弹幕
  final bool hideBottom;

  /// 隐藏滚动弹幕
  final bool hideScroll;

  final bool hideSpecial;

  /// 弹幕描边
  final double strokeWidth;

  /// 海量弹幕模式 (弹幕轨道占满时进行叠加)
  final bool massiveMode;

  /// 为字幕预留空间
  final bool safeArea;

  /// 弹幕行高
  final double lineHeight;

  const DanmakuOption({
    this.fontSize = 16,
    this.fontWeight = 4,
    this.fontFamily,
    this.fontFamilyFallback = const [],
    this.strokeColor = Colors.black,
    this.strokeJoin = StrokeJoin.round,
    this.strokeCap = StrokeCap.round,
    this.shadowColor = Colors.transparent,
    this.shadowOffset = const Offset(0, 1),
    this.shadowBlurRadius = 0,
    this.area = 1.0,
    this.duration = 10,
    this.staticDuration = 5,
    this.rate = 1.0,
    this.opacity = 1.0,
    this.hideBottom = false,
    this.hideScroll = false,
    this.hideTop = false,
    this.hideSpecial = false,
    this.strokeWidth = 1.5,
    this.massiveMode = false,
    this.safeArea = true,
    this.lineHeight = 1.6,
  })  : durationInMilliseconds = duration * 1000,
        staticDurationInMilliseconds = staticDuration * 1000;

  DanmakuOption copyWith({
    double? fontSize,
    int? fontWeight,
    String? fontFamily,
    List<String>? fontFamilyFallback,
    Color? strokeColor,
    StrokeJoin? strokeJoin,
    StrokeCap? strokeCap,
    Color? shadowColor,
    Offset? shadowOffset,
    double? shadowBlurRadius,
    double? area,
    double? duration,
    double? staticDuration,
    double? rate,
    double? opacity,
    bool? hideTop,
    bool? hideBottom,
    bool? hideScroll,
    bool? hideSpecial,
    double? strokeWidth,
    bool? massiveMode,
    bool? safeArea,
    double? lineHeight,
  }) {
    return DanmakuOption(
      area: area ?? this.area,
      fontSize: fontSize ?? this.fontSize,
      fontWeight: fontWeight ?? this.fontWeight,
      fontFamily: fontFamily ?? this.fontFamily,
      fontFamilyFallback: fontFamilyFallback ?? this.fontFamilyFallback,
      strokeColor: strokeColor ?? this.strokeColor,
      strokeJoin: strokeJoin ?? this.strokeJoin,
      strokeCap: strokeCap ?? this.strokeCap,
      shadowColor: shadowColor ?? this.shadowColor,
      shadowOffset: shadowOffset ?? this.shadowOffset,
      shadowBlurRadius: shadowBlurRadius ?? this.shadowBlurRadius,
      duration: duration ?? this.duration,
      staticDuration: staticDuration ?? this.staticDuration,
      rate: rate ?? this.rate,
      opacity: opacity ?? this.opacity,
      hideTop: hideTop ?? this.hideTop,
      hideBottom: hideBottom ?? this.hideBottom,
      hideScroll: hideScroll ?? this.hideScroll,
      hideSpecial: hideSpecial ?? this.hideSpecial,
      strokeWidth: strokeWidth ?? this.strokeWidth,
      massiveMode: massiveMode ?? this.massiveMode,
      safeArea: safeArea ?? this.safeArea,
      lineHeight: lineHeight ?? this.lineHeight,
    );
  }
}
