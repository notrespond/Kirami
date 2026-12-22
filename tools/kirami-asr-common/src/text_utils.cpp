#include "text_utils.h"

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

bool IsCjk(uint32_t cp) {
  return (cp >= 0x3400 && cp <= 0x4DBF) || (cp >= 0x4E00 && cp <= 0x9FFF) ||
         (cp >= 0xF900 && cp <= 0xFAFF) || (cp >= 0x20000 && cp <= 0x2FA1F);
}

bool IsSpace(uint32_t cp) {
  return cp == 0x20 || cp == 0x09 || cp == 0x0A || cp == 0x0D || cp == 0x0C ||
         cp == 0x0B || cp == 0x3000;
}

}  // namespace

bool IsValidUtf8(const std::string& bytes) {
  size_t pos = 0;
  while (pos < bytes.size()) {
    uint32_t cp = 0;
    int len = 0;
    if (!DecodeUtf8(bytes, pos, cp, len)) return false;
    pos += static_cast<size_t>(len);
  }
  return true;
}

std::string NormalizeAsrText(const std::string& raw) {
  std::vector<uint32_t> codepoints;
  codepoints.reserve(raw.size());
  size_t pos = 0;
  while (pos < raw.size()) {
    uint32_t cp = 0;
    int len = 0;
    if (!DecodeUtf8(raw, pos, cp, len)) {
      // Input from sherpa-onnx is expected to be valid UTF-8; keep raw bytes
      // fallback-free by treating the byte as Latin-1 replacement.
      cp = static_cast<unsigned char>(raw[pos]);
      len = 1;
    }
    pos += static_cast<size_t>(len);
    if (cp == 0x2581) {  // SentencePiece marker ▁
      cp = 0x20;
    }
    if (IsSpace(cp)) {
      if (!codepoints.empty() && codepoints.back() != 0x20) {
        codepoints.push_back(0x20);
      }
    } else {
      codepoints.push_back(cp);
    }
  }
  while (!codepoints.empty() && codepoints.back() == 0x20) codepoints.pop_back();
  while (!codepoints.empty() && codepoints.front() == 0x20) {
    codepoints.erase(codepoints.begin());
  }

  std::string out;
  for (size_t i = 0; i < codepoints.size(); ++i) {
    uint32_t cp = codepoints[i];
    if (cp == 0x20) {
      // Drop spaces surrounded by CJK on both sides; collapse repeats.
      if (!out.empty() && out.back() == ' ') continue;
      bool prev_cjk = i > 0 && IsCjk(codepoints[i - 1]);
      bool next_cjk = i + 1 < codepoints.size() && IsCjk(codepoints[i + 1]);
      if (prev_cjk && next_cjk) continue;
      if (out.empty()) continue;
      out.push_back(' ');
    } else {
      AppendUtf8(out, cp);
    }
  }
  while (!out.empty() && out.back() == ' ') out.pop_back();
  return out;
}

}  // namespace kasr
