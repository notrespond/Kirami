/// Pure text normalization and width-aware two-line layout for local streaming
/// captions.
///
/// The model's raw output is often ALL-CAPS English and arrives in BPE pieces
/// (e.g. `IN` -> `INFR` -> `INFRAST`). Rendering those raw snapshots makes
/// words visibly flicker, and tail-truncating by character count cuts inside
/// words. This module keeps text readable and lays captions out strictly on
/// word boundaries.
library;

/// Readable canonical forms for common acronyms and proper nouns emitted in
/// ALL-CAPS by the X-ASR zh-en model.
const Map<String, String> _canonicalLatinTokens = {
  // Acronyms that should stay uppercase.
  'AI': 'AI',
  'CPU': 'CPU',
  'GPU': 'GPU',
  'API': 'API',
  'FPS': 'FPS',
  'UI': 'UI',
  'UX': 'UX',
  'OS': 'OS',
  'US': 'US',
  'UK': 'UK',
  'CS': 'CS',
  'GDP': 'GDP',
  'TV': 'TV',
  'OK': 'OK',
  'ID': 'ID',
  'IP': 'IP',
  'URL': 'URL',
  'HTTP': 'HTTP',
  'HTTPS': 'HTTPS',
  'USB': 'USB',
  'PC': 'PC',
  'VR': 'VR',
  'AR': 'AR',
  'SQL': 'SQL',
  'JSON': 'JSON',
  'LLM': 'LLM',
  'RAM': 'RAM',
  'ROM': 'ROM',
  'SSD': 'SSD',
  'HDD': 'HDD',
  'PDF': 'PDF',
  'HTML': 'HTML',
  'CSS': 'CSS',
  'SDK': 'SDK',
  'CLI': 'CLI',
  'CEO': 'CEO',
  'CFO': 'CFO',
  'CTO': 'CTO',
  'CT': 'CT',
  // Standalone pronoun I and its contractions.
  'I': 'I',
  "I'M": "I'm",
  "I'VE": "I've",
  "I'LL": "I'll",
  "I'D": "I'd",
  // Common proper nouns that should stay capitalized rather than lowercased.
  'MONDAY': 'Monday',
  'TUESDAY': 'Tuesday',
  'WEDNESDAY': 'Wednesday',
  'THURSDAY': 'Thursday',
  'FRIDAY': 'Friday',
  'SATURDAY': 'Saturday',
  'SUNDAY': 'Sunday',
  'JANUARY': 'January',
  'FEBRUARY': 'February',
  'MARCH': 'March',
  'APRIL': 'April',
  'MAY': 'May',
  'JUNE': 'June',
  'JULY': 'July',
  'AUGUST': 'August',
  'SEPTEMBER': 'September',
  'OCTOBER': 'October',
  'NOVEMBER': 'November',
  'DECEMBER': 'December',
  'CHINA': 'China',
  'CHINESE': 'Chinese',
  'ENGLISH': 'English',
  'AMERICA': 'America',
  'AMERICAN': 'American',
  'JAPAN': 'Japan',
  'JAPANESE': 'Japanese',
  'KOREA': 'Korea',
  'KOREAN': 'Korean',
  'WINDOWS': 'Windows',
  'MICROSOFT': 'Microsoft',
  'GOOGLE': 'Google',
  'APPLE': 'Apple',
  'OPENAI': 'OpenAI',
  'GITHUB': 'GitHub',
  'BILIBILI': 'Bilibili',
  'YOUTUBE': 'YouTube',
  'KIRAMI': 'Kirami',
  'ANDROID': 'Android',
  'IOS': 'iOS',
};

bool _isAsciiLetter(int codeUnit) =>
    (codeUnit >= 0x41 && codeUnit <= 0x5A) ||
    (codeUnit >= 0x61 && codeUnit <= 0x7A);

bool _isAsciiDigit(int codeUnit) => codeUnit >= 0x30 && codeUnit <= 0x39;

bool _isLatinWordCodePoint(int cp) =>
    _isAsciiLetter(cp) || _isAsciiDigit(cp) || (cp >= 0x00C0 && cp <= 0x024F);

bool _isWordJoiner(int codeUnit) =>
    codeUnit == 0x27 || codeUnit == 0x2019 || codeUnit == 0x2D;

bool _isCjkCodePoint(int cp) =>
    (cp >= 0x3400 && cp <= 0x4DBF) ||
    (cp >= 0x4E00 && cp <= 0x9FFF) ||
    (cp >= 0xF900 && cp <= 0xFAFF) ||
    (cp >= 0x20000 && cp <= 0x2FA1F);

const String _closingPunctuation = '.,!?;:%)]}>»”’…，。！？；：、）》】」』';
const String _openingPunctuation = '([{<«“‘（《【「『';

String _normalizeLatinToken(
  String token, {
  required bool sentenceStart,
  bool adjacentToCjk = false,
}) {
  final letters = <int>[];
  for (final cu in token.codeUnits) {
    if (_isAsciiLetter(cu)) letters.add(cu);
  }
  if (letters.isEmpty) return token;
  final allUpper = letters.every((cu) => cu >= 0x41 && cu <= 0x5A);
  if (!allUpper) return token;

  if (token.contains('-')) {
    final parts = token.split('-');
    var first = true;
    final normalized = parts
        .map((part) {
          final result = _normalizeLatinToken(
            part,
            sentenceStart: sentenceStart && first,
          );
          first = false;
          return result;
        })
        .join('-');
    return normalized;
  }

  final asciiApostrophe = token.replaceAll('’', "'");
  final canonical = _canonicalLatinTokens[asciiApostrophe.toUpperCase()];
  if (canonical != null) return canonical;

  if (letters.length == 1) {
    // Keep an article-looking `A` untouched when glued to Chinese context
    // (e.g. `A股`), while normal English prose still uses lowercase `a`.
    if (token == 'A') return sentenceStart || adjacentToCjk ? 'A' : 'a';
    // Leave single-letter technical tokens such as `T`, `B`, `X` or `5G`
    // untouched; these are common embedded mixed-language fragments.
    return token;
  }

  final lower = token.toLowerCase();
  if (sentenceStart) {
    return lower[0].toUpperCase() + lower.substring(1);
  }
  return lower;
}

int _codePointAt(String text, int index) {
  final first = text.codeUnitAt(index);
  if (first >= 0xD800 && first <= 0xDBFF && index + 1 < text.length) {
    final second = text.codeUnitAt(index + 1);
    if (second >= 0xDC00 && second <= 0xDFFF) {
      return 0x10000 + ((first - 0xD800) << 10) + (second - 0xDC00);
    }
  }
  return first;
}

int _codePointBefore(String text, int index) {
  final last = text.codeUnitAt(index - 1);
  if (last >= 0xDC00 && last <= 0xDFFF && index >= 2) {
    final first = text.codeUnitAt(index - 2);
    if (first >= 0xD800 && first <= 0xDBFF) {
      return 0x10000 + ((first - 0xD800) << 10) + (last - 0xDC00);
    }
  }
  return last;
}

bool _touchesCjk(String text, int start, int end) {
  var left = start - 1;
  while (left >= 0 && text.codeUnitAt(left) == 0x20) {
    left--;
  }
  if (left >= 0 && _isCjkCodePoint(_codePointBefore(text, left + 1))) {
    return true;
  }
  var right = end;
  while (right < text.length && text.codeUnitAt(right) == 0x20) {
    right++;
  }
  if (right < text.length && _isCjkCodePoint(_codePointAt(text, right))) {
    return true;
  }
  return false;
}

/// Normalizes model text for display: collapses whitespace and converts
/// ALL-CAPS English tokens to sentence case / lowercase while preserving
/// whitelisted acronyms, proper nouns and pronoun `I` forms.
String normalizeLocalCaptionText(String raw) {
  if (raw.isEmpty) return '';
  final collapsed = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (collapsed.isEmpty) return '';
  final out = StringBuffer();
  var sentenceStart = true;
  var i = 0;
  while (i < collapsed.length) {
    final cu = collapsed.codeUnitAt(i);
    if (_isAsciiLetter(cu)) {
      var j = i + 1;
      while (j < collapsed.length) {
        final c = collapsed.codeUnitAt(j);
        if (_isAsciiLetter(c) || _isAsciiDigit(c)) {
          j++;
          continue;
        }
        if (_isWordJoiner(c) &&
            j + 1 < collapsed.length &&
            (_isAsciiLetter(collapsed.codeUnitAt(j + 1)) ||
                _isAsciiDigit(collapsed.codeUnitAt(j + 1)))) {
          j++;
          continue;
        }
        break;
      }
      final token = collapsed.substring(i, j);
      out.write(
        _normalizeLatinToken(
          token,
          sentenceStart: sentenceStart,
          adjacentToCjk: _touchesCjk(collapsed, i, j),
        ),
      );
      sentenceStart = false;
      i = j;
      continue;
    }
    if (_isAsciiDigit(cu)) {
      var j = i + 1;
      while (j < collapsed.length) {
        final c = collapsed.codeUnitAt(j);
        if (_isAsciiDigit(c)) {
          j++;
          continue;
        }
        if ((c == 0x2E || c == 0x2C) &&
            j + 1 < collapsed.length &&
            _isAsciiDigit(collapsed.codeUnitAt(j + 1))) {
          j++;
          continue;
        }
        break;
      }
      out.write(collapsed.substring(i, j));
      sentenceStart = false;
      i = j;
      continue;
    }
    final ch = collapsed[i];
    out.write(ch);
    if (ch == '.' ||
        ch == '!' ||
        ch == '?' ||
        ch == '。' ||
        ch == '！' ||
        ch == '？') {
      sentenceStart = true;
    } else if (ch == ' ' ||
        ch == '"' ||
        ch == "'" ||
        ch == '“' ||
        ch == '”' ||
        ch == '(' ||
        ch == ')' ||
        ch == '（' ||
        ch == '）' ||
        ch == '[' ||
        ch == ']' ||
        ch == '【' ||
        ch == '】' ||
        ch == '《' ||
        ch == '》') {
      // Keep the current sentence-start state across spaces/opening quotes.
    } else {
      sentenceStart = false;
    }
    i++;
  }
  return out.toString();
}

/// Drops the trailing in-progress Latin/digit word from a streaming partial.
///
/// The sidecar only emits a new partial when its text changes; while a word is
/// being built it arrives as pieces (`IN` -> `INFR` -> `INFRAST`). Hiding the
/// last unfinished token keeps already committed words stable until a space or
/// punctuation boundary confirms the word. Short Latin tokens (<=4 letters)
/// embedded directly after Chinese text (`T的`, `eco局`, `peek一下`, `CT检查`,
/// `AI的`) are treated as complete and shown immediately instead of being
/// delayed. Callers display the full text on `final`/endpoint and when
/// paused/frozen.
String stabilizeLocalCaptionPartial(String normalizedText) {
  if (normalizedText.isEmpty) return normalizedText;
  final last = normalizedText.codeUnitAt(normalizedText.length - 1);
  if (!_isLatinWordCodePoint(last)) {
    return normalizedText;
  }
  var start = normalizedText.length;
  while (start > 0) {
    final cu = normalizedText.codeUnitAt(start - 1);
    if (_isLatinWordCodePoint(cu)) {
      start--;
      continue;
    }
    if (_isWordJoiner(cu) &&
        start - 1 > 0 &&
        _isLatinWordCodePoint(normalizedText.codeUnitAt(start - 2))) {
      start--;
      continue;
    }
    break;
  }
  final token = normalizedText.substring(start);
  // Short Latin words glued to (or directly following) Chinese context are
  // commonly complete embedded words such as `T的`, `CT检查`, `eco局`,
  // `peek一下` or `AI的`. Holding them back until a later token/final would
  // make short mixed-language words visibly lag behind the Chinese text.
  // Only suppress the long, BPE-fragment-prone trailing words instead.
  if (_looksLikeEmbeddedShortToken(normalizedText, start, token)) {
    return normalizedText;
  }
  return normalizedText.substring(0, start).trimRight();
}

bool _looksLikeEmbeddedShortToken(String text, int tokenStart, String token) {
  var letters = 0;
  for (final cu in token.codeUnits) {
    if (_isAsciiLetter(cu)) {
      letters++;
    } else if (!_isAsciiDigit(cu)) {
      return false;
    }
  }
  if (letters == 0 || letters > 4) return false;
  var left = tokenStart - 1;
  while (left >= 0 && text.codeUnitAt(left) == 0x20) {
    left--;
  }
  if (left < 0) return false;
  return _isCjkCodePoint(_codePointBefore(text, left + 1));
}

class LocalCaptionLayout {
  const LocalCaptionLayout({
    required this.settledLine,
    required this.activeLine,
  });

  static const LocalCaptionLayout empty = LocalCaptionLayout(
    settledLine: '',
    activeLine: '',
  );

  /// Newest settled line (rendered softer, e.g. 0.78 opacity).
  final String settledLine;

  /// Current active streaming line (rendered at full opacity).
  final String activeLine;

  bool get isEmpty => settledLine.isEmpty && activeLine.isEmpty;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LocalCaptionLayout &&
          settledLine == other.settledLine &&
          activeLine == other.activeLine;

  @override
  int get hashCode => Object.hash(settledLine, activeLine);

  @override
  String toString() =>
      'LocalCaptionLayout(settledLine: $settledLine, activeLine: $activeLine)';
}

class _CaptionToken {
  const _CaptionToken(this.text, this.spaceBefore);

  final String text;
  final bool spaceBefore;
}

List<_CaptionToken> _tokenizeCaption(String text) {
  final cps = text.runes.toList(growable: false);
  final tokens = <_CaptionToken>[];
  var pendingSpace = false;
  var prefix = '';
  var i = 0;
  while (i < cps.length) {
    final cp = cps[i];
    if (cp == 0x20 || cp == 0x09 || cp == 0x0A || cp == 0x0D || cp == 0x3000) {
      if (tokens.isNotEmpty || prefix.isNotEmpty) pendingSpace = true;
      i++;
      continue;
    }
    final ch = String.fromCharCode(cp);
    if (_openingPunctuation.contains(ch)) {
      prefix += ch;
      i++;
      continue;
    }
    if (_isLatinWordCodePoint(cp)) {
      final start = i;
      i++;
      while (i < cps.length) {
        final c = cps[i];
        if (_isLatinWordCodePoint(c)) {
          i++;
          continue;
        }
        if (_isWordJoiner(c) &&
            i + 1 < cps.length &&
            _isLatinWordCodePoint(cps[i + 1])) {
          i++;
          continue;
        }
        break;
      }
      var end = i;
      while (end < cps.length &&
          _closingPunctuation.contains(String.fromCharCode(cps[end]))) {
        end++;
      }
      final word = String.fromCharCodes(cps.sublist(start, end));
      tokens.add(
        _CaptionToken('$prefix$word', pendingSpace && tokens.isNotEmpty),
      );
      prefix = '';
      pendingSpace = false;
      i = end;
      continue;
    }
    if (_isCjkCodePoint(cp)) {
      tokens.add(
        _CaptionToken('$prefix$ch', pendingSpace && tokens.isNotEmpty),
      );
      prefix = '';
      pendingSpace = false;
      i++;
      continue;
    }
    if (_closingPunctuation.contains(ch) && tokens.isNotEmpty) {
      final last = tokens.removeLast();
      tokens.add(_CaptionToken('${last.text}$prefix$ch', last.spaceBefore));
      prefix = '';
      pendingSpace = false;
      i++;
      continue;
    }
    tokens.add(_CaptionToken('$prefix$ch', pendingSpace && tokens.isNotEmpty));
    prefix = '';
    pendingSpace = false;
    i++;
  }
  if (prefix.isNotEmpty) {
    tokens.add(_CaptionToken(prefix, pendingSpace && tokens.isNotEmpty));
  }
  return tokens;
}

String _joinCaptionTokens(List<_CaptionToken> tokens) {
  final buffer = StringBuffer();
  for (var i = 0; i < tokens.length; i++) {
    if (i > 0 && tokens[i].spaceBefore) buffer.write(' ');
    buffer.write(tokens[i].text);
  }
  return buffer.toString();
}

/// Wraps [text] into lines strictly on token boundaries using [measureWidth]
/// and returns only the newest two lines (settled line + active line).
///
/// Latin/digit words are atomic tokens and are never split. When a break would
/// leave a single word alone on the new active line, the previous line's last
/// word is carried down with it as long as both lines still fit.
LocalCaptionLayout layoutLocalCaptionText(
  String text, {
  required double maxWidth,
  required double Function(String text) measureWidth,
}) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return LocalCaptionLayout.empty;
  if (maxWidth <= 0) {
    return LocalCaptionLayout(settledLine: '', activeLine: trimmed);
  }
  final tokens = _tokenizeCaption(trimmed);
  if (tokens.isEmpty) return LocalCaptionLayout.empty;

  final widthCache = <String, double>{};
  double measure(List<_CaptionToken> line) {
    final joined = _joinCaptionTokens(line);
    return widthCache.putIfAbsent(joined, () => measureWidth(joined));
  }

  final lines = <List<_CaptionToken>>[];
  var current = <_CaptionToken>[];
  for (final token in tokens) {
    if (current.isEmpty) {
      current.add(token);
      continue;
    }
    final candidate = <_CaptionToken>[...current, token];
    if (measure(candidate) <= maxWidth) {
      current = candidate;
      continue;
    }
    if (current.length >= 2) {
      final shortened = current.sublist(0, current.length - 1);
      final carried = <_CaptionToken>[current.last, token];
      if (measure(shortened) <= maxWidth && measure(carried) <= maxWidth) {
        lines.add(shortened);
        current = carried;
        continue;
      }
    }
    lines.add(current);
    current = <_CaptionToken>[token];
  }
  if (current.isNotEmpty) lines.add(current);

  if (lines.length == 1) {
    return LocalCaptionLayout(
      settledLine: '',
      activeLine: _joinCaptionTokens(lines.single),
    );
  }
  return LocalCaptionLayout(
    settledLine: _joinCaptionTokens(lines[lines.length - 2]),
    activeLine: _joinCaptionTokens(lines.last),
  );
}
