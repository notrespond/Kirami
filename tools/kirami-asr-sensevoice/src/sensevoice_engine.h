#pragma once

#include <windows.h>

#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <deque>
#include <functional>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "mpv_audio_feeder.h"
#include "wasapi_capture.h"

namespace kasr {

struct SenseVoiceConfig {
  int epoch = 0;
  DWORD pid = 0;
  std::string model_dir;
  int threads = 2;
  std::string language = "auto";  // auto|zh|en|ja|ko|yue
  bool prefer_gpu = true;
  bool strip_punctuation = true;
  int window_interval_ms = 500;
  int pause_ms = 700;
  int max_utterance_ms = 8000;
  // Input mode: "wasapi" (default live loopback) or "lookahead" (VOD DASH via
  // dynamically loaded libmpv-2.dll ao=pcm named pipe).
  std::string mode = "wasapi";
  std::string media_url;
  std::string backup_url;
  std::string libmpv_path;
  std::string user_agent;
  std::string referer;
  std::string cookie;
  std::vector<std::string> extra_headers;
  int64_t start_ms = 0;
  int lookahead_ms = 25000;
};

class SenseVoiceEngine {
 public:
  using EmitCallback = std::function<void(const std::string& line)>;

  explicit SenseVoiceEngine(EmitCallback emit);
  ~SenseVoiceEngine();

  SenseVoiceEngine(const SenseVoiceEngine&) = delete;
  SenseVoiceEngine& operator=(const SenseVoiceEngine&) = delete;

  bool Start(const SenseVoiceConfig& config, std::string* error_message);
  void Reset(int epoch);
  void Seek(int epoch, int64_t position_ms);
  void UpdatePlayback(int epoch, int64_t position_ms, bool paused,
                      int lookahead_ms = -1);
  void SetLanguage(const std::string& language);
  void Stop();
  bool IsStarted() const { return started_.load(); }
  bool IsLookahead() const { return is_lookahead_.load(); }

 private:
  void WorkerMain(SenseVoiceConfig config);
  void OnAudio(const float* samples, size_t count);
  void OnLookaheadAudio(uint64_t gen, const float* samples, size_t count);
  void OnLookaheadEof(uint64_t gen);
  void OnLookaheadError(uint64_t gen, const std::string& code,
                        const std::string& message);
  void OnCaptureError(const std::string& code, const std::string& message);
  void EmitError(int epoch, const std::string& code,
                 const std::string& message, bool fatal);
  void EmitReady(const SenseVoiceConfig& config, int epoch,
                 const std::string& backend, const std::string& device_name,
                 const CaptureFormatInfo& format);
  void EmitHorizon(int epoch, int64_t decoded_ms, int64_t inferred_ms,
                   bool eof);
  void EmitBackend(int epoch, const std::string& backend,
                   const std::string& device_name);

  EmitCallback emit_;
  std::thread worker_;
  WasapiCapture capture_;
  MpvAudioFeeder feeder_;
  std::atomic<bool> started_{false};
  std::atomic<bool> is_lookahead_{false};
  std::atomic<bool> stop_requested_{false};
  std::atomic<bool> reset_requested_{false};
  std::atomic<bool> seek_requested_{false};
  std::atomic<int64_t> seek_target_ms_{0};
  std::atomic<int64_t> playback_pos_ms_{0};
  std::atomic<bool> playback_paused_{false};
  std::atomic<int> lookahead_ms_{25000};
  std::atomic<int> epoch_{0};
  std::atomic<uint64_t> active_feeder_gen_{0};

  std::mutex buffer_mutex_;
  std::condition_variable buffer_cv_;
  std::deque<float> pending_audio_;
  std::mutex lang_mutex_;
  std::string pending_language_;
  std::atomic<bool> lang_changed_{false};
  bool lookahead_eof_ = false;
  bool capture_failed_ = false;
  std::string capture_error_code_;
  std::string capture_error_message_;
  uint64_t dropped_samples_ = 0;
  static constexpr size_t kMaxPendingSamples = 16000 * 2;
  static constexpr size_t kMaxLookaheadPendingSamples = 16000 * 6;
};

}  // namespace kasr
