import 'package:bilipure/models/comment_item.dart';
import 'package:bilipure/providers/content_providers.dart';
import 'package:bilipure/ui/widgets/comment_panel.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_content_service.dart';

CommentItem _comment(int index) => CommentItem(
  rpid: 2000 + index,
  root: 0,
  parent: 0,
  mid: 100 + index,
  uname: '用户$index',
  avatarUrl: '',
  message: '第 $index 条测试评论，用于验证评论区回到顶部按钮的显隐与滚动行为。',
  emotes: const [],
  pictures: const [],
  likeCount: 0,
  replyCount: 0,
  createdAt: DateTime(2026, 12, 16),
  previewReplies: const [],
);

Future<void> _pumpPanel(WidgetTester tester) async {
  final items = [for (var i = 1; i <= 80; i++) _comment(i)];
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        contentServiceProvider.overrideWith(
          (ref) async => FakeContentService(commentItems: items),
        ),
      ],
      child: const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 420,
            height: 600,
            child: CommentPanel(aid: 404),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

AnimatedOpacity _buttonOpacity(WidgetTester tester) =>
    tester.widget<AnimatedOpacity>(
      find.descendant(
        of: find.byKey(const Key('comment-back-to-top')),
        matching: find.byType(AnimatedOpacity),
      ),
    );

ScrollController _listController(WidgetTester tester) =>
    tester.widget<ListView>(find.byType(ListView)).controller!;

BoxDecoration _buttonDecoration(WidgetTester tester) =>
    tester.widget<AnimatedContainer>(
          find.descendant(
            of: find.byKey(const Key('comment-back-to-top')),
            matching: find.byType(AnimatedContainer),
          ),
        ).decoration as BoxDecoration;

void main() {
  testWidgets('back-to-top appears after 480px and scrolls back to top', (
    tester,
  ) async {
    await _pumpPanel(tester);
    expect(find.byKey(const Key('comment-back-to-top')), findsOneWidget);
    expect(_buttonOpacity(tester).opacity, 0);
    expect(_listController(tester).offset, 0);

    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(_listController(tester).offset, greaterThan(480));
    expect(_buttonOpacity(tester).opacity, 1);

    await tester.tap(find.byIcon(Icons.vertical_align_top_rounded));
    await tester.pumpAndSettle();
    expect(_listController(tester).offset, closeTo(0, 0.01));
    expect(_buttonOpacity(tester).opacity, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('far scroll jumps to 1200 before animating to top', (
    tester,
  ) async {
    await _pumpPanel(tester);
    await tester.drag(find.byType(ListView), const Offset(0, -4000));
    await tester.pumpAndSettle();
    final controller = _listController(tester);
    expect(controller.offset, greaterThan(1600));

    await tester.tap(find.byIcon(Icons.vertical_align_top_rounded));
    await tester.pump();
    expect(controller.offset, lessThanOrEqualTo(1200.01));
    expect(controller.offset, greaterThan(900));

    await tester.pumpAndSettle();
    expect(controller.offset, closeTo(0, 0.01));
    expect(tester.takeException(), isNull);
  });

  testWidgets('back-to-top uses circular-to-rounded hover shape', (
    tester,
  ) async {
    await _pumpPanel(tester);
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pumpAndSettle();

    final radiusBefore =
        (_buttonDecoration(tester).borderRadius! as BorderRadius).topLeft.x;
    expect(radiusBefore, 20);

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(
      tester.getCenter(find.byIcon(Icons.vertical_align_top_rounded)),
    );
    await tester.pumpAndSettle();
    final radiusAfter =
        (_buttonDecoration(tester).borderRadius! as BorderRadius).topLeft.x;
    expect(radiusAfter, 14);
    expect(tester.takeException(), isNull);
  });
}
