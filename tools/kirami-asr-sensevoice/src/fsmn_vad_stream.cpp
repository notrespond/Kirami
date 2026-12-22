#include "fsmn_vad_stream.h"

#include <algorithm>
#include <cmath>
#include <cstring>

#include "ggml-alloc.h"
#include "ggml-backend.h"
#include "ggml-cpu.h"
#include "ggml.h"
#include "gguf.h"

namespace kasr {
namespace {

constexpr double kPi = 3.14159265358979323846;
constexpr float kPreemph = 0.97f;
constexpr float kLowFreq = 20.0f;
constexpr float kHighFreq = 8000.0f;
constexpr float kLogFloor = 1.1920929e-07f;

inline float MelScale(float f) { return 1127.0f * std::logf(1.0f + f / 700.0f); }

void FftRadix2(std::vector<float>& re, std::vector<float>& im, int n) {
  for (int i = 1, j = 0; i < n; ++i) {
    int bit = n >> 1;
    for (; j & bit; bit >>= 1) j ^= bit;
    j ^= bit;
    if (i < j) {
      std::swap(re[i], re[j]);
      std::swap(im[i], im[j]);
    }
  }
  for (int len = 2; len <= n; len <<= 1) {
    double ang = -2.0 * kPi / len;
    float wr = static_cast<float>(std::cos(ang));
    float wi = static_cast<float>(std::sin(ang));
    for (int i = 0; i < n; i += len) {
      float cr = 1.0f;
      float ci = 0.0f;
      for (int k = 0; k < len / 2; ++k) {
        float ur = re[i + k];
        float ui = im[i + k];
        float vr = re[i + k + len / 2] * cr - im[i + k + len / 2] * ci;
        float vi = re[i + k + len / 2] * ci + im[i + k + len / 2] * cr;
        re[i + k] = ur + vr;
        im[i + k] = ui + vi;
        re[i + k + len / 2] = ur - vr;
        im[i + k + len / 2] = ui - vi;
        float nc = cr * wr - ci * wi;
        ci = cr * wi + ci * wr;
        cr = nc;
      }
    }
  }
}

ggml_tensor* LinearOp(ggml_context* ctx, ggml_tensor* w, ggml_tensor* b,
                      ggml_tensor* x) {
  ggml_tensor* y = ggml_mul_mat(ctx, w, x);
  return b ? ggml_add(ctx, y, b) : y;
}

}  // namespace

FsmnVadStream::~FsmnVadStream() { Shutdown(); }

void FsmnVadStream::Shutdown() {
  if (gallocr_) {
    ggml_gallocr_free(gallocr_);
    gallocr_ = nullptr;
  }
  if (backend_) {
    ggml_backend_free(backend_);
    backend_ = nullptr;
  }
  if (ctx_weights_) {
    ggml_free(ctx_weights_);
    ctx_weights_ = nullptr;
  }
  tensors_.clear();
  initialized_ = false;
}

ggml_tensor* FsmnVadStream::GetTensor(const std::string& name) const {
  auto it = tensors_.find(name);
  return it == tensors_.end() ? nullptr : it->second;
}

bool FsmnVadStream::Init(const std::string& gguf_path, int n_threads,
                         std::string* error_message) {
  Shutdown();
  n_threads_ = std::clamp(n_threads, 1, 4);

  gguf_init_params params = {false, &ctx_weights_};
  gguf_context* gg = gguf_init_from_file(gguf_path.c_str(), params);
  if (!gg) {
    if (error_message) *error_message = "cannot load fsmn-vad gguf";
    return false;
  }
  auto read_u32 = [&](const char* key, int fallback) -> int {
    int idx = gguf_find_key(gg, key);
    return idx < 0 ? fallback : static_cast<int>(gguf_get_val_u32(gg, idx));
  };
  input_dim_ = read_u32("vad.input_dim", 400);
  proj_dim_ = read_u32("vad.proj_dim", 128);
  fsmn_layers_ = read_u32("vad.fsmn_layers", 4);
  lorder_ = read_u32("vad.lorder", 20);
  output_dim_ = read_u32("vad.output_dim", 248);
  lfr_m_ = read_u32("vad.lfr_m", 5);
  lfr_n_ = read_u32("vad.lfr_n", 1);

  int n_tensors = static_cast<int>(gguf_get_n_tensors(gg));
  for (int i = 0; i < n_tensors; ++i) {
    const char* name = gguf_get_tensor_name(gg, i);
    tensors_[name] = ggml_get_tensor(ctx_weights_, name);
  }
  gguf_free(gg);

  auto need = [&](const std::string& n) { return GetTensor(n) != nullptr; };
  bool ok = need("cmvn.shift") && need("cmvn.scale") &&
            need("encoder.in_linear1.linear.weight") &&
            need("encoder.in_linear2.linear.weight") &&
            need("encoder.out_linear1.linear.weight") &&
            need("encoder.out_linear2.linear.weight");
  for (int i = 0; i < fsmn_layers_ && ok; ++i) {
    std::string p = "encoder.fsmn." + std::to_string(i) + ".";
    ok = need(p + "linear.linear.weight") &&
         need(p + "fsmn_block.conv_left.weight") &&
         need(p + "affine.linear.weight");
  }
  if (!ok) {
    Shutdown();
    if (error_message) *error_message = "fsmn-vad gguf missing required tensors";
    return false;
  }

  cmvn_shift_.assign(static_cast<size_t>(input_dim_), 0.0f);
  cmvn_scale_.assign(static_cast<size_t>(input_dim_), 1.0f);
  std::memcpy(cmvn_shift_.data(), GetTensor("cmvn.shift")->data,
              static_cast<size_t>(input_dim_) * sizeof(float));
  std::memcpy(cmvn_scale_.data(), GetTensor("cmvn.scale")->data,
              static_cast<size_t>(input_dim_) * sizeof(float));

  // Precompute Hamming window and mel filterbank.
  hamming_.resize(kWinLen);
  for (int i = 0; i < kWinLen; ++i) {
    hamming_[i] =
        0.54f - 0.46f * static_cast<float>(std::cos(2.0 * kPi * i / (kWinLen - 1)));
  }
  const int nbin = kNfft / 2 + 1;
  mel_fb_.assign(static_cast<size_t>(kNmel * nbin), 0.0f);
  float bw = static_cast<float>(kSampleRate) / kNfft;
  float ml = MelScale(kLowFreq);
  float mh = MelScale(kHighFreq);
  float dm = (mh - ml) / (kNmel + 1);
  for (int m = 0; m < kNmel; ++m) {
    float left = ml + m * dm;
    float center = ml + (m + 1) * dm;
    float right = ml + (m + 2) * dm;
    for (int k = 0; k < nbin; ++k) {
      float mf = MelScale(bw * k);
      if (mf > left && mf < right) {
        mel_fb_[static_cast<size_t>(m * nbin + k)] =
            mf <= center ? (mf - left) / (center - left)
                         : (right - mf) / (right - center);
      }
    }
  }

  backend_ = ggml_backend_cpu_init();
  if (!backend_) {
    Shutdown();
    if (error_message) *error_message = "failed to init CPU backend for VAD";
    return false;
  }
  ggml_backend_cpu_set_n_threads(backend_, n_threads_);
  gallocr_ = ggml_gallocr_new(ggml_backend_cpu_buffer_type());
  if (!gallocr_) {
    Shutdown();
    if (error_message) *error_message = "failed to init gallocr for VAD";
    return false;
  }
  graph_meta_.resize(2 * 1024 * 1024);
  fft_re_.resize(kNfft);
  fft_im_.resize(kNfft);
  frame_buf_.resize(kWinLen);

  // Pre-reserve compute buffer for max window (left context + step + slack).
  const int max_t = (kLeftContextSamples + kStepSamples * 2) / kShift + 4;
  {
    ggml_init_params cp = {graph_meta_.size(), graph_meta_.data(), true};
    ggml_context* ctx = ggml_init(cp);
    ggml_tensor* x =
        ggml_new_tensor_2d(ctx, GGML_TYPE_F32, input_dim_, max_t);
    ggml_set_input(x);
    ggml_tensor* h = LinearOp(ctx, GetTensor("encoder.in_linear1.linear.weight"),
                              GetTensor("encoder.in_linear1.linear.bias"), x);
    h = LinearOp(ctx, GetTensor("encoder.in_linear2.linear.weight"),
                 GetTensor("encoder.in_linear2.linear.bias"), h);
    h = ggml_relu(ctx, h);
    for (int i = 0; i < fsmn_layers_; ++i) {
      std::string p = "encoder.fsmn." + std::to_string(i) + ".";
      ggml_tensor* z =
          ggml_mul_mat(ctx, GetTensor(p + "linear.linear.weight"), h);
      ggml_tensor* fk = GetTensor(p + "fsmn_block.conv_left.weight");
      ggml_tensor* zp =
          ggml_pad_ext(ctx, z, 0, 0, lorder_ - 1, 0, 0, 0, 0, 0);
      ggml_tensor* acc = z;
      for (int j = 0; j < lorder_; ++j) {
        ggml_tensor* sl = ggml_view_2d(
            ctx, zp, proj_dim_, max_t, zp->nb[1], static_cast<size_t>(j) * zp->nb[1]);
        ggml_tensor* wj = ggml_view_1d(ctx, fk, proj_dim_,
                                       static_cast<size_t>(j) * fk->nb[1]);
        acc = ggml_add(ctx, acc, ggml_mul(ctx, sl, wj));
      }
      ggml_tensor* a = LinearOp(ctx, GetTensor(p + "affine.linear.weight"),
                                GetTensor(p + "affine.linear.bias"), acc);
      h = ggml_relu(ctx, a);
    }
    h = LinearOp(ctx, GetTensor("encoder.out_linear1.linear.weight"),
                 GetTensor("encoder.out_linear1.linear.bias"), h);
    h = LinearOp(ctx, GetTensor("encoder.out_linear2.linear.weight"),
                 GetTensor("encoder.out_linear2.linear.bias"), h);
    h = ggml_soft_max(ctx, h);
    ggml_set_output(h);
    ggml_cgraph* gf = ggml_new_graph(ctx);
    ggml_build_forward_expand(gf, h);
    bool reserved = ggml_gallocr_reserve(gallocr_, gf);
    ggml_free(ctx);
    if (!reserved) {
      Shutdown();
      if (error_message) *error_message = "failed to reserve VAD compute buffer";
      return false;
    }
  }

  Reset();
  initialized_ = true;
  return true;
}

void FsmnVadStream::Reset() {
  pcm_ring_.clear();
  pending_.clear();
  win_buf_.assign(kSmoothWin, 0);
  win_pos_ = 0;
  win_sum_ = 0;
  pre_ = 0;
}

bool FsmnVadStream::RunFrames(const float* pcm, size_t n_samples,
                              int eval_start_frame, int* out_new_frames,
                              int* out_speech_frames) {
  if (n_samples < static_cast<size_t>(kWinLen)) return true;
  const int raw_t =
      static_cast<int>((n_samples - static_cast<size_t>(kWinLen)) / kShift) + 1;
  if (raw_t < 1) return true;

  const int nbin = kNfft / 2 + 1;
  feat_buf_.resize(static_cast<size_t>(raw_t * kNmel));
  for (int t = 0; t < raw_t; ++t) {
    const float* s = pcm + static_cast<size_t>(t) * kShift;
    double mean = 0.0;
    for (int i = 0; i < kWinLen; ++i) mean += s[i] * 32768.0f;
    mean /= kWinLen;
    for (int i = 0; i < kWinLen; ++i) {
      frame_buf_[i] = s[i] * 32768.0f - static_cast<float>(mean);
    }
    for (int i = kWinLen - 1; i > 0; --i) {
      frame_buf_[i] -= kPreemph * frame_buf_[i - 1];
    }
    frame_buf_[0] -= kPreemph * frame_buf_[0];
    for (int i = 0; i < kNfft; ++i) {
      fft_re_[i] = i < kWinLen ? frame_buf_[i] * hamming_[i] : 0.0f;
      fft_im_[i] = 0.0f;
    }
    FftRadix2(fft_re_, fft_im_, kNfft);
    for (int m = 0; m < kNmel; ++m) {
      const float* fb_row = mel_fb_.data() + static_cast<size_t>(m * nbin);
      float energy = 0.0f;
      for (int k = 0; k < nbin; ++k) {
        if (fb_row[k] > 0.0f) {
          energy += fb_row[k] * (fft_re_[k] * fft_re_[k] + fft_im_[k] * fft_im_[k]);
        }
      }
      feat_buf_[static_cast<size_t>(t * kNmel + m)] =
          std::logf(energy > kLogFloor ? energy : kLogFloor);
    }
  }

  const int pad = (lfr_m_ - 1) / 2;
  const int tl = (raw_t + lfr_n_ - 1) / lfr_n_;
  lfr_buf_.resize(static_cast<size_t>(tl * input_dim_));
  for (int i = 0; i < tl; ++i) {
    for (int j = 0; j < lfr_m_; ++j) {
      int src_t = i * lfr_n_ + j - pad;
      if (src_t < 0) src_t = 0;
      if (src_t >= raw_t) src_t = raw_t - 1;
      float* dst = lfr_buf_.data() + static_cast<size_t>(i * input_dim_ + j * kNmel);
      std::memcpy(dst, feat_buf_.data() + static_cast<size_t>(src_t * kNmel),
                  static_cast<size_t>(kNmel) * sizeof(float));
    }
    float* row = lfr_buf_.data() + static_cast<size_t>(i * input_dim_);
    for (int d = 0; d < input_dim_; ++d) {
      row[d] = (row[d] + cmvn_shift_[d]) * cmvn_scale_[d];
    }
  }

  ggml_init_params cp = {graph_meta_.size(), graph_meta_.data(), true};
  ggml_context* ctx = ggml_init(cp);
  ggml_tensor* x = ggml_new_tensor_2d(ctx, GGML_TYPE_F32, input_dim_, tl);
  ggml_set_input(x);
  ggml_tensor* h = LinearOp(ctx, GetTensor("encoder.in_linear1.linear.weight"),
                            GetTensor("encoder.in_linear1.linear.bias"), x);
  h = LinearOp(ctx, GetTensor("encoder.in_linear2.linear.weight"),
               GetTensor("encoder.in_linear2.linear.bias"), h);
  h = ggml_relu(ctx, h);
  for (int i = 0; i < fsmn_layers_; ++i) {
    std::string p = "encoder.fsmn." + std::to_string(i) + ".";
    ggml_tensor* z = ggml_mul_mat(ctx, GetTensor(p + "linear.linear.weight"), h);
    ggml_tensor* fk = GetTensor(p + "fsmn_block.conv_left.weight");
    ggml_tensor* zp = ggml_pad_ext(ctx, z, 0, 0, lorder_ - 1, 0, 0, 0, 0, 0);
    ggml_tensor* acc = z;
    for (int j = 0; j < lorder_; ++j) {
      ggml_tensor* sl = ggml_view_2d(
          ctx, zp, proj_dim_, tl, zp->nb[1], static_cast<size_t>(j) * zp->nb[1]);
      ggml_tensor* wj = ggml_view_1d(ctx, fk, proj_dim_,
                                     static_cast<size_t>(j) * fk->nb[1]);
      acc = ggml_add(ctx, acc, ggml_mul(ctx, sl, wj));
    }
    ggml_tensor* a = LinearOp(ctx, GetTensor(p + "affine.linear.weight"),
                              GetTensor(p + "affine.linear.bias"), acc);
    h = ggml_relu(ctx, a);
  }
  h = LinearOp(ctx, GetTensor("encoder.out_linear1.linear.weight"),
               GetTensor("encoder.out_linear1.linear.bias"), h);
  h = LinearOp(ctx, GetTensor("encoder.out_linear2.linear.weight"),
               GetTensor("encoder.out_linear2.linear.bias"), h);
  h = ggml_soft_max(ctx, h);
  ggml_set_output(h);

  ggml_cgraph* gf = ggml_new_graph(ctx);
  ggml_build_forward_expand(gf, h);
  ggml_gallocr_alloc_graph(gallocr_, gf);
  ggml_backend_tensor_set(x, lfr_buf_.data(), 0, ggml_nbytes(x));
  enum ggml_status st = ggml_backend_graph_compute(backend_, gf);
  if (st != GGML_STATUS_SUCCESS) {
    ggml_free(ctx);
    return false;
  }
  scores_buf_.resize(static_cast<size_t>(output_dim_ * tl));
  ggml_backend_tensor_get(h, scores_buf_.data(), 0, ggml_nbytes(h));
  ggml_free(ctx);

  int start = std::clamp(eval_start_frame, 0, tl);
  for (int t = start; t < tl; ++t) {
    float sil = scores_buf_[static_cast<size_t>(t * output_dim_)];
    int fs = ((1.0f - sil) >= sil + 0.5f) ? 1 : 0;
    win_sum_ -= win_buf_[win_pos_];
    win_sum_ += fs;
    win_buf_[win_pos_] = fs;
    win_pos_ = (win_pos_ + 1) % kSmoothWin;
    if (pre_ == 0 && win_sum_ >= kSpeechThres) {
      pre_ = 1;
    } else if (pre_ == 1 && win_sum_ <= kSilenceThres) {
      pre_ = 0;
    }
    if (out_new_frames) ++(*out_new_frames);
    if (out_speech_frames && (pre_ == 1 || fs == 1)) ++(*out_speech_frames);
  }
  return true;
}

bool FsmnVadStream::Process(const float* samples, size_t count,
                            bool* out_speech_active, int* out_new_frames,
                            int* out_speech_frames) {
  if (out_new_frames) *out_new_frames = 0;
  if (out_speech_frames) *out_speech_frames = 0;
  if (!initialized_) return false;
  if (samples && count > 0) {
    pending_.insert(pending_.end(), samples, samples + count);
  }
  bool any_active = pre_ == 1;
  while (pending_.size() >= static_cast<size_t>(kStepSamples)) {
    const size_t prev_len = pcm_ring_.size();
    const int eval_start =
        prev_len >= static_cast<size_t>(kWinLen)
            ? static_cast<int>((prev_len - static_cast<size_t>(kWinLen)) / kShift) + 1
            : 0;
    pcm_ring_.insert(pcm_ring_.end(), pending_.begin(),
                     pending_.begin() + kStepSamples);
    pending_.erase(pending_.begin(), pending_.begin() + kStepSamples);
    if (!RunFrames(pcm_ring_.data(), pcm_ring_.size(), eval_start,
                   out_new_frames, out_speech_frames)) {
      return false;
    }
    if (pre_ == 1) any_active = true;
    if (pcm_ring_.size() > static_cast<size_t>(kLeftContextSamples)) {
      size_t drop = pcm_ring_.size() - static_cast<size_t>(kLeftContextSamples);
      pcm_ring_.erase(pcm_ring_.begin(), pcm_ring_.begin() + static_cast<long>(drop));
    }
  }
  if (out_speech_active) *out_speech_active = any_active;
  return true;
}

}  // namespace kasr
