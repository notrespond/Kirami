import 'package:bilipure/ui/widgets/bili_highlight_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('decodes entities and highlights em without leaking markup', () {
    const style = TextStyle(color: Colors.red);
    final spans = buildSearchSpans(
      '<em class="keyword">动画</em> &amp; 音乐 &#39;2026&#39;',
      style,
    );
    final text = spans.map((span) => span.text).join();
    expect(text, '动画 & 音乐 \'2026\'');
    expect(text, isNot(contains('<em')));
    expect(spans.first.style, style);
    expect(spans.first.text, '动画');
  });

  testWidgets('BiliHighlightText renders plain text safely', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: BiliHighlightText(
          '<em class="keyword">搜索</em>&amp;结果',
          maxLines: 1,
        ),
      ),
    );
    expect(find.textContaining('<em'), findsNothing);
    expect(find.byType(Text), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
