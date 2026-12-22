import 'dart:async';
import 'dart:ui' as ui;

import 'package:bilipure/core/content/bili_emote_parser.dart';
import 'package:bilipure/core/theme/app_theme.dart';
import 'package:bilipure/core/widgets/pili_loader.dart';
import 'package:bilipure/models/comment_item.dart';
import 'package:bilipure/providers/content_providers.dart';
import 'package:bilipure/ui/widgets/comment_composer.dart';
import 'package:bilipure/ui/widgets/comment_message.dart';
import 'package:bilipure/ui/widgets/comment_panel.dart';
import 'package:bilipure/ui/widgets/comment_tile.dart';
import 'package:bilipure/ui/widgets/skeleton/bili_matte_skeleton.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'support/fake_content_service.dart';

CommentItem _comment({
  required int rpid,
  required int mid,
  required String uname,
  required String message,
  int likeCount = 0,
  int replyCount = 0,
  int level = 0,
  bool isVip = false,
  bool upLiked = false,
  bool upReplied = false,
  bool pinned = false,
  String? timeLabel,
  String? location,
  List<CommentItem> previewReplies = const [],
}) => CommentItem(
  rpid: rpid,
  root: rpid,
  parent: 0,
  mid: mid,
  uname: uname,
  avatarUrl: '',
  message: message,
  emotes: const [],
  pictures: const [],
  likeCount: likeCount,
  replyCount: replyCount,
  createdAt: DateTime(2026, 11, 15, 10),
  previewReplies: previewReplies,
  memberLevel: level,
  isVip: isVip,
  upLiked: upLiked,
  upReplied: upReplied,
  pinned: pinned,
  timeLabel: timeLabel,
  location: location,
);

void main() {
  testWidgets(
    'frameless YouTube comment tile renders UP details, tabular metadata, timecodes, and inline expandable threads',
    (tester) async {
      Duration? seeked;
      final firstReply = CommentItem(
        rpid: 11,
        root: 10,
        parent: 10,
        mid: 9,
        uname: '回复甲',
        avatarUrl: '',
        message: '回复 @视频作者 : 先看 00:10',
        emotes: const [],
        pictures: const [],
        likeCount: 1,
        replyCount: 0,
        createdAt: DateTime(2026, 11, 15, 10),
        previewReplies: const [],
      );
      final secondReply = CommentItem(
        rpid: 12,
        root: 10,
        parent: 11,
        mid: 7,
        uname: '视频作者',
        avatarUrl: '',
        message: '回复 @回复甲 : 长进度 1:05:12',
        emotes: const [],
        pictures: const [],
        likeCount: 5,
        replyCount: 0,
        createdAt: DateTime(2026, 11, 15, 10),
        previewReplies: const [],
      );
      final root = _comment(
        rpid: 10,
        mid: 7,
        uname: '视频作者',
        message: '名场面 02:18 再看一遍',
        likeCount: 66,
        replyCount: 2,
        level: 6,
        isVip: true,
        upLiked: true,
        upReplied: true,
        pinned: true,
        timeLabel: '2小时前发布',
        location: 'IP属地：上海',
        previewReplies: [firstReply, secondReply],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            contentServiceProvider.overrideWith(
              (ref) async => FakeContentService(
                commentItems: [root],
                replyItems: [firstReply, secondReply],
              ),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.build(Brightness.dark),
            home: Scaffold(
              body: SizedBox(
                width: 420,
                child: SingleChildScrollView(
                  child: CommentTile(
                    comment: root,
                    aid: 1,
                    ownerMid: 7,
                    onSeek: (value) => seeked = value,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('由 UP 主置顶'), findsOneWidget);
      expect(find.text('视频作者'), findsOneWidget);
      expect(find.text('Lv6'), findsOneWidget);
      expect(find.text('UP主'), findsOneWidget);
      // Verify Lv6, UP主, and 上海 badges shrink-wrap cleanly and stay on one row.
      final lvBox = tester.getRect(
        find.ancestor(
          of: find.text('Lv6'),
          matching: find.byType(DecoratedBox),
        ).first,
      );
      final upBox = tester.getRect(
        find.ancestor(
          of: find.text('UP主'),
          matching: find.byType(DecoratedBox),
        ).first,
      );
      final ipBox = tester.getRect(
        find.ancestor(
          of: find.text('上海'),
          matching: find.byType(DecoratedBox),
        ).first,
      );
      final nameRect = tester.getRect(find.text('视频作者'));
      expect(lvBox.width, lessThan(50));
      expect(upBox.width, lessThan(50));
      expect(ipBox.width, lessThan(60));
      expect((lvBox.center.dy - nameRect.center.dy).abs(), lessThan(8));
      expect((upBox.center.dy - nameRect.center.dy).abs(), lessThan(8));
      expect((ipBox.center.dy - nameRect.center.dy).abs(), lessThan(8));
      // Strips redundant `发布` and `IP属地：` prefixes.
      expect(find.text('2小时前发布'), findsNothing);
      expect(find.text('2小时前'), findsOneWidget);
      expect(find.text('IP属地：上海'), findsNothing);
      expect(find.text('上海'), findsOneWidget);
      expect(find.byTooltip('UP 主觉得很赞'), findsOneWidget);
      expect(find.text('2 条回复'), findsOneWidget);
      // Top-right `⋮` button aligns near header row (above body & action row).
      final moreRect = tester.getRect(find.byKey(const Key('comment-more-10')));
      expect((moreRect.center.dy - nameRect.center.dy).abs(), lessThan(18));
      // Zero main-card box or old quote card box.
      expect(find.byKey(const Key('comment-main-card')), findsNothing);
      expect(find.byKey(const Key('comment-quote-box')), findsNothing);

      await tester.tap(find.text('02:18'));
      expect(seeked, const Duration(minutes: 2, seconds: 18));

      // Expand inline thread and test level-2 nested indent, curve painter, hh:mm:ss timecode.
      await tester.tap(find.text('2 条回复'));
      await tester.pumpAndSettle();
      expect(find.text('回复甲'), findsOneWidget);
      expect(find.text('收起回复'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('视频作者').last).dx,
        greaterThan(tester.getTopLeft(find.text('回复甲')).dx),
      );
      await tester.tap(find.text('1:05:12'));
      expect(seeked, const Duration(hours: 1, minutes: 5, seconds: 12));

      // Verify hierarchical sizing: root comment body 14px vs sub-reply 13px,
      // and zero AnimatedSize / AnimatedOpacity / SlideTransition / FadeTransition / clip-prone transforms.
      expect(
        find.ancestor(
          of: find.text('1:05:12'),
          matching: find.byType(SelectionArea),
        ),
        findsOneWidget,
      );
      final tileFinder = find.byType(CommentTile).first;
      expect(
        find.descendant(of: tileFinder, matching: find.byType(AnimatedSize)),
        findsNothing,
      );
      expect(
        find.descendant(of: tileFinder, matching: find.byType(AnimatedOpacity)),
        findsNothing,
      );
      expect(
        find.descendant(of: tileFinder, matching: find.byType(SlideTransition)),
        findsNothing,
      );
      expect(
        find.descendant(of: tileFinder, matching: find.byType(FadeTransition)),
        findsNothing,
      );
      expect(
        find.descendant(of: tileFinder, matching: find.byType(Transform)),
        findsNothing,
      );
      final rootText = tester.widget<CommentMessage>(
        find.byType(CommentMessage).first,
      );
      final subText = tester.widget<CommentMessage>(
        find.byType(CommentMessage).last,
      );
      expect(rootText.style?.fontSize, 14);
      expect(subText.style?.fontSize, 13);
      expect(subText.message, '长进度 1:05:12');
      expect(find.textContaining('回复 @'), findsNothing);

      // Collapse via bottom 收起回复 button.
      await tester.tap(find.byKey(const Key('comment-collapse-thread-10')));
      await tester.pumpAndSettle();
      expect(find.text('2 条回复'), findsOneWidget);
      expect(find.text('回复甲'), findsNothing);

      // Tap quick reply -> opens inline underline reply composer on desktop, Esc dismisses.
      await tester.tap(find.byKey(const Key('comment-quick-reply')).first);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('inline-reply-10')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('inline-reply-10')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('long comment over 4 lines folds with 展开更多 and 收起', (
    tester,
  ) async {
    const longText = '这是第1行 A4 测试短句\n'
        '这是第2行 A4 测试短句\n'
        '这是第3行 A4 测试短句\n'
        '这是第4行 A4 用来触发省略号裁剪的长行文本测试内容验证\n'
        '这是第5行 A4 测试短句\n'
        '这是第6行 A4 测试短句\n'
        '这是第7行 A4 测试短句\n'
        '这是第8行 A4 测试短句';
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(Brightness.dark),
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child: CommentMessage(
              message: longText,
              emotes: const [],
              style: const TextStyle(fontSize: 14, height: 1.55),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('展开更多'), findsOneWidget);
    expect(find.byType(SelectionArea), findsOneWidget);

    final selectionElement = tester.element(find.byType(SelectionArea));
    final richTextFinder = find.descendant(
      of: find.byType(SelectionArea),
      matching: find.byType(RichText),
    );
    final lineOffsets = [
      for (var i = 1; i <= 4; i++) longText.indexOf('这是第$i行'),
    ];
    List<({double top, double bottom})> measureFirstFourLines() {
      final paragraph = tester.renderObject<RenderParagraph>(richTextFinder);
      final originY = paragraph.localToGlobal(Offset.zero).dy;
      return [
        for (final offset in lineOffsets)
          () {
            final box = paragraph
                .getBoxesForSelection(
                  TextSelection(baseOffset: offset, extentOffset: offset + 1),
                )
                .first;
            return (top: originY + box.top, bottom: originY + box.bottom);
          }(),
      ];
    }

    final foldedLines = measureFirstFourLines();

    await tester.tap(find.text('展开更多'));
    await tester.pump();
    expect(find.text('收起'), findsOneWidget);
    expect(find.byType(SelectionArea), findsOneWidget);
    expect(identical(tester.element(find.byType(SelectionArea)), selectionElement), isTrue);

    final expandedLines = measureFirstFourLines();
    for (var i = 0; i < 4; i++) {
      expect(expandedLines[i].top, closeTo(foldedLines[i].top, 0.01));
      expect(expandedLines[i].bottom, closeTo(foldedLines[i].bottom, 0.01));
    }

    await tester.tap(find.text('收起'));
    await tester.pump();
    expect(find.text('展开更多'), findsOneWidget);
    expect(find.byType(SelectionArea), findsOneWidget);
    expect(identical(tester.element(find.byType(SelectionArea)), selectionElement), isTrue);

    final refoldedLines = measureFirstFourLines();
    for (var i = 0; i < 4; i++) {
      expect(refoldedLines[i].top, closeTo(foldedLines[i].top, 0.01));
      expect(refoldedLines[i].bottom, closeTo(foldedLines[i].bottom, 0.01));
    }
  });

  testWidgets('comment message only creates time chips when seek is wired', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: CommentMessage(message: '看 02:18', emotes: []),
        ),
      ),
    );
    expect(find.text('看 02:18'), findsOneWidget);
    expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommentMessage(
            message: '看 02:18 和 1:05:12',
            emotes: const [],
            onSeek: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('02:18'), findsOneWidget);
    expect(find.text('1:05:12'), findsOneWidget);
    expect(find.byIcon(Icons.play_arrow_rounded), findsNWidgets(2));
  });

  test('CommentItem parses action == 1 liked, action == 2 disliked, and up_action.reply', () {
    final liked = CommentItem.fromJson({
      'rpid': 101,
      'like': 40,
      'action': 1,
      'ctime': 1700000000,
      'up_action': {'like': true, 'reply': true},
      'member': {'mid': 1, 'uname': '甲'},
      'content': {'message': 'hi'},
    });
    final disliked = CommentItem.fromJson({
      'rpid': 102,
      'like': 5,
      'action': 2,
      'ctime': 1700000000,
      'member': {'mid': 2, 'uname': '乙'},
      'content': {'message': 'yo'},
    });
    expect(liked.liked, isTrue);
    expect(liked.disliked, isFalse);
    expect(liked.upLiked, isTrue);
    expect(liked.upReplied, isTrue);
    expect(disliked.liked, isFalse);
    expect(disliked.disliked, isTrue);
    expect(BiliEmoteParser.parseTimecode('1:05:12'), const Duration(hours: 1, minutes: 5, seconds: 12));
    expect(
      CommentFeedPage.extractNextOffset({
        'is_end': false,
        'next': 0,
        'pagination_reply': {'next_offset': '{"type":1,"cursor":20}'},
      }),
      '{"type":1,"cursor":20}',
    );
    expect(
      CommentFeedPage.extractNextOffset({
        'is_end': true,
        'next': 2,
        'pagination_reply': {'next_offset': 'ignored'},
      }),
      isNull,
    );
  });

  testWidgets('CommentPanel toggles comment like and dislike optimistically and calls API', (
    tester,
  ) async {
    final fakeService = FakeContentService(
      commentItems: [
        _comment(
          rpid: 555,
          mid: 88,
          uname: '评论作者',
          message: '测试点赞点踩',
          likeCount: 10,
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          contentServiceProvider.overrideWith((ref) async => fakeService),
        ],
        child: MaterialApp(
          theme: AppTheme.build(Brightness.dark),
          home: const Scaffold(
            body: SizedBox(width: 420, height: 600, child: CommentPanel(aid: 77)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(RepaintBoundary), findsWidgets);
    expect(find.text('10'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.thumb_up_outlined));
    await tester.pumpAndSettle();

    expect(find.text('11'), findsOneWidget);
    expect(find.byIcon(Icons.thumb_up_rounded), findsOneWidget);
    expect(fakeService.likedComments, [(aid: 77, rpid: 555, like: true)]);

    await tester.tap(find.byIcon(Icons.thumb_down_outlined));
    await tester.pumpAndSettle();
    expect(find.text('10'), findsOneWidget);
    expect(find.byIcon(Icons.thumb_down_rounded), findsOneWidget);
    expect(fakeService.dislikedComments, [
      (aid: 77, rpid: 555, dislike: true),
    ]);
  });

  testWidgets('comment tile hides copy button and preserves SelectionArea', (
    tester,
  ) async {
    final comment = _comment(
      rpid: 901,
      mid: 9,
      uname: '路人',
      message: '这段可以划词复制',
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.build(Brightness.dark),
          home: Scaffold(
            body: SizedBox(
              width: 420,
              child: CommentTile(comment: comment, aid: 1),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(SelectionArea), findsOneWidget);
    expect(find.byIcon(Icons.copy_rounded), findsNothing);
    expect(find.byKey(const Key('comment-copy-901')), findsNothing);
  });

  testWidgets('showCommentImage exposes save button', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(Brightness.dark),
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showCommentImage(
                context,
                'https://i0.hdslb.com/bfs/test/sample.png',
              ),
              child: const Text('预览'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('预览'));
    await tester.pump();
    expect(find.byKey(const Key('comment-image-save-btn')), findsOneWidget);
    expect(find.byKey(const Key('comment-image-close-btn')), findsOneWidget);
    await tester.tap(find.byKey(const Key('comment-image-close-btn')));
    await tester.pumpAndSettle();
  });

  testWidgets(
    'level-2 thread trunk stays continuous across 1+3 replies with opaque non-glowing lines',
    (tester) async {
      final level1 = CommentItem(
        rpid: 201,
        root: 200,
        parent: 200,
        mid: 11,
        uname: '一级回复',
        avatarUrl: '',
        message: '第一层评论',
        emotes: const [],
        pictures: const [],
        likeCount: 2,
        replyCount: 0,
        createdAt: DateTime(2026, 11, 15, 10),
        previewReplies: const [],
        memberLevel: 5,
        timeLabel: '3小时前发布',
        location: 'IP属地：北京',
      );
      List<CommentItem> buildSubs() => [
        for (var i = 0; i < 3; i++)
          CommentItem(
            rpid: 202 + i,
            root: 200,
            parent: 201,
            mid: 20 + i,
            uname: '二级回复$i',
            avatarUrl: '',
            message: '回复 @一级回复 : 第${i + 1}条二级回复',
            emotes: const [],
            pictures: const [],
            likeCount: 0,
            replyCount: 0,
            createdAt: DateTime(2026, 11, 15, 10, i + 1),
            previewReplies: const [],
            memberLevel: 4 + (i % 2),
            timeLabel: '1小时前发布',
            location: 'IP属地：上海',
          ),
      ];
      final subs = buildSubs();
      final root = _comment(
        rpid: 200,
        mid: 7,
        uname: '作者',
        message: '主评论',
        replyCount: 4,
        previewReplies: [level1, ...subs],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            contentServiceProvider.overrideWith(
              (ref) async => FakeContentService(
                commentItems: [root],
                replyItems: [level1, ...subs],
              ),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.build(Brightness.dark),
            home: Scaffold(
              body: SizedBox(
                width: 440,
                child: SingleChildScrollView(
                  child: CommentTile(comment: root, aid: 1, ownerMid: 7),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('4 条回复'));
      await tester.pumpAndSettle();

      // Inspect every ThreadCurvePainter inside the expanded root tile.
      final threadPainters = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((w) => w.painter)
          .whereType<ThreadCurvePainter>()
          .toList();

      // Root trunk + 1 level-1 + 3 level-2 + bottom collapse action = 6 painters.
      expect(threadPainters, hasLength(6));
      for (final p in threadPainters) {
        expect(p.color.a, 1.0);
      }

      // Level-1 painter passes outer x=20 through and starts sub-trunk at (56, 32).
      final level1Painter = threadPainters[1];
      expect(level1Painter.passThroughXs, [20.0]);
      expect(level1Painter.branchX, 20.0);
      expect(level1Painter.branchStopsTrunk, isFalse);
      expect(level1Painter.subTrunkStart, (56.0, 32.0));

      // Non-last level-2 painters keep both 20.0 and 56.0 trunks continuous down.
      for (final i in [2, 3]) {
        expect(threadPainters[i].passThroughXs, [20.0, 56.0]);
        expect(threadPainters[i].branchX, 56.0);
        expect(threadPainters[i].branchStopsTrunk, isFalse);
      }

      // Last level-2 painter continues outer 20.0 but terminates 56.0 at the elbow.
      final lastSubPainter = threadPainters[4];
      expect(lastSubPainter.passThroughXs, [20.0]);
      expect(lastSubPainter.branchX, 56.0);
      expect(lastSubPainter.branchStopsTrunk, isTrue);

      // Collapse footer terminates the outer 20.0 trunk cleanly.
      final footerPainter = threadPainters[5];
      expect(footerPainter.branchX, 20.0);
      expect(footerPainter.branchStopsTrunk, isTrue);

      // Sub-reply metadata chips stay single-row with their author name.
      final lv1Name = tester.getRect(find.text('一级回复'));
      final lv1Chip = tester.getRect(
        find.ancestor(of: find.text('北京'), matching: find.byType(DecoratedBox)).first,
      );
      expect((lv1Chip.center.dy - lv1Name.center.dy).abs(), lessThan(8));

      // Render painters into an offscreen bitmap and verify no brighter overdraw dot.
      final image = await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        const size = Size(90, 60);
        level1Painter.paint(canvas, size);
        canvas.save();
        canvas.translate(0, 60);
        threadPainters[2].paint(canvas, size);
        canvas.translate(0, 60);
        lastSubPainter.paint(canvas, size);
        canvas.restore();
        final picture = recorder.endRecording();
        final rendered = await picture.toImage(90, 180);
        picture.dispose();
        return rendered;
      });
      final bytes = await tester.runAsync(
        () => image!.toByteData(format: ui.ImageByteFormat.rawRgba),
      );
      image!.dispose();

      final maxR = (level1Painter.color.r * 255).round();
      var continuousBelow56 = 0;
      for (var y = 34; y < 120; y++) {
        final offset = (y * 90 + 56) * 4;
        if (bytes!.getUint8(offset + 3) > 0) continuousBelow56++;
      }
      // Every vertical pixel row from y=34 to y=119 along x=56 is painted (continuous).
      expect(continuousBelow56, 86);
      // No pixel anywhere exceeds the opaque stroke luminance (no alpha stacking glow).
      for (var i = 0; i < bytes!.lengthInBytes; i += 4) {
        if (bytes.getUint8(i + 3) > 0) {
          expect(bytes.getUint8(i), lessThanOrEqualTo(maxR + 1));
        }
      }
    },
  );

  testWidgets(
    'reply expansion and load-more use YouTube sub-reply skeleton rows plus centered bottom spinner',
    (tester) async {
      final page1Completer = Completer<CommentRepliesPage>();
      final page2Completer = Completer<CommentRepliesPage>();
      final calls = <int>[];
      final root = _comment(
        rpid: 300,
        mid: 7,
        uname: '作者',
        message: '主评论测试骨架加载',
        replyCount: 5,
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.build(Brightness.dark),
            home: Scaffold(
              body: SizedBox(
                width: 440,
                child: SingleChildScrollView(
                  child: CommentTile(
                    comment: root,
                    aid: 1,
                    ownerMid: 7,
                    onFetchReplies: (rootRpid, page) {
                      calls.add(page);
                      return page == 1
                          ? page1Completer.future
                          : page2Completer.future;
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // Expand initial replies: shows 3 sub-reply skeletons + curved branch + bottom PiliLoader,
      // never showing `收起回复` + pill spinner side-by-side.
      await tester.tap(find.text('5 条回复'));
      await tester.pump();
      expect(calls, [1]);

      final skeletonFinder = find.byKey(
        const Key('comment-sub-reply-skeleton-300'),
      );
      expect(skeletonFinder, findsOneWidget);
      expect(find.text('收起回复'), findsNothing);
      expect(find.text('显示更多回复'), findsNothing);

      final avatarBones = find
          .descendant(
            of: skeletonFinder,
            matching: find.byType(BiliMatteBone),
          )
          .evaluate()
          .where((e) {
            final bone = e.widget as BiliMatteBone;
            return bone.width == 24 && bone.height == 24;
          })
          .toList();
      expect(avatarBones, hasLength(3));

      final skeletonPainters = tester
          .widgetList<CustomPaint>(
            find.descendant(
              of: skeletonFinder,
              matching: find.byType(CustomPaint),
            ),
          )
          .map((w) => w.painter)
          .whereType<ThreadCurvePainter>()
          .toList();
      expect(skeletonPainters, hasLength(1));
      expect(skeletonPainters.single.branchX, 20.0);
      expect(skeletonPainters.single.targetX, 40.0);
      expect(skeletonPainters.single.branchStopsTrunk, isTrue);

      final bottomLoader = find.descendant(
        of: skeletonFinder,
        matching: find.byType(PiliLoader),
      );
      expect(bottomLoader, findsOneWidget);
      expect(
        (tester.getCenter(bottomLoader).dx -
                tester.getRect(skeletonFinder).center.dx)
            .abs(),
        lessThan(4),
      );

      // Resolve page 1 with hasMore=true -> real reply + action pills appear.
      page1Completer.complete(
        CommentRepliesPage(
          replies: [
            CommentItem(
              rpid: 301,
              root: 300,
              parent: 300,
              mid: 8,
              uname: '第一页回复',
              avatarUrl: '',
              message: '首条二级消息',
              emotes: const [],
              pictures: const [],
              likeCount: 0,
              replyCount: 0,
              createdAt: DateTime(2026, 11, 15, 10),
              previewReplies: const [],
            ),
          ],
          page: 1,
          size: 1,
          count: 5,
        ),
      );
      await tester.pumpAndSettle();

      expect(skeletonFinder, findsNothing);
      expect(find.text('第一页回复'), findsOneWidget);
      expect(find.text('收起回复'), findsOneWidget);
      expect(find.text('显示更多回复'), findsOneWidget);

      // Tap 显示更多回复 -> shows skeleton rows + bottom spinner again below loaded branch.
      await tester.tap(find.text('显示更多回复'));
      await tester.pump();
      expect(calls, [1, 2]);
      expect(find.text('第一页回复'), findsOneWidget);
      expect(skeletonFinder, findsOneWidget);
      expect(find.text('收起回复'), findsNothing);

      page2Completer.complete(
        CommentRepliesPage(
          replies: [
            CommentItem(
              rpid: 302,
              root: 300,
              parent: 300,
              mid: 9,
              uname: '第二页回复',
              avatarUrl: '',
              message: '更多二级消息',
              emotes: const [],
              pictures: const [],
              likeCount: 0,
              replyCount: 0,
              createdAt: DateTime(2026, 11, 15, 10, 5),
              previewReplies: const [],
            ),
          ],
          page: 2,
          size: 1,
          count: 2,
        ),
      );
      await tester.pumpAndSettle();
      expect(skeletonFinder, findsNothing);
      expect(find.text('第二页回复'), findsOneWidget);
      expect(find.text('收起回复'), findsOneWidget);
    },
  );

  testWidgets(
    'tapping commenter name or avatar navigates to /profile without /space route error',
    (tester) async {
      final comment = _comment(
        rpid: 500,
        mid: 77,
        uname: '评论者A',
        message: '正常评论内容',
      );
      final router = GoRouter(
        initialLocation: '/player',
        routes: [
          GoRoute(
            path: '/player',
            builder: (context, state) => ProviderScope(
              child: Scaffold(
                body: SingleChildScrollView(
                  child: CommentTile(comment: comment, aid: 1),
                ),
              ),
            ),
          ),
          GoRoute(
            path: '/profile',
            builder: (context, state) => Scaffold(
              body: Text(
                'profile:${state.uri.queryParameters['mid']}:${state.uri.queryParameters['name']}',
              ),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        MaterialApp.router(
          theme: AppTheme.build(Brightness.dark),
          routerConfig: router,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('评论者A'));
      await tester.pumpAndSettle();
      expect(find.text('profile:77:评论者A'), findsOneWidget);
      expect(find.text('Page Not Found'), findsNothing);
      expect(tester.takeException(), isNull);

      // Reset back to /player and verify avatar tap also targets /profile.
      router.go('/player');
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ClipOval).first);
      await tester.pumpAndSettle();
      expect(find.text('profile:77:评论者A'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'YouTubeCommentComposer keeps hairline focus underline thickness invariant and renders inline emote images',
    (tester) async {
      final submitted = <String>[];
      const emote = CommentEmote(
        key: '[doge_金箍]',
        url: 'https://i0.hdslb.com/bfs/emote/doge.png',
        width: 44,
        height: 44,
      );
      final fakeService = FakeContentService(
        emotePackages: const [
          CommentEmotePackage(
            id: 1,
            text: '小黄脸',
            url: '',
            type: 1,
            emotes: [emote],
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            contentServiceProvider.overrideWith((ref) async => fakeService),
          ],
          child: MaterialApp(
            theme: AppTheme.build(Brightness.dark),
            home: Scaffold(
              body: SizedBox(
                width: 480,
                child: YouTubeCommentComposer(
                  fieldKey: const Key('composer-field'),
                  avatarUrl: '',
                  onSubmit: (text) async => submitted.add(text),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      double underlineHeight() {
        return tester
            .getSize(find.byKey(const Key('comment-composer-underline')))
            .height;
      }

      final beforeWidth = tester.getSize(find.byKey(const Key('composer-field'))).width;
      expect(underlineHeight(), 1.0);
      expect(
        tester
            .widget<AnimatedOpacity>(
              find.byKey(const Key('comment-composer-actions-opacity')),
            )
            .opacity,
        0.0,
      );

      await tester.tap(find.byKey(const Key('composer-field')));
      await tester.pumpAndSettle();
      expect(underlineHeight(), 1.0);
      expect(
        tester.getSize(find.byKey(const Key('composer-field'))).width,
        beforeWidth,
      );
      expect(
        tester
            .widget<AnimatedOpacity>(
              find.byKey(const Key('comment-composer-actions-opacity')),
            )
            .opacity,
        1.0,
      );

      await tester.tap(find.byTooltip('表情包'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('[doge_金箍]'));
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byKey(const Key('composer-field')),
          matching: find.byType(CommentEmoteSpanBox),
        ),
        findsOneWidget,
      );

      // Close the emote picker popover before clicking submit.
      await tester.tap(find.byTooltip('表情包'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('评论'));
      await tester.pumpAndSettle();
      expect(submitted, ['[doge_金箍]']);
      expect(tester.takeException(), isNull);
    },
  );

  test('CommentEmoteTextEditingController preserves cursor mapping across insert, atomic backspace, and typed emote encoding', () {
    const emoteA = CommentEmote(
      key: '[doge_金箍]',
      url: 'https://i0.hdslb.com/bfs/emote/doge.png',
      width: 44,
      height: 44,
    );
    const emoteB = CommentEmote(
      key: '[tv_doge]',
      url: 'https://i0.hdslb.com/bfs/emote/tv_doge.png',
      width: 24,
      height: 24,
    );
    final controller = CommentEmoteTextEditingController()
      ..insertEmote(emoteA)
      ..insertEmote(emoteA)
      ..insertPlainText('测试');
    addTearDown(controller.dispose);

    expect(controller.text, '\uFFFC\uFFFC测试');
    expect(controller.rawCommentText, '[doge_金箍][doge_金箍]测试');
    expect(controller.encodeRange(0, 1), '[doge_金箍]');

    // Simulate backspace deleting the first of two identical adjacent emotes.
    controller.value = const TextEditingValue(
      text: '\uFFFC测试',
      selection: TextSelection.collapsed(offset: 0),
    );
    expect(controller.rawCommentText, '[doge_金箍]测试');

    // Catalog update converts pasted/typed [tv_doge] into inline placeholder.
    controller.value = const TextEditingValue(
      text: '\uFFFC[tv_doge]',
      selection: TextSelection.collapsed(offset: 10),
    );
    controller.updateEmoteCatalog(const [
      CommentEmotePackage(
        id: 1,
        text: 'tv',
        url: '',
        type: 1,
        emotes: [emoteA, emoteB],
      ),
    ]);
    expect(controller.text, '\uFFFC\uFFFC');
    expect(controller.rawCommentText, '[doge_金箍][tv_doge]');
  });

  testWidgets('comment overflow menu uses matte PiliContextMenu with icons', (
    tester,
  ) async {
    var allowed = false;
    final comment = _comment(
      rpid: 902,
      mid: 42,
      uname: '路人乙',
      message: '测试更多菜单样式',
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.build(Brightness.dark),
          home: Scaffold(
            body: SizedBox(
              width: 420,
              child: CommentTile(
                comment: comment,
                aid: 1,
                onAllowMid: () => allowed = true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const Key('comment-more-902')));
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const Key('pili-context-menu')), findsOneWidget);
    expect(find.text('复制评论'), findsOneWidget);
    expect(find.text('误判放行此用户'), findsOneWidget);
    expect(find.text('举报评论'), findsOneWidget);
    expect(find.byIcon(Icons.content_copy_rounded), findsOneWidget);
    expect(find.byIcon(Icons.verified_user_outlined), findsOneWidget);
    expect(find.byIcon(Icons.flag_outlined), findsOneWidget);

    await tester.tap(find.text('误判放行此用户'));
    await tester.pumpAndSettle();

    expect(allowed, isTrue);
    expect(find.byKey(const Key('pili-context-menu')), findsNothing);
  });

  test(
    'BiliEmoteParser.stripLeadingReplyPrefix strips only leading reply prefix',
    () {
      expect(
        BiliEmoteParser.stripLeadingReplyPrefix('回复 @小羊快来我岛 :确实如此'),
        '确实如此',
      );
      expect(
        BiliEmoteParser.stripLeadingReplyPrefix('回复 @张三：收到 @李四 来看看'),
        '收到 @李四 来看看',
      );
      expect(
        BiliEmoteParser.stripLeadingReplyPrefix('直接评论 @某人 本身不是前缀'),
        '直接评论 @某人 本身不是前缀',
      );
      expect(
        BiliEmoteParser.stripLeadingReplyPrefix('回复 @路人 :'),
        '回复 @路人 :',
      );
    },
  );

  testWidgets(
    'sub-reply tree hides leading @ prefix while reply submission still attaches target',
    (tester) async {
      CommentItem? submittedTarget;
      String? submittedMessage;
      final level1 = CommentItem(
        rpid: 301,
        root: 300,
        parent: 300,
        mid: 11,
        uname: '一级甲',
        avatarUrl: '',
        message: '一级回复内容',
        emotes: const [],
        pictures: const [],
        likeCount: 1,
        replyCount: 0,
        createdAt: DateTime(2026, 12, 9, 10),
        previewReplies: const [],
      );
      final root = _comment(
        rpid: 300,
        mid: 7,
        uname: '作者',
        message: '主评论',
        replyCount: 1,
        previewReplies: [level1],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            contentServiceProvider.overrideWith(
              (ref) async => FakeContentService(
                commentItems: [root],
                replyItems: [level1],
              ),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.build(Brightness.dark),
            home: Scaffold(
              body: SizedBox(
                width: 440,
                child: SingleChildScrollView(
                  child: CommentTile(
                    comment: root,
                    aid: 1,
                    ownerMid: 7,
                    onSubmitReply: (target, text, emotes) async {
                      submittedTarget = target;
                      submittedMessage = text;
                      return CommentItem(
                        rpid: 302,
                        root: 300,
                        parent: target.rpid,
                        mid: 99,
                        uname: '我',
                        avatarUrl: '',
                        message: text,
                        emotes: const [],
                        pictures: const [],
                        likeCount: 0,
                        replyCount: 0,
                        createdAt: DateTime(2026, 12, 9, 10, 1),
                        previewReplies: const [],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.text('1 条回复'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('comment-quick-reply')).last);
      await tester.pumpAndSettle();

      final composer = find.byKey(const Key('inline-reply-301'));
      expect(composer, findsOneWidget);
      await tester.enterText(
        find.descendant(of: composer, matching: find.byType(TextField)),
        '赞同这个观点',
      );
      await tester.pump();
      await tester.tap(find.descendant(of: composer, matching: find.text('回复')));
      await tester.pumpAndSettle();

      expect(submittedTarget?.rpid, 301);
      expect(submittedMessage, '回复 @一级甲 : 赞同这个观点');
      expect(find.text('赞同这个观点'), findsOneWidget);
      expect(find.textContaining('回复 @'), findsNothing);
    },
  );
}
