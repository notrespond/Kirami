import 'package:bilipure/core/asr/local_caption_layout.dart';
import 'package:flutter_test/flutter_test.dart';

double _monospaceMeasure(String text) => text.runes.length * 10.0;

double _mixedMeasure(String text) {
  var width = 0.0;
  for (final cp in text.runes) {
    if (cp == 0x20) {
      width += 5.0;
    } else if (cp >= 0x2E80) {
      width += 18.0;
    } else {
      width += 10.0;
    }
  }
  return width;
}

void main() {
  group('normalizeLocalCaptionText', () {
    test('converts ALL-CAPS English to sentence case and lowercase', () {
      expect(normalizeLocalCaptionText('MONDAY TODAY IS'), 'Monday today is');
      expect(normalizeLocalCaptionText('HELLO   WORLD'), 'Hello world');
      expect(
        normalizeLocalCaptionText('昨天是 MONDAY TODAY IS 礼拜'),
        '昨天是 Monday today is 礼拜',
      );
      expect(
        normalizeLocalCaptionText('THE DAY AFTER TOMORROW. THIS IS FINE'),
        'The day after tomorrow. This is fine',
      );
      expect(
        normalizeLocalCaptionText('REAL-TIME STREAMING'),
        'Real-time streaming',
      );
    });

    test('keeps whitelisted acronyms, proper nouns and pronoun I forms', () {
      expect(
        normalizeLocalCaptionText('AI AND CPU ARE US'),
        'AI and CPU are US',
      );
      expect(
        normalizeLocalCaptionText("I'M OK AND I'VE FINISHED"),
        "I'm OK and I've finished",
      );
      expect(
        normalizeLocalCaptionText("I'LL CHECK TV AND GDP"),
        "I'll check TV and GDP",
      );
      expect(
        normalizeLocalCaptionText('MICROSOFT AND GITHUB ON WINDOWS'),
        'Microsoft and GitHub on Windows',
      );
    });

    test('preserves already mixed-case text and punctuation', () {
      expect(
        normalizeLocalCaptionText('iPhones are GREAT, right?'),
        'iPhones are great, right?',
      );
      expect(normalizeLocalCaptionText('你好，世界'), '你好，世界');
      expect(normalizeLocalCaptionText('  '), '');
    });

    test('keeps short Latin tokens embedded in Chinese intact', () {
      expect(normalizeLocalCaptionText('T的就倒了'), 'T的就倒了');
      expect(normalizeLocalCaptionText('买B超'), '买B超');
      expect(normalizeLocalCaptionText('用CT检查'), '用CT检查');
      expect(normalizeLocalCaptionText('用AI的'), '用AI的');
      expect(normalizeLocalCaptionText('打ECO局'), '打eco局');
      expect(normalizeLocalCaptionText('要PEEK一下'), '要peek一下');
      expect(normalizeLocalCaptionText('买A股'), '买A股');
      expect(normalizeLocalCaptionText('打 eco 局'), '打 eco 局');
      expect(normalizeLocalCaptionText('THIS IS A TEST'), 'This is a test');
    });
  });

  group('stabilizeLocalCaptionPartial', () {
    test('holds trailing Latin/digit fragments until a word boundary', () {
      expect(stabilizeLocalCaptionPartial('IN'), '');
      expect(stabilizeLocalCaptionPartial('INFR'), '');
      expect(stabilizeLocalCaptionPartial('INFRAST'), '');
      expect(stabilizeLocalCaptionPartial('INFRASTRUCTURE'), '');
      expect(stabilizeLocalCaptionPartial('Hello world'), 'Hello');
      expect(stabilizeLocalCaptionPartial('昨天是 Monday'), '昨天是');
      expect(stabilizeLocalCaptionPartial('AI and CPU'), 'AI and');
    });

    test('keeps Chinese, punctuation and complete boundaries visible', () {
      expect(stabilizeLocalCaptionPartial(''), '');
      expect(stabilizeLocalCaptionPartial('你好世界'), '你好世界');
      expect(stabilizeLocalCaptionPartial('Hello world.'), 'Hello world.');
      expect(stabilizeLocalCaptionPartial('Hello, world!'), 'Hello, world!');
      expect(stabilizeLocalCaptionPartial('你好，世界'), '你好，世界');
    });

    test('shows short Latin words embedded in Chinese without waiting', () {
      expect(stabilizeLocalCaptionPartial('这个是T'), '这个是T');
      expect(stabilizeLocalCaptionPartial('用CT'), '用CT');
      expect(stabilizeLocalCaptionPartial('打eco'), '打eco');
      expect(stabilizeLocalCaptionPartial('要peek'), '要peek');
      expect(stabilizeLocalCaptionPartial('用AI'), '用AI');
      expect(stabilizeLocalCaptionPartial('这个是 T'), '这个是 T');
      expect(stabilizeLocalCaptionPartial('T的就倒了'), 'T的就倒了');
      expect(stabilizeLocalCaptionPartial('eco局'), 'eco局');
      expect(stabilizeLocalCaptionPartial('peek一下'), 'peek一下');
      // Long trailing English words are still held until a boundary/final.
      expect(stabilizeLocalCaptionPartial('昨天是 Monday'), '昨天是');
      expect(stabilizeLocalCaptionPartial('AI and CPU'), 'AI and');
    });
  });

  group('layoutLocalCaptionText', () {
    test('never splits a long Latin word across lines', () {
      final layout = layoutLocalCaptionText(
        'INFRASTRUCTURE',
        maxWidth: 90,
        measureWidth: _monospaceMeasure,
      );
      expect(layout.settledLine, '');
      expect(layout.activeLine, 'INFRASTRUCTURE');
      expect(layout.activeLine.contains('TRUCTURE'), isTrue);
      expect(layout.activeLine.startsWith('TRUCTURE'), isFalse);
    });

    test('wraps at word boundaries and carries a word to avoid an orphan', () {
      final layout = layoutLocalCaptionText(
        'ALPHA BETA GAMMA INVESTMENT',
        maxWidth: 170,
        measureWidth: _monospaceMeasure,
      );
      expect(layout.settledLine, 'ALPHA BETA');
      expect(layout.activeLine, 'GAMMA INVESTMENT');
      expect(_monospaceMeasure(layout.settledLine), lessThanOrEqualTo(170));
      expect(_monospaceMeasure(layout.activeLine), lessThanOrEqualTo(170));
    });

    test('keeps punctuation attached and never starts a line with it', () {
      final layout = layoutLocalCaptionText(
        'Hello world, this is fine.',
        maxWidth: 130,
        measureWidth: _monospaceMeasure,
      );
      expect(layout.settledLine.startsWith(','), isFalse);
      expect(layout.activeLine.startsWith(','), isFalse);
      expect(layout.settledLine.endsWith(','), isTrue);
      for (final line in [layout.settledLine, layout.activeLine]) {
        expect(line.startsWith(' '), isFalse);
        expect(line.endsWith(' '), isFalse);
      }
    });

    test(
      'mixed Chinese/English long text stays inside width with intact words',
      () {
        const text = '我们需要讨论国家基础设施投资计划和未来的发展方向的实时字幕体验';
        for (final width in [180.0, 240.0, 320.0]) {
          final layout = layoutLocalCaptionText(
            text,
            maxWidth: width,
            measureWidth: _mixedMeasure,
          );
          expect(layout.activeLine.isNotEmpty, isTrue);
          if (layout.settledLine.isNotEmpty) {
            expect(_mixedMeasure(layout.settledLine), lessThanOrEqualTo(width));
          }
          expect(_mixedMeasure(layout.activeLine), lessThanOrEqualTo(width));
          final visible = '${layout.settledLine}${layout.activeLine}';
          expect(visible.isNotEmpty, isTrue);
          for (final line in [layout.settledLine, layout.activeLine]) {
            expect(text.contains(line), isTrue);
          }
          // All visible words are complete: every visible token exists in text.
          expect(text.endsWith(layout.activeLine), isTrue);
        }
      },
    );

    test('keeps INFRASTRUCTURE whole when it wraps onto the next line', () {
      const text = 'THE NATIONAL INFRASTRUCTURE INVESTMENT PLAN TODAY';
      final layout = layoutLocalCaptionText(
        text,
        maxWidth: 390,
        measureWidth: _mixedMeasure,
      );
      expect(layout.settledLine.contains('INFRASTRUCTURE'), isTrue);
      expect(layout.settledLine.contains('TRUCTURE'), isTrue);
      expect(layout.activeLine.startsWith('TRUCTURE'), isFalse);
      for (final word in '${layout.settledLine} ${layout.activeLine}'.split(
        ' ',
      )) {
        expect(text.split(' '), contains(word));
      }
    });

    test(
      'incremental growth keeps the settled line stable while active grows',
      () {
        const maxWidth = 300.0;
        final partialA = layoutLocalCaptionText(
          'The national infrastructure investment',
          maxWidth: maxWidth,
          measureWidth: _mixedMeasure,
        );
        final partialB = layoutLocalCaptionText(
          'The national infrastructure investment plan',
          maxWidth: maxWidth,
          measureWidth: _mixedMeasure,
        );
        expect(partialA.settledLine, 'The national');
        expect(partialA.activeLine, 'infrastructure investment');
        expect(partialB.settledLine, partialA.settledLine);
        expect(partialB.activeLine.startsWith(partialA.activeLine), isTrue);
        expect(partialB.activeLine.endsWith('plan'), isTrue);
        expect(_mixedMeasure(partialB.activeLine), lessThanOrEqualTo(maxWidth));
      },
    );

    test('long continuous text keeps only the newest two lines', () {
      final text = List.filled(12, '实时字幕').join();
      final layout = layoutLocalCaptionText(
        text,
        maxWidth: 180,
        measureWidth: _mixedMeasure,
      );
      final combined = '${layout.settledLine}${layout.activeLine}';
      expect(combined.endsWith(text.substring(text.length - 12)), isTrue);
      expect(layout.activeLine.isNotEmpty, isTrue);
      expect(layout.settledLine.isNotEmpty, isTrue);
      expect(text.endsWith(layout.activeLine), isTrue);
      expect(_mixedMeasure(layout.settledLine), lessThanOrEqualTo(180));
      expect(_mixedMeasure(layout.activeLine), lessThanOrEqualTo(180));
    });

    test('keeps short Latin tokens adjacent to Chinese whole', () {
      for (final text in ['T的就倒了', 'eco局', 'peek一下', '用CT检查', '买B超', '用AI的']) {
        final layout = layoutLocalCaptionText(
          text,
          maxWidth: 300,
          measureWidth: _mixedMeasure,
        );
        expect(layout.settledLine, '');
        expect(layout.activeLine, text);
      }
    });

    test('wraps embedded short Latin tokens only at word boundaries', () {
      const text = '今天CT检查和eco局的peek体验';
      final layout = layoutLocalCaptionText(
        text,
        maxWidth: 160,
        measureWidth: _mixedMeasure,
      );
      expect(layout.settledLine, '今天CT检查和eco');
      expect(layout.activeLine, '局的peek体验');
      expect('${layout.settledLine}${layout.activeLine}', text);
      expect(_mixedMeasure(layout.settledLine), lessThanOrEqualTo(160));
      expect(_mixedMeasure(layout.activeLine), lessThanOrEqualTo(160));
    });

    test('empty and whitespace-only text produce an empty layout', () {
      expect(
        layoutLocalCaptionText(
          '   ',
          maxWidth: 200,
          measureWidth: _monospaceMeasure,
        ),
        LocalCaptionLayout.empty,
      );
      expect(
        layoutLocalCaptionText(
          '',
          maxWidth: 200,
          measureWidth: _monospaceMeasure,
        ).isEmpty,
        isTrue,
      );
      expect(normalizeLocalCaptionText('  a   b '), 'a b');
    });
  });
}
