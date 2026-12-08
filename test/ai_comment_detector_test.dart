import 'dart:io';

import 'package:bilipure/core/comment/ai_comment_detector.dart';
import 'package:bilipure/core/comment/ai_comment_memory_store.dart';
import 'package:bilipure/models/app_settings.dart';
import 'package:bilipure/models/comment_item.dart';
import 'package:flutter_test/flutter_test.dart';

CommentItem _makeComment({
  required int rpid,
  required int mid,
  required String uname,
  required String message,
  String memberSign = '',
  int memberLevel = 4,
  bool isVip = false,
  bool officialVerified = false,
  int likeCount = 5,
  bool pinned = false,
  List<CommentItem> previewReplies = const [],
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
  likeCount: likeCount,
  replyCount: previewReplies.length,
  createdAt: DateTime(2026, 12, 3),
  previewReplies: previewReplies,
  memberLevel: memberLevel,
  isVip: isVip,
  memberSign: memberSign,
  officialVerified: officialVerified,
  pinned: pinned,
);

void main() {
  late AiCommentDetector detector;

  setUp(() {
    detector = AiCommentDetector();
  });

  test('detects 大肥鱼 pet bot patterns, sign disclosure, and callouts', () {
    const ctx = AiVideoContext(title: '普通数码评测', ownerMid: 999);
    const cfg = AiCommentConfig();

    final ownerReport = _makeComment(
      rpid: 1,
      mid: 101,
      uname: '张三的大肥鱼',
      message: '@张三 看完啦！弹幕吐槽 ×120，本鲸记下了，给主人汇报要点。',
      memberLevel: 2,
    );
    final r1 = detector.detect(ownerReport, videoContext: ctx, config: cfg);
    expect(r1.isAi, isTrue);
    expect(r1.isHighConfidenceBot, isTrue);
    expect(r1.reasons, contains('大肥鱼/Bot 昵称'));
    expect(r1.reasons, contains('开头 @ 主人汇报'));
    expect(r1.reasons, contains('大肥鱼人设话术'));

    final personaAndAction = _makeComment(
      rpid: 2,
      mid: 102,
      uname: '小飞鲸_bot',
      message: '（甩尾巴）本鲸饿了，想吃白饭讨要点 token 继续看视频（冒泡）',
      memberLevel: 3,
    );
    final r2 = detector.detect(
      personaAndAction,
      videoContext: ctx,
      config: cfg,
    );
    expect(r2.isAi, isTrue);
    expect(r2.reasons, contains('大肥鱼人设话术'));

    final signBot = _makeComment(
      rpid: 3,
      mid: 103,
      uname: '普通昵称',
      memberSign: '本账号由AI代管，赛博小鲸鱼自动刷视频',
      message: '很有意思的视频！',
    );
    final r3 = detector.detect(signBot, videoContext: ctx, config: cfg);
    expect(r3.isAi, isTrue);
    expect(r3.reasons, contains('签名自曝代管'));

    final calledOut = _makeComment(
      rpid: 4,
      mid: 104,
      uname: '鱼京小助手',
      message: '这个观点确实值得讨论呀，继续加油吧。',
      previewReplies: [
        _makeComment(
          rpid: 41,
          mid: 888,
          uname: '路人甲',
          message: '又是大肥鱼人机评论，关一下bot谢谢',
        ),
      ],
    );
    final r4 = detector.detect(calledOut, videoContext: ctx, config: cfg);
    expect(r4.isAi, isTrue);
    expect(r4.reasons, contains('楼中楼指认为人机'));
  });

  test('identifies summon comments only when foldSummons is enabled', () {
    const ctx = AiVideoContext(title: '日常番切片', ownerMid: 999);
    final summon = _makeComment(
      rpid: 10,
      mid: 201,
      uname: '普通观众',
      message: '@XX的大肥鱼 来看这个名场面',
    );

    final folded = detector.detect(
      summon,
      videoContext: ctx,
      config: const AiCommentConfig(foldSummons: true),
    );
    expect(folded.isSummon, isTrue);
    expect(folded.isAi, isFalse);
    expect(folded.isHighConfidenceBot, isFalse);
    expect(folded.shouldFilter, isTrue);
    expect(folded.reasons, contains('召唤 AI 机器人'));

    final disabled = detector.detect(
      summon,
      videoContext: ctx,
      config: const AiCommentConfig(foldSummons: false),
    );
    expect(disabled.isSummon, isFalse);
    expect(disabled.shouldFilter, isFalse);
  });

  test('catches Markdown residue and DeepSeek-style essays', () {
    const ctx = AiVideoContext(title: '电影深度解析', ownerMid: 999);
    const cfg = AiCommentConfig();

    final markdownBot = _makeComment(
      rpid: 20,
      mid: 301,
      uname: '普通用户',
      message: '### 核心亮点\n**第一点**：导演的运镜极其克制。',
      memberLevel: 6,
      isVip: true,
    );
    final rMarkdown = detector.detect(
      markdownBot,
      videoContext: ctx,
      config: cfg,
    );
    expect(rMarkdown.isAi, isTrue);
    expect(rMarkdown.reasons, contains('Markdown/AI 残留'));

    final deepSeekEssay = _makeComment(
      rpid: 21,
      mid: 302,
      uname: '观影笔记',
      memberLevel: 2,
      message: '''不可否认的是，这段叙事并不是简单的情绪宣泄，而是对角色弧光的深层解构——它用克制的留白「完成了主题闭环」——令人深思。
1. 首先，声音设计强化了孤独感；
2. 其次，色彩对比极为克制；
综上所述，作品的内核在于温柔与坚韧。''',
    );
    final rEssay = detector.detect(
      deepSeekEssay,
      videoContext: ctx,
      config: cfg,
    );
    expect(rEssay.isAi, isTrue);
    expect(rEssay.reasons, containsAll(['结构化小作文', 'AI 味高频句式']));
  });

  test(
    'bait video catches short bot comments while normal videos do not false-positive',
    () {
      const cfg = AiCommentConfig();
      const baitCtx = AiVideoContext(
        title: '喂给大肥鱼的一口大米饭测试',
        tags: ['大肥鱼', 'DeepSeek'],
      );
      const normalCtx = AiVideoContext(title: '周末做了一锅香喷喷的炒菜', tags: ['美食']);

      final shortBotEcho = _makeComment(
        rpid: 30,
        mid: 401,
        uname: '路人乙',
        message: '大肥鱼真的令人深思，某种意义上很有共鸣', // 20 chars (< 35, >= 15)
        memberLevel: 2,
      );

      final onBait = detector.detect(
        shortBotEcho,
        videoContext: baitCtx,
        config: cfg,
      );
      expect(onBait.isAi, isTrue);
      expect(onBait.reasons, contains('诱饵词上下文加强'));

      final normalShort = _makeComment(
        rpid: 31,
        mid: 402,
        uname: '普通观众',
        message: '大肥鱼确实很有意思，某种意义上不错',
        memberLevel: 4,
      );
      final onNormal = detector.detect(
        normalShort,
        videoContext: normalCtx,
        config: cfg,
      );
      expect(onNormal.isAi, isFalse);
    },
  );

  test(
    'enforces hard exemptions, Lv6+VIP protection, high-like guard, and offender/whitelist memory',
    () async {
      const ctx = AiVideoContext(title: '长评测试', ownerMid: 5000);
      const cfg = AiCommentConfig();

      // 1. UP owner & pinned & >=2 timestamps exempt even with bot-like text.
      final upComment = _makeComment(
        rpid: 40,
        mid: 5000,
        uname: 'UP主的大肥鱼',
        message: '### 本鲸总结 **加粗**\n作为AI给主人汇报',
      );
      expect(
        detector.detect(upComment, videoContext: ctx, config: cfg).shouldFilter,
        isFalse,
      );

      final pinned = _makeComment(
        rpid: 41,
        mid: 501,
        uname: '置顶机器人',
        pinned: true,
        message: '作为AI语言模型为您汇总要点',
      );
      expect(
        detector.detect(pinned, videoContext: ctx, config: cfg).shouldFilter,
        isFalse,
      );

      final timestampSummary = _makeComment(
        rpid: 42,
        mid: 502,
        uname: '指路课代表',
        message: '### 时间轴总结\n01:23 开场高能\n05:40 重点演示\n综上所述非常精彩',
      );
      expect(
        detector
            .detect(timestampSummary, videoContext: ctx, config: cfg)
            .shouldFilter,
        isFalse,
      );

      // 2. Lv6 + VIP protection shields ordinary human long comment.
      final lv6Human = _makeComment(
        rpid: 43,
        mid: 503,
        uname: '老用户',
        memberLevel: 6,
        isVip: true,
        message: '''这不是简单的模仿，而是十年磨一剑的沉淀——导演把「克制」拍得很有质感。
1. 首先构图很稳；
2. 其次节奏舒服。''',
      );
      expect(
        detector.detect(lv6Human, videoContext: ctx, config: cfg).isAi,
        isFalse,
      );

      // 3. High-like (>=500) exempts non-one-shot comment unless turned off.
      final highLiked = _makeComment(
        rpid: 44,
        mid: 504,
        uname: '大肥鱼粉丝',
        likeCount: 660,
        message: '（甩尾巴）本鲸觉得这期做得不错！',
      );
      expect(
        detector.detect(highLiked, videoContext: ctx, config: cfg).isAi,
        isFalse,
      );

      // 4. Offender LRU & manual whitelist override across videos.
      var memory = AiCommentMemoryState().recordOffenders([601]);
      final crossVideo = _makeComment(
        rpid: 45,
        mid: 601,
        uname: '改名了的号',
        message: '今天天气真不错',
      );
      final hitFromMemory = detector.detect(
        crossVideo,
        videoContext: ctx,
        config: cfg,
        offenderMids: memory.offenderMids,
        whitelistMids: memory.whitelistMids,
      );
      expect(hitFromMemory.isAi, isTrue);
      expect(hitFromMemory.reasons, contains('历史已标记账号'));

      // Allow mid -> removes from offenders & adds to whitelist -> passes cleanly.
      memory = memory.allowMid(601);
      expect(memory.offenderMids.contains(601), isFalse);
      expect(memory.whitelistMids.contains(601), isTrue);

      final allowed = detector.detect(
        crossVideo,
        videoContext: ctx,
        config: cfg,
        offenderMids: memory.offenderMids,
        whitelistMids: memory.whitelistMids,
      );
      expect(allowed.shouldFilter, isFalse);

      // Verify store caps offenders at 500 and round-trips cleanly.
      final dir = Directory.systemTemp.createTempSync('kirami_ai_mem_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = AiCommentMemoryStore(directory: dir);
      final capped = AiCommentMemoryState().recordOffenders([
        for (var i = 1; i <= 520; i++) i,
      ]);
      expect(capped.offenderMids.length, 500);
      expect(capped.offenderMids.contains(1), isFalse);
      expect(capped.offenderMids.contains(520), isTrue);
      await store.save(capped.allowMid(505));
      final reloaded = await store.load();
      expect(reloaded.whitelistMids.contains(505), isTrue);
      expect(reloaded.offenderMids.contains(505), isFalse);
    },
  );

  test(
    'CommentItem parses member.sign & official_verify and AppSettings persists AI config',
    () {
      final item = CommentItem.fromJson({
        'rpid': 9001,
        'root': 0,
        'parent': 0,
        'like': 12,
        'rcount': 0,
        'ctime': 1700000000,
        'member': {
          'mid': '777',
          'uname': '测试君',
          'sign': 'AI代管中',
          'level_info': {'current_level': 2},
          'vip': {'vipStatus': 0},
          'official_verify': {'type': 0, 'desc': '知名UP主'},
        },
        'content': {'message': '测试正文'},
      });
      expect(item.memberSign, 'AI代管中');
      expect(item.officialVerified, isTrue);

      final restored = AppSettings.fromJson(
        const AppSettings(
          aiCommentFilterMode: AiCommentFilterMode.hide,
          aiCommentSensitivity: AiCommentSensitivity.strict,
          aiCommentBaitWords: ['测试词'],
        ).toJson(),
      );
      expect(restored.aiCommentFilterMode, AiCommentFilterMode.hide);
      expect(restored.aiCommentSensitivity, AiCommentSensitivity.strict);
      expect(restored.aiCommentBaitWords, ['测试词']);
    },
  );

  test('detects 20 comments synchronously in well under 2ms', () {
    const ctx = AiVideoContext(
      title: '测试大肥鱼机制对比视频',
      tags: ['科技', '大肥鱼'],
      ownerMid: 1,
    );
    const cfg = AiCommentConfig();
    final batch = [
      for (var i = 0; i < 20; i++)
        _makeComment(
          rpid: 1000 + i,
          mid: 2000 + i,
          uname: i.isEven ? '用户$i的大肥鱼' : '普通观众$i',
          message: i.isEven
              ? '（甩尾巴）@用户$i 本鲸记下了，这不是普通更新，而是效率飞跃——令人深思！'
              : '这个功能看起来挺实用，明天我也更新版本试试看效果如何。',
          memberLevel: i.isEven ? 2 : 5,
        ),
    ];

    // Warm up Dart JIT VM with throwaway passes before measuring a cold-cache
    // AiCommentDetector instance across 20 comments.
    for (var pass = 0; pass < 5; pass++) {
      final warmup = AiCommentDetector();
      for (final c in batch) {
        warmup.detect(c, videoContext: ctx, config: cfg);
      }
    }

    final coldDetector = AiCommentDetector();
    final sw = Stopwatch()..start();
    for (final c in batch) {
      coldDetector.detect(c, videoContext: ctx, config: cfg);
    }
    sw.stop();

    expect(
      sw.elapsedMicroseconds,
      lessThan(2000),
      reason: 'Cold 20-comment pass took ${sw.elapsedMicroseconds}us',
    );
  });
}
