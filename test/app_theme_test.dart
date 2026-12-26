import 'package:bilipure/core/router/kirami_page_transitions.dart';
import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/models/app_settings.dart';
import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every palette produces a distinct light and dark scheme', () {
    final lightPrimaries = <Color>{};
    final darkPrimaries = <Color>{};
    for (final palette in AppPalette.values) {
      final light = AppTheme.build(Brightness.light, palette: palette);
      final dark = AppTheme.build(Brightness.dark, palette: palette);
      expect(light.colorScheme.primary, palette.primaryFor(Brightness.light));
      expect(dark.colorScheme.primary, palette.primaryFor(Brightness.dark));
      expect(light.colorScheme.surface, isNot(dark.colorScheme.surface));
      lightPrimaries.add(light.colorScheme.primary);
      darkPrimaries.add(dark.colorScheme.primary);
    }
    expect(lightPrimaries, hasLength(AppPalette.values.length));
    expect(darkPrimaries, hasLength(AppPalette.values.length));
  });

  test('dark shell and surfaces blend a subtle 5% palette tint', () {
    final dark = AppTheme.build(Brightness.dark, palette: AppPalette.deepSea);
    expect(dark.scaffoldBackgroundColor, AppTheme.darkShellColor(AppPalette.deepSea));
    expect(dark.colorScheme.surfaceContainerLow, AppTheme.darkRailColor(AppPalette.deepSea));
    expect(dark.colorScheme.surfaceContainer, AppTheme.darkStageColor(AppPalette.deepSea));
    expect(dark.colorScheme.surfaceContainerHigh, AppTheme.darkControlColor(AppPalette.deepSea));
    expect(dark.colorScheme.surfaceContainerHighest, AppTheme.darkCardHoverColor(AppPalette.deepSea));
    expect(dark.scaffoldBackgroundColor, isNot(AppTheme.darkShellBackground));
    expect(dark.colorScheme.surfaceContainer, isNot(AppTheme.darkMainStageBackground));

    final forest = AppTheme.build(Brightness.dark, palette: AppPalette.forest);
    expect(forest.scaffoldBackgroundColor, isNot(dark.scaffoldBackgroundColor));
    expect(forest.colorScheme.surfaceContainer, isNot(dark.colorScheme.surfaceContainer));
  });

  test('light shell keeps the existing light surface token', () {
    final light = AppTheme.build(Brightness.light);
    expect(light.scaffoldBackgroundColor, light.colorScheme.surface);
    expect(light.scaffoldBackgroundColor, isNot(AppTheme.darkShellBackground));
  });

  test('cover accent does not change the dark shell background', () {
    final paletteTheme = AppTheme.build(
      Brightness.dark,
      palette: AppPalette.deepSea,
    );
    final theme = AppTheme.build(
      Brightness.dark,
      palette: AppPalette.deepSea,
      accent: const Color(0xFF2E7D5B),
    );
    expect(theme.scaffoldBackgroundColor, paletteTheme.scaffoldBackgroundColor);
    expect(theme.colorScheme.surface, paletteTheme.colorScheme.surface);
  });

  test('pink-blue palette exposes a cyan tertiary accent', () {
    final theme = AppTheme.build(Brightness.dark, palette: AppPalette.pinkBlue);
    expect(theme.colorScheme.primary, const Color(0xFFFFB1C8));
    expect(theme.colorScheme.tertiary, const Color(0xFF00AEEC));
  });

  test('cover accent changes the primary without shifting dark surfaces', () {
    final paletteTheme = AppTheme.build(
      Brightness.dark,
      palette: AppPalette.deepSea,
    );
    final coverTheme = AppTheme.build(
      Brightness.dark,
      palette: AppPalette.deepSea,
      accent: const Color(0xFF2E7D5B),
    );
    expect(
      coverTheme.colorScheme.primary,
      isNot(paletteTheme.colorScheme.primary),
    );
    expect(coverTheme.colorScheme.surface, paletteTheme.colorScheme.surface);
    expect(
      coverTheme.colorScheme.surfaceContainerLow,
      paletteTheme.colorScheme.surfaceContainerLow,
    );
    expect(
      coverTheme.colorScheme.surfaceContainer,
      paletteTheme.colorScheme.surfaceContainer,
    );
    expect(coverTheme.colorScheme.onSurface, const Color(0xffe4e4e7));
    expect(coverTheme.colorScheme.onSurfaceVariant, const Color(0xff8e8e96));
  });

  test('global typography uses HarmonyOS Sans SC and medium nav labels', () {
    final dark = AppTheme.build(Brightness.dark);
    expect(dark.textTheme.bodyMedium?.fontFamily, 'HarmonyOSSansSC');
    expect(
      dark.textTheme.bodyMedium?.fontFamilyFallback,
      containsAll(['Yu Gothic UI', 'Microsoft YaHei UI', 'Segoe UI Emoji']),
    );
    expect(
      dark.navigationRailTheme.selectedLabelTextStyle?.fontWeight,
      FontWeight.w500,
    );
    expect(
      dark.navigationRailTheme.unselectedLabelTextStyle?.fontWeight,
      FontWeight.w500,
    );
    expect(
      dark.navigationBarTheme.labelTextStyle
          ?.resolve({WidgetState.selected})
          ?.fontWeight,
      FontWeight.w500,
    );
  });

  test('tooltips use the compact surface style in both themes', () {
    for (final brightness in Brightness.values) {
      final theme = AppTheme.build(brightness);
      final tooltip = theme.tooltipTheme;
      final box = tooltip.decoration! as BoxDecoration;
      expect(
        tooltip.padding,
        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      );
      expect(tooltip.waitDuration, const Duration(milliseconds: 500));
      expect(box.color, theme.colorScheme.surfaceContainerHighest);
      expect(box.borderRadius, BorderRadius.circular(6));
      expect(box.border, Border.all(color: theme.colorScheme.outline));
      expect(tooltip.textStyle!.fontSize, 11);
      expect(tooltip.textStyle!.color, theme.colorScheme.onSurface);
    }
  });

  test('pageTransitionsTheme configures desktop zero-displacement fade and mobile parallax', () {
    final builders = AppTheme.build(Brightness.dark).pageTransitionsTheme.builders;
    expect(builders[TargetPlatform.windows], isA<KiramiDesktopFadeTransitionBuilder>());
    expect(builders[TargetPlatform.linux], isA<KiramiDesktopFadeTransitionBuilder>());
    expect(builders[TargetPlatform.macOS], isA<KiramiDesktopFadeTransitionBuilder>());
    expect(builders[TargetPlatform.android], isA<CupertinoPageTransitionsBuilder>());
    expect(builders[TargetPlatform.iOS], isA<CupertinoPageTransitionsBuilder>());

    final desktop = builders[TargetPlatform.windows]!;
    expect(desktop.transitionDuration, const Duration(milliseconds: 150));
    expect(desktop.reverseTransitionDuration, const Duration(milliseconds: 110));
  });
}
