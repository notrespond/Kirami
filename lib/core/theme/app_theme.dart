import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

import '../../models/app_settings.dart';
import '../router/kirami_page_transitions.dart';

abstract final class AppTheme {
  /// Neutral legacy dark window shell baseline.
  static const darkShellBackground = Color(0xff141418);

  /// Neutral legacy dark main stage baseline.
  static const darkMainStageBackground = Color(0xff1b1b20);

  /// Restrained dark surface tint strength (Option 2: 5% baseline scaled per
  /// elevation tier). Always driven by `palette.seed`, never volatile cover
  /// accents, so the shell stays calm across hover and playback transitions.
  static const double darkSurfaceTintStrength = 0.05;

  /// Opacity applied to the dark floating rail and main stage canvases so
  /// [CinemaAmbientGlow] subtly breathes through without washing out content.
  static const double darkSurfaceGlowOpacity = 0.92;

  static Color _mixDark(Color base, Color seed, double amount) =>
      Color.lerp(base, seed, amount)!;

  static Color darkShellColor(AppPalette palette) => _mixDark(
    const Color(0xff121216),
    palette.seed,
    darkSurfaceTintStrength * 1.15,
  );

  static Color darkRailColor(AppPalette palette) => _mixDark(
    const Color(0xff141419),
    palette.seed,
    darkSurfaceTintStrength,
  );

  static Color darkStageColor(AppPalette palette) => _mixDark(
    const Color(0xff19191f),
    palette.seed,
    darkSurfaceTintStrength * 1.35,
  );

  static Color darkControlColor(AppPalette palette) => _mixDark(
    const Color(0xff202026),
    palette.seed,
    darkSurfaceTintStrength,
  );

  static Color darkCardHoverColor(AppPalette palette) => _mixDark(
    const Color(0xff24242b),
    palette.seed,
    darkSurfaceTintStrength * 1.2,
  );

  static const _fontFamily = 'HarmonyOSSansSC';
  static const _fontFallback = [
    'Yu Gothic UI',
    'Microsoft YaHei UI',
    'Segoe UI Emoji',
  ];
  static const singleLineInputTextHeightBehavior = TextHeightBehavior(
    applyHeightToFirstAscent: false,
    applyHeightToLastDescent: false,
  );
  // Windows YaHei's visible glyph ink sits low in a 12px editable line.
  static const singleLineInputInkOffset = Offset(0, -4);

  static ThemeData build(
    Brightness brightness, {
    AppPalette palette = AppPalette.deepSea,
    Color? accent,
  }) {
    final dark = brightness == Brightness.dark;
    final seed = accent ?? palette.seed;
    final generated = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: brightness,
    );
    Color tint(Color base, double amount) =>
        Color.alphaBlend(seed.withValues(alpha: amount), base);
    final primary = accent != null
        ? generated.primary
        : palette.primaryFor(brightness);
    final onPrimary = accent != null
        ? generated.onPrimary
        : palette.onPrimaryFor(brightness);
    final tertiary = accent != null
        ? generated.tertiary
        : palette == AppPalette.pinkBlue
        ? palette.accent
        : generated.tertiary;
    final onTertiary = accent != null
        ? generated.onTertiary
        : palette == AppPalette.pinkBlue
        ? _contrastOn(tertiary)
        : generated.onTertiary;
    // Dark theme blends a subtle 5% palette warmth into charcoal surfaces so
    // the shell feels anodized instead of flat matte grey; cover accents never
    // shift these surface tokens. Light theme keeps its existing palette.
    final darkShell = darkShellColor(palette);
    final surface = dark
        ? _mixDark(const Color(0xff121214), palette.seed, darkSurfaceTintStrength)
        : tint(const Color(0xfff8fafc), 0.020);
    final scheme = generated.copyWith(
      primary: primary,
      onPrimary: onPrimary,
      primaryContainer: generated.primaryContainer,
      onPrimaryContainer: generated.onPrimaryContainer,
      secondaryContainer: generated.secondaryContainer,
      onSecondaryContainer: generated.onSecondaryContainer,
      tertiary: tertiary,
      onTertiary: onTertiary,
      surface: surface,
      surfaceTint: dark ? Colors.transparent : generated.surfaceTint,
      surfaceContainerLow: dark
          ? darkRailColor(palette)
          : tint(const Color(0xfff1f5f9), 0.016),
      surfaceContainer: dark
          ? darkStageColor(palette)
          : tint(const Color(0xffe8eef5), 0.018),
      surfaceContainerHigh: dark
          ? darkControlColor(palette)
          : tint(const Color(0xffdce5f0), 0.020),
      surfaceContainerHighest: dark
          ? darkCardHoverColor(palette)
          : tint(const Color(0xffcfdbe9), 0.022),
      onSurface: dark ? const Color(0xffe4e4e7) : const Color(0xff0f172a),
      onSurfaceVariant: dark
          ? const Color(0xff8e8e96)
          : const Color(0xff475569),
      outline: dark ? const Color(0xff3f3f46) : generated.outline,
      outlineVariant: dark
          ? Colors.white.withValues(alpha: 0.08)
          : tint(const Color(0xffcbd5e1), 0.08),
    );
    final base = dark
        ? FlexThemeData.dark(colorScheme: scheme, useMaterial3: true)
        : FlexThemeData.light(colorScheme: scheme, useMaterial3: true);
    return base.copyWith(
      scaffoldBackgroundColor: dark ? darkShell : scheme.surface,
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: <TargetPlatform, PageTransitionsBuilder>{
          TargetPlatform.windows: KiramiDesktopFadeTransitionBuilder(),
          TargetPlatform.linux: KiramiDesktopFadeTransitionBuilder(),
          TargetPlatform.macOS: KiramiDesktopFadeTransitionBuilder(),
          TargetPlatform.android: CupertinoPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        },
      ),
      textTheme: base.textTheme
          .apply(fontFamily: _fontFamily, fontFamilyFallback: _fontFallback)
          .copyWith(
            bodyMedium: base.textTheme.bodyMedium?.copyWith(
              fontFamily: _fontFamily,
              fontFamilyFallback: _fontFallback,
              fontSize: 14,
              height: 1.5,
            ),
          ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: scheme.surface,
        indicatorColor: scheme.secondaryContainer,
        selectedIconTheme: IconThemeData(color: scheme.onSecondaryContainer),
        unselectedIconTheme: IconThemeData(color: scheme.onSurfaceVariant),
        selectedLabelTextStyle: TextStyle(
          fontFamily: _fontFamily,
          fontFamilyFallback: _fontFallback,
          color: scheme.onSurface,
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
        unselectedLabelTextStyle: TextStyle(
          fontFamily: _fontFamily,
          fontFamilyFallback: _fontFallback,
          color: scheme.onSurfaceVariant,
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        labelTextStyle: WidgetStateProperty.all(
          TextStyle(
            fontFamily: _fontFamily,
            fontFamilyFallback: _fontFallback,
            fontSize: 12,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: scheme.outline),
        ),
        textStyle: TextStyle(
          fontFamily: _fontFamily,
          fontFamilyFallback: _fontFallback,
          color: scheme.onSurface,
          fontSize: 11,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        waitDuration: const Duration(milliseconds: 500),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: false,
        fillColor: Colors.transparent,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        disabledBorder: InputBorder.none,
        errorBorder: InputBorder.none,
        focusedErrorBorder: InputBorder.none,
        hintStyle: TextStyle(
          fontFamily: _fontFamily,
          fontFamilyFallback: _fontFallback,
          color: scheme.onSurfaceVariant,
          fontSize: 13,
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 20,
          vertical: 12,
        ),
      ),
    );
  }

  static Color _contrastOn(Color color) =>
      ThemeData.estimateBrightnessForColor(color) == Brightness.dark
      ? Colors.white
      : const Color(0xff101418);
}
