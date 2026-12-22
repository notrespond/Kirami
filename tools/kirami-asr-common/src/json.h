#pragma once

#include <map>
#include <string>
#include <vector>

namespace kjson {

struct Value {
  enum class Type { Null, Bool, Number, String, Array, Object };

  Type type = Type::Null;
  bool bool_value = false;
  double number_value = 0.0;
  std::string string_value;
  std::vector<Value> array_value;
  std::map<std::string, Value> object_value;

  bool IsObject() const { return type == Type::Object; }
  bool IsString() const { return type == Type::String; }
  bool IsNumber() const { return type == Type::Number; }
  bool IsBool() const { return type == Type::Bool; }

  const Value* Find(const std::string& key) const {
    if (type != Type::Object) return nullptr;
    auto it = object_value.find(key);
    return it == object_value.end() ? nullptr : &it->second;
  }

  std::string GetString(const std::string& key,
                        const std::string& fallback = "") const {
    const Value* v = Find(key);
    return (v && v->type == Type::String) ? v->string_value : fallback;
  }

  bool GetBool(const std::string& key, bool fallback = false) const {
    const Value* v = Find(key);
    if (!v) return fallback;
    if (v->type == Type::Bool) return v->bool_value;
    if (v->type == Type::Number) return v->number_value != 0.0;
    return fallback;
  }

  double GetDouble(const std::string& key, double fallback = 0.0) const {
    const Value* v = Find(key);
    if (v && v->type == Type::Number) return v->number_value;
    return fallback;
  }

  int GetInt(const std::string& key, int fallback = 0) const {
    const Value* v = Find(key);
    if (v && v->type == Type::Number) return static_cast<int>(v->number_value);
    return fallback;
  }

  bool Has(const std::string& key) const { return Find(key) != nullptr; }
};

bool Parse(const std::string& input, Value& out, std::string* error = nullptr);

std::string Escape(const std::string& value);

}  // namespace kjson
