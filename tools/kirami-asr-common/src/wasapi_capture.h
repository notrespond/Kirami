#pragma once

#include <windows.h>

#include <atomic>
#include <condition_variable>
#include <functional>
#include <mutex>
#include <string>
#include <thread>

namespace kasr {

struct CaptureFormatInfo {
  int sampleRate = 0;
  int channels = 0;
  int bits = 0;
  int bufferDurationMs = 0;
  bool isFloat = false;
  bool direct16k = false;
  bool autoConverted = false;
};

using CaptureAudioCallback =
    std::function<void(const float* samples, size_t count)>;
using CaptureErrorCallback =
    std::function<void(const std::string& code, const std::string& message)>;

class WasapiCapture {
 public:
  WasapiCapture() = default;
  ~WasapiCapture();

  WasapiCapture(const WasapiCapture&) = delete;
  WasapiCapture& operator=(const WasapiCapture&) = delete;

  // Spawns the capture thread and waits for WASAPI initialization to finish.
  // Returns false on failure and fills error_code/error_message.
  bool Start(DWORD target_pid, CaptureAudioCallback on_audio,
             CaptureErrorCallback on_error, CaptureFormatInfo* out_format,
             std::string* error_code, std::string* error_message);

  void Stop();

 private:
  void ThreadMain(DWORD target_pid);

  CaptureAudioCallback on_audio_;
  CaptureErrorCallback on_error_;
  std::thread thread_;
  std::mutex stop_mutex_;
  std::mutex init_mutex_;
  std::condition_variable init_cv_;
  bool init_done_ = false;
  bool init_ok_ = false;
  CaptureFormatInfo format_info_;
  std::string init_error_code_;
  std::string init_error_message_;

  HANDLE stop_event_ = nullptr;
  HANDLE audio_event_ = nullptr;
  HANDLE activate_event_ = nullptr;
  std::atomic<bool> stopping_{false};
  std::atomic<bool> started_{false};
};

}  // namespace kasr
