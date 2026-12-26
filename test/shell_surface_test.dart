import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/ui/shell/floating_main_stage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget stageHost(Brightness brightness) {
    return MaterialApp(
      theme: AppTheme.build(brightness),
      home: const Scaffold(body: FloatingMainStage(child: SizedBox.expand())),
    );
  }

  testWidgets('dark main stage uses tinted translucent canvas, top light and 1px hairline', (
    tester,
  ) async {
    final theme = AppTheme.build(Brightness.dark);
    await tester.pumpWidget(stageHost(Brightness.dark));
    final canvas = tester.widget<ColoredBox>(
      find.byKey(const Key('floating-main-stage-canvas')),
    );
    expect(
      canvas.color,
      theme.colorScheme.surfaceContainer.withValues(
        alpha: AppTheme.darkSurfaceGlowOpacity,
      ),
    );
    expect(find.byKey(const Key('floating-main-stage-light')), findsOneWidget);
    expect(find.byKey(const Key('floating-main-stage-grain')), findsNothing);
    final stage = tester.widget<Container>(
      find.byKey(const Key('floating-main-stage')),
    );
    final foreground = stage.foregroundDecoration! as BoxDecoration;
    expect(foreground.borderRadius, BorderRadius.circular(22));
    final border = foreground.border! as Border;
    expect(border.top.width, 1);
    expect(border.top.color, Colors.white.withValues(alpha: 0.08));
    final shadow = (stage.decoration! as BoxDecoration).boxShadow!.single;
    expect(shadow.blurRadius, lessThanOrEqualTo(18));
    expect(shadow.color.a, lessThanOrEqualTo(0.12));
  });

  testWidgets('light main stage keeps the light canvas token without dark overlays', (tester) async {
    final theme = AppTheme.build(Brightness.light);
    await tester.pumpWidget(stageHost(Brightness.light));
    final canvas = tester.widget<ColoredBox>(
      find.byKey(const Key('floating-main-stage-canvas')),
    );
    expect(canvas.color, theme.colorScheme.surfaceContainerLow);
    expect(find.byKey(const Key('floating-main-stage-light')), findsNothing);
    expect(find.byKey(const Key('floating-main-stage-grain')), findsNothing);
    final stage = tester.widget<Container>(
      find.byKey(const Key('floating-main-stage')),
    );
    final border =
        (stage.foregroundDecoration! as BoxDecoration).border! as Border;
    expect(border.top.width, 1);
    expect(
      border.top.color,
      theme.colorScheme.outlineVariant.withValues(alpha: 0.6),
    );
  });
}
