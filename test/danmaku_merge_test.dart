import 'dart:io';

import 'package:bilipure/core/network/cookie_service.dart';
import 'package:bilipure/core/network/dio_client.dart';
import 'package:bilipure/core/player/bili_playback_service.dart';
import 'package:bilipure/core/player/danmaku_merger.dart';
import 'package:bilipure/core/player/player_session.dart';
import 'package:bilipure/core/storage/settings_store.dart';
import 'package:bilipure/features/anime/danmaku/anime_danmaku_controller.dart';
import 'package:bilipure/models/app_settings.dart';
import 'package:bilipure/models/danmaku_comment.dart';
import 'package:bilipure/models/danmaku_filter.dart';
import 'package:bilipure/models/video_detail.dart';
import 'package:bilipure/providers/app_settings_provider.dart';
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:canvas_danmaku/utils/utils.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

DanmakuComment _comment(
  String text,
  int seconds, {
  int millis = 0,
  String dmid = '',
  String uidHash = '',
  DanmakuCommentMode mode = DanmakuCommentMode.scroll,
}) => DanmakuComment(
  time: Duration(seconds: seconds, milliseconds: millis),
  mode: mode,
  fontSize: 25,
  color: const Color(0xFFFFFFFF),
  text: text,
  uidHash: uidHash,
  dmid: dmid,
);

VideoDetail _videoDetail() => VideoDetail(
  aid: 1,
  bvid: 'BV1GJ411x7h7',
  title: '弹幕合并测试视频',
  tid: 21,
  cid: 100,
  duration: const Duration(minutes: 2),
  pic: '',
  ownerName: 'UP 主',
  ownerFace: '',
  description: '简介',
  viewCount: 100,
  danmakuCount: 5,
  pages: const [
    VideoPageEntry(
      cid: 100,
      page: 1,
      part: 'P1',
      duration: Duration(seconds: 60),
    ),
  ],
);

class _FakePlaybackService extends BiliPlaybackService {
  _FakePlaybackService(
    super.client,
    this.commentsToLoad, {
    this.likeStats = const {},
  });

  List<DanmakuComment> commentsToLoad;
  Map<String, DanmakuLikeInfo> likeStats;

  @override
  Future<List<DanmakuComment>> fetchDanmaku(
    int cid, {
    int aid = 0,
    String bvid = '',
    Duration duration = Duration.zero,
    CancelToken? cancelToken,
  }) async => commentsToLoad;

  @override
  Future<Map<String, DanmakuLikeInfo>> fetchLikeStats({
    required int cid,
    required Iterable<String> dmids,
  }) async => {
    for (final dmid in dmids) dmid: ?likeStats[dmid],
  };
}

Future<void> _drain(WidgetTester tester, [int frames = 6]) async {
  for (var frame = 0; frame < frames; frame++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  group('DanmakuMerger', () {
    test('collapses repeated danmaku within 10s window and preserves order', () {
      final comments = [
        _comment('前方高能', 1, dmid: 'd1'),
        _comment('前置吐槽', 2, dmid: 'd2'),
        _comment('前方高能', 3, dmid: 'd3'),
        _comment('前方高能', 5, dmid: 'd4'),
        _comment('前方高能', 7, dmid: 'd5'),
        _comment('前方高能', 11, dmid: 'd6'),
      ];

      final merged = DanmakuMerger.merge(comments);
      expect(merged.length, 2);
      expect(merged[0].comment.dmid, 'd1');
      expect(merged[0].comment.text, '前方高能');
      expect(merged[0].repeatCount, 5);
      expect(merged[1].comment.dmid, 'd2');
      expect(merged[1].repeatCount, 1);
    });

    test(
      'normalizes spaces and ASCII casing while keeping CJK distinct',
      () {
        final comments = [
          _comment('  Gg  wp ', 1, dmid: 'd1'),
          _comment('gg wp', 3, dmid: 'd2'),
          _comment('GG   WP', 6, dmid: 'd3'),
          _comment('前面高能', 7, dmid: 'd4'),
          _comment('前方高能', 8, dmid: 'd5'),
        ];

        final merged = DanmakuMerger.merge(comments);
        expect(merged.length, 3);
        expect(merged[0].comment.text, '  Gg  wp ');
        expect(merged[0].repeatCount, 3);
        expect(merged[1].comment.text, '前面高能');
        expect(merged[2].comment.text, '前方高能');
      },
    );

    test('splits identical text once elapsed time exceeds 10s window', () {
      final comments = [
        _comment('666', 2, dmid: 'd1'),
        _comment('666', 12, dmid: 'd2'),
        _comment('666', 12, millis: 1, dmid: 'd3'),
        _comment('666', 15, dmid: 'd4'),
      ];

      final merged = DanmakuMerger.merge(comments);
      expect(merged.length, 2);
      expect(merged[0].comment.dmid, 'd1');
      expect(merged[0].repeatCount, 2);
      expect(merged[1].comment.dmid, 'd3');
      expect(merged[1].repeatCount, 2);
    });

    test('excludes blocked comments from counts and keeps local sends standalone', () {
      final filter = DanmakuFilter(
        textRules: const ['剧透'],
        userRules: const ['bad-user'],
      );
      final comments = [
        _comment('名场面', 1, dmid: 'd1', uidHash: 'ok-1'),
        _comment('名场面', 2, dmid: 'd2', uidHash: 'bad-user'),
        _comment('剧透警告', 3, dmid: 'd3', uidHash: 'ok-2'),
        _comment('名场面', 4, dmid: 'local-99', uidHash: 'me'),
        _comment('名场面', 5, dmid: 'd4', uidHash: 'ok-3'),
      ];

      final merged = DanmakuMerger.merge(comments, filter: filter);
      expect(merged.length, 2);
      expect(merged[0].comment.dmid, 'd1');
      expect(merged[0].repeatCount, 2);
      expect(merged[1].comment.dmid, 'local-99');
      expect(merged[1].repeatCount, 1);
    });

    test('enabled=false emits unblocked comments unmerged', () {
      final filter = DanmakuFilter(textRules: const ['屏蔽']);
      final comments = [
        _comment('哈哈', 1, dmid: 'd1'),
        _comment('屏蔽词', 2, dmid: 'd2'),
        _comment('哈哈', 3, dmid: 'd3'),
      ];

      final merged = DanmakuMerger.merge(
        comments,
        filter: filter,
        enabled: false,
      );
      expect(merged.length, 2);
      expect(merged.every((entry) => entry.repeatCount == 1), isTrue);
    });

    test('normalizeKey matches RegExp whitespace collapse across Unicode/ASCII edge cases', () {
      expect(DanmakuMerger.normalizeKey('  Hello   WORLD \t\n'), 'hello world');
      expect(DanmakuMerger.normalizeKey('　全角\u00A0空白　'), '全角 空白');
      expect(DanmakuMerger.normalizeKey('前方高能'), '前方高能');
      expect(DanmakuMerger.normalizeKey('   \t\r\n  '), '');
      expect(DanmakuMerger.normalizeKey('Café  LATTE'), 'café latte');
    });
  });

  group('canvas_danmaku suffix rendering', () {
    testWidgets('appends " ×count" when count > 1 and omits suffix when <= 1', (
      tester,
    ) async {
      const option = DanmakuOption();
      final single = DanmakuContentItem('正文');
      final countOne = DanmakuContentItem('正文', count: 1);
      final mergedFive = DanmakuContentItem('正文', count: 5);

      final singlePara = DmUtils.generateParagraph(
        content: single,
        fontSize: option.fontSize,
        fontWeight: option.fontWeight,
        fontFamily: option.fontFamily,
        fontFamilyFallback: option.fontFamilyFallback,
      );
      final onePara = DmUtils.generateParagraph(
        content: countOne,
        fontSize: option.fontSize,
        fontWeight: option.fontWeight,
        fontFamily: option.fontFamily,
        fontFamilyFallback: option.fontFamilyFallback,
      );
      final fivePara = DmUtils.generateParagraph(
        content: mergedFive,
        fontSize: option.fontSize,
        fontWeight: option.fontWeight,
        fontFamily: option.fontFamily,
        fontFamilyFallback: option.fontFamilyFallback,
      );

      expect(onePara.maxIntrinsicWidth, closeTo(singlePara.maxIntrinsicWidth, 0.01));
      expect(fivePara.maxIntrinsicWidth, greaterThan(singlePara.maxIntrinsicWidth));

      final image = DmUtils.recordDanmakuImage(
        contentParagraph: fivePara,
        content: mergedFive,
        fontSize: option.fontSize,
        fontWeight: option.fontWeight,
        strokeWidth: option.strokeWidth,
        devicePixelRatio: 1.5,
        fontFamily: option.fontFamily,
        fontFamilyFallback: option.fontFamilyFallback,
        strokeColor: option.strokeColor,
        strokeJoin: StrokeJoin.round,
        strokeCap: StrokeCap.round,
      );
      expect(image.width, greaterThan(0));
      expect(image.height, greaterThan(0));
      image.dispose();
    });
  });

  group('Dual-player danmaku integration', () {
    testWidgets(
      'AnimeDanmakuController preserves unmerged count and updates cleanly when toggling merge',
      (tester) async {
        final anime = AnimeDanmakuController();
        late DanmakuController<DanmakuComment> screen;
        await tester.pumpWidget(
          MaterialApp(
            home: SizedBox(
              width: 320,
              height: 180,
              child: DanmakuScreen<DanmakuComment>(
                option: anime.option,
                createdController: (value) {
                  screen = value;
                  anime.attach(value);
                },
              ),
            ),
          ),
        );
        await tester.pump();
        anime.setPlaying(true);
        anime.setComments([
          _comment('名场面', 1, dmid: 'd1', uidHash: 'u1'),
          _comment('名场面', 2, dmid: 'd2', uidHash: 'u2'),
          _comment('名场面', 3, dmid: 'd3', uidHash: 'bad-u'),
          _comment('名场面', 4, dmid: 'd4', uidHash: 'u3'),
          _comment('不同弹幕', 5, dmid: 'd5', uidHash: 'u4'),
        ], position: Duration.zero);

        expect(anime.count, 5);
        for (var ms = 1000; ms <= 6000; ms += 1000) {
          anime.advance(Duration(milliseconds: ms));
          await _drain(tester);
        }

        expect(screen.scrollDanmaku.length, 2);
        final mergedItem = screen.scrollDanmaku.firstWhere(
          (item) => item.content.text == '名场面',
        );
        expect(mergedItem.content.count, 4);
        expect(mergedItem.content.extra?.text, '名场面');

        // Blocking one sender updates subsequent playback merge counts and removes in-flight items.
        screen.clear();
        anime.advance(Duration.zero);
        anime.applySettings(
          const AppSettings(
            filterUserRules: ['bad-u'],
            danmakuMergeDuplicates: true,
            danmakuPerformanceMode: true,
          ),
        );
        expect(anime.option.shadowBlurRadius, 0);
        for (var ms = 1000; ms <= 6000; ms += 1000) {
          anime.advance(Duration(milliseconds: ms));
          await _drain(tester);
        }
        final afterFilter = screen.scrollDanmaku.firstWhere(
          (item) => item.content.text == '名场面',
        );
        expect(afterFilter.content.count, 3);
        expect(anime.count, 5);

        // Disabling duplicate merge launches every unblocked comment separately.
        screen.clear();
        anime.advance(Duration.zero);
        anime.applySettings(
          const AppSettings(
            filterUserRules: ['bad-u'],
            danmakuMergeDuplicates: false,
          ),
        );
        for (var ms = 1000; ms <= 6000; ms += 1000) {
          anime.advance(Duration(milliseconds: ms));
          await _drain(tester);
        }
        expect(screen.scrollDanmaku.length, 4);
        expect(
          screen.scrollDanmaku.every((item) => item.content.count == null),
          isTrue,
        );
        expect(tester.takeException(), isNull);

        anime.dispose();
      },
    );

    testWidgets(
      'PlayerSession keeps danmakuCount & pool unmerged while toggling mergeDuplicateDanmaku',
      (tester) async {
        final client = BiliDioClient(cookies: CookieService(CookieJar()));
        final service = _FakePlaybackService(client, [
          _comment('前方高能', 1, dmid: 'p1'),
          _comment('前方高能', 2, dmid: 'p2'),
          _comment('前方高能', 4, dmid: 'p3'),
          _comment('前方高能', 6, dmid: 'p4'),
          _comment('前方高能', 8, dmid: 'p5'),
        ]);
        final session = PlayerSession(service: service)
          ..video = _videoDetail()
          ..currentCid = 100
          ..playing = true;
        addTearDown(() {
          session.dispose();
          client.close();
        });

        late DanmakuController<DanmakuComment> screen;
        await tester.pumpWidget(
          MaterialApp(
            home: SizedBox(
              width: 320,
              height: 180,
              child: DanmakuScreen<DanmakuComment>(
                option: session.danmakuOption,
                createdController: (value) {
                  screen = value;
                  session.attachDanmakuController(value);
                },
              ),
            ),
          ),
        );
        await tester.pump();
        await session.retryDanmaku();

        expect(session.danmakuCount, 5);
        expect(session.comments.length, 5);
        expect(session.visibleComments.length, 5);

        for (var ms = 1000; ms <= 9000; ms += 1000) {
          session.advanceDanmakuForTest(Duration(milliseconds: ms));
          await _drain(tester);
        }
        expect(screen.scrollDanmaku.length, 1);
        expect(screen.scrollDanmaku.single.content.text, '前方高能');
        expect(screen.scrollDanmaku.single.content.count, 5);
        expect(screen.scrollDanmaku.single.content.extra?.text, '前方高能');

        var callbackValue = true;
        session.onDanmakuMergeDuplicatesChanged = (v) => callbackValue = v;
        screen.clear();
        session.advanceDanmakuForTest(Duration.zero);
        session.setMergeDuplicateDanmaku(false);
        expect(callbackValue, isFalse);
        expect(session.danmakuCount, 5);

        for (var ms = 1000; ms <= 9000; ms += 1000) {
          session.advanceDanmakuForTest(Duration(milliseconds: ms));
          await _drain(tester);
        }
        expect(screen.scrollDanmaku.length, 5);
        expect(
          screen.scrollDanmaku.every((item) => item.content.count == null),
          isTrue,
        );
        expect(tester.takeException(), isNull);
      },
    );

    test('AppSettingsController persists setDanmakuMergeDuplicates', () async {
      final directory = await Directory.systemTemp.createTemp('bilipure-dm-');
      addTearDown(() => directory.delete(recursive: true));
      final store = SettingsStore(directory: directory);
      final container = ProviderContainer(
        overrides: [settingsStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);

      expect(container.read(appSettingsProvider).danmakuMergeDuplicates, isTrue);
      await container
          .read(appSettingsProvider.notifier)
          .setDanmakuMergeDuplicates(false);
      expect(
        container.read(appSettingsProvider).danmakuMergeDuplicates,
        isFalse,
      );

      final persisted = await store.load();
      expect(persisted.danmakuMergeDuplicates, isFalse);

      expect(container.read(appSettingsProvider).danmakuPerformanceMode, isFalse);
      await container
          .read(appSettingsProvider.notifier)
          .setDanmakuPerformanceMode(true);
      expect(container.read(appSettingsProvider).danmakuPerformanceMode, isTrue);
      final persistedPerf = await store.load();
      expect(persistedPerf.danmakuPerformanceMode, isTrue);
    });

    test('PlayerSession caches visibleComments & visibleDanmakuTimes and toggles performance mode', () async {
      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      final service = _FakePlaybackService(client, [
        _comment('高能', 1, dmid: 'd1'),
        _comment('屏蔽词', 2, dmid: 'd2'),
        _comment('测试', 3, dmid: 'd3'),
      ]);
      final session = PlayerSession(service: service)
        ..video = _videoDetail()
        ..currentCid = 100;
      addTearDown(() {
        session.dispose();
        client.close();
      });

      await session.retryDanmaku();
      final visibleA = session.visibleComments;
      final timesA = session.visibleDanmakuTimes;
      expect(identical(session.visibleComments, visibleA), isTrue);
      expect(identical(session.visibleDanmakuTimes, timesA), isTrue);

      var notifyCount = 0;
      session.addListener(() => notifyCount++);
      await session.ensureLikeStats(const []);
      expect(notifyCount, 0);

      session.updateFilter(DanmakuFilter(textRules: const ['屏蔽词']));
      final visibleB = session.visibleComments;
      final timesB = session.visibleDanmakuTimes;
      expect(identical(visibleA, visibleB), isFalse);
      expect(identical(timesA, timesB), isFalse);
      expect(visibleB.length, 2);

      var perfCallback = false;
      session.onDanmakuPerformanceModeChanged = (v) => perfCallback = v;
      expect(session.danmakuPerformanceMode, isFalse);
      expect(
        session.danmakuOption.shadowBlurRadius,
        PlayerSession.defaultDanmakuShadowBlurRadius,
      );
      session.setDanmakuPerformanceMode(true);
      expect(perfCallback, isTrue);
      expect(session.danmakuPerformanceMode, isTrue);
      expect(session.danmakuOption.shadowBlurRadius, 0);

      session.setDanmakuPerformanceMode(false);
      expect(perfCallback, isFalse);
      expect(
        session.danmakuOption.shadowBlurRadius,
        PlayerSession.defaultDanmakuShadowBlurRadius,
      );
    });

    testWidgets('PlayerSession uses isolate async merge for large >=4000 pools cleanly', (
      tester,
    ) async {
      final comments = List<DanmakuComment>.generate(
        4200,
        (i) => _comment('大池重复${i % 420}', 1 + (i % 5), dmid: 'm$i'),
      )..sort((a, b) => a.time.compareTo(b.time));
      final client = BiliDioClient(cookies: CookieService(CookieJar()));
      final service = _FakePlaybackService(client, comments);
      final session = PlayerSession(service: service)
        ..video = _videoDetail()
        ..currentCid = 100
        ..playing = true;
      addTearDown(() {
        session.dispose();
        client.close();
      });

      late DanmakuController<DanmakuComment> screen;
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 320,
            height: 180,
            child: DanmakuScreen<DanmakuComment>(
              option: session.danmakuOption,
              createdController: (value) {
                screen = value;
                session.attachDanmakuController(value);
              },
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.runAsync(() => session.retryDanmaku());

      expect(session.danmakuCount, 4200);
      session.advanceDanmakuForTest(const Duration(seconds: 2));
      await _drain(tester);
      expect(screen.scrollDanmaku, isNotEmpty);
      expect(screen.scrollDanmaku.first.content.count, 10);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'highLikeRepaintListenable ticks synchronously on VSync without notifying session',
      (tester) async {
        final comments = [_comment('高赞弹幕', 1, dmid: 'hot1')];
        final client = BiliDioClient(cookies: CookieService(CookieJar()));
        final service = _FakePlaybackService(
          client,
          comments,
          likeStats: const {'hot1': DanmakuLikeInfo(likes: 256, liked: false)},
        );
        final session = PlayerSession(service: service)
          ..video = _videoDetail()
          ..currentCid = 100
          ..playing = true;
        addTearDown(() {
          session.dispose();
          client.close();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: SizedBox(
              width: 640,
              height: 360,
              child: DanmakuScreen<DanmakuComment>(
                option: session.danmakuOption,
                createdController: session.attachDanmakuController,
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.runAsync(() async {
          await session.retryDanmaku();
          await session.ensureLikeStats(session.comments);
        });

        session.advanceDanmakuForTest(const Duration(seconds: 2));
        await _drain(tester, 3);
        expect(session.highLikeDanmaku, isNotEmpty);
        expect(
          session.highLikeDanmaku.any(
            (item) =>
                item.content.text == '高赞弹幕' && item.content.hasHighLikeBadge,
          ),
          isTrue,
        );

        var sessionNotifies = 0;
        var badgeRepaints = 0;
        session.addListener(() => sessionNotifies++);
        session.highLikeRepaintListenable.addListener(() => badgeRepaints++);

        for (var frame = 0; frame < 4; frame++) {
          await tester.pump(const Duration(microseconds: 6944));
        }
        expect(badgeRepaints, 4);
        expect(sessionNotifies, 0);
        expect(tester.takeException(), isNull);
      },
    );

    test('inline high-like badge shares the text center and total width', () {
      const fontSize = 25.0;
      const strokeWidth = 2.0;
      final content = DanmakuContentItem<DanmakuComment>(
        '高赞弹幕',
        likeCount: 102,
      );
      final paragraph = DmUtils.generateParagraph(
        content: content,
        fontSize: fontSize,
        fontWeight: 5,
      );
      addTearDown(paragraph.dispose);
      final layout = DmUtils.measureDanmakuLayout(
        contentParagraph: paragraph,
        content: content,
        fontSize: fontSize,
        strokeWidth: strokeWidth,
      );
      final badge = layout.badge!;
      final textTop = strokeWidth / 2;
      expect(badge.height, closeTo(layout.textHeight * 0.78, 0.01));
      expect(badge.height, lessThanOrEqualTo(layout.textHeight));
      expect(
        badge.top + badge.height / 2,
        closeTo(textTop + layout.textHeight / 2, 0.01),
      );
      expect(badge.left, closeTo(textTop + layout.textWidth + 6.0, 0.01));

      final plainContent = DanmakuContentItem<DanmakuComment>('高赞弹幕');
      final plainParagraph = DmUtils.generateParagraph(
        content: plainContent,
        fontSize: fontSize,
        fontWeight: 5,
      );
      addTearDown(plainParagraph.dispose);
      final plainLayout = DmUtils.measureDanmakuLayout(
        contentParagraph: plainParagraph,
        content: plainContent,
        fontSize: fontSize,
        strokeWidth: strokeWidth,
      );
      expect(plainLayout.badge, isNull);
      expect(
        layout.width,
        closeTo(plainLayout.width + 6.0 + badge.width, 0.01),
      );
      expect(layout.height, closeTo(plainLayout.height, 0.01));

      final image = DmUtils.recordDanmakuImage(
        contentParagraph: paragraph,
        content: content,
        fontSize: fontSize,
        fontWeight: 5,
        strokeWidth: strokeWidth,
        devicePixelRatio: 1,
      );
      addTearDown(image.dispose);
      expect(image.width, layout.width.ceil());
      expect(image.height, layout.height.ceil());
    });
  });
}
