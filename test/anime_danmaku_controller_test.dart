import 'package:bilipure/features/anime/danmaku/anime_danmaku_controller.dart';
import 'package:bilipure/models/app_settings.dart';
import 'package:bilipure/models/danmaku_comment.dart';
import 'package:bilipure/models/danmaku_filter.dart';
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

DanmakuComment _comment(String text, int seconds) => DanmakuComment(
  time: Duration(seconds: seconds),
  mode: DanmakuCommentMode.scroll,
  fontSize: 25,
  color: const Color(0xFFFFFFFF),
  text: text,
);

/// The screen rasterizes at most three new comments per frame, so tests must
/// let the ticker drain the pending queue before asserting.
Future<void> _drain(WidgetTester tester, [int frames = 3]) async {
  for (var frame = 0; frame < frames; frame++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<DanmakuController<DanmakuComment>> _pump(
  WidgetTester tester,
  AnimeDanmakuController anime,
) async {
  late DanmakuController<DanmakuComment> controller;
  await tester.pumpWidget(
    MaterialApp(
      home: SizedBox(
        width: 320,
        height: 180,
        child: DanmakuScreen<DanmakuComment>(
          option: anime.option,
          createdController: (value) {
            controller = value;
            anime.attach(value);
          },
        ),
      ),
    ),
  );
  await tester.pump();
  return controller;
}

void main() {
  testWidgets('launches each comment once as playback advances', (
    tester,
  ) async {
    final anime = AnimeDanmakuController();
    final screen = await _pump(tester, anime);
    anime.setPlaying(true);
    anime.setComments([
      _comment('一', 1),
      _comment('二', 2),
      _comment('三', 5),
    ], position: Duration.zero);

    anime.advance(const Duration(milliseconds: 2500));
    await _drain(tester);
    expect(screen.scrollDanmaku.length, 2);

    anime.advance(const Duration(milliseconds: 2600));
    await _drain(tester);
    expect(screen.scrollDanmaku.length, 2);

    anime.advance(const Duration(seconds: 5));
    await _drain(tester);
    expect(screen.scrollDanmaku.length, 3);

    anime.dispose();
  });

  testWidgets('blocked comments never reach the screen', (tester) async {
    final anime = AnimeDanmakuController()
      ..filter = DanmakuFilter(textRules: ['广告']);
    final screen = await _pump(tester, anime);
    anime.setPlaying(true);
    anime.setComments([
      _comment('正常弹幕', 1),
      _comment('这是广告', 2),
    ], position: Duration.zero);

    anime.advance(const Duration(seconds: 3));
    await _drain(tester);
    expect(screen.scrollDanmaku.length, 1);
    expect(screen.scrollDanmaku.single.content.text, '正常弹幕');

    anime.dispose();
  });

  testWidgets('a backward seek clears the screen and rebuilds the index', (
    tester,
  ) async {
    final anime = AnimeDanmakuController();
    final screen = await _pump(tester, anime);
    anime.setPlaying(true);
    anime.setComments([
      _comment('一', 1),
      _comment('二', 4),
      _comment('三', 7),
    ], position: Duration.zero);

    // Advance in small steps so this is normal playback, not a forward jump.
    anime.advance(const Duration(seconds: 1));
    await _drain(tester);
    anime.advance(const Duration(seconds: 4));
    await _drain(tester);
    anime.advance(const Duration(seconds: 7));
    await _drain(tester);
    expect(screen.scrollDanmaku.length, 3);

    // Jumping back more than 800 ms clears the screen, then only comments up
    // to the new position are re-launched.
    anime.advance(const Duration(seconds: 1));
    await _drain(tester, 1);
    expect(screen.scrollDanmaku.length, 1);
    expect(screen.scrollDanmaku.single.content.text, '一');

    anime.dispose();
  });

  testWidgets(
    'hiding clears the screen and showing does not replay old items',
    (tester) async {
      final anime = AnimeDanmakuController();
      final screen = await _pump(tester, anime);
      anime.setPlaying(true);
      anime.setComments([_comment('一', 1)], position: Duration.zero);
      anime.advance(const Duration(seconds: 2));
      await _drain(tester);
      expect(screen.scrollDanmaku.length, 1);

      anime.setVisible(false);
      expect(screen.scrollDanmaku, isEmpty);

      anime.setVisible(true);
      expect(screen.scrollDanmaku, isEmpty);
      anime.advance(const Duration(milliseconds: 2100));
      await _drain(tester);
      expect(screen.scrollDanmaku, isEmpty);

      anime.dispose();
    },
  );

  testWidgets(
    'changing filter or merge mode keeps index aligned with positive offset',
    (tester) async {
      final anime = AnimeDanmakuController();
      final screen = await _pump(tester, anime);
      anime.setPlaying(true);
      anime.setOffset(const Duration(seconds: 3));
      anime.setComments([
        _comment('早', 1),
        _comment('中', 5),
        _comment('晚', 9),
      ], position: const Duration(seconds: 3));

      // Effective position is 3s + 3s = 6s, so '早'(1s) and '中'(5s) are past
      // while '晚'(9s) is still ahead. Updating filter rules rebuilds entries
      // and must NOT rewind using `_lastPosition - offset` (= 0s).
      anime.filter = DanmakuFilter(textRules: ['屏蔽词']);
      anime.applySettings(
        AppSettings(filterTextRules: const ['屏蔽词']),
      );
      anime.advance(const Duration(milliseconds: 3200));
      await _drain(tester);
      expect(screen.scrollDanmaku, isEmpty);

      anime.advance(const Duration(milliseconds: 6100));
      await _drain(tester);
      expect(screen.scrollDanmaku.length, 1);
      expect(screen.scrollDanmaku.single.content.text, '晚');

      anime.dispose();
    },
  );
}
