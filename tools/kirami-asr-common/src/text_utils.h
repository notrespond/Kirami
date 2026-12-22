#pragma once

#include <string>

namespace kasr {

bool IsValidUtf8(const std::string& bytes);

// Normalizes raw streaming transducer text for subtitle display:
// - SentencePiece "▁" marker becomes whitespace.
// - Whitespace runs collapse to a single space.
// - Spaces between two CJK ideographs are removed (the model emits token-level
//   spaces around every CJK token); spaces between Chinese and Latin text and
//   between Latin words remain.
std::string NormalizeAsrText(const std::string& raw);

}  // namespace kasr
