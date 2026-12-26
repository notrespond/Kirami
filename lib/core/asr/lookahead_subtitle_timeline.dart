import 'dart:math' as math;

import 'package:flutter/foundation.dart' show immutable;

import '../player/bili_subtitle_controller.dart';
import 'asr_protocol.dart';
import 'local_caption_layout.dart';
import 'subtitle_translator.dart';

/// A single comma-free, movie-style display segment sliced out of a finalized
/// [LookaheadCue].
@immutable
class LookaheadSegment {
  const LookaheadSegment({
    required this.startMs,
    required this.endMs,
    required this.text,
  });

  final int startMs;
  final int endMs;
  final String text;

  @override
  bool operator ==(Object other) =>
      other is LookaheadSegment &&
      other.startMs == startMs &&
      other.endMs == endMs &&
      other.text == text;

  @override
  int get hashCode => Object.hash(startMs, endMs, text);
}

/// Adaptive lookahead and pre-translation buffer targets.
({int lookaheadMs, int translateAheadMs}) computeLookaheadTargets({
  required double rate,
  required bool paused,
  required bool buffering,
  required bool heavyShaderActive,
  required bool isCpuFallback,
  required bool translateEnabled,
  bool isCpuProfile = false,
}) {
  const minLookaheadMs = 12000;
  final maxLookaheadMs = isCpuProfile ? 30000 : 60000;
  final baseLookaheadMs = isCpuProfile
      ? 20000
      : LookaheadSubtitleTimeline.defaultLookaheadMs;
  const baseTranslateAheadMs =
      LookaheadSubtitleTimeline.defaultTranslateAheadMs;

  final effectiveRate = rate.isFinite ? rate.clamp(0.5, 3.0).toDouble() : 1.0;
  final scale = effectiveRate <= 1.0 ? 1.0 : effectiveRate;

  double rawLookahead = baseLookaheadMs * scale;
  if (buffering) {
    rawLookahead = minLookaheadMs.toDouble();
  } else if (paused) {
    rawLookahead = isCpuProfile
        ? math.max(rawLookahead, 25000).clamp(25000, maxLookaheadMs).toDouble()
        : math.max(rawLookahead, 35000).clamp(35000, 45000).toDouble();
  } else if (!isCpuProfile && (heavyShaderActive || isCpuFallback)) {
    final scaled = rawLookahead * 0.65;
    if (effectiveRate <= 1.25) {
      final cap = translateEnabled ? 20000.0 : 15000.0;
      rawLookahead = math.min(scaled, cap);
    } else {
      final floor = translateEnabled ? 18000.0 : minLookaheadMs.toDouble();
      rawLookahead = math.max(scaled, floor);
    }
  }

  final quantized = ((rawLookahead / 5000.0).round() * 5000).clamp(
    minLookaheadMs,
    maxLookaheadMs,
  );

  final translateAheadMs = paused
      ? baseTranslateAheadMs
      : (baseTranslateAheadMs * scale).round().clamp(
          minLookaheadMs,
          math.min(quantized, 35000),
        ).toInt();

  return (lookaheadMs: quantized, translateAheadMs: translateAheadMs);
}

const double _kSegmentMaxUnits = 24.0;
const double _kUnpunctSegmentMaxUnits = 16.0;
const double _kSegmentMinMergeUnits = 3.0;
const int _kSegmentCollapseMinMs = 450;
const int _kSegmentFloorMs = 700;

const Set<String> _kProtectedAbbrs = {
  'mr',
  'mrs',
  'ms',
  'dr',
  'prof',
  'st',
  'vs',
  'etc',
  'e.g',
  'i.e',
};

const List<String> _kCnSplitBefore = [
  '但是',
  '不过',
  '而且',
  '因为',
  '所以',
  '如果',
  '虽然',
  '然后',
  '就是',
  '其实',
  '或者',
  '还是',
  '这个',
  '那个',
  '可以',
  '应该',
  '已经',
  '我们',
  '你们',
  '他们',
  '你怎么',
  '你这',
  '这就是',
  '这个就是',
  '我希望',
  '我觉得',
  '我想',
  '我说',
  '叫做',
];

const List<String> _kCnSplitAfter = [
  '的话',
  '的时候',
  '之后',
  '之前',
  '吗',
  '呢',
  '吧',
  '啊',
  '呀',
  '哦',
  '哇',
  '嘛',
  '哈',
  '了',
  '啦',
];

const List<String> _kJpSplitAfter = [
  'けれど',
  'から',
  'けど',
  'ので',
  'のに',
  'て',
  'で',
  'が',
  'は',
  'を',
  'に',
  'も',
  'と',
];

const Set<String> _kEnBreakBefore = {
  'and',
  'but',
  'or',
  'so',
  'because',
  'that',
  'which',
  'when',
  'if',
  'while',
  'then',
  'to',
  'for',
  'with',
  'in',
  'on',
  'at',
};

bool _isDigitCp(int cp) => cp >= 0x30 && cp <= 0x39;
bool _isUpperCp(int cp) => cp >= 0x41 && cp <= 0x5A;
bool _isLowerCp(int cp) => cp >= 0x61 && cp <= 0x7A;
bool _isAsciiAlphaCp(int cp) => _isUpperCp(cp) || _isLowerCp(cp);
bool _isAsciiAlnumCp(int cp) => _isAsciiAlphaCp(cp) || _isDigitCp(cp);

bool _isCjkOrKanaCp(int cp) =>
    (cp >= 0x3040 && cp <= 0x30FF) ||
    (cp >= 0x31F0 && cp <= 0x31FF) ||
    (cp >= 0x3400 && cp <= 0x4DBF) ||
    (cp >= 0x4E00 && cp <= 0x9FFF) ||
    (cp >= 0xF900 && cp <= 0xFAFF) ||
    (cp >= 0x20000 && cp <= 0x2FA1F);

bool _isHangulCp(int cp) =>
    (cp >= 0x1100 && cp <= 0x11FF) ||
    (cp >= 0x3130 && cp <= 0x318F) ||
    (cp >= 0xAC00 && cp <= 0xD7AF);

bool _isWideCp(int cp) => _isCjkOrKanaCp(cp) || _isHangulCp(cp);
bool _isWordCp(int cp) => _isAsciiAlnumCp(cp) || _isWideCp(cp);

bool _isHardSentenceDelim(int cp) =>
    cp == 0x3002 || // 。
    cp == 0xFF01 || // ！
    cp == 0xFF1F || // ？
    cp == 0x0021 || // !
    cp == 0x003F || // ?
    cp == 0xFF0E || // ．
    cp == 0x002E; // .

bool _isClauseDelim(int cp) =>
    _isHardSentenceDelim(cp) ||
    cp == 0xFF0C || // ，
    cp == 0x3001 || // 、
    cp == 0xFF1B || // ；
    cp == 0xFF1A || // ：
    cp == 0x002C || // ,
    cp == 0x003B || // ;
    cp == 0x003A || // :
    cp == 0x2026 || // …
    cp == 0x2014 || // —
    cp == 0x2013; // –

bool _isStripOnlyPunct(int cp) =>
    _isClauseDelim(cp) ||
    cp == 0xFF5E || // ～
    cp == 0x007E; // ~

bool _isOuterQuote(int cp) =>
    cp == 0x0022 || // "
    cp == 0x201C || // “
    cp == 0x201D || // ”
    cp == 0x300C || // 「
    cp == 0x300D || // 」
    cp == 0x300E || // 『
    cp == 0x300F; // 』

bool _isProtectedDot(List<int> runes, int i) {
  final prev = i > 0 ? runes[i - 1] : -1;
  final next = i + 1 < runes.length ? runes[i + 1] : -1;
  // Ellipsis (`..` / `...`) always splits.
  if (prev == 0x2E || next == 0x2E) return false;
  // Decimal or version number (`3.14`, `v1.2`, `1.2.3`).
  if (_isDigitCp(prev) && _isDigitCp(next)) return true;
  // Domain / file extension (`example.com`, `node.js`).
  if (_isAsciiAlnumCp(prev) && _isLowerCp(next)) return true;
  // Dotted initials like `U.S.` or `e.g.`
  if (_isAsciiAlphaCp(prev) && (i < 2 || !_isAsciiAlphaCp(runes[i - 2]))) {
    if (_isAsciiAlphaCp(next) &&
        i + 2 < runes.length &&
        runes[i + 2] == 0x2E) {
      return true;
    }
    if (i >= 2 && runes[i - 2] == 0x2E && _isAsciiAlphaCp(prev)) {
      return true;
    }
  }
  // Common abbreviations (`Mr.`, `Dr.`, `etc.`, `e.g.`, `i.e.`).
  var start = i;
  while (start > 0 &&
      (_isAsciiAlphaCp(runes[start - 1]) || runes[start - 1] == 0x2E)) {
    start--;
  }
  if (start < i) {
    final word = String.fromCharCodes(runes.sublist(start, i)).toLowerCase();
    if (_kProtectedAbbrs.contains(word)) return true;
  }
  return false;
}

bool _isProtectedDelimiter(List<int> runes, int i) {
  final cp = runes[i];
  final prev = i > 0 ? runes[i - 1] : -1;
  final next = i + 1 < runes.length ? runes[i + 1] : -1;
  if (cp == 0x2E) return _isProtectedDot(runes, i);
  if (cp == 0x2C && _isDigitCp(prev) && _isDigitCp(next)) return true;
  if (cp == 0x3A && _isDigitCp(prev) && _isDigitCp(next)) return true;
  return false;
}

double _displayUnits(String text) {
  var units = 0.0;
  for (final cp in text.runes) {
    if (_isWideCp(cp)) {
      units += 1.0;
    } else if (cp == 0x20) {
      units += 0.20;
    } else {
      units += 0.40;
    }
  }
  return units;
}

double _readingWeight(String text) {
  var weight = 0.0;
  for (final cp in text.runes) {
    if (_isWideCp(cp)) {
      weight += 1.0;
    } else if (_isDigitCp(cp)) {
      weight += 0.55;
    } else if (_isAsciiAlphaCp(cp)) {
      weight += 0.35;
    }
  }
  return weight < 1.0 ? 1.0 : weight;
}

String _cleanSegmentText(String raw) {
  final runes = raw.runes.toList(growable: false);
  final kept = <int>[];
  for (var i = 0; i < runes.length; i++) {
    final cp = runes[i];
    if (_isOuterQuote(cp)) continue;
    if (_isStripOnlyPunct(cp) && !_isProtectedDelimiter(runes, i)) continue;
    if (cp == 0x09 || cp == 0x0A || cp == 0x0D || cp == 0x3000) {
      kept.add(0x20);
      continue;
    }
    kept.add(cp);
  }
  // Collapse whitespace and drop spaces adjacent to CJK/Kana characters.
  final normalized = <int>[];
  for (var i = 0; i < kept.length; i++) {
    final cp = kept[i];
    if (cp == 0x20) {
      if (normalized.isEmpty || normalized.last == 0x20) continue;
      final prev = normalized.last;
      var nextIdx = i + 1;
      while (nextIdx < kept.length && kept[nextIdx] == 0x20) {
        nextIdx++;
      }
      if (nextIdx >= kept.length) continue;
      final next = kept[nextIdx];
      if (_isCjkOrKanaCp(prev) && _isCjkOrKanaCp(next)) continue;
      normalized.add(0x20);
      i = nextIdx - 1;
    } else {
      normalized.add(cp);
    }
  }
  // Trim stray boundary apostrophes not attached inside a word.
  var start = 0;
  var end = normalized.length;
  while (start < end &&
      (normalized[start] == 0x20 ||
          normalized[start] == 0x27 ||
          normalized[start] == 0x2019)) {
    start++;
  }
  while (end > start &&
      (normalized[end - 1] == 0x20 ||
          normalized[end - 1] == 0x27 ||
          normalized[end - 1] == 0x2019)) {
    end--;
  }
  return start >= end ? '' : String.fromCharCodes(normalized.sublist(start, end));
}

bool _isProtectedWordBoundaryChar(List<int> runes, int i) {
  final cp = runes[i];
  if (_isAsciiAlnumCp(cp)) return true;
  final prev = i > 0 ? runes[i - 1] : -1;
  final next = i + 1 < runes.length ? runes[i + 1] : -1;
  if ((cp == 0x27 || cp == 0x2019 || cp == 0x2D) &&
      _isAsciiAlnumCp(prev) &&
      _isAsciiAlnumCp(next)) {
    return true;
  }
  if ((cp == 0x2E || cp == 0x2C || cp == 0x3A) &&
      _isProtectedDelimiter(runes, i)) {
    return true;
  }
  return false;
}

List<String> _splitLongSegment(
  String text, {
  double maxUnits = _kSegmentMaxUnits,
}) {
  final totalUnits = _displayUnits(text);
  if (totalUnits <= maxUnits) return [text];

  final chunks = (totalUnits / maxUnits).ceil();
  final target = totalUnits / chunks;
  final runes = text.runes.toList(growable: false);
  final out = <String>[];
  var cursor = 0;

  while (cursor < runes.length) {
    final remText = String.fromCharCodes(runes.sublist(cursor));
    final remUnits = _displayUnits(remText);
    if (remUnits <= maxUnits || out.length >= chunks - 1) {
      final cleaned = remText.trim();
      if (cleaned.isNotEmpty) out.add(cleaned);
      break;
    }

    // Build prefix units to search around `target`.
    final low = math.max(_kSegmentMinMergeUnits, target * 0.65);
    final high = math.min(maxUnits, math.max(target * 1.35, maxUnits - 1.0));
    final softLow = target * 0.88;
    final softHigh = target * 1.12;
    var acc = 0.0;
    var bestIdx = -1;
    var bestPriority = 999;
    var bestDist = double.infinity;

    for (var i = cursor + 1; i < runes.length; i++) {
      final prev = runes[i - 1];
      acc += _isWideCp(prev)
          ? 1.0
          : (prev == 0x20 ? 0.20 : 0.40);
      if (acc < low) continue;
      if (acc > high && bestIdx != -1) break;
      if (acc > maxUnits && bestIdx != -1) break;
      // Never split inside an atomic Latin/number/version/contraction or
      // inside a Hangul word (split Hangul on whitespace).
      if (_isProtectedWordBoundaryChar(runes, i - 1) &&
          _isProtectedWordBoundaryChar(runes, i)) {
        continue;
      }
      if (_isHangulCp(runes[i - 1]) && _isHangulCp(runes[i])) {
        continue;
      }

      var priority = 5;
      final dist = (acc - target).abs();
      if (runes[i - 1] == 0x20 || runes[i] == 0x20) {
        priority = 1;
        if (acc >= softLow && acc <= softHigh && runes[i - 1] == 0x20) {
          var wEnd = i;
          while (wEnd < runes.length && _isAsciiAlphaCp(runes[wEnd])) {
            wEnd++;
          }
          final nextWord =
              String.fromCharCodes(runes.sublist(i, wEnd)).toLowerCase();
          if (_kEnBreakBefore.contains(nextWord)) {
            priority = 0;
          }
        }
      } else {
        final tailStr = String.fromCharCodes(runes.sublist(i));
        final headStr = String.fromCharCodes(runes.sublist(cursor, i));
        final cnAfterHit = _kCnSplitAfter.any(headStr.endsWith) &&
            !_kCnSplitAfter.any(tailStr.startsWith);
        if (_kCnSplitBefore.any(tailStr.startsWith) || cnAfterHit) {
          priority = 2;
        } else if (_kJpSplitAfter.any(headStr.endsWith)) {
          priority = 3;
        } else if (_isWideCp(runes[i - 1]) && _isWideCp(runes[i])) {
          priority = 4;
        }
      }

      final minSide = math.min(acc, remUnits - acc);
      if (minSide < _kSegmentMinMergeUnits && bestIdx != -1) continue;

      if (priority < bestPriority ||
          (priority == bestPriority && dist < bestDist)) {
        bestPriority = priority;
        bestDist = dist;
        bestIdx = i;
      }
    }

    if (bestIdx <= cursor) {
      // Fallback: break at the first non-atomic boundary near target.
      var fallbackAcc = 0.0;
      for (var i = cursor + 1; i < runes.length; i++) {
        final prev = runes[i - 1];
        fallbackAcc += _isWideCp(prev) ? 1.0 : (prev == 0x20 ? 0.20 : 0.40);
        if (fallbackAcc >= target &&
            !(_isProtectedWordBoundaryChar(runes, i - 1) &&
                _isProtectedWordBoundaryChar(runes, i))) {
          bestIdx = i;
          break;
        }
      }
      if (bestIdx <= cursor) bestIdx = runes.length;
    }

    final piece = String.fromCharCodes(runes.sublist(cursor, bestIdx)).trim();
    if (piece.isNotEmpty) out.add(piece);
    cursor = bestIdx;
    while (cursor < runes.length && runes[cursor] == 0x20) {
      cursor++;
    }
  }

  return out.isEmpty ? [text] : out;
}

List<String> _mergeTinyFragments(
  List<({String text, bool afterHard})> rawParts,
) {
  final parts = List<({String text, bool afterHard})>.from(rawParts);
  var i = 0;
  while (parts.length > 1 && i < parts.length) {
    final units = _displayUnits(parts[i].text);
    if (units >= _kSegmentMinMergeUnits) {
      i++;
      continue;
    }
    final canPrev = i > 0;
    final canNext = i + 1 < parts.length;
    final prevLen = canPrev
        ? _displayUnits('${parts[i - 1].text} ${parts[i].text}')
        : double.infinity;
    final nextLen = canNext
        ? _displayUnits('${parts[i].text} ${parts[i + 1].text}')
        : double.infinity;
    final fitsPrev = prevLen <= _kSegmentMaxUnits;
    final fitsNext = nextLen <= _kSegmentMaxUnits;
    if (!fitsPrev && !fitsNext) {
      i++;
      continue;
    }
    final mergeForward =
        (i == 0 || parts[i].afterHard)
            ? fitsNext
            : (!fitsPrev ? true : (fitsNext && nextLen <= prevLen));
    if (mergeForward) {
      parts[i + 1] = (
        text: '${parts[i].text} ${parts[i + 1].text}',
        afterHard: parts[i].afterHard,
      );
      parts.removeAt(i);
    } else {
      parts[i - 1] = (
        text: '${parts[i - 1].text} ${parts[i].text}',
        afterHard: parts[i - 1].afterHard,
      );
      parts.removeAt(i);
      i = math.max(0, i - 1);
    }
  }
  return [for (final p in parts) p.text];
}

List<LookaheadSegment> _allocateSegmentTimes(
  List<String> pieces, {
  required int startMs,
  required int endMs,
}) {
  final safeEnd = math.max(startMs + 200, endMs);
  final totalMs = safeEnd - startMs;
  final texts = List<String>.from(pieces);

  // Anti-flicker collapse when a cue is too short for all clauses.
  while (texts.length > 1 && totalMs < texts.length * _kSegmentCollapseMinMs) {
    var mergeAt = 0;
    var bestUnits = double.infinity;
    for (var i = 0; i + 1 < texts.length; i++) {
      final combined = _displayUnits('${texts[i]} ${texts[i + 1]}');
      if (combined < bestUnits) {
        bestUnits = combined;
        mergeAt = i;
      }
    }
    texts[mergeAt] = '${texts[mergeAt]} ${texts[mergeAt + 1]}';
    texts.removeAt(mergeAt + 1);
  }

  final n = texts.length;
  if (n == 1) {
    return [LookaheadSegment(startMs: startMs, endMs: safeEnd, text: texts[0])];
  }

  final weights = [for (final t in texts) _readingWeight(t)];
  final floorMs = totalMs >= n * _kSegmentFloorMs
      ? _kSegmentFloorMs.toDouble()
      : (totalMs / n).floorToDouble();

  final locked = List<bool>.filled(n, false);
  final durs = List<double>.filled(n, 0);
  var remainingMs = totalMs.toDouble();

  while (true) {
    var unlockedWeight = 0.0;
    for (var i = 0; i < n; i++) {
      if (!locked[i]) unlockedWeight += weights[i];
    }
    if (unlockedWeight <= 0) break;
    var newlyLocked = false;
    for (var i = 0; i < n; i++) {
      if (locked[i]) continue;
      final share = remainingMs * (weights[i] / unlockedWeight);
      if (share < floorMs) {
        durs[i] = floorMs;
        locked[i] = true;
        remainingMs -= floorMs;
        newlyLocked = true;
      } else {
        durs[i] = share;
      }
    }
    if (!newlyLocked) break;
  }

  final out = <LookaheadSegment>[];
  var cursor = startMs;
  for (var i = 0; i < n; i++) {
    final segEnd = i == n - 1
        ? safeEnd
        : math.min<int>(safeEnd, cursor + math.max<int>(1, durs[i].round()));
    out.add(LookaheadSegment(startMs: cursor, endMs: segEnd, text: texts[i]));
    cursor = segEnd;
  }
  return out;
}

/// Splits a normalized finalized caption into movie-style, comma-free single
/// clause segments contiguously spanning `[startMs, endMs]`.
List<LookaheadSegment> segmentLookaheadCaption(
  String text, {
  required int startMs,
  required int endMs,
}) {
  final safeEnd = math.max(startMs + 200, endMs);
  final trimmed = text.trim();
  if (trimmed.isEmpty) return const [];

  final runes = trimmed.runes.toList(growable: false);
  final rawParts = <({String text, bool afterHard})>[];
  var start = 0;
  var prevHard = true;

  void flush(int end, {required bool nextAfterHard}) {
    if (end > start) {
      final cleaned = _cleanSegmentText(
        String.fromCharCodes(runes.sublist(start, end)),
      );
      if (cleaned.isNotEmpty) {
        rawParts.add((text: cleaned, afterHard: prevHard));
      }
    }
    prevHard = nextAfterHard;
  }

  var hasClausePunct = false;
  for (var i = 0; i < runes.length; i++) {
    final cp = runes[i];
    final isDelim = _isClauseDelim(cp) && !_isProtectedDelimiter(runes, i);
    if (isDelim) hasClausePunct = true;
    final isCjkSpace = cp == 0x20 &&
        i > 0 &&
        i + 1 < runes.length &&
        _isCjkOrKanaCp(runes[i - 1]) &&
        _isCjkOrKanaCp(runes[i + 1]);
    if (!isDelim && !isCjkSpace) continue;

    final hard = _isHardSentenceDelim(cp) || cp == 0x2026 || cp == 0x2014;
    flush(i, nextAfterHard: hard);
    var j = i + 1;
    while (j < runes.length) {
      final c = runes[j];
      if ((_isClauseDelim(c) && !_isProtectedDelimiter(runes, j)) ||
          c == 0x20 ||
          c == 0x3000) {
        j++;
        continue;
      }
      break;
    }
    start = j;
    i = j - 1;
  }
  flush(runes.length, nextAfterHard: false);

  if (rawParts.isEmpty) {
    final hasWord = runes.any(_isWordCp);
    if (!hasWord) return const [];
    return [LookaheadSegment(startMs: startMs, endMs: safeEnd, text: trimmed)];
  }

  final maxUnits = hasClausePunct
      ? _kSegmentMaxUnits
      : _kUnpunctSegmentMaxUnits;
  final merged = _mergeTinyFragments(rawParts);
  final expanded = <String>[];
  for (final part in merged) {
    expanded.addAll(_splitLongSegment(part, maxUnits: maxUnits));
  }
  return _allocateSegmentTimes(expanded, startMs: startMs, endMs: safeEnd);
}

int _segmentIndexAt(List<LookaheadSegment> segments, int positionMs) {
  if (segments.isEmpty) return -1;
  for (var i = 0; i < segments.length; i++) {
    if (positionMs < segments[i].endMs) return i;
  }
  return segments.length - 1;
}

/// A single finalized, timestamped caption segment emitted in lookahead mode.
class LookaheadCue {
  LookaheadCue({
    required this.epoch,
    required this.seq,
    required this.sentenceId,
    required this.startMs,
    required this.endMs,
    required this.text,
    this.lang = '',
    String? translatedText,
  }) : sourceSegments = segmentLookaheadCaption(
         text,
         startMs: startMs,
         endMs: endMs,
       ) {
    if (translatedText != null) {
      this.translatedText = translatedText;
    }
  }

  final int epoch;
  final int seq;
  final int sentenceId;
  final int startMs;
  final int endMs;
  final String text;
  final String lang;
  final List<LookaheadSegment> sourceSegments;

  String? _translatedText;
  List<LookaheadSegment> _translatedSegments = const [];
  bool translationAttempted = false;

  String? get translatedText => _translatedText;
  set translatedText(String? value) {
    final cleaned = value?.trim();
    if (cleaned == null || cleaned.isEmpty) {
      _translatedText = null;
      _translatedSegments = const [];
      return;
    }
    _translatedText = cleaned;
    _translatedSegments = segmentLookaheadCaption(
      cleaned,
      startMs: startMs,
      endMs: endMs,
    );
  }

  List<LookaheadSegment> get translatedSegments => _translatedSegments;

  /// Resolves the movie-style display frame at [positionMs].
  ActiveSubtitleFrame frameAt(
    int positionMs, {
    required bool showTranslation,
    required bool bilingual,
  }) {
    final src = sourceSegments;
    final dst = _translatedSegments;
    if (showTranslation && dst.isNotEmpty) {
      if (!bilingual) {
        final dstIdx = _segmentIndexAt(dst, positionMs);
        final text = dstIdx >= 0 ? dst[dstIdx].text : (_translatedText ?? '');
        return text.isEmpty
            ? ActiveSubtitleFrame.empty
            : ActiveSubtitleFrame(primary: text);
      }
      if (src.isEmpty) {
        final dstIdx = _segmentIndexAt(dst, positionMs);
        return dstIdx >= 0
            ? ActiveSubtitleFrame(primary: dst[dstIdx].text)
            : ActiveSubtitleFrame.empty;
      }
      if (src.length == dst.length) {
        final idx = _segmentIndexAt(src, positionMs);
        return ActiveSubtitleFrame(
          primary: src[idx].text,
          secondary: dst[idx].text,
        );
      }
      // Drive bilingual cuts on the finer timeline so every segment on both
      // sides appears monotonically with zero asynchronous double-flicker.
      final srcIsFiner = src.length >= dst.length;
      final driver = srcIsFiner ? src : dst;
      final driverIdx = _segmentIndexAt(driver, positionMs);
      final otherLen = srcIsFiner ? dst.length : src.length;
      final mapped = (((driverIdx + 0.5) * otherLen / driver.length)
              .floor()
              .clamp(0, otherLen - 1))
          .toInt();
      final srcIdx = srcIsFiner ? driverIdx : mapped;
      final dstIdx = srcIsFiner ? mapped : driverIdx;
      return ActiveSubtitleFrame(
        primary: src[srcIdx].text,
        secondary: dst[dstIdx].text,
      );
    }

    if (src.isEmpty) {
      return text.isEmpty
          ? ActiveSubtitleFrame.empty
          : ActiveSubtitleFrame(primary: text);
    }
    final srcIdx = _segmentIndexAt(src, positionMs);
    return ActiveSubtitleFrame(primary: src[srcIdx].text);
  }
}

/// Ordered, memory-bounded timeline of finalized lookahead cues with binary
/// lookup and a sequential pre-translation scheduler.
class LookaheadSubtitleTimeline {
  LookaheadSubtitleTimeline({
    this.keepBehindMs = defaultKeepBehindMs,
    this.keepAheadMs = defaultKeepAheadMs,
    this.maxCues = defaultMaxCues,
  });

  static const int defaultLookaheadMs = 25000;
  static const int defaultTranslateAheadMs = 15000;
  static const int defaultKeepBehindMs = 60000;
  static const int defaultKeepAheadMs = 120000;
  static const int defaultMaxCues = 240;

  final int keepBehindMs;
  final int keepAheadMs;
  final int maxCues;

  final List<LookaheadCue> _cues = [];
  int _epoch = 0;
  int _decodedMs = 0;
  int _inferredMs = 0;
  bool _eof = false;
  int _lastSeq = -1;

  int get epoch => _epoch;
  int get decodedMs => _decodedMs;
  int get inferredMs => _inferredMs;
  bool get eof => _eof;
  int get length => _cues.length;
  List<LookaheadCue> get cues => List.unmodifiable(_cues);

  void resetForEpoch(int nextEpoch) {
    _epoch = nextEpoch;
    _cues.clear();
    _decodedMs = 0;
    _inferredMs = 0;
    _eof = false;
    _lastSeq = -1;
  }

  /// Inserts a cue for the current epoch. Returns the inserted cue, or `null`
  /// if stale, duplicate, or empty after normalization.
  LookaheadCue? addCue(AsrCueEvent event) {
    if (event.epoch != _epoch || event.seq <= _lastSeq) return null;
    final normalized = normalizeLocalCaptionText(event.text);
    if (normalized.isEmpty) return null;
    _lastSeq = event.seq;
    final cue = LookaheadCue(
      epoch: event.epoch,
      seq: event.seq,
      sentenceId: event.sentenceId,
      startMs: event.startMs,
      endMs: math.max(event.startMs + 200, event.endMs),
      text: normalized,
      lang: event.lang,
    );
    if (_cues.isEmpty || _cues.last.startMs <= cue.startMs) {
      _cues.add(cue);
    } else {
      final index = _lowerBoundStart(cue.startMs);
      _cues.insert(index, cue);
    }
    if (cue.endMs > _inferredMs) _inferredMs = cue.endMs;
    _enforceMaxCues();
    return cue;
  }

  bool updateHorizon(AsrHorizonEvent event) {
    if (event.epoch != _epoch) return false;
    var changed = false;
    if (event.decodedMs > _decodedMs) {
      _decodedMs = event.decodedMs;
      changed = true;
    }
    if (event.inferredMs > _inferredMs) {
      _inferredMs = event.inferredMs;
      changed = true;
    }
    if (event.eof && !_eof) {
      _eof = true;
      changed = true;
    }
    return changed;
  }

  /// Finds the active caption at [positionMs] in O(log n).
  LookaheadCue? activeCueAt(int positionMs) {
    if (_cues.isEmpty || positionMs < 0) return null;
    final idx = _lastIndexStartingAtOrBefore(positionMs);
    if (idx < 0) return null;
    final cue = _cues[idx];
    if (positionMs < cue.endMs) return cue;
    return null;
  }

  /// Finds the earliest finalized cue within `[positionMs - 200, positionMs + translateAheadMs]`
  /// that still needs a single translation request.
  LookaheadCue? nextCueToTranslate({
    required int positionMs,
    int translateAheadMs = defaultTranslateAheadMs,
    required String Function(LookaheadCue cue) resolveSourceLang,
  }) {
    if (_cues.isEmpty) return null;
    final limitMs = positionMs + translateAheadMs;
    for (final cue in _cues) {
      if (cue.startMs > limitMs) break;
      if (cue.translationAttempted) continue;
      if (cue.endMs < positionMs - 200) continue;
      final sourceLang = resolveSourceLang(cue);
      if (shouldSkipSubtitleTranslation(cue.text, sourceLang: sourceLang)) {
        cue.translationAttempted = true;
        continue;
      }
      return cue;
    }
    return null;
  }

  /// Returns up to [limit] most recent translated pairs prior to [startMs] for
  /// terminology and pronoun continuity.
  List<({String source, String target})> recentPairsBefore(
    int startMs, {
    int limit = 2,
  }) {
    if (_cues.isEmpty || limit <= 0) return const [];
    final pairs = <({String source, String target})>[];
    for (var i = _cues.length - 1; i >= 0 && pairs.length < limit; i--) {
      final cue = _cues[i];
      if (cue.startMs >= startMs) continue;
      final dst = cue.translatedText?.trim() ?? '';
      if (dst.isEmpty) continue;
      pairs.add((source: cue.text, target: dst));
    }
    return pairs.reversed.toList(growable: false);
  }

  /// Drops cues outside `[positionMs - keepBehindMs, positionMs + keepAheadMs]`
  /// so long videos stay memory-bounded.
  void pruneAround(int positionMs) {
    if (_cues.isEmpty) return;
    final minEndMs = positionMs - keepBehindMs;
    final maxStartMs = positionMs + keepAheadMs;
    if (minEndMs > 0) {
      var dropCount = 0;
      while (dropCount < _cues.length && _cues[dropCount].endMs < minEndMs) {
        dropCount++;
      }
      if (dropCount > 0) {
        _cues.removeRange(0, dropCount);
      }
    }
    while (_cues.isNotEmpty && _cues.last.startMs > maxStartMs) {
      _cues.removeLast();
    }
  }

  void clearTranslations() {
    for (final cue in _cues) {
      cue.translatedText = null;
      cue.translationAttempted = false;
    }
  }

  /// Milliseconds of recognized audio buffered ahead of [positionMs].
  int bufferedAheadMs(int positionMs) {
    if (_inferredMs <= positionMs) return 0;
    return _inferredMs - positionMs;
  }

  void _enforceMaxCues() {
    if (_cues.length > maxCues) {
      _cues.removeRange(0, _cues.length - maxCues);
    }
  }

  int _lowerBoundStart(int startMs) {
    var lo = 0;
    var hi = _cues.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_cues[mid].startMs < startMs) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  int _lastIndexStartingAtOrBefore(int positionMs) {
    var lo = 0;
    var hi = _cues.length - 1;
    var ans = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (_cues[mid].startMs <= positionMs) {
        ans = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return ans;
  }
}
