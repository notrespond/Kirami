#include <windows.h>

#include <algorithm>
#include <string>

#include "json.h"
#include "sensevoice_engine.h"
#include "sidecar_utils.h"
#include "text_utils.h"

namespace {

constexpr const char* kLogPrefix = "kirami-asr-sensevoice";

void Log(const std::string& message) {
  kasr::LogSidecar(kLogPrefix, message);
}

bool IsSupportedLanguage(const std::string& lang) {
  return lang == "auto" || lang == "zh" || lang == "en" || lang == "ja" ||
         lang == "ko" || lang == "yue";
}

}  // namespace

int wmain(int argc, wchar_t** argv) {
  kasr::TuneConsoleEncoding();
  DWORD parent_pid = kasr::ParseParentPidArg(argc, argv);
  kasr::StartParentWatchdog(parent_pid, kLogPrefix);

  kasr::SenseVoiceEngine engine([](const std::string& line) {
    kasr::WriteProtocolLine(line);
  });

  int current_epoch = 0;
  bool stop = false;

  std::string buffered;
  char read_buffer[4096];
  HANDLE stdin_handle = GetStdHandle(STD_INPUT_HANDLE);

  auto handle_line = [&](std::string line) -> bool {
    if (!line.empty() && line.back() == '\r') line.pop_back();
    if (line.size() >= 3 && static_cast<unsigned char>(line[0]) == 0xEF &&
        static_cast<unsigned char>(line[1]) == 0xBB &&
        static_cast<unsigned char>(line[2]) == 0xBF) {
      line.erase(0, 3);
    }
    bool blank = true;
    for (unsigned char c : line) {
      if (c != ' ' && c != '\t' && c != '\r' && c != '\n') {
        blank = false;
        break;
      }
    }
    if (blank) return true;

    if (!kasr::IsValidUtf8(line)) {
      kasr::WriteErrorLine(current_epoch, "INVALID_JSON",
                           "stdin line is not valid UTF-8", false);
      return true;
    }
    kjson::Value value;
    std::string parse_error;
    if (!kjson::Parse(line, value, &parse_error) || !value.IsObject()) {
      kasr::WriteErrorLine(current_epoch, "INVALID_JSON",
                           "invalid JSON: " + parse_error, false);
      return true;
    }
    const std::string type = value.GetString("type");
    const int msg_epoch = value.GetInt("epoch", current_epoch);
    if (type == "start") {
      if (engine.IsStarted()) {
        kasr::WriteErrorLine(msg_epoch, "INVALID_COMMAND",
                             "engine already started", false);
        return true;
      }
      kasr::SenseVoiceConfig config;
      config.epoch = msg_epoch;
      const double pid_value = value.GetDouble("pid", 0.0);
      config.pid = pid_value > 0.0 && pid_value <= 4294967295.0
                       ? static_cast<DWORD>(pid_value)
                       : 0;
      config.model_dir = value.GetString("modelDir");
      config.threads = std::clamp(value.GetInt("threads", 2), 1, 4);
      config.language = value.GetString("language", "auto");
      if (!IsSupportedLanguage(config.language)) {
        config.language = "auto";
      }
      config.prefer_gpu = value.GetBool("preferGpu", true);
      config.strip_punctuation = value.GetBool("stripPunctuation", true);
      config.window_interval_ms =
          std::clamp(value.GetInt("windowIntervalMs", 500), 300, 1500);
      config.pause_ms = std::clamp(value.GetInt("pauseMs", 700), 350, 1500);
      config.max_utterance_ms =
          std::clamp(value.GetInt("maxUtteranceMs", 8000), 3000, 10000);
      config.mode = value.GetString("mode", "wasapi");
      if (config.mode != "lookahead") config.mode = "wasapi";
      if (config.mode == "lookahead") {
        config.media_url = value.GetString("mediaUrl");
        config.backup_url = value.GetString("backupUrl");
        config.libmpv_path = value.GetString("libmpvPath");
        config.user_agent = value.GetString("userAgent");
        config.referer = value.GetString("referer");
        config.cookie = value.GetString("cookie");
        config.start_ms = std::max<int64_t>(
            0, static_cast<int64_t>(value.GetDouble("startMs", 0.0)));
        config.lookahead_ms =
            std::clamp(value.GetInt("lookaheadMs", 25000), 8000, 60000);
        const kjson::Value* headers = value.Find("headers");
        if (headers && headers->type == kjson::Value::Type::Array) {
          for (const auto& item : headers->array_value) {
            if (item.IsString() && !item.string_value.empty()) {
              config.extra_headers.push_back(item.string_value);
            }
          }
        }
        if (config.media_url.empty() || config.libmpv_path.empty()) {
          kasr::WriteErrorLine(
              msg_epoch, "INVALID_COMMAND",
              "lookahead start requires mediaUrl and libmpvPath", false);
          return true;
        }
      }

      if (config.pid == 0 || config.model_dir.empty()) {
        kasr::WriteErrorLine(
            msg_epoch, "INVALID_COMMAND",
            "start requires positive pid and non-empty modelDir", false);
        return true;
      }
      current_epoch = msg_epoch;
      std::string start_error;
      if (!engine.Start(config, &start_error)) {
        kasr::WriteErrorLine(msg_epoch, "INVALID_COMMAND", start_error, false);
      } else {
        Log("start accepted mode=" + config.mode +
            " epoch=" + std::to_string(config.epoch) +
            " pid=" + std::to_string(config.pid) +
            " threads=" + std::to_string(config.threads) +
            " lang=" + config.language +
            " preferGpu=" + (config.prefer_gpu ? "1" : "0") +
            " stripPunct=" + (config.strip_punctuation ? "1" : "0") +
            " lookaheadMs=" + std::to_string(config.lookahead_ms));
      }
      return true;
    }
    if (type == "playback") {
      if (!engine.IsStarted()) return true;
      const int64_t pos_ms = std::max<int64_t>(
          0, static_cast<int64_t>(value.GetDouble("positionMs", 0.0)));
      const bool paused = value.GetBool("paused", false);
      const int lookahead_ms = value.GetInt("lookaheadMs", -1);
      engine.UpdatePlayback(msg_epoch, pos_ms, paused, lookahead_ms);
      return true;
    }
    if (type == "seek") {
      if (!engine.IsStarted()) {
        kasr::WriteErrorLine(msg_epoch, "INVALID_COMMAND",
                             "seek received before start", false);
        return true;
      }
      const int64_t pos_ms = std::max<int64_t>(
          0, static_cast<int64_t>(value.GetDouble("positionMs", 0.0)));
      current_epoch = msg_epoch;
      engine.Seek(msg_epoch, pos_ms);
      Log("seek accepted epoch=" + std::to_string(msg_epoch) +
          " posMs=" + std::to_string(pos_ms));
      return true;
    }
    if (type == "reset") {
      if (!engine.IsStarted()) {
        kasr::WriteErrorLine(msg_epoch, "INVALID_COMMAND",
                             "reset received before start", false);
        return true;
      }
      current_epoch = msg_epoch;
      engine.Reset(msg_epoch);
      return true;
    }
    if (type == "set_language") {
      if (!engine.IsStarted()) {
        kasr::WriteErrorLine(msg_epoch, "INVALID_COMMAND",
                             "set_language received before start", false);
        return true;
      }
      std::string lang = value.GetString("language", "auto");
      if (!IsSupportedLanguage(lang)) {
        lang = "auto";
      }
      engine.SetLanguage(lang);
      Log("set_language accepted lang=" + lang);
      return true;
    }
    if (type == "stop") {
      Log("stop received");
      engine.Stop();
      stop = true;
      return false;
    }
    kasr::WriteErrorLine(msg_epoch, "INVALID_COMMAND",
                         "unknown or missing command type: " + type, false);
    return true;
  };

  while (!stop) {
    DWORD bytes_read = 0;
    BOOL ok = ReadFile(stdin_handle, read_buffer,
                       static_cast<DWORD>(sizeof(read_buffer)), &bytes_read,
                       nullptr);
    if (!ok || bytes_read == 0) {
      if (!ok) {
        DWORD err = GetLastError();
        if (err != ERROR_BROKEN_PIPE && err != ERROR_HANDLE_EOF) {
          Log("stdin read failed error=" + std::to_string(err));
        }
      }
      Log("stdin EOF");
      engine.Stop();
      break;
    }
    buffered.append(read_buffer, bytes_read);
    if (buffered.size() > 1024 * 1024) {
      kasr::WriteErrorLine(current_epoch, "INVALID_JSON",
                           "stdin line exceeds 1 MiB limit", false);
      buffered.clear();
    }
    for (;;) {
      size_t newline = buffered.find('\n');
      if (newline == std::string::npos) break;
      std::string line = buffered.substr(0, newline);
      buffered.erase(0, newline + 1);
      if (!handle_line(std::move(line))) break;
    }
  }

  engine.Stop();
  return 0;
}
