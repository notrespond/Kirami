#pragma once

#include <windows.h>

#include <atomic>
#include <cstdint>
#include <functional>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace kasr {

struct MpvFeederConfig {
  std::string libmpv_path;
  std::string media_url;
  std::string backup_url;
  std::string user_agent;
  std::string referer;
  std::string cookie;
  std::vector<std::string> extra_headers;
  int64_t start_ms = 0;
};

// Dynamically loads Kirami's bundled libmpv-2.dll and decodes an HTTP/DASH
// audio stream faster than real time into 16 kHz / mono / float32 PCM over a
// Windows named pipe. No compile-time dependency on libmpv headers or .lib.
class MpvAudioFeeder {
 public:
  using PcmCallback =
      std::function<void(uint64_t gen, const float* samples, size_t count)>;
  using EofCallback = std::function<void(uint64_t gen)>;
  using ErrorCallback = std::function<void(uint64_t gen, const std::string& code,
                                           const std::string& message)>;
  using AbortCallback = std::function<void()>;

  MpvAudioFeeder() = default;
  ~MpvAudioFeeder();

  MpvAudioFeeder(const MpvAudioFeeder&) = delete;
  MpvAudioFeeder& operator=(const MpvAudioFeeder&) = delete;

  void SetAbortCallback(AbortCallback cb) { on_abort_ = std::move(cb); }

  bool Start(const MpvFeederConfig& config, PcmCallback on_pcm,
             EofCallback on_eof, ErrorCallback on_error,
             std::string* error_code, std::string* error_message);

  // Re-opens the current media cleanly at target_ms (sub-millisecond aligned,
  // zero stale pipe bytes). Returns the new stream generation (> 0) on success.
  uint64_t Seek(int64_t target_ms, std::string* error_message = nullptr);

  // Pauses or resumes libmpv decoding for lookahead backpressure.
  void SetPaused(bool paused);

  // Thread-safe shutdown; safe to call multiple times or from destructor.
  void Stop();

  uint64_t CurrentGen() const { return stream_gen_.load(); }
  int64_t BaseMs() const { return base_ms_.load(); }
  bool GotFirstPcm() const { return got_first_pcm_.load(); }
  int64_t DecodedMs() const {
    return base_ms_.load() +
           static_cast<int64_t>(decoded_samples_.load() * 1000 / 16000);
  }
  bool IsRunning() const { return running_.load(); }
  bool IsGenActive(uint64_t gen) const {
    return !stream_stop_.load() && stream_gen_.load() == gen;
  }

 private:
  struct Api;

  bool LoadLibraryIfNeeded(const std::string& dll_path,
                           std::string* error_code,
                           std::string* error_message);
  bool StartStreamLocked(const std::string& url, int64_t start_ms,
                         bool allow_backup_retry, std::string* error_code,
                         std::string* error_message);
  void StopStreamLocked();

  std::mutex op_mutex_;
  Api* api_ = nullptr;
  MpvFeederConfig config_;
  PcmCallback on_pcm_;
  EofCallback on_eof_;
  ErrorCallback on_error_;
  AbortCallback on_abort_;

  void* mpv_ = nullptr;
  std::string pipe_name_;
  std::thread pipe_thread_;
  std::thread event_thread_;
  std::atomic<bool> stream_stop_{false};
  std::atomic<bool> running_{false};
  std::atomic<bool> paused_{false};
  std::atomic<bool> got_first_pcm_{false};
  std::atomic<uint64_t> stream_gen_{0};
  std::atomic<int64_t> base_ms_{0};
  std::atomic<uint64_t> decoded_samples_{0};
};

}  // namespace kasr
