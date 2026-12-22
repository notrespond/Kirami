#pragma once

#include <windows.h>

#include <atomic>
#include <condition_variable>
#include <deque>
#include <functional>
#include <mutex>
#include <string>
#include <thread>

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
  void SetLanguage(const std::string& language);
  void Stop();
  bool IsStarted() const { return started_.load(); }

 private:
  void WorkerMain(SenseVoiceConfig config);
  void OnAudio(const float* samples, size_t count);
  void OnCaptureError(const std::string& code, const std::string& message);
  void EmitError(int epoch, const std::string& code,
                 const std::string& message, bool fatal);
  void EmitReady(const SenseVoiceConfig& config, int epoch,
                 const std::string& backend, const std::string& device_name,
                 const CaptureFormatInfo& format);

  EmitCallback emit_;
  std::thread worker_;
  WasapiCapture capture_;
  std::atomic<bool> started_{false};
  std::atomic<bool> stop_requested_{false};
  std::atomic<bool> reset_requested_{false};
  std::atomic<int> epoch_{0};

  std::mutex buffer_mutex_;
  std::condition_variable buffer_cv_;
  std::deque<float> pending_audio_;
  std::mutex lang_mutex_;
  std::string pending_language_;
  std::atomic<bool> lang_changed_{false};
  bool capture_failed_ = false;
  std::string capture_error_code_;
  std::string capture_error_message_;
  uint64_t dropped_samples_ = 0;
  static constexpr size_t kMaxPendingSamples = 16000 * 2;
};

}  // namespace kasr
