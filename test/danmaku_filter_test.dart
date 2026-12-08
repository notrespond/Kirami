import 'dart:ui' show Color;

import 'package:bilipure/models/danmaku_comment.dart';
import 'package:bilipure/models/danmaku_filter.dart';
import 'package:flutter_test/flutter_test.dart';

DanmakuComment _comment(String text, {String uidHash = 'abc'}) =>
    DanmakuComment(
      time: Duration.zero,
      mode: DanmakuCommentMode.scroll,
      fontSize: 25,
      color: const Color(0xFFFFFFFF),
      text: text,
      uidHash: uidHash,
    );

void main() {
  test('text, regex and user rules block comments independently', () {
    final filter = DanmakuFilter(
      textRules: const ['剧透'],
      regexRules: const [r'^\d{3,}$'],
      userRules: const ['abc'],
    );
    expect(filter.blocks(_comment('这是剧透')), isTrue);
    expect(filter.blocks(_comment('12345')), isTrue);
    expect(filter.blocks(_comment('普通弹幕')), isTrue);
    expect(filter.blocks(_comment('普通弹幕', uidHash: 'other')), isFalse);
    expect(filter.blocks(_comment('普通弹幕', uidHash: 'zzz')), isFalse);
  });

  test('text, regex and user rules are case-insensitive', () {
    final filter = DanmakuFilter(
      textRules: const ['AD'],
      regexRules: const [r'^spoiler$'],
      userRules: const ['ABC123'],
    );
    expect(filter.blocks(_comment('含 ad 的内容')), isTrue);
    expect(filter.blocks(_comment('SPOILER')), isTrue);
    expect(filter.blocks(_comment('普通弹幕', uidHash: 'abc123')), isTrue);
    expect(filter.blocks(_comment('普通弹幕', uidHash: 'ABC123')), isTrue);
  });

  test('invalid regex is rejected and does not block', () {
    expect(DanmakuFilter.isValidRegex('['), isFalse);
    expect(DanmakuFilter.isValidRegex(r'^\d+$'), isTrue);
    final filter = DanmakuFilter(regexRules: const ['[']);
    expect(filter.blocks(_comment('[ not regex')), isFalse);
  });

  test('rules can be added and removed immutably', () {
    final first = DanmakuFilter();
    final second = first.addRule(DanmakuFilterRuleType.text, '广告');
    expect(first.textRules, isEmpty);
    expect(second.textRules, ['广告']);
    expect(second.blocks(_comment('广告内容')), isTrue);
    final third = second.removeRule(DanmakuFilterRuleType.text, '广告');
    expect(third.textRules, isEmpty);
    expect(third.blocks(_comment('广告内容')), isFalse);
  });
}
