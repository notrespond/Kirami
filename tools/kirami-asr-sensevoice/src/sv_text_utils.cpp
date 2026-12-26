#include "sv_text_utils.h"

#include <cstdint>
#include <vector>

namespace kasr {
namespace {

bool DecodeUtf8(const std::string& s, size_t& pos, uint32_t& cp, int& len) {
  if (pos >= s.size()) return false;
  unsigned char b0 = static_cast<unsigned char>(s[pos]);
  if (b0 < 0x80) {
    cp = b0;
    len = 1;
  } else if ((b0 & 0xE0) == 0xC0) {
    cp = b0 & 0x1F;
    len = 2;
  } else if ((b0 & 0xF0) == 0xE0) {
    cp = b0 & 0x0F;
    len = 3;
  } else if ((b0 & 0xF8) == 0xF0) {
    cp = b0 & 0x07;
    len = 4;
  } else {
    return false;
  }
  if (pos + static_cast<size_t>(len) > s.size()) return false;
  for (int i = 1; i < len; ++i) {
    unsigned char b = static_cast<unsigned char>(s[pos + i]);
    if ((b & 0xC0) != 0x80) return false;
    cp = (cp << 6) | (b & 0x3F);
  }
  if (len == 2 && cp < 0x80) return false;
  if (len == 3 && cp < 0x800) return false;
  if (len == 4 && cp < 0x10000) return false;
  if (cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)) return false;
  return true;
}

void AppendUtf8(std::string& out, uint32_t cp) {
  if (cp <= 0x7F) {
    out.push_back(static_cast<char>(cp));
  } else if (cp <= 0x7FF) {
    out.push_back(static_cast<char>(0xC0 | (cp >> 6)));
    out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
  } else if (cp <= 0xFFFF) {
    out.push_back(static_cast<char>(0xE0 | (cp >> 12)));
    out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
    out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
  } else {
    out.push_back(static_cast<char>(0xF0 | (cp >> 18)));
    out.push_back(static_cast<char>(0x80 | ((cp >> 12) & 0x3F)));
    out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
    out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
  }
}

bool IsKana(uint32_t cp) {
  return (cp >= 0x3040 && cp <= 0x30FF) ||  // Hiragana + Katakana
         (cp >= 0x31F0 && cp <= 0x31FF);    // Katakana Phonetic Extensions
}

bool IsCjkOrKana(uint32_t cp) {
  return IsKana(cp) ||
         (cp >= 0x3400 && cp <= 0x4DBF) ||  // CJK Ext A
         (cp >= 0x4E00 && cp <= 0x9FFF) ||  // CJK Unified
         (cp >= 0xF900 && cp <= 0xFAFF) ||  // CJK Compatibility
         (cp >= 0x20000 && cp <= 0x2FA1F);
}

bool IsHangul(uint32_t cp) {
  return (cp >= 0x1100 && cp <= 0x11FF) || (cp >= 0x3130 && cp <= 0x318F) ||
         (cp >= 0xAC00 && cp <= 0xD7AF);
}

bool IsAsciiDigit(uint32_t cp) { return cp >= '0' && cp <= '9'; }

bool IsAsciiAlpha(uint32_t cp) {
  return (cp >= 'a' && cp <= 'z') || (cp >= 'A' && cp <= 'Z');
}

bool IsWordChar(uint32_t cp) {
  return IsAsciiAlpha(cp) || IsAsciiDigit(cp) || IsCjkOrKana(cp) ||
         IsHangul(cp);
}

bool IsSpace(uint32_t cp) {
  return cp == 0x20 || cp == 0x09 || cp == 0x0A || cp == 0x0D || cp == 0x0C ||
         cp == 0x0B || cp == 0x3000;
}

bool IsTrailingTrimPunct(uint32_t cp) {
  switch (cp) {
    case '.':
    case ',':
    case ';':
    case ':':
    case 0x3001:  // 、
    case 0x3002:  // 。
    case 0xFF0C:  // ，
    case 0xFF0E:  // ．
    case 0xFF1B:  // ；
    case 0xFF1A:  // ：
    case 0x2026:  // …
    case 0x2014:  // —
    case 0x2013:  // –
    case 0x00B7:  // ·
      return true;
    default:
      return false;
  }
}

bool IsClausePunct(uint32_t cp) {
  switch (cp) {
    case ',':
    case ';':
    case ':':
    case '.':
    case '!':
    case '?':
    case 0x3001:  // 、
    case 0x3002:  // 。
    case 0xFF0C:  // ，
    case 0xFF0E:  // ．
    case 0xFF1B:  // ；
    case 0xFF1A:  // ：
    case 0xFF01:  // ！
    case 0xFF1F:  // ？
      return true;
    default:
      return false;
  }
}

bool IsStrippablePunct(uint32_t cp) {
  switch (cp) {
    case '.':
    case ',':
    case ';':
    case ':':
    case '!':
    case '?':
    case '~':
    case 0x3001:  // 、
    case 0x3002:  // 。
    case 0xFF0C:  // ，
    case 0xFF0E:  // ．
    case 0xFF1B:  // ；
    case 0xFF1A:  // ：
    case 0xFF01:  // ！
    case 0xFF1F:  // ？
    case 0x2026:  // …
    case 0x2014:  // —
    case 0x2013:  // –
    case 0xFF5E:  // ～
    case 0x00B7:  // ·
    case 0x300C:  // 「
    case 0x300D:  // 」
    case 0x300E:  // 『
    case 0x300F:  // 』
    case 0x201C:  // “
    case 0x201D:  // ”
    case 0x2018:  // ‘
    case 0x2019:  // ’
      return true;
    default:
      return false;
  }
}

bool IsLangTag(const std::string& tag) {
  return tag == "<|zh|>" || tag == "<|en|>" || tag == "<|ja|>" ||
         tag == "<|ko|>" || tag == "<|yue|>" || tag == "<|nospeech|>" ||
         tag == "<|auto|>";
}

bool IsEventTag(const std::string& tag) {
  return tag == "<|Speech|>" || tag == "<|BGM|>" || tag == "<|Applause|>" ||
         tag == "<|Laughter|>" || tag == "<|Cry|>" || tag == "<|Sneeze|>" ||
         tag == "<|Breath|>" || tag == "<|Cough|>" || tag == "<|Event_UNK|>";
}

bool IsTextNormTag(const std::string& tag) {
  return tag == "<|withitn|>" || tag == "<|woitn|>";
}

}  // namespace

SenseVoiceParsedText ParseAndNormalizeSenseVoice(
    const std::string& raw_with_tags, bool strip_punctuation) {
  SenseVoiceParsedText parsed;
  std::string stripped;
  stripped.reserve(raw_with_tags.size());

  // Extract and remove all <|...|> control/emotion/event/itn tags.
  size_t i = 0;
  while (i < raw_with_tags.size()) {
    if (i + 1 < raw_with_tags.size() && raw_with_tags[i] == '<' &&
        raw_with_tags[i + 1] == '|') {
      size_t end = raw_with_tags.find("|>", i + 2);
      if (end != std::string::npos) {
        std::string tag = raw_with_tags.substr(i, end - i + 2);
        if (IsLangTag(tag)) {
          parsed.lang = tag;
        } else if (IsEventTag(tag)) {
          parsed.event = tag;
        } else if (!IsTextNormTag(tag)) {
          parsed.emotion = tag;
        }
        i = end + 2;
        continue;
      }
    }
    stripped.push_back(raw_with_tags[i]);
    ++i;
  }

  // Decode UTF-8, convert SentencePiece ▁ marker to space, optionally strip
  // punctuation (preserving decimal points and apostrophes inside words).
  std::vector<uint32_t> raw_cps;
  raw_cps.reserve(stripped.size());
  size_t pos = 0;
  while (pos < stripped.size()) {
    uint32_t cp = 0;
    int len = 0;
    if (!DecodeUtf8(stripped, pos, cp, len)) {
      cp = static_cast<unsigned char>(stripped[pos]);
      len = 1;
    }
    pos += static_cast<size_t>(len);
    if (cp == 0x2581) cp = 0x20;
    raw_cps.push_back(cp);
  }

  // Track positions where punctuation was replaced by a clause break so CJK
  // neighbors do not collapse back into one run-on wall of text.
  struct CpItem {
    uint32_t cp;
    bool keep_space;
  };
  std::vector<CpItem> cps;
  cps.reserve(raw_cps.size());
  for (size_t k = 0; k < raw_cps.size(); ++k) {
    uint32_t cp = raw_cps[k];
    // Never leak ellipsis into subtitles regardless of strip_punctuation.
    if (cp == 0x2026) {
      if (!cps.empty() && cps.back().cp != 0x20) {
        cps.push_back({0x20, true});
      }
      continue;
    }
    if (strip_punctuation && IsStrippablePunct(cp)) {
      bool keep_dot = cp == '.' && k > 0 && k + 1 < raw_cps.size() &&
                      IsAsciiDigit(raw_cps[k - 1]) &&
                      IsAsciiDigit(raw_cps[k + 1]);
      if (!keep_dot) {
        bool clause_break = IsClausePunct(cp);
        if (!cps.empty() && cps.back().cp != 0x20) {
          cps.push_back({0x20, clause_break});
        } else if (!cps.empty() && clause_break) {
          cps.back().keep_space = true;
        }
        continue;
      }
    }
    if (IsSpace(cp)) {
      if (!cps.empty() && cps.back().cp != 0x20) {
        cps.push_back({0x20, false});
      }
    } else {
      // Remove stray spaces immediately before clause punctuation.
      if (IsClausePunct(cp) && !cps.empty() && cps.back().cp == 0x20 &&
          !cps.back().keep_space) {
        cps.pop_back();
      }
      cps.push_back({cp, false});
    }
  }
  while (!cps.empty() &&
         (cps.back().cp == 0x20 || IsTrailingTrimPunct(cps.back().cp))) {
    cps.pop_back();
  }
  while (!cps.empty() &&
         (cps.front().cp == 0x20 || IsTrailingTrimPunct(cps.front().cp))) {
    cps.erase(cps.begin());
  }

  std::string out;
  out.reserve(stripped.size());
  size_t word_chars = 0;
  bool has_non_ascii_word = false;
  bool has_kana = false;
  bool has_digit = false;
  for (size_t k = 0; k < cps.size(); ++k) {
    uint32_t cp = cps[k].cp;
    if (cp == 0x20) {
      if (!out.empty() && out.back() == ' ') continue;
      bool prev_cjk = k > 0 && IsCjkOrKana(cps[k - 1].cp);
      bool next_cjk = k + 1 < cps.size() && IsCjkOrKana(cps[k + 1].cp);
      if (prev_cjk && next_cjk && !cps[k].keep_space) continue;
      if (out.empty()) continue;
      out.push_back(' ');
    } else {
      if (IsWordChar(cp)) {
        ++word_chars;
        if (IsKana(cp)) has_kana = true;
        if (IsCjkOrKana(cp) || IsHangul(cp)) has_non_ascii_word = true;
        if (IsAsciiDigit(cp)) has_digit = true;
      }
      AppendUtf8(out, cp);
    }
  }
  while (!out.empty() && out.back() == ' ') out.pop_back();

  bool non_speech_event = !parsed.event.empty() &&
                          parsed.event != "<|Speech|>" &&
                          parsed.event != "<|Event_UNK|>";
  bool single_isolated_latin =
      word_chars == 1 && !has_non_ascii_word && !has_digit;
  bool single_isolated_kana = word_chars == 1 && has_kana;
  if (parsed.lang == "<|nospeech|>" || word_chars == 0 ||
      single_isolated_kana ||
      (non_speech_event && word_chars <= 3) ||
      (single_isolated_latin && parsed.event != "<|Speech|>")) {
    parsed.is_non_speech = true;
    parsed.text.clear();
  } else {
    parsed.text = std::move(out);
  }
  return parsed;
}

}  // namespace kasr
