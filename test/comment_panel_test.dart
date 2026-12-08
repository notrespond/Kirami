import 'dart:io';

import 'package:bilipure/core/comment/ai_comment_detector.dart';
import 'package:bilipure/core/comment/ai_comment_memory_store.dart';
import 'package:bilipure/core/storage/settings_store.dart';
import 'package:bilipure/models/comment_item.dart';
import 'package:bilipure/providers/ai_comment_provider.dart';
import 'package:bilipure/providers/app_settings_provider.dart';
import 'package:bilipure/providers/content_providers.dart';
import 'package:bilipure/ui/widgets/comment_fade_once.dart';
import 'package:bilipure/ui/widgets/comment_panel.dart';
import 'package:bilipure/ui/widgets/m3e_controls.dart';
import 'package:bilipure/ui/widgets/slashed_fish_icon.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_content_service.dart';

CommentItem _comment({
  required int rpid,
  required String uname,
  int mid = 1,
  String message = '评论内容',
  int replyCount = 0,
  CommentItem? preview,
}) => CommentItem(
  rpid: rpid,
  root: 0,
  parent: 0,
  mid: mid,
  uname: uname,
  avatarUrl: '',
  message: message,
  emotes: const [],
  pictures: const [],
  likeCount: 0,
  replyCount: replyCount,
  createdAt: DateTime(2026, 11, 9),
  previewReplies: preview == null ? const [] : [preview],
);

void main() {
  testWidgets('comment panel renders comments and expands replies', (
    tester,
  ) async {
    final reply = _comment(rpid: 2, uname: '回复者', message: '楼中楼内容');
    final root = _comment(
      rpid: 1,
      uname: '用户甲',
      message: '主评论内容',
      replyCount: 1,
      preview: reply,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          contentServiceProvider.overrideWith(
            (ref) async =>
                FakeContentService(commentItems: [root], replyItems: [reply]),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 360,
              height: 600,
              child: CommentPanel(aid: 1),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('用户甲'), findsOneWidget);
    expect(find.text('主评论内容'), findsOneWidget);
    expect(
      find.byWidgetPredicate((widget) => widget is M3eSegmentedControl<int>),
      findsOneWidget,
    );
    expect(find.text('最热'), findsOneWidget);
    expect(find.text('最新'), findsOneWidget);
    expect(find.text('1 条回复'), findsOneWidget);
    await tester.tap(find.text('1 条回复'));
    await tester.pumpAndSettle();
    expect(find.text('回复者'), findsOneWidget);
    expect(find.text('楼中楼内容'), findsOneWidget);
    expect(find.text('收起回复'), findsOneWidget);
    await tester.tap(find.text('收起回复'));
    await tester.pumpAndSettle();
    expect(find.text('楼中楼内容'), findsNothing);
    expect(find.text('1 条回复'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('comment panel shows an empty state without comments', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          contentServiceProvider.overrideWith(
            (ref) async => FakeContentService(),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 360,
              height: 600,
              child: CommentPanel(aid: 1),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('暂无评论'), findsOneWidget);
  });

  testWidgets(
    'comment panel folds AI bot comments, allows whitelist override, and switches to hide mode via popover',
    (tester) async {
      tester.view.physicalSize = const Size(960, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final dir = Directory.systemTemp.createTempSync('kirami_comment_panel_');
      addTearDown(() => dir.deleteSync(recursive: true));

      final normal = _comment(
        rpid: 10,
        mid: 1001,
        uname: '真人观众',
        message: '这一段剪辑节奏很好！',
      );
      final botReply = _comment(
        rpid: 12,
        mid: 1003,
        uname: '路人の鲸',
        message: '（喷水）本鲸觉得回复也很精彩',
      );
      final botComment = _comment(
        rpid: 11,
        mid: 1002,
        uname: '张三的大肥鱼',
        message: '@张三 （甩尾巴）本鲸记下了，给主人汇报要点！',
        replyCount: 1,
        preview: botReply,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsStoreProvider.overrideWithValue(
              SettingsStore(directory: dir),
            ),
            aiCommentMemoryStoreProvider.overrideWithValue(
              AiCommentMemoryStore(directory: dir),
            ),
            contentServiceProvider.overrideWith(
              (ref) async => FakeContentService(
                commentItems: [normal, botComment],
                replyItems: [botReply],
              ),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 380,
                height: 640,
                child: CommentPanel(
                  aid: 1,
                  videoContext: AiVideoContext(
                    title: '大肥鱼诱饵测试视频',
                    tags: ['大肥鱼'],
                    ownerMid: 9999,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Split header button displays `SlashedFishIcon` + `净评` and micro hit-count badge `2`.
      final togglePill = find.byKey(const Key('ai-comment-toggle-pill'));
      final settingsBtn = find.byKey(const Key('ai-comment-settings-btn'));
      expect(
        find.descendant(of: togglePill, matching: find.text('净评')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: togglePill,
          matching: find.byType(SlashedFishIcon),
        ),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.auto_awesome_rounded), findsNothing);
      expect(find.byIcon(Icons.auto_awesome_outlined), findsNothing);
      expect(
        find.descendant(of: togglePill, matching: find.text('2')),
        findsOneWidget,
      );
      expect(
        tester.getRect(settingsBtn).left - tester.getRect(togglePill).right,
        2,
      );
      expect(find.text('真人观众'), findsOneWidget);
      expect(find.byKey(const Key('ai-folded-bar-11')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('ai-folded-bar-11')),
          matching: find.byType(SlashedFishIcon),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('展开查看'), findsOneWidget);
      expect(find.text('张三的大肥鱼'), findsNothing);

      // Expand folded bot comment inline and inspect actions.
      await tester.tap(find.text('展开查看'));
      await tester.pumpAndSettle();
      expect(find.text('张三的大肥鱼'), findsOneWidget);
      expect(find.byKey(const Key('ai-collapse-btn-11')), findsOneWidget);
      expect(find.byKey(const Key('ai-allow-btn-11')), findsOneWidget);

      // Collapse again, then open settings popover and switch to 直接隐藏 mode.
      await tester.tap(find.byKey(const Key('ai-collapse-btn-11')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ai-folded-bar-11')), findsOneWidget);

      await tester.tap(settingsBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ai-comment-settings-popover')), findsOneWidget);
      expect(find.text('去 AI 评论过滤'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('ai-comment-settings-popover')),
          matching: find.text('关闭'),
        ),
        findsNothing,
      );
      expect(
        find.text('当前视频命中诱饵词「大肥鱼」，已自动加强检测'),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('ai-comment-settings-popover')),
          matching: find.byType(SlashedFishIcon),
        ),
        findsOneWidget,
      );
      expect(find.byType(BackdropFilter), findsNothing);

      await tester.tap(find.text('直接隐藏'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ai-folded-bar-11')), findsNothing);
      expect(find.text('张三的大肥鱼'), findsNothing);

      // Switch back to 折叠收纳, close via 30×30 icon button, expand and click 误判放行.
      await tester.tap(find.text('折叠收纳'));
      await tester.pumpAndSettle();
      final closeBtn = find.byKey(const Key('ai-popover-close-btn'));
      expect(tester.getSize(closeBtn), const Size(30, 30));
      await tester.tap(closeBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ai-comment-settings-popover')), findsNothing);

      await tester.tap(find.text('展开查看'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('ai-allow-btn-11')));
      await tester.pumpAndSettle();

      // Main bot comment (mid 1002) is now whitelisted and restored; preview reply (mid 1003) still hits -> 1.
      expect(
        find.descendant(of: togglePill, matching: find.text('1')),
        findsOneWidget,
      );
      expect(find.text('张三的大肥鱼'), findsOneWidget);
      expect(find.byKey(const Key('ai-folded-bar-11')), findsNothing);

      // Toggling the main split button cleanly disables and re-enables the filter
      // and updates SlashedFishIcon.slashed so the slash only draws when active.
      SlashedFishIcon headerIcon() => tester.widget<SlashedFishIcon>(
        find.descendant(
          of: togglePill,
          matching: find.byType(SlashedFishIcon),
        ),
      );
      expect(headerIcon().slashed, isTrue);

      await tester.tap(togglePill);
      await tester.pumpAndSettle();
      expect(headerIcon().slashed, isFalse);
      expect(
        find.descendant(of: togglePill, matching: find.text('1')),
        findsNothing,
      );

      await tester.tap(togglePill);
      await tester.pump();
      expect(headerIcon().slashed, isTrue);
      await tester.pump(const Duration(milliseconds: 130));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: togglePill, matching: find.text('1')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('SlashedFishIcon paints cleanly across 1.0/1.25/1.5 DPR, animates slash on activation, and repaints only on changes', (
    tester,
  ) async {
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final dpr in [1.0, 1.25, 1.5]) {
      tester.view.devicePixelRatio = dpr;
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: SlashedFishIcon(
                size: 17,
                color: Color(0xFF4CAF50),
                slashed: false,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    }

    CustomPainter currentPainter() => tester
        .widget<CustomPaint>(
          find.descendant(
            of: find.byType(SlashedFishIcon),
            matching: find.byType(CustomPaint),
          ),
        )
        .painter!;

    final painterUnslashed = currentPainter();

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: SlashedFishIcon(
              size: 17,
              color: Color(0xFF4CAF50),
              slashed: false,
            ),
          ),
        ),
      ),
    );
    expect(currentPainter().shouldRepaint(painterUnslashed), isFalse);

    // Activating `slashed` animates slash progress from 0 -> 1 over 260ms.
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: SlashedFishIcon(
              size: 17,
              color: Color(0xFF4CAF50),
              slashed: true,
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 130));
    final painterMid = currentPainter();
    expect(painterMid.shouldRepaint(painterUnslashed), isTrue);

    await tester.pumpAndSettle();
    final painterFull = currentPainter();
    expect(painterFull.shouldRepaint(painterMid), isTrue);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: SlashedFishIcon(size: 14, color: Color(0xFF2196F3)),
          ),
        ),
      ),
    );
    expect(currentPainter().shouldRepaint(painterFull), isTrue);
  });

  testWidgets('clean comments mount with zero AnimatedSize and header stays anchored', (
    tester,
  ) async {
    final comment = _comment(rpid: 100, uname: '普通观众', message: '正常评论不该有尺寸动画');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          contentServiceProvider.overrideWith(
            (ref) async => FakeContentService(commentItems: [comment]),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 600,
              child: CommentPanel(aid: 99),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('正常评论不该有尺寸动画'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ListView),
        matching: find.byType(AnimatedSize),
      ),
      findsNothing,
    );
    expect(find.byKey(const Key('comment-input')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('CommentFadeOnce fades only on first reveal and renders statically on reuse', (
    tester,
  ) async {
    final revealed = <int>{};
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommentFadeOnce(
            rpid: 501,
            revealedRpids: revealed,
            child: const Text('首次出现'),
          ),
        ),
      ),
    );
    expect(
      find.descendant(
        of: find.byType(CommentFadeOnce),
        matching: find.byType(FadeTransition),
      ),
      findsOneWidget,
    );
    await tester.pumpAndSettle();
    expect(revealed.contains(501), isTrue);

    // Unmount and remount same rpid (simulating ListView scroll off/on screen).
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox())));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommentFadeOnce(
            rpid: 501,
            revealedRpids: revealed,
            child: const Text('再次出现'),
          ),
        ),
      ),
    );
    expect(
      find.descendant(
        of: find.byType(CommentFadeOnce),
        matching: find.byType(FadeTransition),
      ),
      findsNothing,
    );
    expect(find.text('再次出现'), findsOneWidget);
  });

  testWidgets('fast scrolling CommentPanel does not replay fade transitions on revealed comments', (
    tester,
  ) async {
    final items = [
      for (var i = 1; i <= 20; i++)
        _comment(
          rpid: 1000 + i,
          mid: 10 + i,
          uname: '用户$i',
          message: '第 $i 条测试评论内容用于验证高速滚动与淡入一次逻辑',
        ),
    ];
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
              height: 460,
              child: CommentPanel(aid: 303),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('用户1'), findsOneWidget);

    // Rapidly scroll down past first screen, then fling back to top.
    await tester.drag(find.byType(ListView), const Offset(0, -1400));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, 1400));
    await tester.pump();

    expect(find.text('用户1'), findsOneWidget);
    final firstFade = find.ancestor(
      of: find.text('用户1'),
      matching: find.byType(CommentFadeOnce),
    );
    expect(
      find.descendant(
        of: firstFade,
        matching: find.byType(FadeTransition),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });
}
