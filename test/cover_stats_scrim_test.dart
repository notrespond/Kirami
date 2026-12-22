import 'package:bilipure/ui/widgets/cover_stats_scrim.dart';
import 'package:bilipure/ui/widgets/crisp_danmaku_icon.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final dpr in [1.0, 1.25, 1.5]) {
    testWidgets('cover stats uses crisp vector danmaku icon at dpr $dpr', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(600, 200);
      tester.view.devicePixelRatio = dpr;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 280,
                height: 36,
                child: CoverStatsScrim(
                  viewsText: '12.6万',
                  danmakuText: '179',
                  duration: '12:34',
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.byType(CrispDanmakuIcon), findsOneWidget);
      expect(find.byIcon(Icons.subtitles_outlined), findsNothing);
      final icon = tester.widget<CrispDanmakuIcon>(
        find.byType(CrispDanmakuIcon),
      );
      expect(icon.size, 12);
      expect(icon.color, Colors.white);

      final playIcon = tester.widget<Icon>(
        find.byIcon(Icons.play_arrow_rounded),
      );
      expect(playIcon.color, Colors.white);

      final rows = tester
          .widgetList<Row>(
            find.ancestor(
              of: find.byType(CrispDanmakuIcon),
              matching: find.byType(Row),
            ),
          )
          .toList();
      expect(
        rows.any((row) => row.crossAxisAlignment == CrossAxisAlignment.center),
        isTrue,
      );

      for (final label in ['12.6万', '179', '12:34']) {
        final finder = find.text(label);
        final text = tester.widget<Text>(finder);
        expect(text.style?.height, 1.0);
        expect(
          text.style?.leadingDistribution,
          TextLeadingDistribution.even,
        );
        expect(text.style?.color, Colors.white);
        final features = text.style?.fontFeatures;
        expect(features, isNotNull);
        expect(features!.single.feature, 'tnum');
        expect(
          text.textHeightBehavior,
          const TextHeightBehavior(
            applyHeightToFirstAscent: false,
            applyHeightToLastDescent: false,
            leadingDistribution: TextLeadingDistribution.even,
          ),
        );
        expect(text.strutStyle?.fontSize, 10.5);
        expect(text.strutStyle?.height, 1.0);
        expect(text.strutStyle?.forceStrutHeight, isTrue);
        expect(
          text.strutStyle?.leadingDistribution,
          TextLeadingDistribution.even,
        );
        if (label != '12:34') {
          final transform = tester.widget<Transform>(
            find.ancestor(of: finder, matching: find.byType(Transform)).first,
          );
          expect(transform.transform.getTranslation().y, 0.5);
        }
      }
      expect(find.byType(Opacity), findsNothing);
    });
  }
}
