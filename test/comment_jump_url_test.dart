import 'package:bilipure/core/content/bili_emote_parser.dart';
import 'package:bilipure/models/comment_item.dart';
import 'package:bilipure/models/dynamic_item.dart';
import 'package:bilipure/ui/widgets/comment_message.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

class _SpanSummary {
  final List<BiliJumpUrlSpanBox> jumpBoxes = [];
  final List<CommentEmoteSpanBox> emoteBoxes = [];
  final List<CommentTimecodeChip> timecodes = [];
  final StringBuffer text = StringBuffer();
}

_SpanSummary _summarize(InlineSpan span) {
  final summary = _SpanSummary();
  void visit(InlineSpan node) {
    if (node is WidgetSpan) {
      final child = node.child;
      if (child is BiliJumpUrlSpanBox) summary.jumpBoxes.add(child);
      if (child is CommentEmoteSpanBox) summary.emoteBoxes.add(child);
      if (child is CommentTimecodeChip) summary.timecodes.add(child);
    } else if (node is TextSpan) {
      if (node.text != null) summary.text.write(node.text);
      for (final child in node.children ?? const <InlineSpan>[]) {
        visit(child);
      }
    }
  }

  visit(span);
  return summary;
}

void main() {
  test('parses structured jump_url items and keeps searchable keywords clickable', () {
    final comment = CommentItem.fromJson({
      'rpid': 1,
      'ctime': 1700000000,
      'member': {'mid': 2, 'uname': '用户'},
      'content': {
        'message': '看番 ss123 和 ep456，收藏集，原神',
        'jump_url': {
          'ss123': {
            'title': '番剧标题',
            'pc_url': '//www.bilibili.com/bangumi/play/ss123',
            'prefix_icon': '//i0.hdslb.com/bfs/icon.png',
            'is_word_search': 0,
          },
          'ep456': {
            'title': '第二集',
            'url': 'https://www.bilibili.com/bangumi/play/ep456',
          },
          'https://www.bilibili.com/h5/mall/digital-card?foo=1': {
            'title': '数字藏品',
            'pc_url':
                'https://www.bilibili.com/h5/mall/digital-card?foo=1',
          },
          'BV1GJ411x7h7': {
            'title': '视频标题',
            'url': 'https://www.bilibili.com/video/BV1GJ411x7h7',
            'is_word_search': true,
          },
          '原神': {
            'title': '原神',
            'url': 'https://search.bilibili.com/all?keyword=原神',
            'is_word_search': true,
          },
        },
      },
    });

    expect(comment.biliJumpUrls, hasLength(5));
    final ss = comment.biliJumpUrls.firstWhere((e) => e.rawKey == 'ss123');
    expect(ss.title, '番剧标题');
    expect(ss.url, 'https://www.bilibili.com/bangumi/play/ss123');
    expect(ss.prefixIconUrl, 'https://i0.hdslb.com/bfs/icon.png');
    expect(ss.isWordSearch, isFalse);
    final keyword = comment.biliJumpUrls.firstWhere((e) => e.rawKey == '原神');
    expect(keyword.isWordSearch, isTrue);
    expect(keyword.url, contains('search.bilibili.com'));
    expect(
      comment.biliJumpUrls.any((e) => e.rawKey == 'BV1GJ411x7h7'),
      isTrue,
      reason: 'word-search items whose key is a BV id stay clickable',
    );
    // Existing cloud-link extraction still receives the raw URLs.
    expect(comment.jumpUrls, hasLength(5));
  });

  test('real nested extra.is_word_search keywords stay clickable for search', () {
    final comment = CommentItem.fromJson({
      'rpid': 2,
      'ctime': 1700000000,
      'member': {'mid': 3, 'uname': '用户'},
      'content': {
        'message': '真是 特朗普爷爷 啊（） 看 BV1GJ411x7h7',
        'jump_url': {
          '特朗普爷爷': {
            'title': '特朗普爷爷',
            'state': 0,
            'prefix_icon': 'https://i0.hdslb.com/bfs/reply/icon.png',
            'pc_url':
                '//search.bilibili.com/all?from_source=webcommentline_search'
                '&keyword=%E7%89%B9%E6%9C%97%E6%99%AE%E7%88%B7%E7%88%B7'
                '&from_avid=117795182352463&from_comid=327261806048'
                '&search_half_screen=0&half_screen_page_type=0'
                '&scroll_to_fullscreen=0',
            'extra': {'is_word_search': true},
          },
          'BV1GJ411x7h7': {
            'title': '视频标题',
            'url': 'https://www.bilibili.com/video/BV1GJ411x7h7',
          },
        },
      },
    });
    expect(
      comment.biliJumpUrls.map((e) => e.rawKey),
      containsAll(['特朗普爷爷', 'BV1GJ411x7h7']),
    );
    final keywordItem = comment.biliJumpUrls.firstWhere(
      (e) => e.rawKey == '特朗普爷爷',
    );
    expect(keywordItem.isWordSearch, isTrue);
    expect(BiliEmoteParser.biliSearchKeywordFromUrl(keywordItem.url), '特朗普爷爷');

    final opened = <String>[];
    final span = BiliEmoteParser.buildRichSpan(
      message: comment.message,
      emotes: const [],
      jumpUrls: comment.biliJumpUrls,
      primaryColor: Colors.blue,
      onTapLink: (url, _) => opened.add(url),
    );
    final summary = _summarize(span);
    expect(summary.jumpBoxes.map((b) => b.item.title).toSet(), {
      '特朗普爷爷',
      '视频标题',
    });
    expect(
      summary.text.toString(),
      isNot(contains('特朗普爷爷')),
      reason: 'keyword token is replaced by a clickable search chip',
    );
    summary.jumpBoxes.firstWhere(
      (box) => box.item.rawKey == '特朗普爷爷',
    ).onTap?.call(null);
    expect(opened.single, contains('search.bilibili.com'));
  });

  test('search.bilibili.com links resolve to the native search route', () {
    const url =
        'https://search.bilibili.com/all?keyword=%E7%89%B9%E6%9C%97%E6%99%AE'
        '&from_comid=327261806048&scroll_to_fullscreen=0';
    expect(BiliEmoteParser.biliSearchKeywordFromUrl(url), '特朗普');
    expect(
      BiliEmoteParser.biliJumpSemanticTitle(url),
      '搜索「特朗普」',
    );
    final span = BiliEmoteParser.buildRichSpan(
      message: '搜 $url',
      emotes: const [],
      primaryColor: Colors.blue,
      detectExternalLinks: false,
      onTapLink: (_, _) {},
    );
    final summary = _summarize(span);
    expect(summary.jumpBoxes, hasLength(1));
    expect(summary.jumpBoxes.single.item.title, '搜索「特朗普」');
  });

  test('shared tokenizer keeps ss/ep, collection links and emotes apart', () {
    const emotes = [
      CommentEmote(
        key: '[Mujica_xxx]',
        url: 'https://i0.hdslb.com/bfs/garb/mujica.png',
        width: 40,
        height: 40,
      ),
    ];
    const jumps = [
      BiliJumpUrlItem(
        rawKey: 'ss123',
        title: '番剧第一季',
        url: 'https://www.bilibili.com/bangumi/play/ss123',
        prefixIconUrl: '',
        isWordSearch: false,
      ),
      BiliJumpUrlItem(
        rawKey: 'ep456',
        title: '番剧第二集',
        url: 'https://www.bilibili.com/bangumi/play/ep456',
        prefixIconUrl: '',
        isWordSearch: false,
      ),
      BiliJumpUrlItem(
        rawKey: 'https://www.bilibili.com/h5/mall/digital-card?foo=1',
        title: '数字藏品',
        url: 'https://www.bilibili.com/h5/mall/digital-card?foo=1',
        prefixIconUrl: '',
        isWordSearch: false,
      ),
      BiliJumpUrlItem(
        rawKey: '[Mujica_xxx]',
        title: '不应覆盖表情',
        url: 'https://www.bilibili.com/h5/mall/digital-card?foo=2',
        prefixIconUrl: '',
        isWordSearch: false,
      ),
    ];
    final span = BiliEmoteParser.buildRichSpan(
      message:
          '看 ss123 和 ep456 [Mujica_xxx] 收藏集 '
          'https://www.bilibili.com/h5/mall/digital-card?foo=1',
      emotes: emotes,
      jumpUrls: jumps,
      primaryColor: Colors.blue,
      onTapLink: (_, _) {},
    );
    final summary = _summarize(span);
    expect(summary.emoteBoxes, hasLength(1));
    expect(summary.jumpBoxes, hasLength(3));
    expect(
      summary.jumpBoxes.map((box) => box.item.title).toList(),
      ['番剧第一季', '番剧第二集', '数字藏品'],
    );
    final plain = summary.text.toString();
    expect(plain, isNot(contains('ss123')));
    expect(plain, isNot(contains('ep456')));
    expect(plain, isNot(contains('[Mujica_xxx]')));
    expect(plain, isNot(contains('digital-card')));
  });

  test('word-search keyword stays clickable while mentions/timecodes survive', () {
    const jumps = [
      BiliJumpUrlItem(
        rawKey: '原神',
        title: '搜索原神',
        url: 'https://search.bilibili.com/all?keyword=原神',
        prefixIconUrl: '',
        isWordSearch: true,
      ),
    ];
    final span = BiliEmoteParser.buildRichSpan(
      message: '@好友 01:23 原神启动',
      emotes: const [],
      jumpUrls: jumps,
      primaryColor: Colors.blue,
      onSeek: (_) {},
      highlightReplyMention: true,
    );
    final summary = _summarize(span);
    expect(summary.jumpBoxes, hasLength(1));
    expect(summary.jumpBoxes.single.item.title, '搜索原神');
    expect(summary.timecodes, hasLength(1));
    expect(summary.text.toString(), contains('@好友'));
    expect(summary.text.toString(), contains('启动'));
  });

  test('special ?-Abrowser query suffix is replaced without leftovers', () {
    const fullUrl =
        'https://www.bilibili.com/h5/mall/digital-card?foo=123?-Abrowser=abc';
    const jumps = [
      BiliJumpUrlItem(
        rawKey: 'https://www.bilibili.com/h5/mall/digital-card?foo=123',
        title: '数字藏品',
        url: 'https://www.bilibili.com/h5/mall/digital-card?foo=123',
        prefixIconUrl: '',
        isWordSearch: false,
      ),
    ];
    final span = BiliEmoteParser.buildRichSpan(
      message: '收藏集 $fullUrl 详情',
      emotes: const [],
      jumpUrls: jumps,
      primaryColor: Colors.blue,
      onTapLink: (_, _) {},
    );
    final summary = _summarize(span);
    expect(summary.jumpBoxes, hasLength(1));
    expect(summary.jumpBoxes.single.item.title, '数字藏品');
    expect(summary.jumpBoxes.single.item.url, fullUrl);
    final plain = summary.text.toString();
    expect(plain, isNot(contains('Abrowser')));
    expect(plain, isNot(contains('foo=123')));
    expect(plain, contains('收藏集'));
    expect(plain, contains('详情'));
  });

  test('bare Bilibili URL without jump_url collapses to a semantic label', () {
    final span = BiliEmoteParser.buildRichSpan(
      message: '视频 https://www.bilibili.com/video/BV1GJ411x7h7 好看',
      emotes: const [],
      primaryColor: Colors.blue,
      onOpenLink: (_) {},
    );
    final summary = _summarize(span);
    expect(summary.jumpBoxes, hasLength(1));
    expect(summary.jumpBoxes.single.item.title, '视频 BV1GJ411x7h7');
    final plain = summary.text.toString();
    expect(plain, isNot(contains('https://')));
    expect(plain, contains('好看'));
  });

  testWidgets('CommentMessage renders tappable title link with tooltip', (
    tester,
  ) async {
    String? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommentMessage(
            message: '看 ss123 哦',
            emotes: const [],
            biliJumpUrls: const [
              BiliJumpUrlItem(
                rawKey: 'ss123',
                title: '番剧标题',
                url: 'https://www.bilibili.com/bangumi/play/ss123',
                prefixIconUrl: '',
                isWordSearch: false,
              ),
            ],
            onOpenLink: (url) => opened = url,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(BiliJumpUrlSpanBox), findsOneWidget);
    expect(find.text('番剧标题'), findsOneWidget);
    expect(
      find.byTooltip('https://www.bilibili.com/bangumi/play/ss123'),
      findsOneWidget,
    );
    await tester.tap(find.byType(BiliJumpUrlSpanBox));
    await tester.pump();
    expect(opened, 'https://www.bilibili.com/bangumi/play/ss123');
    expect(tester.takeException(), isNull);
  });

  testWidgets('keyword link text shows click cursor instead of text cursor', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommentMessage(
            message: '看看 特朗普爷爷 吧',
            emotes: const [],
            biliJumpUrls: const [
              BiliJumpUrlItem(
                rawKey: '特朗普爷爷',
                title: '特朗普爷爷',
                url:
                    'https://search.bilibili.com/all?keyword=%E7%89%B9%E6%9C%97%E6%99%AE',
                prefixIconUrl: '',
                isWordSearch: true,
              ),
            ],
            onOpenLink: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      pointer: 1,
    );
    await gesture.addPointer(location: const Offset(10, 10));
    await tester.pump();
    await gesture.moveTo(tester.getCenter(find.text('特朗普爷爷')));
    await tester.pump();
    expect(
      RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
      SystemMouseCursors.click,
    );
    await gesture.removePointer();
  });

  test('dynamic rich_text_nodes share jump_url parsing and filtering', () {
    final item = DynamicItem.fromJson({
      'id_str': '1',
      'type': 'DYNAMIC_TYPE_DRAW',
      'modules': {
        'module_author': {
          'name': 'UP',
          'face': '',
          'mid': 1,
          'pub_time': '刚刚',
        },
        'module_dynamic': {
          'desc': {
            'text': '看这个 BV1GJ411x7h7 和 ss123 以及 #话题#',
            'rich_text_nodes': [
              {
                'type': 'RICH_TEXT_NODE_TYPE_BV',
                'text': 'BV1GJ411x7h7',
                'orig_text': 'BV1GJ411x7h7',
                'jump_url': '//www.bilibili.com/video/BV1GJ411x7h7',
              },
              {
                'type': 'RICH_TEXT_NODE_TYPE_OGV_SEASON',
                'text': 'ss123',
                'orig_text': 'ss123',
                'jump_url': '//www.bilibili.com/bangumi/play/ss123',
              },
              {
                'type': 'RICH_TEXT_NODE_TYPE_WORD',
                'text': '#话题#',
                'orig_text': '#话题#',
                'jump_url': '//search.bilibili.com/all?keyword=话题',
              },
            ],
          },
        },
      },
    });

    expect(
      item.biliJumpUrls.map((e) => e.rawKey).toList(),
      containsAll(['BV1GJ411x7h7', 'ss123', '#话题#']),
    );
    final span = BiliEmoteParser.buildRichSpan(
      message: item.text,
      emotes: const [],
      jumpUrls: item.biliJumpUrls,
      primaryColor: Colors.blue,
      detectExternalLinks: false,
    );
    final summary = _summarize(span);
    expect(summary.jumpBoxes, hasLength(3));
    expect(summary.text.toString(), isNot(contains('#话题#')));
  });
}
