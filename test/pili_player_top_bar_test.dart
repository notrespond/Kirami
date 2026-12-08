import 'package:bilipure/core/widgets/pili_player_top_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('shared player top bar renders title and invokes back', (
    tester,
  ) async {
    var backs = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: PiliPlayerTopBar(
            title: '测试视频',
            subtitle: '测试 UP 主',
            onBack: () => backs++,
          ),
        ),
      ),
    );

    expect(find.byKey(const Key('pili-player-top-bar')), findsOneWidget);
    expect(find.text('测试视频'), findsOneWidget);
    expect(find.text('测试 UP 主'), findsOneWidget);
    final bar = tester.widget<ConstrainedBox>(
      find.byKey(const Key('pili-player-top-bar')),
    );
    expect(bar.constraints.minHeight, 52);

    final icon = tester.widget<Icon>(find.byIcon(Icons.arrow_back_rounded));
    expect(icon.size, 19);
    expect(icon.color, Colors.white70);

    await tester.tap(find.byKey(const Key('player-back-button')));
    expect(backs, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'shared player top bar has no card chrome and no empty subtitle',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(),
          home: Scaffold(
            body: PiliPlayerTopBar(title: '视频', onBack: () {}),
          ),
        ),
      );

      expect(find.text('视频'), findsOneWidget);
      expect(find.text(''), findsNothing);
      final back = find.byKey(const Key('player-back-button'));
      expect(back, findsOneWidget);
      final box = tester.getSize(back);
      expect(box, const Size(40, 40));
      final icon = tester.widget<Icon>(find.byIcon(Icons.arrow_back_rounded));
      expect(icon.color, isNot(Colors.white70));
    },
  );
}
