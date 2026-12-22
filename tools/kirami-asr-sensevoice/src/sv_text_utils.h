#pragma once

#include <string>

namespace kasr {

struct SenseVoiceParsedText {
  std::string lang;
  std::string emotion;
  std::string event;
  std::string text;
  bool is_non_speech = false;
};

// Strips SenseVoice <|...|> control/emotion/event tags, collapses CJK/Kana
// token spacing (preserving English word boundaries and Hangul spacing),
// filters non-speech/BGM-only outputs, and optionally strips punctuation
// (keeping decimal points between digits and apostrophes inside words).
SenseVoiceParsedText ParseAndNormalizeSenseVoice(
    const std::string& raw_with_tags, bool strip_punctuation);

}  // namespace kasr
