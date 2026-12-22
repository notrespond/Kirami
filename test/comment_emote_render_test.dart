import 'package:bilipure/core/content/bili_emote_parser.dart';
import 'package:bilipure/models/comment_item.dart';
import 'package:bilipure/providers/content_providers.dart';
import 'package:bilipure/ui/widgets/bili_network_image.dart';
import 'package:bilipure/ui/widgets/comment_composer.dart';
import 'package:bilipure/ui/widgets/comment_message.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_content_service.dart';

void main() {
  test('parses real Bilibili reply emote payloads', () {
    final comment = CommentItem.fromJson({
      'rpid': 1,
      'ctime': 1700000000,
      'member': {'mid': 2, 'uname': '用户'},
      'content': {
        'message': '哈哈[捂脸][大会员专属身份表情包_一键三连]',
        'emote': {
          '[捂脸]': {
            'url': 'https://i0.hdslb.com/bfs/emote/a.png',
            'meta': {'size': 1},
          },
          '[大会员专属身份表情包_一键三连]': {
            'url': 'https://i0.hdslb.com/bfs/garb/b.png',
            'meta': {'size': 2},
          },
        },
      },
    });
    expect(comment.emotes.map((e) => e.key), [
      '[捂脸]',
      '[大会员专属身份表情包_一键三连]',
    ]);
    final span = BiliEmoteParser.buildRichSpan(
      message: comment.message,
      emotes: comment.emotes,
      primaryColor: Colors.white,
    );
    int widgets = 0;
    void visit(InlineSpan node) {
      if (node is WidgetSpan) widgets++;
      if (node is TextSpan) {
        for (final child in node.children ?? const <InlineSpan>[]) {
          visit(child);
        }
      }
    }

    visit(span);
    expect(widgets, 2);
  });

  testWidgets('CommentMessage renders emote images', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: CommentMessage(
            message: '哈哈[捂脸][大会员专属身份表情包_一键三连]',
            emotes: [
              CommentEmote(
                key: '[捂脸]',
                url: 'https://i0.hdslb.com/bfs/emote/a.png',
                width: 24,
                height: 24,
              ),
              CommentEmote(
                key: '[大会员专属身份表情包_一键三连]',
                url: 'https://i0.hdslb.com/bfs/garb/b.png',
                width: 40,
                height: 40,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(CommentEmoteSpanBox), findsNWidgets(2));
  });

  test('comment composer exposes active emotes for optimistic local items', () {
    const emote = CommentEmote(
      key: '[捂脸]',
      url: 'https://i0.hdslb.com/bfs/emote/face.png',
      width: 20,
      height: 20,
    );
    final controller = CommentEmoteTextEditingController()
      ..updateEmoteCatalog(const [
        CommentEmotePackage(
          id: 1,
          text: '默认',
          url: '',
          type: 1,
          emotes: [emote],
        ),
      ])
      ..insertPlainText('哈哈')
      ..insertEmote(emote);
    expect(controller.rawCommentText, '哈哈[捂脸]');
    expect(controller.activeEmotes, [emote]);
    controller.clear();
    expect(controller.activeEmotes, isEmpty);
    controller.dispose();
  });

  test('panel parsing separates image emotes from kaomoji text packages', () {
    final packages = CommentEmotePackage.listFromPanelData({
      'packages': [
        {
          'id': 1,
          'text': '小黄脸',
          'url': 'http://i0.hdslb.com/bfs/emote/pkg.png',
          'type': 1,
          'emote': [
            {
              'text': '[捂脸]',
              'url': 'http://i0.hdslb.com/bfs/emote/face.png',
              'meta': {'size': 1},
            },
          ],
        },
        {
          'id': 4,
          'text': '颜文字',
          'url': '颜文字',
          'type': 4,
          'emote': [
            {'text': '(｀・ω・´)', 'url': '(｀・ω・´)', 'meta': {'size': 1}},
          ],
        },
      ],
    });
    expect(packages, hasLength(2));
    expect(packages[0].hasImageLogo, isTrue);
    expect(packages[0].emotes.single.isImage, isTrue);
    expect(packages[1].hasImageLogo, isFalse);
    expect(packages[1].emotes.single.isImage, isFalse);
  });

  test('emote parser leaves non-image kaomoji as plain text', () {
    const emote = CommentEmote(
      key: '(｀・ω・´)',
      url: '(｀・ω・´)',
      width: 24,
      height: 24,
    );
    final span = BiliEmoteParser.buildRichSpan(
      message: '你好(｀・ω・´)',
      emotes: const [emote],
      primaryColor: Colors.white,
    );
    int widgets = 0;
    final text = StringBuffer();
    void visit(InlineSpan node) {
      if (node is WidgetSpan) widgets++;
      if (node is TextSpan) {
        if (node.text != null) text.write(node.text);
        for (final child in node.children ?? const <InlineSpan>[]) {
          visit(child);
        }
      }
    }

    visit(span);
    expect(widgets, 0);
    expect(text.toString(), '你好(｀・ω・´)');
  });

  testWidgets('composer picker renders kaomoji package as text and inserts it', (
    tester,
  ) async {
    var submitted = '';
    final fakeService = FakeContentService(
      emotePackages: const [
        CommentEmotePackage(
          id: 4,
          text: '颜文字',
          url: '颜文字',
          type: 4,
          emotes: [
            CommentEmote(
              key: '(｀・ω・´)',
              url: '(｀・ω・´)',
              width: 24,
              height: 24,
            ),
          ],
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          contentServiceProvider.overrideWith((ref) async => fakeService),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 480,
              child: YouTubeCommentComposer(
                fieldKey: const Key('kaomoji-composer-field'),
                avatarUrl: '',
                onSubmit: (text) async => submitted = text,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('kaomoji-composer-field')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('表情包'));
    await tester.pumpAndSettle();

    expect(find.text('颜文字'), findsWidgets);
    expect(find.text('(｀・ω・´)'), findsOneWidget);
    expect(find.byType(BiliNetworkImage), findsNothing);

    await tester.tap(find.text('(｀・ω・´)'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('表情包'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('评论'));
    await tester.pumpAndSettle();
    expect(submitted, '(｀・ω・´)');
  });
}
