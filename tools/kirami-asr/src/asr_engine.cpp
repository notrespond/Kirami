#include "asr_engine.h"

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <filesystem>
#include <vector>

#include "json.h"
#include "sherpa-onnx/c-api/c-api.h"
#include "text_utils.h"

namespace kasr {
namespace {

std::wstring Utf8ToWide(const std::string& value) {
  if (value.empty()) return {};
  int len = MultiByteToWideChar(CP_UTF8, 0, value.data(),
                                static_cast<int>(value.size()), nullptr, 0);
  if (len <= 0) return {};
  std::wstring out(static_cast<size_t>(len), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, value.data(),
                      static_cast<int>(value.size()), out.data(), len);
  return out;
}

std::string FloatJson(float value) {
  char buf[48];
  std::snprintf(buf, sizeof(buf), "%.3f", static_cast<double>(value));
  return buf;
}

// WASAPI process loopback requires Windows 10 build 20348+ / Windows 11.
// RtlGetVersion reports the real OS build regardless of application manifest.
bool GetWindowsBuild(DWORD* major, DWORD* build) {
  HMODULE ntdll = GetModuleHandleW(L"ntdll.dll");
  if (!ntdll) return false;
  using RtlGetVersionFn = LONG(WINAPI*)(PRTL_OSVERSIONINFOW);
  auto fn = reinterpret_cast<RtlGetVersionFn>(
      GetProcAddress(ntdll, "RtlGetVersion"));
  if (!fn) return false;
  RTL_OSVERSIONINFOW info{};
  info.dwOSVersionInfoSize = sizeof(info);
  if (fn(&info) != 0) return false;
  if (major) *major = info.dwMajorVersion;
  if (build) *build = info.dwBuildNumber;
  return true;
}

}  // namespace

AsrEngine::AsrEngine(EmitCallback emit) : emit_(std::move(emit)) {}

AsrEngine::~AsrEngine() { Stop(); }

bool AsrEngine::Start(const StartConfig& config, std::string* error_message) {
  if (started_.exchange(true)) {
    if (error_message) *error_message = "engine already started";
    return false;
  }
  stop_requested_.store(false);
  reset_requested_.store(false);
  epoch_.store(config.epoch);
  {
    std::lock_guard<std::mutex> lock(buffer_mutex_);
    pending_audio_.clear();
    dropped_samples_ = 0;
    capture_failed_ = false;
    capture_error_code_.clear();
    capture_error_message_.clear();
  }
  if (worker_.joinable()) worker_.join();
  worker_ = std::thread(&AsrEngine::WorkerMain, this, config);
  return true;
}

void AsrEngine::Reset(int epoch) {
  if (!started_.load()) return;
  {
    std::lock_guard<std::mutex> lock(buffer_mutex_);
    pending_audio_.clear();
  }
  epoch_.store(epoch);
  reset_requested_.store(true);
  buffer_cv_.notify_all();
}

void AsrEngine::Stop() {
  stop_requested_.store(true);
  buffer_cv_.notify_all();
  if (worker_.joinable()) worker_.join();
  capture_.Stop();
  started_.store(false);
}

void AsrEngine::OnAudio(const float* samples, size_t count) {
  if (!samples || count == 0) return;
  {
    std::lock_guard<std::mutex> lock(buffer_mutex_);
    if (pending_audio_.size() + count > kMaxPendingSamples) {
      size_t drop = pending_audio_.size() + count - kMaxPendingSamples;
      drop = std::min(drop, pending_audio_.size());
      pending_audio_.erase(pending_audio_.begin(),
                           pending_audio_.begin() + static_cast<long>(drop));
      dropped_samples_ += drop;
    }
    pending_audio_.insert(pending_audio_.end(), samples, samples + count);
  }
  buffer_cv_.notify_one();
}

void AsrEngine::OnCaptureError(const std::string& code,
                               const std::string& message) {
  {
    std::lock_guard<std::mutex> lock(buffer_mutex_);
    if (!capture_failed_) {
      capture_failed_ = true;
      capture_error_code_ = code;
      capture_error_message_ = message;
    }
  }
  buffer_cv_.notify_all();
}

void AsrEngine::EmitError(int epoch, const std::string& code,
                          const std::string& message, bool fatal) {
  std::string line =
      "{\"type\":\"error\",\"epoch\":" + std::to_string(epoch) +
      ",\"code\":\"" + kjson::Escape(code) + "\",\"message\":\"" +
      kjson::Escape(message) + "\",\"fatal\":" +
      (fatal ? "true" : "false") + "}";
  if (emit_) emit_(line);
}

void AsrEngine::EmitReady(const StartConfig& config, int epoch,
                          const CaptureFormatInfo& format) {
  std::string line =
      "{\"type\":\"ready\",\"protocol\":1,\"epoch\":" +
      std::to_string(epoch) +
      ",\"sampleRate\":16000,\"model\":\"x-asr-480ms-zh-en-int8-2026-06-05\""
      ",\"threads\":" +
      std::to_string(config.threads) + ",\"endpoint\":{\"rule1\":" +
      FloatJson(config.endpoint.rule1) + ",\"rule2\":" +
      FloatJson(config.endpoint.rule2) + ",\"rule3\":" +
      FloatJson(config.endpoint.rule3) + "},\"capture\":{\"sampleRate\":" +
      std::to_string(format.sampleRate) + ",\"channels\":" +
      std::to_string(format.channels) + ",\"bits\":" +
      std::to_string(format.bits) + ",\"bufferMs\":" +
      std::to_string(format.bufferDurationMs) + ",\"float\":" +
      (format.isFloat ? "true" : "false") + ",\"direct16k\":" +
      (format.direct16k ? "true" : "false") + ",\"autoConverted\":" +
      (format.autoConverted ? "true" : "false") + "}}";
  if (emit_) emit_(line);
}

void AsrEngine::WorkerMain(StartConfig config) {
  const auto startup_started = std::chrono::steady_clock::now();
  auto log = [](const std::string& msg) {
    std::fprintf(stderr, "[kirami-asr] %s\n", msg.c_str());
  };
  auto finish_failure = [&](const std::string& code, const std::string& msg) {
    EmitError(config.epoch, code, msg, true);
    std::string text = "fatal " + code + ": " + msg;
    log(text);
    started_.store(false);
  };

  if (config.pid == 0) {
    finish_failure("INVALID_COMMAND", "pid must be a positive process id");
    return;
  }

  DWORD os_major = 0;
  DWORD os_build = 0;
  if (!GetWindowsBuild(&os_major, &os_build) || os_major < 10 ||
      os_build < 20348) {
    finish_failure("UNSUPPORTED_OS",
                   "WASAPI process loopback requires Windows 10 build 20348+ "
                   "(detected major=" +
                       std::to_string(os_major) +
                       " build=" + std::to_string(os_build) + ")");
    return;
  }
  if (config.model_dir.empty()) {
    finish_failure("MODEL_FILES_MISSING", "modelDir is empty");
    return;
  }

  // Fast target existence check; access denied is tolerated because process
  // loopback itself only needs the PID.
  HANDLE target_handle =
      OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, config.pid);
  if (!target_handle) {
    DWORD err = GetLastError();
    if (err == ERROR_INVALID_PARAMETER) {
      finish_failure("TARGET_PROCESS_NOT_FOUND",
                     "target process does not exist (pid=" +
                         std::to_string(config.pid) + ")");
      return;
    }
  } else {
    CloseHandle(target_handle);
  }

  std::error_code ec;
  const std::filesystem::path model_dir_fs(Utf8ToWide(config.model_dir));
  if (!std::filesystem::is_directory(model_dir_fs, ec)) {
    finish_failure("MODEL_FILES_MISSING",
                   "modelDir is not a directory: " + config.model_dir);
    return;
  }
  for (const char* name :
       {"encoder.int8.onnx", "decoder.onnx", "joiner.int8.onnx", "tokens.txt"}) {
    const auto file = model_dir_fs / std::filesystem::path(name);
    if (!std::filesystem::is_regular_file(file, ec) ||
        std::filesystem::file_size(file, ec) == 0) {
      finish_failure("MODEL_FILES_MISSING",
                     std::string("missing or empty model file: ") + name);
      return;
    }
  }

  wchar_t previous_cwd[MAX_PATH * 4];
  DWORD cwd_len = GetCurrentDirectoryW(
      static_cast<DWORD>(std::size(previous_cwd)), previous_cwd);
  const std::wstring cwd_previous =
      cwd_len > 0 ? std::wstring(previous_cwd, cwd_len) : std::wstring();
  if (!SetCurrentDirectoryW(model_dir_fs.c_str())) {
    finish_failure("MODEL_LOAD_FAILED",
                   "failed to enter model directory");
    return;
  }

  SherpaOnnxOnlineRecognizerConfig recognizer_config{};
  recognizer_config.feat_config.sample_rate = 16000;
  recognizer_config.feat_config.feature_dim = 80;
  // Relative filenames + cwd avoids Windows ANSI-path issues for sherpa's
  // narrow-string file open calls when the user profile contains non-ASCII.
  recognizer_config.model_config.transducer.encoder = "encoder.int8.onnx";
  recognizer_config.model_config.transducer.decoder = "decoder.onnx";
  recognizer_config.model_config.transducer.joiner = "joiner.int8.onnx";
  recognizer_config.model_config.tokens = "tokens.txt";
  recognizer_config.model_config.provider = "cpu";
  recognizer_config.model_config.num_threads = std::clamp(config.threads, 1, 4);
  recognizer_config.model_config.debug = 0;
  recognizer_config.decoding_method = config.decoding_method.c_str();
  if (config.decoding_method == "modified_beam_search") {
    recognizer_config.max_active_paths =
        std::clamp(config.max_active_paths, 1, 8);
  }
  recognizer_config.enable_endpoint = 1;
  recognizer_config.rule1_min_trailing_silence = config.endpoint.rule1;
  recognizer_config.rule2_min_trailing_silence = config.endpoint.rule2;
  recognizer_config.rule3_min_utterance_length = config.endpoint.rule3;

  log("decoding=" + config.decoding_method + " max_active_paths=" +
      std::to_string(recognizer_config.max_active_paths) + " threads=" +
      std::to_string(recognizer_config.model_config.num_threads));
  const auto load_started = std::chrono::steady_clock::now();
  const SherpaOnnxOnlineRecognizer* recognizer =
      SherpaOnnxCreateOnlineRecognizer(&recognizer_config);
  const auto load_finished = std::chrono::steady_clock::now();
  if (!recognizer) {
    if (!cwd_previous.empty()) SetCurrentDirectoryW(cwd_previous.c_str());
    finish_failure("MODEL_LOAD_FAILED",
                   "SherpaOnnxCreateOnlineRecognizer returned null");
    return;
  }
  double load_ms =
      std::chrono::duration<double, std::milli>(load_finished - load_started)
          .count();
  log("recognizer loaded in " + std::to_string(load_ms) + " ms");

  const SherpaOnnxOnlineStream* stream =
      SherpaOnnxCreateOnlineStream(recognizer);
  if (!stream) {
    SherpaOnnxDestroyOnlineRecognizer(recognizer);
    if (!cwd_previous.empty()) SetCurrentDirectoryW(cwd_previous.c_str());
    finish_failure("MODEL_LOAD_FAILED",
                   "SherpaOnnxCreateOnlineStream returned null");
    return;
  }

  if (stop_requested_.load()) {
    SherpaOnnxDestroyOnlineStream(stream);
    SherpaOnnxDestroyOnlineRecognizer(recognizer);
    if (!cwd_previous.empty()) SetCurrentDirectoryW(cwd_previous.c_str());
    started_.store(false);
    return;
  }

  CaptureFormatInfo format_info;
  std::string capture_code;
  std::string capture_message;
  bool capture_ok = capture_.Start(
      config.pid,
      [this](const float* samples, size_t count) {
        OnAudio(samples, count);
      },
      [this](const std::string& code, const std::string& message) {
        OnCaptureError(code, message);
      },
      &format_info, &capture_code, &capture_message);
  if (!capture_ok) {
    SherpaOnnxDestroyOnlineStream(stream);
    SherpaOnnxDestroyOnlineRecognizer(recognizer);
    if (!cwd_previous.empty()) SetCurrentDirectoryW(cwd_previous.c_str());
    finish_failure(capture_code.empty() ? "AUDIO_INIT_FAILED" : capture_code,
                   capture_message.empty() ? "audio capture init failed"
                                           : capture_message);
    return;
  }

  double startup_ms =
      std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() -
                                               startup_started)
          .count();
  log("capture started: rate=" + std::to_string(format_info.sampleRate) +
      " ch=" + std::to_string(format_info.channels) +
      " bits=" + std::to_string(format_info.bits) +
      " buffer_ms=" + std::to_string(format_info.bufferDurationMs) +
      " float=" + (format_info.isFloat ? "1" : "0") +
      " direct16k=" + (format_info.direct16k ? "1" : "0") +
      " autoConverted=" + (format_info.autoConverted ? "1" : "0") +
      " startup_ms=" + std::to_string(startup_ms));
  EmitReady(config, config.epoch, format_info);

  int current_epoch = config.epoch;
  int64_t seq = 0;
  int sentence_id = 1;
  std::string last_partial;
  bool stream_has_audio = false;
  const size_t kFeedChunkSamples = 1280;  // at most 80 ms per AcceptWaveform
  std::vector<float> chunk;
  chunk.reserve(kFeedChunkSamples);
  uint64_t feed_calls = 0;
  uint64_t feed_samples = 0;
  uint64_t decode_calls = 0;
  double decode_total_ms = 0.0;
  double decode_max_ms = 0.0;

  for (;;) {
    if (stop_requested_.load()) break;

    bool did_reset = false;
    bool capture_error = false;
    bool idle_flush = false;
    std::string err_code;
    std::string err_msg;
    {
      std::unique_lock<std::mutex> lock(buffer_mutex_);
      auto ready = [&] {
        return stop_requested_.load() || reset_requested_.load() ||
               capture_failed_ || !pending_audio_.empty();
      };
      if (stream_has_audio) {
        buffer_cv_.wait_for(lock, std::chrono::milliseconds(120), ready);
      } else {
        buffer_cv_.wait(lock, ready);
      }
      if (stop_requested_.load()) break;
      if (capture_failed_) {
        capture_error = true;
        err_code = capture_error_code_;
        err_msg = capture_error_message_;
      } else if (reset_requested_.load()) {
        reset_requested_.store(false);
        pending_audio_.clear();
        did_reset = true;
        current_epoch = epoch_.load();
      } else if (pending_audio_.empty()) {
        if (!stream_has_audio) continue;
        // Flush trailing right-context samples when WASAPI stops sending audio
        // during silence gaps or at end of speech/video without calling
        // InputFinished on the reused online stream.
        chunk.assign(kFeedChunkSamples, 0.0f);
        idle_flush = true;
      } else {
        size_t take = std::min<size_t>(pending_audio_.size(),
                                       kFeedChunkSamples);
        chunk.assign(pending_audio_.begin(),
                     pending_audio_.begin() + static_cast<long>(take));
        pending_audio_.erase(
            pending_audio_.begin(),
            pending_audio_.begin() + static_cast<long>(take));
      }
    }
    if (capture_error) {
      EmitError(current_epoch, err_code.empty() ? "AUDIO_CAPTURE_LOST"
                                                : err_code,
                err_msg.empty() ? "audio capture failed" : err_msg, true);
      std::string text = "capture lost: " + err_code + " " + err_msg;
      log(text);
      break;
    }
    if (did_reset) {
      SherpaOnnxOnlineStreamReset(recognizer, stream);
      last_partial.clear();
      stream_has_audio = false;
      seq = 0;
      sentence_id = 1;
      log("reset epoch=" + std::to_string(current_epoch));
      continue;
    }

    const int epoch_for_chunk = epoch_.load();
    if (epoch_for_chunk != current_epoch) {
      current_epoch = epoch_for_chunk;
      SherpaOnnxOnlineStreamReset(recognizer, stream);
      last_partial.clear();
      stream_has_audio = false;
      seq = 0;
      sentence_id = 1;
      {
        std::lock_guard<std::mutex> lock(buffer_mutex_);
        pending_audio_.clear();
        reset_requested_.store(false);
      }
      continue;
    }

    if (!idle_flush) stream_has_audio = true;
    ++feed_calls;
    feed_samples += chunk.size();
    SherpaOnnxOnlineStreamAcceptWaveform(
        stream, 16000, chunk.data(), static_cast<int32_t>(chunk.size()));
    while (SherpaOnnxIsOnlineStreamReady(recognizer, stream)) {
      const auto decode_started = std::chrono::steady_clock::now();
      SherpaOnnxDecodeOnlineStream(recognizer, stream);
      const double decode_ms =
          std::chrono::duration<double, std::milli>(
              std::chrono::steady_clock::now() - decode_started)
              .count();
      ++decode_calls;
      decode_total_ms += decode_ms;
      if (decode_ms > decode_max_ms) decode_max_ms = decode_ms;
    }

    // If a reset arrived while we were decoding, never emit stale results.
    if (reset_requested_.load() || epoch_.load() != epoch_for_chunk) {
      current_epoch = epoch_.load();
      reset_requested_.store(false);
      SherpaOnnxOnlineStreamReset(recognizer, stream);
      last_partial.clear();
      stream_has_audio = false;
      seq = 0;
      sentence_id = 1;
      {
        std::lock_guard<std::mutex> lock(buffer_mutex_);
        pending_audio_.clear();
      }
      continue;
    }

    const SherpaOnnxOnlineRecognizerResult* result =
        SherpaOnnxGetOnlineStreamResult(recognizer, stream);
    std::string raw = (result && result->text) ? result->text : "";
    if (result) SherpaOnnxDestroyOnlineRecognizerResult(result);
    std::string normalized = NormalizeAsrText(raw);
    const bool endpoint =
        SherpaOnnxOnlineStreamIsEndpoint(recognizer, stream) != 0;

    if (endpoint) {
      if (!normalized.empty()) {
        ++seq;
        std::string line =
            "{\"type\":\"final\",\"epoch\":" +
            std::to_string(current_epoch) + ",\"seq\":" +
            std::to_string(seq) + ",\"sentenceId\":" +
            std::to_string(sentence_id) + ",\"text\":\"" +
            kjson::Escape(normalized) + "\"}";
        if (emit_) emit_(line);
        ++sentence_id;
      }
      SherpaOnnxOnlineStreamReset(recognizer, stream);
      last_partial.clear();
      stream_has_audio = false;
    } else if (!normalized.empty() && normalized != last_partial) {
      ++seq;
      std::string line =
          "{\"type\":\"partial\",\"epoch\":" +
          std::to_string(current_epoch) + ",\"seq\":" +
          std::to_string(seq) + ",\"sentenceId\":" +
          std::to_string(sentence_id) + ",\"text\":\"" +
          kjson::Escape(normalized) + "\"}";
      if (emit_) emit_(line);
      last_partial = normalized;
    }
  }

  uint64_t dropped_samples = 0;
  {
    std::lock_guard<std::mutex> lock(buffer_mutex_);
    dropped_samples = dropped_samples_;
  }
  {
    char stats[256];
    std::snprintf(stats, sizeof(stats),
                  "feed_calls=%llu avg_feed_samples=%.1f decode_calls=%llu "
                  "avg_decode_ms=%.2f max_decode_ms=%.2f dropped_samples=%llu",
                  static_cast<unsigned long long>(feed_calls),
                  feed_calls > 0 ? static_cast<double>(feed_samples) /
                                       static_cast<double>(feed_calls)
                                 : 0.0,
                  static_cast<unsigned long long>(decode_calls),
                  decode_calls > 0 ? decode_total_ms /
                                         static_cast<double>(decode_calls)
                                   : 0.0,
                  decode_max_ms,
                  static_cast<unsigned long long>(dropped_samples));
    log(std::string("engine stats: ") + stats);
  }
  capture_.Stop();
  SherpaOnnxDestroyOnlineStream(stream);
  SherpaOnnxDestroyOnlineRecognizer(recognizer);
  if (!cwd_previous.empty()) SetCurrentDirectoryW(cwd_previous.c_str());
  started_.store(false);
  log("engine stopped");
}

}  // namespace kasr
