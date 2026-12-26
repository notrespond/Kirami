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

struct EndpointConfig {
  float rule1 = 1.2f;  // trailing silence without decoded speech
  float rule2 = 0.9f;  // trailing silence after decoded speech
  float rule3 = 8.0f;  // maximum utterance length (continuous speech)
};

struct StartConfig {
  int epoch = 0;
  DWORD pid = 0;
  std::string model_dir;
  int threads = 2;
  EndpointConfig endpoint;
  // Kept at greedy_search after the real-sidecar modified_beam_search
  // evaluation showed dropped trailing short utterances after forced
  // endpoints on 2 of the 4 official clips. modified_beam_search remains
  // selectable per start request for benchmarking/future model upgrades.
  std::string decoding_method = "greedy_search";
  int max_active_paths = 4;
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
  int lookahead_ms = 20000;
};

class AsrEngine {
 public:
  using EmitCallback = std::function<void(const std::string& line)>;

  explicit AsrEngine(EmitCallback emit);
  ~AsrEngine();

  AsrEngine(const AsrEngine&) = delete;
  AsrEngine& operator=(const AsrEngine&) = delete;

  bool Start(const StartConfig& config, std::string* error_message);
  void Reset(int epoch);
  void Seek(int epoch, int64_t position_ms);
  void UpdatePlayback(int epoch, int64_t position_ms, bool paused,
                      int lookahead_ms = -1);
  void Stop();
  bool IsStarted() const { return started_.load(); }
  bool IsLookahead() const { return is_lookahead_.load(); }

 private:
  void WorkerMain(StartConfig config);
  void OnAudio(const float* samples, size_t count);
  void OnLookaheadAudio(uint64_t gen, const float* samples, size_t count);
  void OnLookaheadEof(uint64_t gen);
  void OnLookaheadError(uint64_t gen, const std::string& code,
                        const std::string& message);
  void OnCaptureError(const std::string& code, const std::string& message);
  void EmitError(int epoch, const std::string& code,
                 const std::string& message, bool fatal);
  void EmitReady(const StartConfig& config, int epoch,
                 const CaptureFormatInfo& format);
  void EmitHorizon(int epoch, int64_t decoded_ms, int64_t inferred_ms,
                   bool eof);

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
  std::atomic<int> lookahead_ms_{20000};
  std::atomic<int> epoch_{0};

  std::mutex buffer_mutex_;
  std::condition_variable buffer_cv_;
  std::deque<float> pending_audio_;
  bool lookahead_eof_ = false;
  bool capture_failed_ = false;
  std::string capture_error_code_;
  std::string capture_error_message_;
  uint64_t dropped_samples_ = 0;
  static constexpr size_t kMaxPendingSamples = 16000 * 2;
  static constexpr size_t kMaxLookaheadPendingSamples = 16000 * 6;
};

}  // namespace kasr
