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

constexpr int kSampleRate = 16000;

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

void ComputeLookaheadCueBounds(
    const SherpaOnnxOnlineRecognizerResult* result, int64_t utterance_base_ms,
    int64_t raw_end_ms, int64_t* out_start_ms, int64_t* out_end_ms,
    bool* out_used_ts) {
  int64_t start_ms = std::max<int64_t>(0, utterance_base_ms);
  int64_t end_ms = std::max<int64_t>(start_ms + 200, raw_end_ms);
  bool used_ts = false;
  if (result && result->timestamps && result->count > 0) {
    const float first_s = result->timestamps[0];
    const float last_s = result->timestamps[result->count - 1];
    if (first_s >= 0.0f && last_s >= first_s) {
      const int64_t t0_ms = static_cast<int64_t>(first_s * 1000.0f);
      const int64_t t1_ms = static_cast<int64_t>(last_s * 1000.0f);
      const int64_t candidate_start =
          utterance_base_ms + std::max<int64_t>(0, t0_ms - 80);
      const int64_t candidate_end =
          utterance_base_ms + t1_ms + 260;
      if (candidate_start < raw_end_ms) {
        start_ms = std::max<int64_t>(utterance_base_ms, candidate_start);
        end_ms = std::min<int64_t>(
            std::max<int64_t>(start_ms + 200, raw_end_ms),
            std::max<int64_t>(start_ms + 200, candidate_end));
        used_ts = true;
      }
    }
  }
  if (out_start_ms) *out_start_ms = start_ms;
  if (out_end_ms) *out_end_ms = end_ms;
  if (out_used_ts) *out_used_ts = used_ts;
}

struct LookaheadCuePiece {
  int64_t start_ms = 0;
  int64_t end_ms = 0;
  std::string text;
};

bool StartsWithSpMarker(const char* tok) {
  if (!tok) return false;
  if (tok[0] == ' ' || tok[0] == '\t') return true;
  const unsigned char* u = reinterpret_cast<const unsigned char*>(tok);
  return u[0] == 0xE2 && u[1] == 0x96 && u[2] == 0x81;  // U+2581 ▁
}

std::string TrimTokenLead(const char* tok) {
  if (!tok) return {};
  size_t off = 0;
  while (tok[off] != '\0') {
    const unsigned char* u =
        reinterpret_cast<const unsigned char*>(tok + off);
    if (u[0] == ' ' || u[0] == '\t') {
      ++off;
    } else if (u[0] == 0xE2 && u[1] == 0x96 && u[2] == 0x81) {
      off += 3;
    } else {
      break;
    }
  }
  return std::string(tok + off);
}

bool IsAsciiWordByte(unsigned char c) {
  return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
         (c >= '0' && c <= '9') || c == '\'' || c == '-';
}

bool IsTrailingParticle(const std::string& tok) {
  static const char* const kParticles[] = {
      "了", "啊", "呀", "吗", "呢", "吧", "啦", "嘛", "哦", "哇", "哈", "嗯", "呃"};
  for (const char* p : kParticles) {
    if (tok == p) return true;
  }
  return false;
}

size_t CountVisibleCodepoints(const std::string& s) {
  size_t count = 0;
  for (size_t i = 0; i < s.size(); ++i) {
    const unsigned char b = static_cast<unsigned char>(s[i]);
    if (b == ' ' || b == '\t') continue;
    if (b == 0xE2 && i + 2 < s.size() &&
        static_cast<unsigned char>(s[i + 1]) == 0x96 &&
        static_cast<unsigned char>(s[i + 2]) == 0x81) {
      i += 2;
      continue;
    }
    if ((b & 0xC0) != 0x80) ++count;
  }
  return count;
}

std::vector<LookaheadCuePiece> SplitLookaheadResultByPauses(
    const SherpaOnnxOnlineRecognizerResult* result,
    const std::string& fallback_normalized, int64_t utterance_base_ms,
    int64_t raw_end_ms, bool* out_used_ts) {
  constexpr float kPauseSplitSec = 0.36f;
  constexpr float kEnPauseSplitSec = 0.50f;
  constexpr float kStrongPauseSplitSec = 0.60f;
  constexpr float kTrailLookaheadGapSec = 0.25f;
  constexpr size_t kMinChunkChars = 3;

  if (!result || !result->tokens_arr || !result->timestamps ||
      result->count <= 1) {
    int64_t s = utterance_base_ms;
    int64_t e = raw_end_ms;
    bool used = false;
    ComputeLookaheadCueBounds(result, utterance_base_ms, raw_end_ms, &s, &e,
                              &used);
    if (out_used_ts) *out_used_ts = used;
    if (fallback_normalized.empty()) return {};
    return {{s, e, fallback_normalized}};
  }

  const int32_t n = result->count;
  std::vector<int32_t> bounds;
  bounds.push_back(0);
  for (int32_t i = 1; i < n; ++i) {
    const float prev_t = result->timestamps[i - 1];
    const float curr_t = result->timestamps[i];
    if (prev_t < 0.0f || curr_t < prev_t) continue;
    const float gap = curr_t - prev_t;
    if (gap < kPauseSplitSec) continue;

    const char* prev_raw = result->tokens_arr[i - 1] ? result->tokens_arr[i - 1] : "";
    const char* curr_raw = result->tokens_arr[i] ? result->tokens_arr[i] : "";
    const std::string prev_trim = TrimTokenLead(prev_raw);
    const std::string curr_trim = TrimTokenLead(curr_raw);
    if (prev_trim.empty() || curr_trim.empty()) continue;

    // Never split inside an English/Latin word or contraction.
    const bool prev_ascii =
        IsAsciiWordByte(static_cast<unsigned char>(prev_trim.back()));
    const bool curr_ascii =
        IsAsciiWordByte(static_cast<unsigned char>(curr_trim.front()));
    if (!StartsWithSpMarker(curr_raw) && prev_ascii && curr_ascii) {
      continue;
    }
    // English stress pacing naturally reaches ~0.36s; require a clearer pause.
    if (prev_ascii && curr_ascii && gap < kEnPauseSplitSec) {
      continue;
    }

    // Keep trailing CJK modal particles attached to the preceding clause.
    if (!prev_ascii && IsTrailingParticle(curr_trim)) {
      const float next_gap = (i + 1 < n && result->timestamps[i + 1] >= curr_t)
                                 ? (result->timestamps[i + 1] - curr_t)
                                 : 1.0f;
      if (next_gap >= kTrailLookaheadGapSec) continue;
    }

    bounds.push_back(i);
  }
  bounds.push_back(n);

  auto span_visible_chars = [&](int32_t a, int32_t b) {
    size_t total = 0;
    for (int32_t j = a; j < b; ++j) {
      if (result->tokens_arr[j]) {
        total += CountVisibleCodepoints(result->tokens_arr[j]);
      }
    }
    return total;
  };

  // Merge tiny orphan fragments when adjacent pause is below strong threshold.
  bool merged = true;
  while (merged && bounds.size() > 2) {
    merged = false;
    const size_t spans = bounds.size() - 1;
    for (size_t s = 0; s < spans; ++s) {
      const size_t vis = span_visible_chars(bounds[s], bounds[s + 1]);
      if (vis >= kMinChunkChars) continue;
      const float left_gap =
          (s > 0) ? (result->timestamps[bounds[s]] -
                     result->timestamps[bounds[s] - 1])
                  : 999.0f;
      const float right_gap =
          (s + 1 < spans) ? (result->timestamps[bounds[s + 1]] -
                             result->timestamps[bounds[s + 1] - 1])
                          : 999.0f;
      const float min_gap = std::min(left_gap, right_gap);
      if (min_gap >= kStrongPauseSplitSec) continue;
      if (left_gap <= right_gap && s > 0) {
        bounds.erase(bounds.begin() + static_cast<long>(s));
      } else if (s + 1 < spans) {
        bounds.erase(bounds.begin() + static_cast<long>(s + 1));
      } else {
        continue;
      }
      merged = true;
      break;
    }
  }

  struct RawPiece {
    int64_t start_ms;
    int64_t end_cand_ms;
    std::string text;
  };
  std::vector<RawPiece> raw_pieces;
  raw_pieces.reserve(bounds.size() - 1);
  for (size_t s = 0; s + 1 < bounds.size(); ++s) {
    const int32_t a = bounds[s];
    const int32_t b = bounds[s + 1];
    std::string joined;
    for (int32_t j = a; j < b; ++j) {
      if (result->tokens_arr[j]) joined += result->tokens_arr[j];
    }
    std::string text = NormalizeAsrText(joined);
    if (text.empty()) continue;
    const float t0 = std::max(0.0f, result->timestamps[a]);
    const float t1 = std::max(t0, result->timestamps[b - 1]);
    const int64_t start_ms =
        utterance_base_ms +
        std::max<int64_t>(0, static_cast<int64_t>(t0 * 1000.0f) - 80);
    const int64_t end_cand_ms =
        utterance_base_ms + static_cast<int64_t>(t1 * 1000.0f) + 260;
    raw_pieces.push_back({start_ms, end_cand_ms, std::move(text)});
  }

  if (raw_pieces.empty()) {
    int64_t s = utterance_base_ms;
    int64_t e = raw_end_ms;
    bool used = false;
    ComputeLookaheadCueBounds(result, utterance_base_ms, raw_end_ms, &s, &e,
                              &used);
    if (out_used_ts) *out_used_ts = used;
    if (fallback_normalized.empty()) return {};
    return {{s, e, fallback_normalized}};
  }

  std::vector<LookaheadCuePiece> out;
  out.reserve(raw_pieces.size());
  for (size_t i = 0; i < raw_pieces.size(); ++i) {
    const int64_t s = std::max<int64_t>(utterance_base_ms, raw_pieces[i].start_ms);
    const int64_t hard_cap =
        (i + 1 < raw_pieces.size())
            ? std::max<int64_t>(s + 1, raw_pieces[i + 1].start_ms)
            : std::max<int64_t>(s + 200, raw_end_ms);
    const int64_t desired_end =
        std::max<int64_t>(s + 120, raw_pieces[i].end_cand_ms);
    const int64_t e = std::min(hard_cap, desired_end);
    out.push_back({s, e, std::move(raw_pieces[i].text)});
  }
  if (out_used_ts) *out_used_ts = true;
  return out;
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
  seek_requested_.store(false);
  is_lookahead_.store(config.mode == "lookahead");
  playback_pos_ms_.store(std::max<int64_t>(0, config.start_ms));
  playback_paused_.store(false);
  lookahead_ms_.store(std::clamp(config.lookahead_ms, 8000, 60000));
  epoch_.store(config.epoch);
  {
    std::lock_guard<std::mutex> lock(buffer_mutex_);
    pending_audio_.clear();
    lookahead_eof_ = false;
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

void AsrEngine::Seek(int epoch, int64_t position_ms) {
  epoch_.store(epoch);
  seek_target_ms_.store(std::max<int64_t>(0, position_ms));
  playback_pos_ms_.store(std::max<int64_t>(0, position_ms));
  seek_requested_.store(true);
  {
    std::lock_guard<std::mutex> lock(buffer_mutex_);
    pending_audio_.clear();
    lookahead_eof_ = false;
  }
  buffer_cv_.notify_all();
}

void AsrEngine::UpdatePlayback(int epoch, int64_t position_ms, bool paused,
                               int lookahead_ms) {
  if (epoch < epoch_.load()) return;
  playback_pos_ms_.store(std::max<int64_t>(0, position_ms));
  playback_paused_.store(paused);
  if (lookahead_ms > 0) {
    lookahead_ms_.store(std::clamp(lookahead_ms, 8000, 60000));
  }
  buffer_cv_.notify_all();
}

void AsrEngine::Stop() {
  stop_requested_.store(true);
  buffer_cv_.notify_all();
  capture_.Stop();
  feeder_.Stop();
  if (worker_.joinable()) worker_.join();
  started_.store(false);
  is_lookahead_.store(false);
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

void AsrEngine::OnLookaheadAudio(uint64_t gen, const float* samples,
                                 size_t count) {
  if (!samples || count == 0 || stop_requested_.load()) return;
  size_t offset = 0;
  while (offset < count) {
    std::unique_lock<std::mutex> lock(buffer_mutex_);
    buffer_cv_.wait(lock, [&] {
      return stop_requested_.load() || reset_requested_.load() ||
             seek_requested_.load() || !feeder_.IsGenActive(gen) ||
             pending_audio_.size() < kMaxLookaheadPendingSamples;
    });
    if (stop_requested_.load() || reset_requested_.load() ||
        seek_requested_.load() || !feeder_.IsGenActive(gen)) {
      return;
    }
    const size_t space = kMaxLookaheadPendingSamples - pending_audio_.size();
    const size_t take = std::min(space, count - offset);
    pending_audio_.insert(pending_audio_.end(), samples + offset,
                          samples + offset + take);
    offset += take;
    lock.unlock();
    buffer_cv_.notify_one();
  }
}

void AsrEngine::OnLookaheadEof(uint64_t gen) {
  {
    std::lock_guard<std::mutex> lock(buffer_mutex_);
    if (!feeder_.IsGenActive(gen)) return;
    lookahead_eof_ = true;
  }
  buffer_cv_.notify_all();
}

void AsrEngine::OnLookaheadError(uint64_t gen, const std::string& code,
                                 const std::string& message) {
  {
    std::lock_guard<std::mutex> lock(buffer_mutex_);
    if (!feeder_.IsGenActive(gen)) return;
    if (!capture_failed_) {
      capture_failed_ = true;
      capture_error_code_ = code;
      capture_error_message_ = message;
    }
  }
  buffer_cv_.notify_all();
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
      std::to_string(epoch) + ",\"mode\":\"" +
      kjson::Escape(config.mode) +
      "\",\"capabilities\":[\"lookahead\"],\"backend\":\"cpu\""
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

void AsrEngine::EmitHorizon(int epoch, int64_t decoded_ms, int64_t inferred_ms,
                            bool eof) {
  if (!emit_) return;
  emit_("{\"type\":\"horizon\",\"epoch\":" + std::to_string(epoch) +
        ",\"decodedMs\":" + std::to_string(decoded_ms) +
        ",\"inferredMs\":" + std::to_string(inferred_ms) +
        ",\"eof\":" + (eof ? "true" : "false") + "}");
}

void AsrEngine::WorkerMain(StartConfig config) {
  const bool lookahead = config.mode == "lookahead";
  const auto startup_started = std::chrono::steady_clock::now();
  auto log = [](const std::string& msg) {
    std::fprintf(stderr, "[kirami-asr] %s\n", msg.c_str());
    std::fflush(stderr);
  };
  auto finish_failure = [&](const std::string& code, const std::string& msg) {
    EmitError(config.epoch, code, msg, true);
    log("fatal " + code + ": " + msg);
    started_.store(false);
    is_lookahead_.store(false);
  };

  if (config.pid == 0) {
    finish_failure("INVALID_COMMAND", "pid must be a positive process id");
    return;
  }

  if (!lookahead) {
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
  }
  if (config.model_dir.empty()) {
    finish_failure("MODEL_FILES_MISSING", "modelDir is empty");
    return;
  }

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
    finish_failure("MODEL_LOAD_FAILED", "failed to enter model directory");
    return;
  }

  SherpaOnnxOnlineRecognizerConfig recognizer_config{};
  recognizer_config.feat_config.sample_rate = kSampleRate;
  recognizer_config.feat_config.feature_dim = 80;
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
  recognizer_config.rule2_min_trailing_silence =
      lookahead ? std::min(config.endpoint.rule2, 0.65f)
                : config.endpoint.rule2;
  recognizer_config.rule3_min_utterance_length = config.endpoint.rule3;

  log("decoding=" + config.decoding_method + " mode=" + config.mode +
      " max_active_paths=" +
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
    is_lookahead_.store(false);
    return;
  }

  bool backup_url_tried = false;
  auto start_lookahead_url = [&](const std::string& url, int64_t start_at_ms,
                                 std::string* out_code,
                                 std::string* out_msg) -> bool {
    MpvFeederConfig feeder_cfg;
    feeder_cfg.libmpv_path = config.libmpv_path;
    feeder_cfg.media_url = url;
    feeder_cfg.user_agent = config.user_agent;
    feeder_cfg.referer = config.referer;
    feeder_cfg.cookie = config.cookie;
    feeder_cfg.extra_headers = config.extra_headers;
    feeder_cfg.start_ms = start_at_ms;
    feeder_.SetAbortCallback([this]() { buffer_cv_.notify_all(); });
    return feeder_.Start(
        feeder_cfg,
        [this](uint64_t gen, const float* samples, size_t count) {
          OnLookaheadAudio(gen, samples, count);
        },
        [this](uint64_t gen) { OnLookaheadEof(gen); },
        [this](uint64_t gen, const std::string& code,
               const std::string& message) {
          OnLookaheadError(gen, code, message);
        },
        out_code, out_msg);
  };

  CaptureFormatInfo format_info;
  std::string capture_code;
  std::string capture_message;
  if (lookahead) {
    bool feeder_ok = start_lookahead_url(config.media_url, config.start_ms,
                                         &capture_code, &capture_message);
    if (!feeder_ok && !config.backup_url.empty()) {
      backup_url_tried = true;
      log("primary lookahead url failed; trying backup");
      feeder_ok = start_lookahead_url(config.backup_url, config.start_ms,
                                      &capture_code, &capture_message);
    }
    if (!feeder_ok) {
      SherpaOnnxDestroyOnlineStream(stream);
      SherpaOnnxDestroyOnlineRecognizer(recognizer);
      if (!cwd_previous.empty()) SetCurrentDirectoryW(cwd_previous.c_str());
      finish_failure(
          capture_code.empty() ? "LOOKAHEAD_OPEN_FAILED" : capture_code,
          capture_message.empty() ? "lookahead decoder init failed"
                                  : capture_message);
      return;
    }
    format_info.sampleRate = kSampleRate;
    format_info.channels = 1;
    format_info.bits = 32;
    format_info.bufferDurationMs = 0;
    format_info.isFloat = true;
    format_info.direct16k = true;
    format_info.autoConverted = false;
  } else {
    bool capture_ok = capture_.Start(
        config.pid,
        [this](const float* samples, size_t count) { OnAudio(samples, count); },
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
  }

  double startup_ms =
      std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() -
                                               startup_started)
          .count();
  log("ready mode=" + config.mode +
      " rate=" + std::to_string(format_info.sampleRate) +
      " direct16k=" + (format_info.direct16k ? "1" : "0") +
      " startup_ms=" + std::to_string(startup_ms));
  EmitReady(config, config.epoch, format_info);

  int current_epoch = config.epoch;
  int64_t seq = 0;
  int sentence_id = 1;
  std::string last_partial;
  bool stream_has_audio = false;
  const size_t kFeedChunkSamples = lookahead ? 3200 : 1280;  // 200ms vs 80ms
  std::vector<float> chunk;
  chunk.reserve(kFeedChunkSamples);
  int64_t stream_base_ms = std::max<int64_t>(0, config.start_ms);
  int64_t utterance_base_ms = stream_base_ms;
  uint64_t consumed_samples = 0;
  int64_t inferred_ms = stream_base_ms;
  bool eof_flushed = false;
  auto last_horizon_time = std::chrono::steady_clock::now();
  uint64_t feed_calls = 0;
  uint64_t feed_samples = 0;
  uint64_t decode_calls = 0;
  uint64_t cue_count = 0;
  uint64_t ts_used_count = 0;
  double decode_total_ms = 0.0;
  double decode_max_ms = 0.0;

  auto reset_stream_state = [&](int64_t next_base_ms) {
    SherpaOnnxOnlineStreamReset(recognizer, stream);
    last_partial.clear();
    stream_has_audio = false;
    seq = 0;
    sentence_id = 1;
    stream_base_ms = std::max<int64_t>(0, next_base_ms);
    utterance_base_ms = stream_base_ms;
    consumed_samples = 0;
    inferred_ms = stream_base_ms;
    eof_flushed = false;
    last_horizon_time = std::chrono::steady_clock::now();
  };

  auto maybe_emit_horizon = [&](bool force, bool eof) {
    if (!lookahead) return;
    auto now = std::chrono::steady_clock::now();
    auto elapsed = std::chrono::duration_cast<std::chrono::milliseconds>(
                       now - last_horizon_time)
                       .count();
    if (!force && elapsed < 250) return;
    last_horizon_time = now;
    EmitHorizon(current_epoch, feeder_.DecodedMs(), inferred_ms, eof);
  };

  auto emit_lookahead_cue = [&](const SherpaOnnxOnlineRecognizerResult* result,
                                const std::string& normalized,
                                int64_t raw_end_ms) {
    bool used_ts = false;
    auto pieces = SplitLookaheadResultByPauses(
        result, normalized, utterance_base_ms, raw_end_ms, &used_ts);
    if (used_ts && !pieces.empty()) ++ts_used_count;
    for (const auto& piece : pieces) {
      ++seq;
      ++cue_count;
      if (emit_) {
        emit_("{\"type\":\"cue\",\"epoch\":" + std::to_string(current_epoch) +
              ",\"seq\":" + std::to_string(seq) + ",\"sentenceId\":" +
              std::to_string(sentence_id) + ",\"startMs\":" +
              std::to_string(piece.start_ms) + ",\"endMs\":" +
              std::to_string(piece.end_ms) + ",\"text\":\"" +
              kjson::Escape(piece.text) + "\"}");
      }
      ++sentence_id;
    }
    if (raw_end_ms > inferred_ms) inferred_ms = raw_end_ms;
    if (!playback_paused_.load() &&
        inferred_ms > playback_pos_ms_.load() + 5000) {
      std::this_thread::sleep_for(std::chrono::milliseconds(15));
    }
  };

  for (;;) {
    if (stop_requested_.load()) break;

    if (lookahead && seek_requested_.exchange(false)) {
      const int64_t target_ms = seek_target_ms_.load();
      current_epoch = epoch_.load();
      {
        std::lock_guard<std::mutex> lock(buffer_mutex_);
        pending_audio_.clear();
        lookahead_eof_ = false;
      }
      buffer_cv_.notify_all();
      std::string seek_err;
      uint64_t new_gen = feeder_.Seek(target_ms, &seek_err);
      if (new_gen == 0) {
        EmitError(current_epoch, "LOOKAHEAD_SEEK_FAILED",
                  seek_err.empty() ? "seek failed" : seek_err, true);
        break;
      }
      reset_stream_state(target_ms);
      maybe_emit_horizon(true, false);
      log("seek ready epoch=" + std::to_string(current_epoch) +
          " targetMs=" + std::to_string(target_ms));
      continue;
    }

    if (lookahead) {
      const int target_lookahead_ms = lookahead_ms_.load();
      const int64_t pos_ms = playback_pos_ms_.load();
      const int64_t decoded_ahead = feeder_.DecodedMs() - pos_ms;
      const int64_t inferred_ahead = inferred_ms - pos_ms;
      if (!eof_flushed) {
        if (decoded_ahead >= target_lookahead_ms) {
          feeder_.SetPaused(true);
        } else if (decoded_ahead <= target_lookahead_ms - 5000) {
          feeder_.SetPaused(false);
        }
      }
      if (!eof_flushed && inferred_ahead >= target_lookahead_ms) {
        maybe_emit_horizon(false, false);
        std::unique_lock<std::mutex> lock(buffer_mutex_);
        buffer_cv_.wait_for(lock, std::chrono::milliseconds(80), [&] {
          return stop_requested_.load() || reset_requested_.load() ||
                 seek_requested_.load() || capture_failed_ ||
                 (inferred_ms - playback_pos_ms_.load()) <
                     lookahead_ms_.load();
        });
        continue;
      }
    }

    bool did_reset = false;
    bool capture_error = false;
    bool idle_flush = false;
    bool got_eof = false;
    std::string err_code;
    std::string err_msg;
    chunk.clear();
    {
      std::unique_lock<std::mutex> lock(buffer_mutex_);
      auto ready = [&] {
        return stop_requested_.load() || reset_requested_.load() ||
               seek_requested_.load() || capture_failed_ ||
               (lookahead && lookahead_eof_) || !pending_audio_.empty();
      };
      if (lookahead && eof_flushed) {
        buffer_cv_.wait_for(lock, std::chrono::milliseconds(200), [&] {
          return stop_requested_.load() || reset_requested_.load() ||
                 seek_requested_.load() || capture_failed_;
        });
      } else if (lookahead) {
        // Timed wait guarantees we re-check decoded_ahead and unpause feeder_
        // even if pending_audio_ drained below threshold while paused.
        buffer_cv_.wait_for(lock, std::chrono::milliseconds(80), ready);
      } else if (stream_has_audio) {
        buffer_cv_.wait_for(lock, std::chrono::milliseconds(120), ready);
      } else {
        buffer_cv_.wait(lock, ready);
      }
      if (stop_requested_.load()) break;
      if (capture_failed_) {
        capture_error = true;
        err_code = capture_error_code_;
        err_msg = capture_error_message_;
      } else if (seek_requested_.load()) {
        continue;
      } else if (reset_requested_.load()) {
        reset_requested_.store(false);
        pending_audio_.clear();
        did_reset = true;
        current_epoch = epoch_.load();
      } else if (!pending_audio_.empty()) {
        size_t take = std::min<size_t>(pending_audio_.size(),
                                       kFeedChunkSamples);
        chunk.assign(pending_audio_.begin(),
                     pending_audio_.begin() + static_cast<long>(take));
        pending_audio_.erase(
            pending_audio_.begin(),
            pending_audio_.begin() + static_cast<long>(take));
      } else if (lookahead && lookahead_eof_ && !eof_flushed) {
        got_eof = true;
      } else if (!lookahead && stream_has_audio) {
        chunk.assign(kFeedChunkSamples, 0.0f);
        idle_flush = true;
      }
    }
    if (lookahead && !chunk.empty()) {
      buffer_cv_.notify_all();
    }

    if (capture_error) {
      if (lookahead && !feeder_.GotFirstPcm() && !backup_url_tried &&
          !config.backup_url.empty()) {
        backup_url_tried = true;
        {
          std::lock_guard<std::mutex> lock(buffer_mutex_);
          capture_failed_ = false;
          capture_error_code_.clear();
          capture_error_message_.clear();
          pending_audio_.clear();
          lookahead_eof_ = false;
        }
        std::string bc;
        std::string bm;
        log("primary lookahead stream errored before PCM; retrying backup");
        if (start_lookahead_url(config.backup_url, stream_base_ms, &bc, &bm)) {
          reset_stream_state(stream_base_ms);
          continue;
        }
        err_code = bc.empty() ? err_code : bc;
        err_msg = bm.empty() ? err_msg : bm;
      }
      EmitError(current_epoch,
                err_code.empty() ? "AUDIO_CAPTURE_LOST" : err_code,
                err_msg.empty() ? "audio capture failed" : err_msg, true);
      log("capture lost: " + err_code + " " + err_msg);
      break;
    }
    if (did_reset) {
      reset_stream_state(lookahead ? playback_pos_ms_.load() : 0);
      log("reset epoch=" + std::to_string(current_epoch));
      continue;
    }

    const int epoch_for_chunk = epoch_.load();
    if (epoch_for_chunk != current_epoch) {
      current_epoch = epoch_for_chunk;
      if (lookahead && seek_requested_.load()) continue;
      {
        std::lock_guard<std::mutex> lock(buffer_mutex_);
        pending_audio_.clear();
        reset_requested_.store(false);
      }
      reset_stream_state(lookahead ? playback_pos_ms_.load() : 0);
      continue;
    }

    if (got_eof) {
      const int64_t end_ms =
          stream_base_ms +
          static_cast<int64_t>(consumed_samples * 1000 / kSampleRate);
      if (stream_has_audio) {
        SherpaOnnxOnlineStreamInputFinished(stream);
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
        const SherpaOnnxOnlineRecognizerResult* result =
            SherpaOnnxGetOnlineStreamResult(recognizer, stream);
        std::string raw = (result && result->text) ? result->text : "";
        std::string normalized = NormalizeAsrText(raw);
        if (!normalized.empty()) {
          emit_lookahead_cue(result, normalized, end_ms);
        }
        if (result) SherpaOnnxDestroyOnlineRecognizerResult(result);
      }
      eof_flushed = true;
      stream_has_audio = false;
      if (end_ms > inferred_ms) inferred_ms = end_ms;
      maybe_emit_horizon(true, true);
      log("lookahead EOF flushed endMs=" + std::to_string(inferred_ms));
      continue;
    }

    if (chunk.empty()) continue;

    if (!idle_flush) {
      stream_has_audio = true;
      consumed_samples += chunk.size();
    }
    const int64_t chunk_end_ms =
        stream_base_ms +
        static_cast<int64_t>(consumed_samples * 1000 / kSampleRate);
    ++feed_calls;
    feed_samples += chunk.size();
    SherpaOnnxOnlineStreamAcceptWaveform(
        stream, kSampleRate, chunk.data(), static_cast<int32_t>(chunk.size()));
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

    // If a reset or seek arrived while decoding, never emit stale results.
    if (reset_requested_.load() || seek_requested_.load() ||
        epoch_.load() != epoch_for_chunk) {
      if (lookahead && seek_requested_.load()) continue;
      current_epoch = epoch_.load();
      reset_requested_.store(false);
      {
        std::lock_guard<std::mutex> lock(buffer_mutex_);
        pending_audio_.clear();
      }
      reset_stream_state(lookahead ? playback_pos_ms_.load() : 0);
      continue;
    }

    const SherpaOnnxOnlineRecognizerResult* result =
        SherpaOnnxGetOnlineStreamResult(recognizer, stream);
    std::string raw = (result && result->text) ? result->text : "";
    std::string normalized = NormalizeAsrText(raw);
    const bool endpoint =
        SherpaOnnxOnlineStreamIsEndpoint(recognizer, stream) != 0;

    if (lookahead) {
      if (endpoint) {
        if (!normalized.empty()) {
          emit_lookahead_cue(result, normalized, chunk_end_ms);
        }
        SherpaOnnxOnlineStreamReset(recognizer, stream);
        utterance_base_ms = chunk_end_ms;
        last_partial.clear();
        stream_has_audio = false;
      }
      if (normalized.empty() && chunk_end_ms > inferred_ms) {
        inferred_ms = chunk_end_ms;
      }
      maybe_emit_horizon(false, false);
    } else if (endpoint) {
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
    if (result) SherpaOnnxDestroyOnlineRecognizerResult(result);
  }

  uint64_t dropped_samples = 0;
  {
    std::lock_guard<std::mutex> lock(buffer_mutex_);
    dropped_samples = dropped_samples_;
  }
  {
    const double audio_sec = static_cast<double>(feed_samples) / kSampleRate;
    const double rtf = audio_sec > 0.0 ? (decode_total_ms / 1000.0) / audio_sec : 0.0;
    char stats[320];
    std::snprintf(stats, sizeof(stats),
                  "mode=%s feed_calls=%llu audio_s=%.2f decode_calls=%llu "
                  "avg_decode_ms=%.2f max_decode_ms=%.2f rtf=%.3f "
                  "cues=%llu ts_used=%llu dropped_samples=%llu",
                  config.mode.c_str(),
                  static_cast<unsigned long long>(feed_calls), audio_sec,
                  static_cast<unsigned long long>(decode_calls),
                  decode_calls > 0 ? decode_total_ms /
                                         static_cast<double>(decode_calls)
                                   : 0.0,
                  decode_max_ms, rtf,
                  static_cast<unsigned long long>(cue_count),
                  static_cast<unsigned long long>(ts_used_count),
                  static_cast<unsigned long long>(dropped_samples));
    log(std::string("engine stats: ") + stats);
  }
  capture_.Stop();
  feeder_.Stop();
  SherpaOnnxDestroyOnlineStream(stream);
  SherpaOnnxDestroyOnlineRecognizer(recognizer);
  if (!cwd_previous.empty()) SetCurrentDirectoryW(cwd_previous.c_str());
  started_.store(false);
  is_lookahead_.store(false);
  log("engine stopped");
}

}  // namespace kasr
