#include "sensevoice_engine.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <deque>
#include <filesystem>
#include <fstream>
#include <map>
#include <vector>

#include "fsmn_vad_stream.h"
#include "ggml-alloc.h"
#include "ggml-backend.h"
#include "ggml-cpu.h"
#include "ggml.h"
#include "gguf.h"
#include "json.h"
#include "sidecar_utils.h"
#include "sv_text_utils.h"

namespace kasr {
namespace {

constexpr const char* kLogPrefix = "kirami-asr-sensevoice";
constexpr float kLnEps = 1e-5f;
constexpr double kPi = 3.14159265358979323846;

constexpr int kSampleRate = 16000;
constexpr int kWinLen = 400;
constexpr int kShift = 160;
constexpr int kNfft = 512;
constexpr int kNmel = 80;
constexpr int kLfrM = 7;
constexpr int kLfrN = 6;
constexpr int kFeatDim = kLfrM * kNmel;  // 560
constexpr float kPreemph = 0.97f;
constexpr float kLowFreq = 20.0f;
constexpr float kHighFreq = 8000.0f;
constexpr float kLogFloor = 1.1920929e-07f;

constexpr size_t kPreRollSamples = kSampleRate * 4 / 10;       // 400 ms
constexpr size_t kTailPreRollSamples = kSampleRate * 2 / 10;   // 200 ms
constexpr size_t kMinInferSamples = kSampleRate * 45 / 100;    // 450 ms
constexpr size_t kMaxWindowSamples = kSampleRate * 105 / 10;   // 10.5 s safety cap
constexpr int kSoftPauseUtteranceMs = 5500;
constexpr int kSoftPauseSilenceMs = 300;
constexpr int kNumQueryTokens = 4;

// Scans the trailing window for the lowest-energy 100ms valley so long
// uninterrupted speech splits between words instead of chopping mid-syllable.
size_t FindEnergyValleySplit(const std::vector<float>& pcm,
                             size_t search_back_samples) {
  constexpr size_t kWin = kSampleRate / 10;   // 100 ms (1600 samples)
  constexpr size_t kHop = kSampleRate / 40;   // 25 ms  (400 samples)
  constexpr size_t kGuardTail = kSampleRate * 3 / 20;  // keep >= 150 ms after
  if (pcm.size() <= kWin + kGuardTail + kMinInferSamples) {
    return pcm.size();
  }
  const size_t min_start =
      pcm.size() > search_back_samples
          ? std::max(kMinInferSamples, pcm.size() - search_back_samples)
          : kMinInferSamples;
  const size_t max_start = pcm.size() - kWin - kGuardTail;
  if (min_start >= max_start) {
    return pcm.size();
  }
  double best_energy = 1e30;
  size_t best_split = max_start + kWin / 2;
  for (size_t pos = min_start; pos <= max_start; pos += kHop) {
    double sum = 0.0;
    for (size_t i = 0; i < kWin; ++i) {
      double v = pcm[pos + i];
      sum += v * v;
    }
    if (sum < best_energy) {
      best_energy = sum;
      best_split = pos + kWin / 2;
    }
  }
  return best_split;
}

// Exact IDs verified from FunAudioLLM/SenseVoice/model.py.
int LanguageQueryToken(const std::string& lang) {
  if (lang == "zh") return 3;
  if (lang == "en") return 4;
  if (lang == "yue") return 7;
  if (lang == "ja") return 11;
  if (lang == "ko") return 12;
  return 0;  // auto
}

std::string NormalizeLangTagCode(const std::string& tag) {
  if (tag == "<|zh|>") return "zh";
  if (tag == "<|en|>") return "en";
  if (tag == "<|ja|>") return "ja";
  if (tag == "<|ko|>") return "ko";
  if (tag == "<|yue|>") return "yue";
  return {};
}

bool IsValidLanguageCode(const std::string& lang) {
  return lang == "auto" || lang == "zh" || lang == "en" || lang == "ja" ||
         lang == "ko" || lang == "yue";
}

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

struct FbankWorkspace {
  std::vector<float> hamming;
  std::vector<float> mel_fb;
  std::vector<float> feat;
  std::vector<float> frame;
  std::vector<float> re;
  std::vector<float> im;

  FbankWorkspace() {
    hamming.resize(kWinLen);
    for (int i = 0; i < kWinLen; ++i) {
      hamming[i] = 0.54f - 0.46f * static_cast<float>(
                                       std::cos(2.0 * kPi * i / (kWinLen - 1)));
    }
    const int nbin = kNfft / 2 + 1;
    mel_fb.assign(static_cast<size_t>(kNmel * nbin), 0.0f);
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
          mel_fb[static_cast<size_t>(m * nbin + k)] =
              mf <= center ? (mf - left) / (center - left)
                           : (right - mf) / (right - center);
        }
      }
    }
    frame.resize(kWinLen);
    re.resize(kNfft);
    im.resize(kNfft);
  }

  int Compute(const float* wav, size_t n_samples, std::vector<float>& out_lfr) {
    if (n_samples < static_cast<size_t>(kWinLen)) return 0;
    const int raw_t =
        static_cast<int>((n_samples - static_cast<size_t>(kWinLen)) / kShift) +
        1;
    if (raw_t < 1) return 0;
    const int nbin = kNfft / 2 + 1;
    feat.resize(static_cast<size_t>(raw_t * kNmel));
    for (int t = 0; t < raw_t; ++t) {
      const float* s = wav + static_cast<size_t>(t) * kShift;
      double mean = 0.0;
      for (int i = 0; i < kWinLen; ++i) mean += s[i] * 32768.0f;
      mean /= kWinLen;
      for (int i = 0; i < kWinLen; ++i) {
        frame[i] = s[i] * 32768.0f - static_cast<float>(mean);
      }
      for (int i = kWinLen - 1; i > 0; --i) {
        frame[i] -= kPreemph * frame[i - 1];
      }
      frame[0] -= kPreemph * frame[0];
      for (int i = 0; i < kNfft; ++i) {
        re[i] = i < kWinLen ? frame[i] * hamming[i] : 0.0f;
        im[i] = 0.0f;
      }
      FftRadix2(re, im, kNfft);
      for (int m = 0; m < kNmel; ++m) {
        const float* fb_row = mel_fb.data() + static_cast<size_t>(m * nbin);
        float energy = 0.0f;
        for (int k = 0; k < nbin; ++k) {
          if (fb_row[k] > 0.0f) {
            energy += fb_row[k] * (re[k] * re[k] + im[k] * im[k]);
          }
        }
        feat[static_cast<size_t>(t * kNmel + m)] =
            std::logf(energy > kLogFloor ? energy : kLogFloor);
      }
    }
    const int pad = (kLfrM - 1) / 2;
    const int tl = (raw_t + kLfrN - 1) / kLfrN;
    out_lfr.resize(static_cast<size_t>(tl * kFeatDim));
    for (int i = 0; i < tl; ++i) {
      for (int j = 0; j < kLfrM; ++j) {
        int src_t = i * kLfrN + j - pad;
        if (src_t < 0) src_t = 0;
        if (src_t >= raw_t) src_t = raw_t - 1;
        std::memcpy(
            out_lfr.data() + static_cast<size_t>(i * kFeatDim + j * kNmel),
            feat.data() + static_cast<size_t>(src_t * kNmel),
            static_cast<size_t>(kNmel) * sizeof(float));
      }
    }
    return tl;
  }
};

struct SvModelConfig {
  int d_model = 512;
  int n_head = 4;
  int num_blocks = 50;
  int tp_blocks = 20;
  int kernel = 11;
  int vocab = 25055;
  int blank = 0;
};

struct SvModel {
  SvModelConfig cfg;
  gguf_context* gguf = nullptr;
  ggml_context* ctx_meta = nullptr;
  ggml_context* ctx_w = nullptr;
  ggml_backend_buffer_t weights_buffer = nullptr;
  std::map<std::string, ggml_tensor*> tensors;
  std::vector<std::string> vocab;
  std::vector<float> embed_f32;
  int64_t embed_rows = 0;

  ggml_tensor* Get(const std::string& name) const {
    auto it = tensors.find(name);
    return it == tensors.end() ? nullptr : it->second;
  }

  void Free() {
    if (gguf) {
      gguf_free(gguf);
      gguf = nullptr;
    }
    if (ctx_meta) {
      ggml_free(ctx_meta);
      ctx_meta = nullptr;
    }
    if (weights_buffer) {
      ggml_backend_buffer_free(weights_buffer);
      weights_buffer = nullptr;
    }
    if (ctx_w) {
      ggml_free(ctx_w);
      ctx_w = nullptr;
    }
    tensors.clear();
    vocab.clear();
    embed_f32.clear();
    embed_rows = 0;
  }
};

struct GraphBackend {
  ggml_backend_t backend = nullptr;
  ggml_backend_buffer_type_t buft = nullptr;
  bool is_cpu = true;
  std::string backend_name = "cpu";
  std::string device_name = "CPU";

  void Free() {
    if (backend) {
      ggml_backend_free(backend);
      backend = nullptr;
    }
    buft = nullptr;
  }
};

std::string LowerCopy(const char* s) {
  std::string out = s ? s : "";
  for (char& c : out) {
    if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
  }
  return out;
}

ggml_backend_dev_t FindVulkanDevice() {
  ggml_backend_load_all();
  ggml_backend_dev_t igpu = nullptr;
  for (size_t i = 0; i < ggml_backend_dev_count(); ++i) {
    ggml_backend_dev_t dev = ggml_backend_dev_get(i);
    enum ggml_backend_dev_type type = ggml_backend_dev_type(dev);
    if (type != GGML_BACKEND_DEVICE_TYPE_GPU &&
        type != GGML_BACKEND_DEVICE_TYPE_IGPU) {
      continue;
    }
    std::string reg =
        LowerCopy(ggml_backend_reg_name(ggml_backend_dev_backend_reg(dev)));
    std::string name = LowerCopy(ggml_backend_dev_name(dev));
    std::string desc = LowerCopy(ggml_backend_dev_description(dev));
    if (reg.find("vulkan") != std::string::npos ||
        name.find("vulkan") != std::string::npos ||
        desc.find("vulkan") != std::string::npos) {
      if (type == GGML_BACKEND_DEVICE_TYPE_GPU) return dev;
      if (!igpu) igpu = dev;
    }
  }
  return igpu;
}

bool InitCpuBackend(GraphBackend& out, int threads) {
  out.Free();
  out.backend = ggml_backend_cpu_init();
  if (!out.backend) return false;
  out.buft = ggml_backend_get_default_buffer_type(out.backend);
  if (!out.buft) {
    out.Free();
    return false;
  }
  ggml_backend_cpu_set_n_threads(out.backend, std::clamp(threads, 1, 4));
  out.is_cpu = true;
  out.backend_name = "cpu";
  out.device_name = "CPU";
  return true;
}

bool InitVulkanBackend(GraphBackend& out) {
  out.Free();
  ggml_backend_dev_t dev = FindVulkanDevice();
  if (!dev) return false;
  const char* dev_name = ggml_backend_dev_name(dev);
  const char* dev_desc = ggml_backend_dev_description(dev);
  out.backend = ggml_backend_dev_init(dev, nullptr);
  if (!out.backend) return false;
  out.buft = ggml_backend_get_default_buffer_type(out.backend);
  if (!out.buft) {
    out.Free();
    return false;
  }
  out.is_cpu = false;
  out.backend_name = "vulkan";
  out.device_name = (dev_desc && dev_desc[0])
                        ? std::string(dev_desc)
                        : (dev_name ? std::string(dev_name) : "Vulkan");
  return true;
}

bool LoadSvModel(const std::string& path, ggml_backend_buffer_type_t buft,
                 SvModel& m, std::string* err) {
  m.Free();
  gguf_init_params gp = {true, &m.ctx_meta};
  m.gguf = gguf_init_from_file(path.c_str(), gp);
  if (!m.gguf) {
    if (err) *err = "gguf_init_from_file failed";
    return false;
  }
  auto rd = [&](const char* key, int fallback) {
    int idx = gguf_find_key(m.gguf, key);
    return idx < 0 ? fallback : static_cast<int>(gguf_get_val_u32(m.gguf, idx));
  };
  m.cfg.d_model = rd("sv.output_size", 512);
  m.cfg.n_head = rd("sv.attention_heads", 4);
  m.cfg.num_blocks = rd("sv.num_blocks", 50);
  m.cfg.tp_blocks = rd("sv.tp_blocks", 20);
  m.cfg.kernel = rd("sv.kernel_size", 11);
  m.cfg.vocab = rd("sv.vocab_size", 25055);
  m.cfg.blank = rd("sv.blank_id", 0);

  int vocab_key = gguf_find_key(m.gguf, "sv.vocab");
  if (vocab_key >= 0) {
    int nv = static_cast<int>(gguf_get_arr_n(m.gguf, vocab_key));
    m.vocab.resize(static_cast<size_t>(nv));
    for (int i = 0; i < nv; ++i) {
      const char* s = gguf_get_arr_str(m.gguf, vocab_key, i);
      m.vocab[static_cast<size_t>(i)] = s ? s : "";
    }
  }
  if (m.vocab.empty()) {
    if (err) *err = "model gguf missing sv.vocab";
    m.Free();
    return false;
  }

  const int64_t n_tensors = gguf_get_n_tensors(m.gguf);
  ggml_init_params wp = {
      static_cast<size_t>(n_tensors + 1) * ggml_tensor_overhead(), nullptr,
      true};
  m.ctx_w = ggml_init(wp);
  if (!m.ctx_w) {
    if (err) *err = "ggml_init weight context failed";
    m.Free();
    return false;
  }
  for (int64_t i = 0; i < n_tensors; ++i) {
    const char* name = gguf_get_tensor_name(m.gguf, i);
    ggml_tensor* meta = ggml_get_tensor(m.ctx_meta, name);
    if (!meta) {
      if (err) *err = std::string("missing tensor meta: ") + name;
      m.Free();
      return false;
    }
    ggml_tensor* w = ggml_dup_tensor(m.ctx_w, meta);
    ggml_set_name(w, name);
    m.tensors[name] = w;
  }
  m.weights_buffer = ggml_backend_alloc_ctx_tensors_from_buft(m.ctx_w, buft);
  if (!m.weights_buffer) {
    if (err) *err = "failed to allocate weights buffer";
    m.Free();
    return false;
  }
  ggml_backend_buffer_set_usage(m.weights_buffer,
                                GGML_BACKEND_BUFFER_USAGE_WEIGHTS);

  std::ifstream fin(path, std::ios::binary);
  if (!fin) {
    if (err) *err = "failed to open model file for reading";
    m.Free();
    return false;
  }
  std::vector<uint8_t> read_buf;
  const size_t data_offset = gguf_get_data_offset(m.gguf);
  for (int64_t i = 0; i < n_tensors; ++i) {
    const char* name = gguf_get_tensor_name(m.gguf, i);
    ggml_tensor* w = m.tensors[name];
    const size_t size = ggml_nbytes(w);
    const size_t offset = data_offset + gguf_get_tensor_offset(m.gguf, i);
    read_buf.resize(size);
    fin.seekg(static_cast<std::streamoff>(offset), std::ios::beg);
    fin.read(reinterpret_cast<char*>(read_buf.data()),
             static_cast<std::streamsize>(size));
    if (!fin) {
      if (err) *err = std::string("failed reading tensor: ") + name;
      m.Free();
      return false;
    }
    ggml_backend_tensor_set(w, read_buf.data(), 0, size);
  }
  gguf_free(m.gguf);
  m.gguf = nullptr;
  ggml_free(m.ctx_meta);
  m.ctx_meta = nullptr;

  ggml_tensor* embed = m.Get("embed.weight");
  if (!embed || embed->ne[0] != kFeatDim) {
    if (err) *err = "unexpected embed.weight shape";
    m.Free();
    return false;
  }
  m.embed_rows = embed->ne[1];
  m.embed_f32.resize(static_cast<size_t>(ggml_nelements(embed)));
  if (embed->type == GGML_TYPE_F32) {
    ggml_backend_tensor_get(embed, m.embed_f32.data(), 0, ggml_nbytes(embed));
  } else if (embed->type == GGML_TYPE_F16) {
    std::vector<ggml_fp16_t> tmp(m.embed_f32.size());
    ggml_backend_tensor_get(embed, tmp.data(), 0, ggml_nbytes(embed));
    for (size_t i = 0; i < m.embed_f32.size(); ++i) {
      m.embed_f32[i] = ggml_fp16_to_fp32(tmp[i]);
    }
  } else {
    if (err) *err = "unsupported embed.weight type";
    m.Free();
    return false;
  }
  return true;
}

ggml_tensor* LinearOp(ggml_context* c, ggml_tensor* w, ggml_tensor* b,
                      ggml_tensor* x) {
  ggml_tensor* y = ggml_mul_mat(c, w, x);
  return b ? ggml_add(c, y, b) : y;
}

ggml_tensor* LayerNormOp(ggml_context* c, ggml_tensor* x, ggml_tensor* g,
                         ggml_tensor* b) {
  return ggml_add(c, ggml_mul(c, ggml_norm(c, x, kLnEps), g), b);
}

ggml_tensor* SanmAttn(ggml_context* c, const SvModel& m, const std::string& p,
                      ggml_tensor* x, int T) {
  const int D = m.cfg.d_model;
  const int H = m.cfg.n_head;
  const int dk = D / H;
  const int K = m.cfg.kernel;
  ggml_tensor* qkv = LinearOp(c, m.Get(p + "linear_q_k_v.weight"),
                              m.Get(p + "linear_q_k_v.bias"), x);
  size_t nb1 = qkv->nb[1];
  ggml_tensor* q = ggml_cont(c, ggml_view_2d(c, qkv, D, T, nb1, 0));
  ggml_tensor* k = ggml_cont(
      c, ggml_view_2d(c, qkv, D, T, nb1, static_cast<size_t>(D) * sizeof(float)));
  ggml_tensor* v = ggml_cont(
      c, ggml_view_2d(c, qkv, D, T, nb1,
                      static_cast<size_t>(2 * D) * sizeof(float)));
  const int pad = (K - 1) / 2;
  ggml_tensor* fk = m.Get(p + "fsmn_block.weight");
  ggml_tensor* vp = ggml_pad_ext(c, v, 0, 0, pad, pad, 0, 0, 0, 0);
  ggml_tensor* fsmn = v;
  for (int j = 0; j < K; ++j) {
    ggml_tensor* sl =
        ggml_view_2d(c, vp, D, T, vp->nb[1], static_cast<size_t>(j) * vp->nb[1]);
    ggml_tensor* wj =
        ggml_view_1d(c, fk, D, static_cast<size_t>(j) * fk->nb[1]);
    fsmn = ggml_add(c, fsmn, ggml_mul(c, ggml_cont(c, sl), wj));
  }
  q = ggml_permute(c, ggml_reshape_3d(c, q, dk, H, T), 0, 2, 1, 3);
  k = ggml_permute(c, ggml_reshape_3d(c, k, dk, H, T), 0, 2, 1, 3);
  ggml_tensor* vh =
      ggml_cont(c, ggml_permute(c, ggml_reshape_3d(c, v, dk, H, T), 1, 2, 0, 3));
  ggml_tensor* kq = ggml_soft_max(
      c, ggml_scale(c, ggml_mul_mat(c, k, q), 1.0f / std::sqrtf(static_cast<float>(dk))));
  ggml_tensor* o = ggml_cont_2d(
      c, ggml_permute(c, ggml_mul_mat(c, vh, kq), 0, 2, 1, 3), D, T);
  return ggml_add(c, LinearOp(c, m.Get(p + "linear_out.weight"),
                              m.Get(p + "linear_out.bias"), o),
                  fsmn);
}

ggml_tensor* SanmLayer(ggml_context* c, const SvModel& m, const std::string& p,
                       ggml_tensor* x, int T, bool residual) {
  ggml_tensor* r = x;
  ggml_tensor* h =
      LayerNormOp(c, x, m.Get(p + "norm1.weight"), m.Get(p + "norm1.bias"));
  ggml_tensor* sa = SanmAttn(c, m, p + "self_attn.", h, T);
  x = residual ? ggml_add(c, r, sa) : sa;
  r = x;
  h = LayerNormOp(c, x, m.Get(p + "norm2.weight"), m.Get(p + "norm2.bias"));
  h = LinearOp(c, m.Get(p + "feed_forward.w_1.weight"),
               m.Get(p + "feed_forward.w_1.bias"), h);
  h = ggml_relu(c, h);
  h = LinearOp(c, m.Get(p + "feed_forward.w_2.weight"),
               m.Get(p + "feed_forward.w_2.bias"), h);
  return ggml_add(c, r, h);
}

ggml_cgraph* BuildSenseVoiceGraph(ggml_context* c, const SvModel& m, int N,
                                  ggml_tensor** out_x,
                                  ggml_tensor** out_logits) {
  ggml_tensor* x = ggml_new_tensor_2d(c, GGML_TYPE_F32, kFeatDim, N);
  ggml_set_input(x);
  ggml_tensor* h = SanmLayer(c, m, "encoder.encoders0.0.", x, N, false);
  for (int i = 0; i < m.cfg.num_blocks - 1; ++i) {
    h = SanmLayer(c, m, "encoder.encoders." + std::to_string(i) + ".", h, N,
                  true);
  }
  h = LayerNormOp(c, h, m.Get("encoder.after_norm.weight"),
                  m.Get("encoder.after_norm.bias"));
  for (int i = 0; i < m.cfg.tp_blocks; ++i) {
    h = SanmLayer(c, m, "encoder.tp_encoders." + std::to_string(i) + ".", h, N,
                  true);
  }
  h = LayerNormOp(c, h, m.Get("encoder.tp_norm.weight"),
                  m.Get("encoder.tp_norm.bias"));
  ggml_tensor* logits =
      LinearOp(c, m.Get("ctc.ctc_lo.weight"), m.Get("ctc.ctc_lo.bias"), h);
  ggml_set_output(logits);
  ggml_cgraph* gf = ggml_new_graph_custom(c, 32768, false);
  ggml_build_forward_expand(gf, logits);
  if (out_x) *out_x = x;
  if (out_logits) *out_logits = logits;
  return gf;
}

void AddPosEnc(std::vector<float>& x, int T, int depth) {
  double inc = std::log(10000.0) / (depth / 2.0 - 1.0);
  for (int t = 0; t < T; ++t) {
    double pos = t + 1;
    for (int i = 0; i < depth / 2; ++i) {
      double its = std::exp(i * -inc);
      double st = pos * its;
      x[static_cast<size_t>(t * depth + i)] += static_cast<float>(std::sin(st));
      x[static_cast<size_t>(t * depth + depth / 2 + i)] +=
          static_cast<float>(std::cos(st));
    }
  }
}

std::string DetokWithTags(const std::vector<int>& ids,
                          const std::vector<std::string>& vocab) {
  std::string out;
  for (int id : ids) {
    if (id < 0 || id >= static_cast<int>(vocab.size())) continue;
    out += vocab[static_cast<size_t>(id)];
  }
  return out;
}

struct SvRunner {
  GraphBackend be;
  SvModel model;
  ggml_gallocr_t gallocr = nullptr;
  std::vector<uint8_t> graph_meta;
  std::vector<float> lfr_buf;
  std::vector<float> inp_buf;
  std::vector<float> logits_buf;
  std::vector<int> ids_buf;
  FbankWorkspace fbank;
  int max_frames = 180;  // up to ~10.5s LFR audio + 4 query tokens
  int qtok[kNumQueryTokens] = {0, 1, 2, 14};

  void SetLanguage(const std::string& language) {
    qtok[0] = LanguageQueryToken(language);
  }

  void Free() {
    if (gallocr) {
      ggml_gallocr_free(gallocr);
      gallocr = nullptr;
    }
    model.Free();
    be.Free();
  }

  bool Init(const std::string& model_path, bool prefer_gpu, int threads,
            int max_utt_ms, const std::string& language, std::string* err) {
    Free();
    int max_t = ((std::max(max_utt_ms, 6000) + 500) * 16 - kWinLen) / kShift + 1;
    max_t = (max_t + kLfrN - 1) / kLfrN + 4;
    max_frames = kNumQueryTokens + max_t;
    qtok[0] = LanguageQueryToken(language);
    qtok[1] = 1;
    qtok[2] = 2;
    qtok[3] = 14;  // withitn; punctuation stripped cleanly in sv_text_utils

    graph_meta.resize(16 * 1024 * 1024);

    auto try_backend = [&](bool use_vulkan) -> bool {
      if (use_vulkan) {
        if (!InitVulkanBackend(be)) {
          LogSidecar(kLogPrefix, "Vulkan backend unavailable; falling back to CPU");
          return false;
        }
      } else {
        if (!InitCpuBackend(be, threads)) {
          if (err) *err = "failed to init CPU backend";
          return false;
        }
      }
      std::string load_err;
      if (!LoadSvModel(model_path, be.buft, model, &load_err)) {
        LogSidecar(kLogPrefix, "model load failed on " + be.backend_name +
                                   ": " + load_err);
        model.Free();
        be.Free();
        if (!use_vulkan && err) *err = load_err;
        return false;
      }
      for (int id : qtok) {
        if (id < 0 || id >= model.embed_rows) {
          LogSidecar(kLogPrefix, "query token out of range");
          model.Free();
          be.Free();
          if (!use_vulkan && err) *err = "query token out of range";
          return false;
        }
      }
      gallocr = ggml_gallocr_new(be.buft);
      if (!gallocr) {
        model.Free();
        be.Free();
        if (!use_vulkan && err) *err = "ggml_gallocr_new failed";
        return false;
      }
      // Reserve ONE reusable VRAM/RAM compute arena for max_frames so
      // sliding-window inferences never churn vkAllocateMemory/vkFreeMemory.
      {
        ggml_init_params cp = {graph_meta.size(), graph_meta.data(), true};
        ggml_context* c = ggml_init(cp);
        ggml_cgraph* gf = BuildSenseVoiceGraph(c, model, max_frames, nullptr, nullptr);
        bool reserved = ggml_gallocr_reserve(gallocr, gf);
        ggml_free(c);
        if (!reserved) {
          LogSidecar(kLogPrefix, "gallocr_reserve failed on " + be.backend_name);
          Free();
          if (!use_vulkan && err) *err = "gallocr_reserve failed";
          return false;
        }
      }
      // Warmup once (2.0s) so Vulkan SPIR-V pipelines compile before `ready`
      // instead of stalling the first real speech window.
      std::vector<float> dummy(kSampleRate * 2, 0.0f);
      std::string dummy_out;
      if (!Run(dummy.data(), dummy.size(), &dummy_out)) {
        LogSidecar(kLogPrefix, "warmup compute failed on " + be.backend_name);
        Free();
        if (!use_vulkan && err) *err = "warmup compute failed";
        return false;
      }
      return true;
    };

    if (prefer_gpu && try_backend(true)) {
      return true;
    }
    return try_backend(false);
  }

  bool Run(const float* wav, size_t n_samples, std::string* out_raw_with_tags) {
    if (out_raw_with_tags) out_raw_with_tags->clear();
    int T = fbank.Compute(wav, n_samples, lfr_buf);
    if (T <= 0) return true;
    if (kNumQueryTokens + T > max_frames) {
      T = max_frames - kNumQueryTokens;
    }
    const int N = kNumQueryTokens + T;
    inp_buf.resize(static_cast<size_t>(N * kFeatDim));
    for (int i = 0; i < kNumQueryTokens; ++i) {
      std::memcpy(
          inp_buf.data() + static_cast<size_t>(i * kFeatDim),
          model.embed_f32.data() + static_cast<size_t>(qtok[i] * kFeatDim),
          static_cast<size_t>(kFeatDim) * sizeof(float));
    }
    std::memcpy(inp_buf.data() + static_cast<size_t>(kNumQueryTokens * kFeatDim),
                lfr_buf.data(), static_cast<size_t>(T * kFeatDim) * sizeof(float));
    const float sc = std::sqrtf(static_cast<float>(model.cfg.d_model));
    for (float& v : inp_buf) v *= sc;
    AddPosEnc(inp_buf, N, kFeatDim);

    ggml_init_params cp = {graph_meta.size(), graph_meta.data(), true};
    ggml_context* c = ggml_init(cp);
    ggml_tensor* x = nullptr;
    ggml_tensor* logits = nullptr;
    ggml_cgraph* gf = BuildSenseVoiceGraph(c, model, N, &x, &logits);
    if (!ggml_gallocr_alloc_graph(gallocr, gf)) {
      ggml_free(c);
      return false;
    }
    ggml_backend_tensor_set(x, inp_buf.data(), 0, ggml_nbytes(x));
    enum ggml_status status = ggml_backend_graph_compute(be.backend, gf);
    if (status != GGML_STATUS_SUCCESS) {
      ggml_free(c);
      return false;
    }
    const int V = model.cfg.vocab;
    logits_buf.resize(static_cast<size_t>(V * N));
    ggml_backend_tensor_get(logits, logits_buf.data(), 0, ggml_nbytes(logits));
    ggml_free(c);

    ids_buf.clear();
    int prev = -1;
    for (int n = 0; n < N; ++n) {
      const float* col = logits_buf.data() + static_cast<size_t>(n * V);
      int argmax = 0;
      float best = col[0];
      for (int v = 1; v < V; ++v) {
        if (col[v] > best) {
          best = col[v];
          argmax = v;
        }
      }
      if (argmax != prev && argmax != model.cfg.blank) {
        ids_buf.push_back(argmax);
      }
      prev = argmax;
    }
    if (out_raw_with_tags) {
      *out_raw_with_tags = DetokWithTags(ids_buf, model.vocab);
    }
    return true;
  }
};

std::string FindModelFile(const std::filesystem::path& dir,
                          const std::vector<std::string>& names) {
  for (const auto& name : names) {
    std::filesystem::path candidate = dir / name;
    std::error_code ec;
    if (std::filesystem::is_regular_file(candidate, ec)) {
      return candidate.string();
    }
  }
  return {};
}

}  // namespace

SenseVoiceEngine::SenseVoiceEngine(EmitCallback emit)
    : emit_(std::move(emit)) {}

SenseVoiceEngine::~SenseVoiceEngine() { Stop(); }

bool SenseVoiceEngine::Start(const SenseVoiceConfig& config,
                             std::string* error_message) {
  if (started_.load()) {
    if (error_message) *error_message = "engine already started";
    return false;
  }
  stop_requested_.store(false);
  reset_requested_.store(false);
  lang_changed_.store(false);
  epoch_.store(config.epoch);
  {
    std::lock_guard<std::mutex> lock(lang_mutex_);
    pending_language_ = config.language;
  }
  {
    std::lock_guard<std::mutex> lock(buffer_mutex_);
    pending_audio_.clear();
    capture_failed_ = false;
    capture_error_code_.clear();
    capture_error_message_.clear();
    dropped_samples_ = 0;
  }
  started_.store(true);
  worker_ = std::thread(&SenseVoiceEngine::WorkerMain, this, config);
  return true;
}

void SenseVoiceEngine::Reset(int epoch) {
  epoch_.store(epoch);
  reset_requested_.store(true);
  {
    std::lock_guard<std::mutex> lock(buffer_mutex_);
    pending_audio_.clear();
  }
  buffer_cv_.notify_all();
}

void SenseVoiceEngine::SetLanguage(const std::string& language) {
  const std::string normalized =
      IsValidLanguageCode(language) ? language : std::string("auto");
  {
    std::lock_guard<std::mutex> lock(lang_mutex_);
    pending_language_ = normalized;
  }
  lang_changed_.store(true);
  buffer_cv_.notify_all();
}

void SenseVoiceEngine::Stop() {
  if (!started_.load() && !worker_.joinable()) return;
  stop_requested_.store(true);
  buffer_cv_.notify_all();
  capture_.Stop();
  if (worker_.joinable()) worker_.join();
  started_.store(false);
}

void SenseVoiceEngine::OnAudio(const float* samples, size_t count) {
  if (!samples || count == 0 || stop_requested_.load()) return;
  {
    std::lock_guard<std::mutex> lock(buffer_mutex_);
    if (pending_audio_.size() + count > kMaxPendingSamples) {
      size_t drop = (pending_audio_.size() + count) - kMaxPendingSamples;
      if (drop >= pending_audio_.size()) {
        dropped_samples_ += pending_audio_.size();
        pending_audio_.clear();
      } else {
        dropped_samples_ += drop;
        pending_audio_.erase(
            pending_audio_.begin(),
            pending_audio_.begin() + static_cast<long>(drop));
      }
    }
    pending_audio_.insert(pending_audio_.end(), samples, samples + count);
  }
  buffer_cv_.notify_one();
}

void SenseVoiceEngine::OnCaptureError(const std::string& code,
                                      const std::string& message) {
  {
    std::lock_guard<std::mutex> lock(buffer_mutex_);
    capture_failed_ = true;
    capture_error_code_ = code;
    capture_error_message_ = message;
  }
  buffer_cv_.notify_all();
}

void SenseVoiceEngine::EmitError(int epoch, const std::string& code,
                                 const std::string& message, bool fatal) {
  if (!emit_) return;
  emit_("{\"type\":\"error\",\"epoch\":" + std::to_string(epoch) +
        ",\"code\":\"" + kjson::Escape(code) + "\",\"message\":\"" +
        kjson::Escape(message) + "\",\"fatal\":" +
        (fatal ? "true" : "false") + "}");
}

void SenseVoiceEngine::EmitReady(const SenseVoiceConfig& config, int epoch,
                                 const std::string& backend,
                                 const std::string& device_name,
                                 const CaptureFormatInfo& format) {
  if (!emit_) return;
  emit_("{\"type\":\"ready\",\"protocol\":1,\"epoch\":" +
        std::to_string(epoch) +
        ",\"sampleRate\":16000,\"model\":\"sensevoice-small-q8\",\"threads\":" +
        std::to_string(config.threads) + ",\"backend\":\"" +
        kjson::Escape(backend) + "\",\"deviceName\":\"" +
        kjson::Escape(device_name) + "\",\"capture\":{\"sampleRate\":" +
        std::to_string(format.sampleRate) + ",\"channels\":" +
        std::to_string(format.channels) + ",\"bits\":" +
        std::to_string(format.bits) + ",\"bufferMs\":" +
        std::to_string(format.bufferDurationMs) + ",\"direct16k\":" +
        (format.direct16k ? "true" : "false") + ",\"autoConverted\":" +
        (format.autoConverted ? "true" : "false") + "}}");
}

void SenseVoiceEngine::WorkerMain(SenseVoiceConfig config) {
  auto startup_started = std::chrono::steady_clock::now();
  auto log = [](const std::string& msg) { LogSidecar(kLogPrefix, msg); };

  auto finish_failure = [&](const std::string& code, const std::string& msg) {
    EmitError(config.epoch, code, msg, true);
    log("fatal startup error: " + code + " - " + msg);
    started_.store(false);
  };

  DWORD major = 0;
  DWORD build = 0;
  if (!GetWindowsBuildVersion(&major, &build) || major < 10 || build < 20348) {
    finish_failure("UNSUPPORTED_OS",
                   "WASAPI process loopback requires Windows 10 build 20348+");
    return;
  }

  HANDLE target = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, config.pid);
  if (!target) {
    finish_failure("TARGET_PROCESS_NOT_FOUND",
                   "cannot open target pid " + std::to_string(config.pid));
    return;
  }
  CloseHandle(target);

  std::filesystem::path model_dir = Utf8ToWide(config.model_dir);
  std::string sv_model_path =
      FindModelFile(model_dir, {"sensevoice-small-q8.gguf"});
  std::string vad_model_path = FindModelFile(model_dir, {"fsmn-vad.gguf"});
  if (sv_model_path.empty() || vad_model_path.empty()) {
    finish_failure("MODEL_FILES_MISSING",
                   "modelDir missing sensevoice-small-q8.gguf or fsmn-vad.gguf");
    return;
  }

  log("loading fsmn-vad: " + vad_model_path);
  FsmnVadStream vad;
  std::string vad_err;
  if (!vad.Init(vad_model_path, 1, &vad_err)) {
    finish_failure("MODEL_LOAD_FAILED", "fsmn-vad init failed: " + vad_err);
    return;
  }

  log("loading sensevoice model: " + sv_model_path +
      " prefer_gpu=" + (config.prefer_gpu ? "1" : "0") +
      " lang=" + config.language);
  SvRunner runner;
  std::string sv_err;
  if (!runner.Init(sv_model_path, config.prefer_gpu, config.threads,
                   config.max_utterance_ms, config.language, &sv_err)) {
    vad.Shutdown();
    finish_failure("MODEL_LOAD_FAILED", "sensevoice init failed: " + sv_err);
    return;
  }

  CaptureFormatInfo format_info;
  std::string capture_code;
  std::string capture_message;
  bool capture_ok = capture_.Start(
      config.pid,
      [this](const float* samples, size_t count) { OnAudio(samples, count); },
      [this](const std::string& code, const std::string& message) {
        OnCaptureError(code, message);
      },
      &format_info, &capture_code, &capture_message);
  if (!capture_ok) {
    runner.Free();
    vad.Shutdown();
    finish_failure(capture_code.empty() ? "AUDIO_INIT_FAILED" : capture_code,
                   capture_message.empty() ? "audio capture init failed"
                                           : capture_message);
    return;
  }

  double startup_ms =
      std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() -
                                               startup_started)
          .count();
  log("ready backend=" + runner.be.backend_name +
      " device=" + runner.be.device_name +
      " startup_ms=" + std::to_string(startup_ms) +
      " lang=" + config.language +
      " window_ms=" + std::to_string(config.window_interval_ms));
  EmitReady(config, config.epoch, runner.be.backend_name,
            runner.be.device_name, format_info);

  int current_epoch = config.epoch;
  int64_t seq = 0;
  int sentence_id = 1;
  std::string last_partial;
  std::deque<float> pre_roll;
  std::vector<float> utterance_pcm;
  utterance_pcm.reserve(kMaxWindowSamples);
  std::vector<float> chunk;
  chunk.reserve(3200);

  bool in_speech = false;
  int trailing_silence_ms = 0;
  auto last_infer_time = std::chrono::steady_clock::now();
  uint64_t infer_calls = 0;
  uint64_t non_speech_drops = 0;
  double infer_total_ms = 0.0;
  double infer_max_ms = 0.0;

  auto reset_state = [&]() {
    vad.Reset();
    pre_roll.clear();
    utterance_pcm.clear();
    in_speech = false;
    trailing_silence_ms = 0;
    last_partial.clear();
    seq = 0;
    sentence_id = 1;
  };

  auto run_and_emit = [&](bool is_final, size_t override_len = 0) {
    const size_t infer_len = override_len > 0 && override_len <= utterance_pcm.size()
                                 ? override_len
                                 : utterance_pcm.size();
    if (infer_len < kMinInferSamples) return;
    auto t0 = std::chrono::steady_clock::now();
    std::string raw;
    bool ok = runner.Run(utterance_pcm.data(), infer_len, &raw);
    double ms = std::chrono::duration<double, std::milli>(
                    std::chrono::steady_clock::now() - t0)
                    .count();
    ++infer_calls;
    infer_total_ms += ms;
    if (ms > infer_max_ms) infer_max_ms = ms;
    last_infer_time = std::chrono::steady_clock::now();

    if (!ok) {
      log("inference failed on " + runner.be.backend_name +
          "; attempting CPU fallback");
      if (!runner.be.is_cpu) {
        runner.Free();
        std::string fb_err;
        if (!runner.Init(sv_model_path, false, config.threads,
                         config.max_utterance_ms, config.language, &fb_err)) {
          EmitError(current_epoch, "INFERENCE_FAILED", fb_err, true);
          stop_requested_.store(true);
        }
      }
      return;
    }

    if (reset_requested_.load() || epoch_.load() != current_epoch) return;

    SenseVoiceParsedText parsed =
        ParseAndNormalizeSenseVoice(raw, config.strip_punctuation);
    if (parsed.is_non_speech || parsed.text.empty()) {
      ++non_speech_drops;
      return;
    }
    const std::string lang_code = NormalizeLangTagCode(parsed.lang);
    const std::string lang_field =
        lang_code.empty() ? std::string() : ",\"lang\":\"" + lang_code + "\"";
    if (is_final) {
      ++seq;
      if (emit_) {
        emit_("{\"type\":\"final\",\"epoch\":" +
              std::to_string(current_epoch) + ",\"seq\":" +
              std::to_string(seq) + ",\"sentenceId\":" +
              std::to_string(sentence_id) + ",\"text\":\"" +
              kjson::Escape(parsed.text) + "\"" + lang_field + "}");
      }
      ++sentence_id;
    } else if (parsed.text != last_partial) {
      ++seq;
      if (emit_) {
        emit_("{\"type\":\"partial\",\"epoch\":" +
              std::to_string(current_epoch) + ",\"seq\":" +
              std::to_string(seq) + ",\"sentenceId\":" +
              std::to_string(sentence_id) + ",\"text\":\"" +
              kjson::Escape(parsed.text) + "\"" + lang_field + "}");
      }
      last_partial = parsed.text;
    }
  };

  for (;;) {
    if (stop_requested_.load()) break;
    bool did_reset = false;
    bool capture_error = false;
    std::string err_code;
    std::string err_msg;
    chunk.clear();

    {
      std::unique_lock<std::mutex> lock(buffer_mutex_);
      auto wake = [&] {
        return stop_requested_.load() || reset_requested_.load() ||
               lang_changed_.load() || capture_failed_ ||
               pending_audio_.size() >= 1600;
      };
      if (in_speech) {
        buffer_cv_.wait_for(lock, std::chrono::milliseconds(100), wake);
      } else {
        buffer_cv_.wait(lock, wake);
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
      } else if (!pending_audio_.empty()) {
        size_t take = std::min<size_t>(pending_audio_.size(), 3200);
        chunk.assign(pending_audio_.begin(),
                     pending_audio_.begin() + static_cast<long>(take));
        pending_audio_.erase(pending_audio_.begin(),
                             pending_audio_.begin() + static_cast<long>(take));
      }
    }

    if (capture_error) {
      EmitError(current_epoch,
                err_code.empty() ? "AUDIO_CAPTURE_LOST" : err_code,
                err_msg.empty() ? "audio capture failed" : err_msg, true);
      log("capture lost: " + err_code + " " + err_msg);
      break;
    }
    if (did_reset) {
      reset_state();
      log("reset epoch=" + std::to_string(current_epoch));
      continue;
    }
    if (epoch_.load() != current_epoch) {
      current_epoch = epoch_.load();
      reset_requested_.store(false);
      {
        std::lock_guard<std::mutex> lock(buffer_mutex_);
        pending_audio_.clear();
      }
      reset_state();
      continue;
    }
    if (lang_changed_.exchange(false)) {
      std::string next_lang;
      {
        std::lock_guard<std::mutex> lock(lang_mutex_);
        next_lang = pending_language_;
      }
      if (!next_lang.empty() && next_lang != config.language) {
        config.language = next_lang;
        runner.SetLanguage(next_lang);
        last_partial.clear();
        log("hot language switch -> " + next_lang);
      }
    }

    if (chunk.empty()) {
      // WASAPI paused sending packets during silence: advance silence timer.
      if (in_speech) {
        trailing_silence_ms += 100;
        if (trailing_silence_ms >= config.pause_ms) {
          run_and_emit(true);
          utterance_pcm.clear();
          in_speech = false;
          trailing_silence_ms = 0;
          last_partial.clear();
        }
      }
      continue;
    }

    bool speech_active = false;
    int new_frames = 0;
    int speech_frames = 0;
    if (!vad.Process(chunk.data(), chunk.size(), &speech_active, &new_frames,
                     &speech_frames)) {
      log("vad process failed");
      continue;
    }
    const int chunk_ms = static_cast<int>(chunk.size() * 1000 / kSampleRate);
    const bool has_speech_now = speech_active || speech_frames > 0;

    if (!in_speech) {
      if (has_speech_now) {
        utterance_pcm.clear();
        utterance_pcm.insert(utterance_pcm.end(), pre_roll.begin(),
                             pre_roll.end());
        utterance_pcm.insert(utterance_pcm.end(), chunk.begin(), chunk.end());
        pre_roll.clear();
        in_speech = true;
        trailing_silence_ms = 0;
        last_infer_time = std::chrono::steady_clock::now();
      } else {
        pre_roll.insert(pre_roll.end(), chunk.begin(), chunk.end());
        while (pre_roll.size() > kPreRollSamples) pre_roll.pop_front();
      }
      continue;
    }

    // Currently inside a speech segment.
    utterance_pcm.insert(utterance_pcm.end(), chunk.begin(), chunk.end());
    if (utterance_pcm.size() > kMaxWindowSamples) {
      size_t drop = utterance_pcm.size() - kMaxWindowSamples;
      utterance_pcm.erase(utterance_pcm.begin(),
                          utterance_pcm.begin() + static_cast<long>(drop));
    }

    if (has_speech_now) {
      trailing_silence_ms = 0;
    } else {
      trailing_silence_ms += new_frames > 0 ? new_frames * 10 : chunk_ms;
    }

    const int utterance_ms =
        static_cast<int>(utterance_pcm.size() * 1000 / kSampleRate);
    const auto since_infer_ms =
        std::chrono::duration_cast<std::chrono::milliseconds>(
            std::chrono::steady_clock::now() - last_infer_time)
            .count();

    const bool reached_pause = trailing_silence_ms >= config.pause_ms;
    const bool reached_soft_pause =
        utterance_ms >= kSoftPauseUtteranceMs &&
        trailing_silence_ms >= kSoftPauseSilenceMs;
    const bool reached_max_len = utterance_ms >= config.max_utterance_ms;

    if (reached_pause || reached_soft_pause) {
      run_and_emit(true);
      // Retain the trailing 200ms in pre_roll so an immediate next syllable
      // does not lose its opening consonant.
      pre_roll.clear();
      if (utterance_pcm.size() > kTailPreRollSamples) {
        size_t start = utterance_pcm.size() - kTailPreRollSamples;
        pre_roll.insert(pre_roll.end(),
                        utterance_pcm.begin() + static_cast<long>(start),
                        utterance_pcm.end());
      } else {
        pre_roll.insert(pre_roll.end(), utterance_pcm.begin(),
                        utterance_pcm.end());
      }
      utterance_pcm.clear();
      in_speech = false;
      trailing_silence_ms = 0;
      last_partial.clear();
    } else if (reached_max_len) {
      const size_t split_idx =
          FindEnergyValleySplit(utterance_pcm, kSampleRate * 22 / 10);
      run_and_emit(true, split_idx);
      if (split_idx < utterance_pcm.size()) {
        utterance_pcm.erase(
            utterance_pcm.begin(),
            utterance_pcm.begin() + static_cast<long>(split_idx));
      } else {
        utterance_pcm.clear();
        in_speech = false;
      }
      pre_roll.clear();
      trailing_silence_ms = 0;
      last_partial.clear();
      last_infer_time = std::chrono::steady_clock::now();
    } else if (since_infer_ms >= config.window_interval_ms &&
               utterance_pcm.size() >= kMinInferSamples) {
      run_and_emit(false);
    }
  }

  uint64_t dropped = 0;
  {
    std::lock_guard<std::mutex> lock(buffer_mutex_);
    dropped = dropped_samples_;
  }
  char stats[256];
  std::snprintf(stats, sizeof(stats),
                "backend=%s infer_calls=%llu non_speech_drops=%llu "
                "avg_infer_ms=%.2f max_infer_ms=%.2f dropped_samples=%llu",
                runner.be.backend_name.c_str(),
                static_cast<unsigned long long>(infer_calls),
                static_cast<unsigned long long>(non_speech_drops),
                infer_calls > 0 ? infer_total_ms /
                                      static_cast<double>(infer_calls)
                                : 0.0,
                infer_max_ms,
                static_cast<unsigned long long>(dropped));
  log(std::string("engine stats: ") + stats);

  capture_.Stop();
  runner.Free();
  vad.Shutdown();
  started_.store(false);
  log("engine stopped");
}

}  // namespace kasr
