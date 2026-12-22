#pragma once

#include <cstdint>
#include <map>
#include <string>
#include <vector>

struct ggml_backend;
struct ggml_context;
struct ggml_gallocr;
struct ggml_tensor;

namespace kasr {

// Persistent pure-CPU streaming FSMN-VAD front end (funasr fsmn-vad.gguf).
// Loads weights and pre-allocates a reusable compute arena once so silence/BGM
// gating runs with near-zero CPU and zero heap churn.
class FsmnVadStream {
 public:
  FsmnVadStream() = default;
  ~FsmnVadStream();

  FsmnVadStream(const FsmnVadStream&) = delete;
  FsmnVadStream& operator=(const FsmnVadStream&) = delete;

  bool Init(const std::string& gguf_path, int n_threads,
            std::string* error_message);
  void Reset();
  void Shutdown();

  // Feeds arbitrary 16 kHz mono float32 samples in [-1, 1] and updates the
  // causal smoothing window. Sets *out_speech_active to true when any new
  // frame in this call trips speech activity or the smoothed state is active.
  bool Process(const float* samples, size_t count, bool* out_speech_active,
               int* out_new_frames, int* out_speech_frames);

  bool is_speech_active() const { return pre_ == 1; }

 private:
  bool RunFrames(const float* pcm, size_t n_samples, int eval_start_frame,
                 int* out_new_frames, int* out_speech_frames);
  ggml_tensor* GetTensor(const std::string& name) const;

  static constexpr int kSampleRate = 16000;
  static constexpr int kWinLen = 400;
  static constexpr int kShift = 160;
  static constexpr int kNfft = 512;
  static constexpr int kNmel = 80;
  static constexpr int kSmoothWin = 20;      // 200 ms smoothing window
  static constexpr int kSpeechThres = 15;    // 150 ms onset hysteresis
  static constexpr int kSilenceThres = 10;   // drop only after deeper dip (anti-chatter)
  static constexpr int kStepSamples = 1600;  // 100 ms evaluation step
  static constexpr int kLeftContextSamples = 8000;   // 0.5 s causal context (2.5x lorder)

  ggml_context* ctx_weights_ = nullptr;
  ggml_backend* backend_ = nullptr;
  ggml_gallocr* gallocr_ = nullptr;
  std::map<std::string, ggml_tensor*> tensors_;
  std::vector<uint8_t> graph_meta_;
  std::vector<float> cmvn_shift_;
  std::vector<float> cmvn_scale_;
  std::vector<float> hamming_;
  std::vector<float> mel_fb_;  // [kNmel * (kNfft/2+1)]

  int input_dim_ = 400;
  int proj_dim_ = 128;
  int fsmn_layers_ = 4;
  int lorder_ = 20;
  int output_dim_ = 248;
  int lfr_m_ = 5;
  int lfr_n_ = 1;
  int n_threads_ = 1;
  bool initialized_ = false;

  // Scratch buffers (reused across Process calls).
  std::vector<float> pcm_ring_;
  std::vector<float> pending_;
  std::vector<float> feat_buf_;
  std::vector<float> lfr_buf_;
  std::vector<float> scores_buf_;
  std::vector<float> fft_re_;
  std::vector<float> fft_im_;
  std::vector<float> frame_buf_;

  // E2EVadModel smoothing state.
  std::vector<int> win_buf_;
  int win_pos_ = 0;
  int win_sum_ = 0;
  int pre_ = 0;
};

}  // namespace kasr
