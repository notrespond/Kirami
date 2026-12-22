#include "json.h"

#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>

namespace kjson {
namespace {

void AppendUtf8(std::string& out, unsigned int cp) {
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

int HexDigit(char c) {
  if (c >= '0' && c <= '9') return c - '0';
  if (c >= 'a' && c <= 'f') return c - 'a' + 10;
  if (c >= 'A' && c <= 'F') return c - 'A' + 10;
  return -1;
}

class Parser {
 public:
  explicit Parser(const std::string& input) : s_(input) {}

  bool ParseDocument(Value& out, std::string* error) {
    SkipWs();
    if (!ParseValue(out, 0)) {
      if (error) *error = error_;
      return false;
    }
    SkipWs();
    if (pos_ != s_.size()) {
      if (error) *error = "trailing characters after JSON value";
      return false;
    }
    return true;
  }

 private:
  const std::string& s_;
  size_t pos_ = 0;
  std::string error_;

  void Fail(const char* message) {
    if (error_.empty()) error_ = message;
  }

  void SkipWs() {
    while (pos_ < s_.size()) {
      char c = s_[pos_];
      if (c == ' ' || c == '\t' || c == '\n' || c == '\r') {
        ++pos_;
      } else {
        break;
      }
    }
  }

  bool ParseValue(Value& out, int depth) {
    if (depth > 64) {
      Fail("JSON nesting too deep");
      return false;
    }
    SkipWs();
    if (pos_ >= s_.size()) {
      Fail("unexpected end of JSON");
      return false;
    }
    char c = s_[pos_];
    if (c == '{') return ParseObject(out, depth);
    if (c == '[') return ParseArray(out, depth);
    if (c == '"') {
      out.type = Value::Type::String;
      return ParseString(out.string_value);
    }
    if (c == 't') return ParseLiteral("true", Value::Type::Bool, true, out);
    if (c == 'f') return ParseLiteral("false", Value::Type::Bool, false, out);
    if (c == 'n') return ParseLiteral("null", Value::Type::Null, false, out);
    if (c == '-' || (c >= '0' && c <= '9')) return ParseNumber(out);
    Fail("unexpected character in JSON");
    return false;
  }

  bool ParseLiteral(const char* text, Value::Type type, bool bool_value,
                    Value& out) {
    size_t len = std::strlen(text);
    if (s_.compare(pos_, len, text) != 0) {
      Fail("invalid JSON literal");
      return false;
    }
    pos_ += len;
    out.type = type;
    out.bool_value = bool_value;
    return true;
  }

  bool ParseNumber(Value& out) {
    size_t start = pos_;
    if (s_[pos_] == '-') ++pos_;
    if (pos_ >= s_.size()) {
      Fail("invalid number");
      return false;
    }
    if (s_[pos_] == '0') {
      ++pos_;
    } else if (s_[pos_] >= '1' && s_[pos_] <= '9') {
      while (pos_ < s_.size() && s_[pos_] >= '0' && s_[pos_] <= '9') ++pos_;
    } else {
      Fail("invalid number");
      return false;
    }
    if (pos_ < s_.size() && s_[pos_] == '.') {
      ++pos_;
      if (pos_ >= s_.size() || s_[pos_] < '0' || s_[pos_] > '9') {
        Fail("invalid number fraction");
        return false;
      }
      while (pos_ < s_.size() && s_[pos_] >= '0' && s_[pos_] <= '9') ++pos_;
    }
    if (pos_ < s_.size() && (s_[pos_] == 'e' || s_[pos_] == 'E')) {
      ++pos_;
      if (pos_ < s_.size() && (s_[pos_] == '+' || s_[pos_] == '-')) ++pos_;
      if (pos_ >= s_.size() || s_[pos_] < '0' || s_[pos_] > '9') {
        Fail("invalid number exponent");
        return false;
      }
      while (pos_ < s_.size() && s_[pos_] >= '0' && s_[pos_] <= '9') ++pos_;
    }
    std::string token = s_.substr(start, pos_ - start);
    char* end = nullptr;
    double value = std::strtod(token.c_str(), &end);
    if (!end || *end != '\0' || !std::isfinite(value)) {
      Fail("invalid number value");
      return false;
    }
    out.type = Value::Type::Number;
    out.number_value = value;
    return true;
  }

  bool ParseHex4(unsigned int& out) {
    if (pos_ + 4 > s_.size()) {
      Fail("truncated unicode escape");
      return false;
    }
    unsigned int value = 0;
    for (int i = 0; i < 4; ++i) {
      int d = HexDigit(s_[pos_ + i]);
      if (d < 0) {
        Fail("invalid unicode escape");
        return false;
      }
      value = (value << 4) | static_cast<unsigned int>(d);
    }
    pos_ += 4;
    out = value;
    return true;
  }

  bool ParseString(std::string& out) {
    if (pos_ >= s_.size() || s_[pos_] != '"') {
      Fail("expected string");
      return false;
    }
    ++pos_;
    out.clear();
    while (pos_ < s_.size()) {
      unsigned char c = static_cast<unsigned char>(s_[pos_++]);
      if (c == '"') return true;
      if (c < 0x20) {
        Fail("control character in string");
        return false;
      }
      if (c != '\\') {
        out.push_back(static_cast<char>(c));
        continue;
      }
      if (pos_ >= s_.size()) {
        Fail("truncated escape");
        return false;
      }
      char esc = s_[pos_++];
      switch (esc) {
        case '"': out.push_back('"'); break;
        case '\\': out.push_back('\\'); break;
        case '/': out.push_back('/'); break;
        case 'b': out.push_back('\b'); break;
        case 'f': out.push_back('\f'); break;
        case 'n': out.push_back('\n'); break;
        case 'r': out.push_back('\r'); break;
        case 't': out.push_back('\t'); break;
        case 'u': {
          unsigned int cp = 0;
          if (!ParseHex4(cp)) return false;
          if (cp >= 0xD800 && cp <= 0xDBFF) {
            if (pos_ + 2 > s_.size() || s_[pos_] != '\\' ||
                s_[pos_ + 1] != 'u') {
              Fail("missing low surrogate");
              return false;
            }
            pos_ += 2;
            unsigned int low = 0;
            if (!ParseHex4(low)) return false;
            if (low < 0xDC00 || low > 0xDFFF) {
              Fail("invalid low surrogate");
              return false;
            }
            cp = 0x10000 + ((cp - 0xD800) << 10) + (low - 0xDC00);
          } else if (cp >= 0xDC00 && cp <= 0xDFFF) {
            Fail("unexpected low surrogate");
            return false;
          }
          AppendUtf8(out, cp);
          break;
        }
        default:
          Fail("invalid escape character");
          return false;
      }
    }
    Fail("unterminated string");
    return false;
  }

  bool ParseArray(Value& out, int depth) {
    out.type = Value::Type::Array;
    ++pos_;  // [
    SkipWs();
    if (pos_ < s_.size() && s_[pos_] == ']') {
      ++pos_;
      return true;
    }
    while (true) {
      Value item;
      if (!ParseValue(item, depth + 1)) return false;
      out.array_value.push_back(std::move(item));
      SkipWs();
      if (pos_ >= s_.size()) {
        Fail("unterminated array");
        return false;
      }
      if (s_[pos_] == ']') {
        ++pos_;
        return true;
      }
      if (s_[pos_] != ',') {
        Fail("expected ',' in array");
        return false;
      }
      ++pos_;
    }
  }

  bool ParseObject(Value& out, int depth) {
    out.type = Value::Type::Object;
    ++pos_;  // {
    SkipWs();
    if (pos_ < s_.size() && s_[pos_] == '}') {
      ++pos_;
      return true;
    }
    while (true) {
      SkipWs();
      if (pos_ >= s_.size() || s_[pos_] != '"') {
        Fail("expected object key");
        return false;
      }
      std::string key;
      if (!ParseString(key)) return false;
      SkipWs();
      if (pos_ >= s_.size() || s_[pos_] != ':') {
        Fail("expected ':' after object key");
        return false;
      }
      ++pos_;
      Value value;
      if (!ParseValue(value, depth + 1)) return false;
      out.object_value[std::move(key)] = std::move(value);
      SkipWs();
      if (pos_ >= s_.size()) {
        Fail("unterminated object");
        return false;
      }
      if (s_[pos_] == '}') {
        ++pos_;
        return true;
      }
      if (s_[pos_] != ',') {
        Fail("expected ',' in object");
        return false;
      }
      ++pos_;
    }
  }
};

}  // namespace

bool Parse(const std::string& input, Value& out, std::string* error) {
  Parser parser(input);
  return parser.ParseDocument(out, error);
}

std::string Escape(const std::string& value) {
  std::string out;
  out.reserve(value.size() + 8);
  for (unsigned char c : value) {
    switch (c) {
      case '"': out += "\\\""; break;
      case '\\': out += "\\\\"; break;
      case '\b': out += "\\b"; break;
      case '\f': out += "\\f"; break;
      case '\n': out += "\\n"; break;
      case '\r': out += "\\r"; break;
      case '\t': out += "\\t"; break;
      default:
        if (c < 0x20) {
          char buf[7];
          std::snprintf(buf, sizeof(buf), "\\u%04x", c);
          out += buf;
        } else {
          out.push_back(static_cast<char>(c));
        }
    }
  }
  return out;
}

}  // namespace kjson
