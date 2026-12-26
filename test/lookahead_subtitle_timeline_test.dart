import 'package:bilipure/core/asr/asr_protocol.dart';
import 'package:bilipure/core/asr/lookahead_subtitle_timeline.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('LookaheadSubtitleTimeline', () {
    test('inserts cues in order, deduplicates seq/epoch, and looks up via binary search', () {
      final timeline = LookaheadSubtitleTimeline()..resetForEpoch(2);

      // Stale epoch ignored
      expect(
        timeline.addCue(
          const AsrCueEvent(
            epoch: 1,
            seq: 1,
            sentenceId: 1,
            startMs: 0,
            endMs: 2000,
            text: 'stale',
            lang: 'en',
          ),
        ),
        isNull,
      );

      final c1 = timeline.addCue(
        const AsrCueEvent(
          epoch: 2,
          seq: 1,
          sentenceId: 1,
          startMs: 1000,
          endMs: 4000,
          text: 'Hello world',
          lang: 'en',
        ),
      );
      final c2 = timeline.addCue(
        const AsrCueEvent(
          epoch: 2,
          seq: 2,
          sentenceId: 2,
          startMs: 5000,
          endMs: 8000,
          text: 'Second line',
          lang: 'en',
        ),
      );
      expect(c1, isNotNull);
      expect(c2, isNotNull);

      // Duplicate seq ignored
      expect(
        timeline.addCue(
          const AsrCueEvent(
            epoch: 2,
            seq: 2,
            sentenceId: 3,
            startMs: 9000,
            endMs: 11000,
            text: 'dup',
            lang: 'en',
          ),
        ),
        isNull,
      );

      expect(timeline.activeCueAt(500), isNull);
      expect(timeline.activeCueAt(1000)?.text, 'Hello world');
      expect(timeline.activeCueAt(3999)?.text, 'Hello world');
      expect(timeline.activeCueAt(4000), isNull);
      expect(timeline.activeCueAt(4500), isNull);
      expect(timeline.activeCueAt(5000)?.text, 'Second line');
      expect(timeline.activeCueAt(8000), isNull);
    });

    test('schedules pre-translation only within 15s window and skips already-Chinese cues', () {
      final timeline = LookaheadSubtitleTimeline()..resetForEpoch(1);
      timeline.addCue(
        const AsrCueEvent(
          epoch: 1,
          seq: 1,
          sentenceId: 1,
          startMs: 0,
          endMs: 2000,
          text: '今天天气真不错',
          lang: 'zh',
        ),
      );
      timeline.addCue(
        const AsrCueEvent(
          epoch: 1,
          seq: 2,
          sentenceId: 2,
          startMs: 2500,
          endMs: 5000,
          text: 'Good morning everyone',
          lang: 'en',
        ),
      );
      timeline.addCue(
        const AsrCueEvent(
          epoch: 1,
          seq: 3,
          sentenceId: 3,
          startMs: 22000,
          endMs: 25000,
          text: 'Too far ahead right now',
          lang: 'en',
        ),
      );

      final first = timeline.nextCueToTranslate(
        positionMs: 1000,
        translateAheadMs: 15000,
        resolveSourceLang: (c) => c.lang,
      );
      expect(first?.seq, 2);
      first!.translationAttempted = true;
      first.translatedText = '大家早上好';

      // Cue 3 is at 22s (> 1s + 15s = 16s), so nothing scheduled yet.
      expect(
        timeline.nextCueToTranslate(
          positionMs: 1000,
          translateAheadMs: 15000,
          resolveSourceLang: (c) => c.lang,
        ),
        isNull,
      );

      // Once playback reaches 8s (limit 23s), cue 3 becomes eligible and carries recent pair context.
      final second = timeline.nextCueToTranslate(
        positionMs: 8000,
        translateAheadMs: 15000,
        resolveSourceLang: (c) => c.lang,
      );
      expect(second?.seq, 3);
      final pairs = timeline.recentPairsBefore(second!.startMs);
      expect(pairs, hasLength(1));
      expect(pairs.single.source, 'Good morning everyone');
      expect(pairs.single.target, '大家早上好');

      // Clearing translations allows re-translation after language change.
      timeline.clearTranslations();
      expect(first.translatedText, isNull);
      expect(first.translationAttempted, isFalse);
    });

    test('prunes old and far-ahead cues and tracks horizon buffer', () {
      final timeline = LookaheadSubtitleTimeline(
        keepBehindMs: 10000,
        keepAheadMs: 30000,
      )..resetForEpoch(3);
      timeline.addCue(
        const AsrCueEvent(
          epoch: 3,
          seq: 1,
          sentenceId: 1,
          startMs: 0,
          endMs: 2000,
          text: 'old',
          lang: 'en',
        ),
      );
      timeline.addCue(
        const AsrCueEvent(
          epoch: 3,
          seq: 2,
          sentenceId: 2,
          startMs: 15000,
          endMs: 18000,
          text: 'current',
          lang: 'en',
        ),
      );
      timeline.addCue(
        const AsrCueEvent(
          epoch: 3,
          seq: 3,
          sentenceId: 3,
          startMs: 60000,
          endMs: 63000,
          text: 'far',
          lang: 'en',
        ),
      );
      timeline.pruneAround(16000);
      expect(timeline.cues.map((c) => c.text), ['current']);

      timeline.resetForEpoch(4);
      expect(timeline.length, 0);
      expect(timeline.decodedMs, 0);
      expect(timeline.eof, isFalse);

      expect(
        timeline.updateHorizon(
          const AsrHorizonEvent(
            epoch: 4,
            decodedMs: 42000,
            inferredMs: 38000,
            eof: false,
          ),
        ),
        isTrue,
      );
      expect(timeline.bufferedAheadMs(16000), 22000);
      expect(timeline.bufferedAheadMs(40000), 0);
      expect(timeline.eof, isFalse);

      expect(
        timeline.updateHorizon(
          const AsrHorizonEvent(
            epoch: 4,
            decodedMs: 45000,
            inferredMs: 45000,
            eof: true,
          ),
        ),
        isTrue,
      );
      expect(timeline.eof, isTrue);
    });
  });

  group('segmentLookaheadCaption', () {
    test('splits clauses, strips commas and terminal marks, and preserves tokens', () {
      final zh = segmentLookaheadCaption(
        '今天天气不错，我们去喝杯咖啡吧！',
        startMs: 1000,
        endMs: 5000,
      );
      expect(zh.map((s) => s.text).toList(), ['今天天气不错', '我们去喝杯咖啡吧']);
      expect(zh.first.startMs, 1000);
      expect(zh.last.endMs, 5000);
      expect(zh[0].endMs, zh[1].startMs);

      final jp = segmentLookaheadCaption(
        'いやいや、落ち着け俺、お前ならできる！',
        startMs: 0,
        endMs: 6000,
      );
      expect(jp.map((s) => s.text).toList(), ['いやいや', '落ち着け俺', 'お前ならできる']);

      final protected = segmentLookaheadCaption(
        "Mr. Smith paid 1,000 for v1.2 at 12:30, don't visit example.com yet.",
        startMs: 0,
        endMs: 6000,
      );
      expect(protected.map((s) => s.text).toList(), [
        "Mr. Smith paid 1,000 for v1.2 at 12:30",
        "don't visit example.com yet",
      ]);

      final cjkSpace = segmentLookaheadCaption(
        '我觉得 这个真的不错',
        startMs: 0,
        endMs: 4000,
      );
      expect(cjkSpace.map((s) => s.text).toList(), ['我觉得', '这个真的不错']);

      final initials = segmentLookaheadCaption(
        'U.S. and 哈利·波特、圆周率是 3.14。',
        startMs: 0,
        endMs: 4000,
      );
      expect(initials.map((s) => s.text).toList(), [
        'U.S. and 哈利·波特',
        '圆周率是 3.14',
      ]);
    });

    test('merges tiny fragments and splits overly long comma-free runs cleanly', () {
      final tiny = segmentLookaheadCaption(
        '嗯，好的，我们马上就出发吧',
        startMs: 0,
        endMs: 4000,
      );
      expect(tiny.first.text, isNot('嗯'));
      expect(tiny.every((s) => !s.text.contains('，')), isTrue);

      final longZh = segmentLookaheadCaption(
        '其实我们今天要讨论的这个功能就是把一整段特别长的识别结果切分成更容易阅读的短句',
        startMs: 0,
        endMs: 7000,
      );
      expect(longZh.length, greaterThanOrEqualTo(2));
      expect(longZh.first.startMs, 0);
      expect(longZh.last.endMs, 7000);
      for (var i = 1; i < longZh.length; i++) {
        expect(longZh[i].startMs, longZh[i - 1].endMs);
      }

      final longEn = segmentLookaheadCaption(
        'We really need to break this very long sentence into smaller readable captions because long lines hurt viewing comfort',
        startMs: 0,
        endMs: 7000,
      );
      expect(longEn.length, greaterThanOrEqualTo(2));
      for (final seg in longEn) {
        expect(seg.text.startsWith(' '), isFalse);
        expect(seg.text.endsWith(' '), isFalse);
      }
      expect(longEn.map((s) => s.text).join(' '), contains('because'));

      final unpunctZh = segmentLookaheadCaption(
        '不是啊你怎么好意思说人家呀你这他妈是什么',
        startMs: 0,
        endMs: 3800,
      );
      expect(unpunctZh.map((s) => s.text).toList(), [
        '不是啊你怎么好意思说人家呀',
        '你这他妈是什么',
      ]);
      expect(unpunctZh.first.endMs, unpunctZh.last.startMs);
    });

    test('collapses very short cues and applies water-filling 700ms floor', () {
      final short = segmentLookaheadCaption('好，行，走', startMs: 0, endMs: 800);
      expect(short.length, 1);

      final floored = segmentLookaheadCaption(
        '真的吗，我其实一直在等着今天这个好消息呢',
        startMs: 1000,
        endMs: 4000,
      );
      expect(floored.length, 2);
      expect(floored[0].endMs - floored[0].startMs, greaterThanOrEqualTo(700));
      expect(floored[1].endMs - floored[1].startMs, greaterThanOrEqualTo(700));
      expect(floored.last.endMs, 4000);
    });

    test('aligns monolingual translated and bilingual segments cleanly', () {
      final cue = LookaheadCue(
        epoch: 1,
        seq: 1,
        sentenceId: 1,
        startMs: 0,
        endMs: 6000,
        text: 'そうですね、それは本当にすごいですよ、ありがとう！',
        lang: 'ja',
      )..translatedText = '没错啊，那真的很厉害哦，谢谢你！';

      // Monolingual translated mode hides commas and cuts on translated clauses.
      final tr0 = cue.frameAt(100, showTranslation: true, bilingual: false);
      final tr2 = cue.frameAt(5500, showTranslation: true, bilingual: false);
      expect(tr0.primary, isNot(contains('，')));
      expect(tr0.secondary, isEmpty);
      expect(tr0.primary, isNot(tr2.primary));

      // Equal segment counts lock 1:1 to source timestamps.
      expect(cue.sourceSegments.length, cue.translatedSegments.length);
      for (final seg in cue.sourceSegments) {
        final mid = (seg.startMs + seg.endMs) ~/ 2;
        final bi = cue.frameAt(mid, showTranslation: true, bilingual: true);
        expect(bi.primary, seg.text);
        expect(bi.secondary, isNotEmpty);
        expect(bi.secondary, isNot(contains('，')));
      }

      // Unequal counts: every source and translated segment appears monotonically.
      final uneven = LookaheadCue(
        epoch: 1,
        seq: 2,
        sentenceId: 2,
        startMs: 0,
        endMs: 6000,
        text: '第一句来了，第二句继续，第三句收尾！',
        lang: 'ja',
      )..translatedText = '这里是完整的一整句译文没有逗号';
      final seenSrc = <String>{};
      final seenDst = <String>{};
      for (final seg in uneven.sourceSegments) {
        final mid = (seg.startMs + seg.endMs) ~/ 2;
        final bi = uneven.frameAt(mid, showTranslation: true, bilingual: true);
        seenSrc.add(bi.primary);
        seenDst.add(bi.secondary);
      }
      expect(seenSrc.length, uneven.sourceSegments.length);
      expect(seenDst, {uneven.translatedSegments.single.text});
    });
  });

  group('computeLookaheadTargets', () {
    test('scales with rate, pause, buffering, and contention within bounds', () {
      expect(
        computeLookaheadTargets(
          rate: 1.0,
          paused: false,
          buffering: false,
          heavyShaderActive: false,
          isCpuFallback: false,
          translateEnabled: true,
        ),
        (lookaheadMs: 25000, translateAheadMs: 15000),
      );
      expect(
        computeLookaheadTargets(
          rate: 2.0,
          paused: false,
          buffering: false,
          heavyShaderActive: false,
          isCpuFallback: false,
          translateEnabled: true,
        ),
        (lookaheadMs: 50000, translateAheadMs: 30000),
      );
      expect(
        computeLookaheadTargets(
          rate: 3.0,
          paused: false,
          buffering: false,
          heavyShaderActive: false,
          isCpuFallback: false,
          translateEnabled: true,
        ),
        (lookaheadMs: 60000, translateAheadMs: 35000),
      );
      expect(
        computeLookaheadTargets(
          rate: 1.0,
          paused: true,
          buffering: false,
          heavyShaderActive: false,
          isCpuFallback: false,
          translateEnabled: true,
        ),
        (lookaheadMs: 35000, translateAheadMs: 15000),
      );
      expect(
        computeLookaheadTargets(
          rate: 1.0,
          paused: false,
          buffering: false,
          heavyShaderActive: true,
          isCpuFallback: false,
          translateEnabled: true,
        ).lookaheadMs,
        15000,
      );
      expect(
        computeLookaheadTargets(
          rate: 2.0,
          paused: false,
          buffering: true,
          heavyShaderActive: false,
          isCpuFallback: false,
          translateEnabled: true,
        ),
        (lookaheadMs: 12000, translateAheadMs: 12000),
      );
      expect(
        computeLookaheadTargets(
          rate: 1.0,
          paused: false,
          buffering: false,
          heavyShaderActive: true,
          isCpuFallback: false,
          translateEnabled: true,
          isCpuProfile: true,
        ),
        (lookaheadMs: 20000, translateAheadMs: 15000),
      );
      expect(
        computeLookaheadTargets(
          rate: 2.5,
          paused: false,
          buffering: false,
          heavyShaderActive: true,
          isCpuFallback: false,
          translateEnabled: true,
          isCpuProfile: true,
        ),
        (lookaheadMs: 30000, translateAheadMs: 30000),
      );
      expect(
        computeLookaheadTargets(
          rate: 1.0,
          paused: true,
          buffering: false,
          heavyShaderActive: false,
          isCpuFallback: false,
          translateEnabled: true,
          isCpuProfile: true,
        ),
        (lookaheadMs: 25000, translateAheadMs: 15000),
      );
    });
  });
}
