import 'package:bilipure/models/danmaku_comment.dart';
import 'package:bilipure/ui/widgets/danmaku_hover_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

DanmakuComment _comment(String text) => DanmakuComment(
  time: Duration.zero,
  mode: DanmakuCommentMode.scroll,
  fontSize: 18,
  color: Colors.white,
  text: text,
);

Widget _host(String text) => MaterialApp(
  home: Scaffold(
    body: Center(
      child: DanmakuHoverCard(
        comment: _comment(text),
        likes: 12,
        liked: false,
        onLike: () {},
        onBlock: () {},
        onBackgroundTap: () {},
      ),
    ),
  ),
);

void main() {
  testWidgets('short danmaku hugs content and long one clamps at 340', (
    tester,
  ) async {
    await tester.pumpWidget(_host('短'));
    await tester.pump();
    final shortWidth = tester
        .getSize(find.byKey(const Key('danmaku-hover-card')))
        .width;
    expect(shortWidth, lessThan(240));

    await tester.pumpWidget(_host('长' * 400));
    await tester.pump();
    final longWidth = tester
        .getSize(find.byKey(const Key('danmaku-hover-card')))
        .width;
    expect(longWidth, lessThanOrEqualTo(340));
    expect(longWidth, greaterThan(shortWidth));
    expect(tester.takeException(), isNull);
  });
}
