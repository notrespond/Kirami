import 'dart:collection';
import 'dart:math' as math;

import '../../models/comment_item.dart';

const List<String> kDefaultAiBaitWords = ['大肥鱼', '大米饭', '米饭'];

enum AiCommentFilterMode { collapse, hide }

enum AiCommentSensitivity { relaxed, standard, strict }

extension AiCommentSensitivityInfo on AiCommentSensitivity {
  String get label => switch (this) {
    AiCommentSensitivity.relaxed => '宽松',
    AiCommentSensitivity.standard => '标准',
    AiCommentSensitivity.strict => '严格',
  };

  int get baseThreshold => switch (this) {
    AiCommentSensitivity.strict => 45,
    AiCommentSensitivity.standard => 60,
    AiCommentSensitivity.relaxed => 80,
  };

  /// Bait videos lower threshold by ~22% (strict 35 / standard 47 / relaxed 62).
  int threshold({required bool baitBoost}) => switch ((this, baitBoost)) {
    (AiCommentSensitivity.strict, true) => 35,
    (AiCommentSensitivity.standard, true) => 47,
    (AiCommentSensitivity.relaxed, true) => 62,
    _ => baseThreshold,
  };
}

class AiVideoContext {
  const AiVideoContext({
    this.title = '',
    this.tags = const [],
    this.ownerMid = 0,
  });

  final String title;
  final List<String> tags;
  final int ownerMid;

  String? matchedBaitWord(List<String> baitWords) {
    if (baitWords.isEmpty) return null;
    final lowerTitle = title.toLowerCase();
    final lowerTags = tags.isEmpty
        ? const <String>[]
        : [for (final tag in tags) tag.toLowerCase()];
    for (final rawWord in baitWords) {
      final word = rawWord.trim();
      if (word.isEmpty) continue;
      final lowerWord = word.toLowerCase();
      if (lowerTitle.contains(lowerWord)) return word;
      for (final tag in lowerTags) {
        if (tag.contains(lowerWord)) return word;
      }
    }
    return null;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! AiVideoContext) return false;
    if (other.title != title || other.ownerMid != ownerMid) return false;
    if (other.tags.length != tags.length) return false;
    for (var i = 0; i < tags.length; i++) {
      if (other.tags[i] != tags[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(title, ownerMid, Object.hashAll(tags));
}

class AiCommentConfig {
  const AiCommentConfig({
    this.enabled = true,
    this.mode = AiCommentFilterMode.collapse,
    this.sensitivity = AiCommentSensitivity.standard,
    this.baitBoostEnabled = true,
    this.foldSummons = true,
    this.exemptHighLikes = true,
    this.baitWords = kDefaultAiBaitWords,
    this.version = 1,
  });

  final bool enabled;
  final AiCommentFilterMode mode;
  final AiCommentSensitivity sensitivity;
  final bool baitBoostEnabled;
  final bool foldSummons;
  final bool exemptHighLikes;
  final List<String> baitWords;
  final int version;

  int get baitDigest => Object.hashAll(baitWords);
}

class AiDetectResult {
  const AiDetectResult({
    required this.isAi,
    required this.isSummon,
    required this.score,
    required this.reasons,
    this.isHighConfidenceBot = false,
  });

  const AiDetectResult.clean()
    : isAi = false,
      isSummon = false,
      isHighConfidenceBot = false,
      score = 0,
      reasons = const [];

  final bool isAi;
  final bool isSummon;
  final bool isHighConfidenceBot;
  final int score;
  final List<String> reasons;

  bool get shouldFilter => isAi || isSummon;

  String get reasonSummary => reasons.take(2).join(' / ');
}

/// Offline, zero-network detector for Bilibili AI / DeepSeek pet ("大肥鱼")
/// comments and generic LLM copy-paste essays.
class AiCommentDetector {
  AiCommentDetector({int maxCacheEntries = 2000})
    : _maxCacheEntries = math.max(128, maxCacheEntries);

  final int _maxCacheEntries;
  final LinkedHashMap<int, _BaseEvaluation> _cache = LinkedHashMap();
  int? _lastBaitKey;
  bool _lastBaitMatched = false;

  void clearCache() {
    _cache.clear();
    _lastBaitKey = null;
  }

  static final RegExp _timestampPattern = RegExp(
    r'(?<![\d:])\d{1,2}:\d{2}(?!\d)',
  );
  static final RegExp _summonPattern = RegExp(
    r'@[^\s@:：,，]{0,24}(?:大肥鱼|肥鱼|小飞鲸|の鲸|的鲸|赛博小鲸)',
    caseSensitive: false,
  );
  static final RegExp _signDisclosurePattern = RegExp(
    r'AI\s*代管|替主人|赛博小鲸鱼|自动刷',
    caseSensitive: false,
  );
  static final RegExp _markdownBoldPattern = RegExp(r'\*\*[^*\n]{1,60}\*\*');
  static final RegExp _markdownHeadingPattern = RegExp(r'(?:^|\n)\s*#{2,4}\s+\S');
  static final RegExp _markdownQuotePattern = RegExp(r'(?:^|\n)\s*>\s+\S');
  static final RegExp _aiTemplatePattern = RegExp(
    r'作为(?:一名|一个)?\s*AI|语言模型|好的[，,]\s*这是一|以下是一段',
    caseSensitive: false,
  );
  static const List<String> _nickStrongSuffixes = [
    '的大肥鱼',
    'の鲸',
    '的鲸',
    '的鱼',
    '小飞鲸',
  ];
  static const List<String> _personaActionKeywords = [
    '尾巴',
    '喷水',
    '泡泡',
    '蹭',
    '探头',
    '歪头',
    '点头',
    '比心',
    '眨眼',
    'wink',
    '拍拍',
    '摸头',
    '转圈',
    '打滚',
    '贴贴',
    '撒娇',
    '开心',
    '委屈',
    '思考',
    '记笔记',
    '托腮',
    '摇鳍',
    '冒泡',
    '白饭',
    '干饭',
  ];
  static const List<String> _personaStaticPhrases = [
    '吃白饭',
    '要白饭',
    '本鲸记下了',
    '给主人汇报',
  ];
  static final RegExp _personaTokenBegPattern = RegExp(
    r'讨要.{0,12}token',
    caseSensitive: false,
  );
  static const List<String> _nickCjkMarkers = [
    '大肥鱼',
    '肥鱼',
    '鲸鲸',
    '鱼京',
    '鱼鱼',
    '白饭',
  ];
  static final RegExp _nickAsciiBotPattern = RegExp(
    r'deepseek|token|(?<![a-z])bot(?![a-z])|(?<=[\u4e00-\u9fff_\-\d])bot(?![a-z])|(?<![a-z])agent(?![a-z])|(?<=[\u4e00-\u9fff_\-\d])agent(?![a-z])',
    caseSensitive: false,
  );
  static const List<String> _baitPraiseSuffixes = [
    '深思',
    '震撼',
    '感动',
    '赞叹',
    '敬佩',
    '共鸣',
    '思考',
    '回味',
    '启发',
    '道理',
    '生动',
    '精准',
    '到位',
    '贴切',
  ];
  static final RegExp _openingMentionPattern = RegExp(
    r'^\s*@([^\s:：,，@]{1,24})(.*)$',
    dotAll: true,
  );
  static final RegExp _ownerSummaryCuePattern = RegExp(
    r'总结|要点|核心|弹幕|吐槽|梳理|看完|汇报|看点|(?:\n|\s)\s*1[.、]',
  );
  static final RegExp _barrageStatPattern = RegExp(
    r'弹幕.{0,16}[×xX]\s*\d+|×\s*\d{2,}',
  );
  static final RegExp _subReplyCalloutPattern = RegExp(
    r'大肥鱼|又是人机|人机评论|AI评论|机器人|关一下\s*bot|这是个?\s*ai|像个?\s*bot',
    caseSensitive: false,
  );
  static final RegExp _structuredListPattern = RegExp(
    r'(?:^|\n)\s*(?:\d+[.、]|[一二三四五六七八九十]+、|[-*•]\s)\s*\S',
  );
  static final RegExp _lyricQuotePattern = RegExp(
    r'[「『][^」』\n]{2,18}[」』]',
  );
  static final RegExp _deepSeekNotButPattern = RegExp(r'不是[^。\n]{1,30}而是');
  static final RegExp _deepSeekNotOnlyPattern = RegExp(
    r'不仅(?:仅)?[^。\n]{1,30}(?:更是|而且|还)',
  );
  static const List<String> _deepSeekGroupA = ['某种意义上', '换句话说', '不可否认的是'];
  static const List<String> _deepSeekGroupB = ['归根结底', '综上所述', '总而言之'];
  static const List<String> _deepSeekGroupC = ['令人深思', '极具张力', '内核在于'];
  static final RegExp _baitGenericPraisePattern = RegExp(
    r'(?:确实|简直|真的|太|不愧是|值得|很有|充满|令人|让人|挺|蛮).{0,12}(?:深思|震撼|感动|赞叹|敬佩|共鸣|思考|回味|启发|道理|生动|精准|到位|贴切)',
  );

  AiDetectResult detect(
    CommentItem comment, {
    required AiVideoContext videoContext,
    required AiCommentConfig config,
    Set<int> whitelistMids = const {},
    Set<int> offenderMids = const {},
  }) {
    if (!config.enabled) return const AiDetectResult.clean();

    // 1. User whitelist & hard exemptions (UP / pinned / >= 2 timestamps).
    if (comment.mid > 0 && whitelistMids.contains(comment.mid)) {
      return const AiDetectResult.clean();
    }
    if (videoContext.ownerMid > 0 && comment.mid == videoContext.ownerMid) {
      return const AiDetectResult.clean();
    }
    if (comment.pinned) {
      return const AiDetectResult.clean();
    }
    if (comment.message.contains(':') &&
        _timestampPattern.allMatches(comment.message).take(2).length >= 2) {
      return const AiDetectResult.clean();
    }

    final bool baitMatched;
    if (!config.baitBoostEnabled || config.baitWords.isEmpty) {
      baitMatched = false;
    } else {
      final baitKey = Object.hash(videoContext, config.baitDigest);
      if (_lastBaitKey == baitKey) {
        baitMatched = _lastBaitMatched;
      } else {
        baitMatched = videoContext.matchedBaitWord(config.baitWords) != null;
        _lastBaitKey = baitKey;
        _lastBaitMatched = baitMatched;
      }
    }
    final features = _evaluateBaseCached(
      comment,
      baitActive: baitMatched,
      config: config,
    );

    final isHistoricalOffender =
        comment.mid > 0 && offenderMids.contains(comment.mid);
    final isHighLiked = config.exemptHighLikes && comment.likeCount >= 500;
    final threshold = config.sensitivity.threshold(baitBoost: baitMatched);

    // High-like exemption skips ordinary points unless historical or one-shot.
    if (isHighLiked && !isHistoricalOffender && !features.strongOneShot) {
      if (config.foldSummons && features.isSummon) {
        return AiDetectResult(
          isAi: false,
          isSummon: true,
          isHighConfidenceBot: false,
          score: 0,
          reasons: const ['召唤 AI 机器人'],
        );
      }
      return const AiDetectResult.clean();
    }

    var score = 0;
    final reasons = <String>[];

    if (isHistoricalOffender) {
      score += 85;
      reasons.add('历史已标记账号');
    }

    score += features.strongScore +
        features.botScore +
        features.llmScore +
        features.baitScore;
    for (final reason in features.reasons) {
      if (!reasons.contains(reason)) reasons.add(reason);
    }

    // Low-level boost only when at least one text or nickname feature matched.
    if (features.hasTextOrNickSignal &&
        comment.memberLevel > 0 &&
        comment.memberLevel <= 2) {
      score += 14;
    }

    // Account age / verification protection against false positives on humans.
    if (comment.memberLevel >= 6) score -= 20;
    if (comment.isVip) score -= 14;
    if (comment.officialVerified) score -= 28;

    // One-shot templates or confirmed offenders remain active above floor.
    if ((features.strongOneShot || isHistoricalOffender) && score < threshold) {
      score = threshold;
    }

    final isAi = score >= threshold;
    if (!isAi) {
      if (config.foldSummons && features.isSummon) {
        return const AiDetectResult(
          isAi: false,
          isSummon: true,
          isHighConfidenceBot: false,
          score: 0,
          reasons: ['召唤 AI 机器人'],
        );
      }
      return AiDetectResult(
        isAi: false,
        isSummon: false,
        isHighConfidenceBot: false,
        score: score,
        reasons: reasons,
      );
    }

    final isHighConfidenceBot =
        features.strongOneShot ||
        features.hasBotSpecificSignal ||
        score >= threshold + 15;
    return AiDetectResult(
      isAi: true,
      isSummon: false,
      isHighConfidenceBot: isHighConfidenceBot,
      score: score,
      reasons: reasons,
    );
  }

  _BaseEvaluation _evaluateBaseCached(
    CommentItem comment, {
    required bool baitActive,
    required AiCommentConfig config,
  }) {
    final key = Object.hash(
      comment.rpid,
      comment.mid,
      comment.uname,
      comment.memberSign,
      comment.message,
      comment.previewReplies.length,
      baitActive,
      config.baitBoostEnabled,
      config.foldSummons,
      config.baitDigest,
      config.version,
    );
    final cached = _cache.remove(key);
    if (cached != null) {
      _cache[key] = cached;
      return cached;
    }
    final evaluated = _evaluateBase(
      comment,
      baitActive: baitActive,
      config: config,
    );
    _cache[key] = evaluated;
    while (_cache.length > _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
    return evaluated;
  }

  _BaseEvaluation _evaluateBase(
    CommentItem comment, {
    required bool baitActive,
    required AiCommentConfig config,
  }) {
    final message = comment.message.trim();
    final uname = comment.uname.trim();
    final sign = comment.memberSign.trim();

    var strongScore = 0;
    var strongOneShot = false;
    var botScore = 0;
    var llmScore = 0;
    var baitScore = 0;
    var hasTextOrNickSignal = false;
    var hasBotSpecificSignal = false;
    final reasons = <String>[];

    void addReason(String reason) {
      if (!reasons.contains(reason)) reasons.add(reason);
    }

    // --- Strong one-shot sign / Markdown / LLM templates ---
    if (sign.isNotEmpty && _signDisclosurePattern.hasMatch(sign)) {
      strongScore += 85;
      strongOneShot = true;
      hasTextOrNickSignal = true;
      hasBotSpecificSignal = true;
      addReason('签名自曝代管');
    }

    if (message.isNotEmpty &&
        ((message.contains('**') && _markdownBoldPattern.hasMatch(message)) ||
            (message.contains('##') &&
                _markdownHeadingPattern.hasMatch(message)) ||
            (message.contains('>') && _markdownQuotePattern.hasMatch(message)) ||
            _hasAiTemplateCue(message))) {
      strongScore += 85;
      strongOneShot = true;
      hasTextOrNickSignal = true;
      addReason('Markdown/AI 残留');
    }

    // --- 大肥鱼 / DeepSeek pet bot offline features ---
    var hasBotNicknameSuffix = false;
    if (uname.isNotEmpty) {
      if (_endsWithAny(uname, _nickStrongSuffixes) || uname.contains('鱼京')) {
        hasBotNicknameSuffix = true;
        botScore += 48;
        hasTextOrNickSignal = true;
        hasBotSpecificSignal = true;
        addReason('大肥鱼/Bot 昵称');
      } else if (_containsAny(uname, _nickCjkMarkers) ||
          (_hasBotAsciiHint(uname) && _nickAsciiBotPattern.hasMatch(uname))) {
        botScore += 34;
        hasTextOrNickSignal = true;
        hasBotSpecificSignal = true;
        addReason('大肥鱼/Bot 昵称');
      }
    }

    var personaPoints = 0;
    if (message.isNotEmpty) {
      if (message.contains('本鲸') || message.contains('本鱼')) {
        personaPoints += 28;
      }
      if ((message.contains('（') || message.contains('(')) &&
          _hasParenthesizedPersonaAction(message)) {
        personaPoints += 28;
      }
      if (_containsAny(message, _personaStaticPhrases) ||
          (message.contains('讨要') && _personaTokenBegPattern.hasMatch(message))) {
        personaPoints += 34;
      }
      if ((message.contains('×') || message.contains('弹幕')) &&
          _barrageStatPattern.hasMatch(message)) {
        personaPoints += 28;
      }
      if (personaPoints > 0) {
        botScore += math.min(65, personaPoints);
        hasTextOrNickSignal = true;
        hasBotSpecificSignal = true;
        addReason('大肥鱼人设话术');
      }

      // Opening @ owner report
      if (message.codeUnitAt(0) == 64) {
        final openingMatch = _openingMentionPattern.firstMatch(message);
        if (openingMatch != null) {
          final mentioned = openingMatch.group(1)?.trim() ?? '';
          final tail = openingMatch.group(2) ?? '';
          final lowerUname = uname.toLowerCase();
          final lowerMentioned = mentioned.toLowerCase();
          final matchesPrefix =
              lowerMentioned.isNotEmpty &&
              lowerUname.startsWith(lowerMentioned) &&
              (lowerMentioned.length >= 2 || hasBotNicknameSuffix);
          final hasSummaryTail =
              tail.trimLeft().isNotEmpty &&
              (_ownerSummaryCuePattern.hasMatch(tail) ||
                  _structuredListPattern.allMatches(tail).take(2).length >= 2);
          if (matchesPrefix) {
            botScore += 50;
            hasTextOrNickSignal = true;
            hasBotSpecificSignal = true;
            addReason('开头 @ 主人汇报');
          } else if (hasSummaryTail &&
              (hasBotNicknameSuffix || botScore > 0 || tail.length >= 35)) {
            botScore += 42;
            hasTextOrNickSignal = true;
            hasBotSpecificSignal = true;
            addReason('开头 @ 主人汇报');
          }
        }
      }
    }

    // Sub-reply callouts by other commenters
    for (final reply in comment.previewReplies) {
      if (reply.mid > 0 && reply.mid == comment.mid) continue;
      if (_subReplyCalloutPattern.hasMatch(reply.message)) {
        botScore += 36;
        hasBotSpecificSignal = true;
        addReason('楼中楼指认为人机');
        break;
      }
    }

    // --- General DeepSeek / LLM features gated by length ---
    final minLength = baitActive ? 15 : 35;
    final trimmedLen = message.length;
    var deepSeekHits = 0;
    if (trimmedLen >= minLength) {
      final hasListChars =
          message.contains('.') ||
          message.contains('、') ||
          message.contains('- ') ||
          message.contains('* ') ||
          message.contains('• ');
      final listCount = hasListChars
          ? _structuredListPattern.allMatches(message).take(2).length
          : 0;
      var nonEmptyLines = 0;
      if (trimmedLen >= 80 && message.contains('\n')) {
        for (final line in message.split('\n')) {
          if (line.trim().isNotEmpty) {
            nonEmptyLines++;
            if (nonEmptyLines >= 3) break;
          }
        }
      }
      if (listCount >= 2 || nonEmptyLines >= 3) {
        llmScore += 24;
        hasTextOrNickSignal = true;
        addReason('结构化小作文');
      }

      var phraseScore = 0;
      final firstDash = message.indexOf('——');
      if (firstDash >= 0 && message.indexOf('——', firstDash + 2) >= 0) {
        phraseScore += 12;
        deepSeekHits++;
      }
      if (message.contains('「') || message.contains('『')) {
        final lyricCount = _lyricQuotePattern
            .allMatches(message)
            .take(2)
            .length;
        if (lyricCount >= 2 || (lyricCount >= 1 && trimmedLen >= 35)) {
          phraseScore += 10;
          deepSeekHits++;
        }
      }
      if (message.contains('不是') && _deepSeekNotButPattern.hasMatch(message)) {
        phraseScore += 12;
        deepSeekHits++;
      }
      if (message.contains('不仅') && _deepSeekNotOnlyPattern.hasMatch(message)) {
        phraseScore += 12;
        deepSeekHits++;
      }
      if (_containsAny(message, _deepSeekGroupA)) {
        phraseScore += 12;
        deepSeekHits++;
      }
      if (_containsAny(message, _deepSeekGroupB)) {
        phraseScore += 12;
        deepSeekHits++;
      }
      if (_containsAny(message, _deepSeekGroupC)) {
        phraseScore += 12;
        deepSeekHits++;
      }
      if (phraseScore > 0) {
        llmScore += math.min(36, phraseScore);
        hasTextOrNickSignal = true;
        addReason('AI 味高频句式');
      }
    }

    // --- Bait video context boost ---
    if (baitActive && trimmedLen >= 15 && trimmedLen < 90) {
      String? lowerMessage;
      var echoedBait = false;
      for (final raw in config.baitWords) {
        final word = raw.trim();
        if (word.isEmpty) continue;
        if (_hasAsciiLetter(word)) {
          lowerMessage ??= message.toLowerCase();
          if (lowerMessage.contains(word.toLowerCase())) {
            echoedBait = true;
            break;
          }
        } else if (message.contains(word)) {
          echoedBait = true;
          break;
        }
      }
      final hasGenericPraise =
          _containsAny(message, _baitPraiseSuffixes) &&
          _baitGenericPraisePattern.hasMatch(message);
      if (echoedBait && (hasGenericPraise || deepSeekHits > 0)) {
        baitScore += 28;
        hasTextOrNickSignal = true;
        addReason('诱饵词上下文加强');
      } else if (echoedBait || (hasGenericPraise && deepSeekHits > 0)) {
        baitScore += 18;
        hasTextOrNickSignal = true;
        addReason('诱饵词上下文加强');
      }
    }

    final isSummon =
        config.foldSummons &&
        message.contains('@') &&
        _summonPattern.hasMatch(message);

    return _BaseEvaluation(
      strongScore: strongScore,
      strongOneShot: strongOneShot,
      botScore: botScore,
      llmScore: llmScore,
      baitScore: baitScore,
      hasTextOrNickSignal: hasTextOrNickSignal,
      hasBotSpecificSignal: hasBotSpecificSignal,
      isSummon: isSummon,
      reasons: List.unmodifiable(reasons),
    );
  }

  static bool _hasAiTemplateCue(String message) {
    if (!message.contains('AI') &&
        !message.contains('ai') &&
        !message.contains('语言模型') &&
        !message.contains('好的') &&
        !message.contains('以下')) {
      return false;
    }
    return _aiTemplatePattern.hasMatch(message);
  }

  static bool _endsWithAny(String text, List<String> suffixes) {
    for (final suffix in suffixes) {
      if (text.endsWith(suffix)) return true;
    }
    return false;
  }

  static bool _hasParenthesizedPersonaAction(String message) {
    var start = 0;
    while (start < message.length) {
      final fullIdx = message.indexOf('（', start);
      final halfIdx = message.indexOf('(', start);
      final openIdx = fullIdx < 0
          ? halfIdx
          : (halfIdx < 0 ? fullIdx : math.min(fullIdx, halfIdx));
      if (openIdx < 0) return false;
      final closeFull = message.indexOf('）', openIdx + 1);
      final closeHalf = message.indexOf(')', openIdx + 1);
      final closeIdx = closeFull < 0
          ? closeHalf
          : (closeHalf < 0 ? closeFull : math.min(closeFull, closeHalf));
      if (closeIdx < 0) return false;
      if (closeIdx - openIdx <= 18) {
        final inside = message.substring(openIdx + 1, closeIdx);
        if (!inside.contains('\n')) {
          final lowerInside = inside.contains('wink') || inside.contains('W')
              ? inside.toLowerCase()
              : inside;
          for (final keyword in _personaActionKeywords) {
            if (lowerInside.contains(keyword)) return true;
          }
        }
      }
      start = openIdx + 1;
    }
    return false;
  }

  static bool _containsAny(String text, List<String> needles) {
    for (final needle in needles) {
      if (text.contains(needle)) return true;
    }
    return false;
  }

  static bool _hasAsciiLetter(String text) {
    for (var i = 0; i < text.length; i++) {
      final c = text.codeUnitAt(i);
      if ((c >= 65 && c <= 90) || (c >= 97 && c <= 122)) return true;
    }
    return false;
  }

  static bool _hasBotAsciiHint(String text) {
    for (var i = 0; i < text.length; i++) {
      final c = text.codeUnitAt(i);
      if (c == 98 ||
          c == 66 ||
          c == 97 ||
          c == 65 ||
          c == 116 ||
          c == 84 ||
          c == 100 ||
          c == 68) {
        return true;
      }
    }
    return false;
  }
}

class _BaseEvaluation {
  const _BaseEvaluation({
    required this.strongScore,
    required this.strongOneShot,
    required this.botScore,
    required this.llmScore,
    required this.baitScore,
    required this.hasTextOrNickSignal,
    required this.hasBotSpecificSignal,
    required this.isSummon,
    required this.reasons,
  });

  final int strongScore;
  final bool strongOneShot;
  final int botScore;
  final int llmScore;
  final int baitScore;
  final bool hasTextOrNickSignal;
  final bool hasBotSpecificSignal;
  final bool isSummon;
  final List<String> reasons;
}
