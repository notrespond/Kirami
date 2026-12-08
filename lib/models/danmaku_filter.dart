import 'danmaku_comment.dart';

class DanmakuFilter {
  DanmakuFilter({
    List<String> textRules = const [],
    List<String> regexRules = const [],
    List<String> userRules = const [],
  }) : textRules = List.unmodifiable(textRules),
       regexRules = List.unmodifiable(regexRules),
       userRules = List.unmodifiable(userRules),
       _compiledRegex = [
         for (final pattern in regexRules) ?_tryCompile(pattern),
       ],
       _normalizedTextRules = [
         for (final rule in textRules)
           if (rule.trim().isNotEmpty) rule.trim().toLowerCase(),
       ],
       _normalizedUserRules = {
         for (final rule in userRules)
           if (rule.trim().isNotEmpty) rule.trim().toLowerCase(),
       };

  final List<String> textRules;
  final List<String> regexRules;
  final List<String> userRules;
  final List<RegExp> _compiledRegex;
  final List<String> _normalizedTextRules;
  final Set<String> _normalizedUserRules;

  bool get isEmpty =>
      textRules.isEmpty && regexRules.isEmpty && userRules.isEmpty;

  bool blocks(DanmakuComment comment) {
    if (_normalizedTextRules.isNotEmpty) {
      final text = comment.text.toLowerCase();
      for (final rule in _normalizedTextRules) {
        if (text.contains(rule)) return true;
      }
    }
    for (final expression in _compiledRegex) {
      if (expression.hasMatch(comment.text)) return true;
    }
    if (comment.uidHash.isNotEmpty) {
      final uid = comment.uidHash.toLowerCase();
      if (_normalizedUserRules.contains(uid)) return true;
    }
    return false;
  }

  DanmakuFilter copyWith({
    List<String>? textRules,
    List<String>? regexRules,
    List<String>? userRules,
  }) => DanmakuFilter(
    textRules: textRules ?? this.textRules,
    regexRules: regexRules ?? this.regexRules,
    userRules: userRules ?? this.userRules,
  );

  DanmakuFilter addRule(DanmakuFilterRuleType type, String value) {
    final rule = value.trim();
    if (rule.isEmpty) return this;
    final normalized = rule.toLowerCase();
    final duplicate = switch (type) {
      DanmakuFilterRuleType.text => textRules.any(
        (item) => item.toLowerCase() == normalized,
      ),
      DanmakuFilterRuleType.regex => regexRules.contains(rule),
      DanmakuFilterRuleType.user => userRules.any(
        (item) => item.toLowerCase() == normalized,
      ),
    };
    if (duplicate) return this;
    return switch (type) {
      DanmakuFilterRuleType.text => copyWith(textRules: [...textRules, rule]),
      DanmakuFilterRuleType.regex => copyWith(
        regexRules: [...regexRules, rule],
      ),
      DanmakuFilterRuleType.user => copyWith(userRules: [...userRules, rule]),
    };
  }

  DanmakuFilter removeRule(DanmakuFilterRuleType type, String value) {
    return switch (type) {
      DanmakuFilterRuleType.text => copyWith(
        textRules: [...textRules]..remove(value),
      ),
      DanmakuFilterRuleType.regex => copyWith(
        regexRules: [...regexRules]..remove(value),
      ),
      DanmakuFilterRuleType.user => copyWith(
        userRules: [...userRules]..remove(value),
      ),
    };
  }

  static RegExp? _tryCompile(String pattern) {
    try {
      return RegExp(pattern, caseSensitive: false);
    } catch (_) {
      // One malformed cloud rule must not break the whole filter chain.
      return null;
    }
  }

  static bool isValidRegex(String pattern) =>
      pattern.trim().isNotEmpty && _tryCompile(pattern) != null;
}

enum DanmakuFilterRuleType { text, regex, user }
