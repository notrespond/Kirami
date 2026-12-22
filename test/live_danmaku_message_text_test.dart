import 'package:bilipure/models/live_room.dart';
import 'package:bilipure/ui/widgets/bili_network_image.dart';
import 'package:bilipure/ui/widgets/live_danmaku_message_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _style = TextStyle(fontSize: 13, color: Colors.white);

void main() {
  testWidgets('live chat spans render inline emote images', (tester) async {
    final message = LiveDanmakuMessage(
      text: '哈哈[捂脸]',
      userName: '观众',
      color: 0xFFFFFF,
      emotes: const {
        '[捂脸]': LiveDanmakuEmote(
          text: '[捂脸]',
          url: 'https://i0.hdslb.com/bfs/live/face.png',
          width: 20,
          height: 20,
        ),
      },
    );
    final spans = buildLiveDanmakuMessageSpans(message, _style);
    expect(spans.whereType<WidgetSpan>(), hasLength(1));
    expect(
      spans.whereType<TextSpan>().map((span) => span.text),
      ['哈哈'],
    );
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: Text.rich(TextSpan(children: spans), style: _style))),
    );
    expect(find.byType(BiliNetworkImage), findsOneWidget);
    final image = tester.widget<BiliNetworkImage>(find.byType(BiliNetworkImage));
    expect(image.url, 'https://i0.hdslb.com/bfs/live/face.png');
  });

  testWidgets('live chat spans render whole-danmaku member emotes', (
    tester,
  ) async {
    final message = LiveDanmakuMessage(
      text: '[大会员专属身份表情包_一键三连]',
      userName: '观众',
      color: 0xFFFFFF,
      primaryEmote: const LiveDanmakuEmote(
        text: '[大会员专属身份表情包_一键三连]',
        url: 'https://i0.hdslb.com/bfs/live/member.png',
        width: 160,
        height: 160,
      ),
    );
    final spans = buildLiveDanmakuMessageSpans(message, _style);
    expect(spans.whereType<WidgetSpan>(), hasLength(1));
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: Text.rich(TextSpan(children: spans), style: _style))),
    );
    final image = tester.widget<BiliNetworkImage>(find.byType(BiliNetworkImage));
    expect(image.url, 'https://i0.hdslb.com/bfs/live/member.png');
  });

  testWidgets('live chat spans prefer optimistic stickerEmote', (tester) async {
    final message = LiveDanmakuMessage(
      text: '离谱',
      userName: '我',
      color: 0xFFFFFF,
      stickerEmote: const LiveDanmakuEmote(
        text: '离谱',
        url: 'https://i0.hdslb.com/bfs/live/sticker.png',
        width: 160,
        height: 160,
      ),
    );
    final spans = buildLiveDanmakuMessageSpans(message, _style);
    expect(spans.whereType<WidgetSpan>(), hasLength(1));
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: Text.rich(TextSpan(children: spans), style: _style))),
    );
    final image = tester.widget<BiliNetworkImage>(find.byType(BiliNetworkImage));
    expect(image.url, 'https://i0.hdslb.com/bfs/live/sticker.png');
  });

  test('live chat spans keep unknown tokens as plain text', () {
    const message = LiveDanmakuMessage(
      text: '[不存在]',
      userName: '观众',
      color: 0xFFFFFF,
    );
    final spans = buildLiveDanmakuMessageSpans(message, _style);
    expect(spans, hasLength(1));
    expect(spans.single, isA<TextSpan>());
    expect((spans.single as TextSpan).text, '[不存在]');
  });
}
