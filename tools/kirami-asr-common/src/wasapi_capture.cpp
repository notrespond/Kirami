#include "wasapi_capture.h"

#include <audioclient.h>
#include <audioclientactivationparams.h>
#include <ksmedia.h>
#include <mmdeviceapi.h>
#include <mmreg.h>
#include <objbase.h>
#include <wrl/client.h>
#include <wrl/implements.h>

#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <vector>

namespace kasr {
namespace {

using Microsoft::WRL::ComPtr;

std::string HexHr(HRESULT hr) {
  char buf[32];
  std::snprintf(buf, sizeof(buf), "0x%08X", static_cast<unsigned int>(hr));
  return buf;
}

std::string LogFormat(const WAVEFORMATEX& wfx) {
  char buf[128];
  std::snprintf(buf, sizeof(buf), "rate=%lu ch=%u bits=%u tag=0x%04X",
                static_cast<unsigned long>(wfx.nSamplesPerSec),
                static_cast<unsigned int>(wfx.nChannels),
                static_cast<unsigned int>(wfx.wBitsPerSample),
                static_cast<unsigned int>(wfx.wFormatTag));
  return buf;
}

class ActivationHandler
    : public Microsoft::WRL::RuntimeClass<
          Microsoft::WRL::RuntimeClassFlags<Microsoft::WRL::ClassicCom>,
          IActivateAudioInterfaceCompletionHandler, Microsoft::WRL::FtmBase> {
 public:
  ActivationHandler() = default;

  HRESULT RuntimeClassInitialize(HANDLE event) {
    event_ = event;
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE ActivateCompleted(
      IActivateAudioInterfaceAsyncOperation* operation) override {
    HRESULT hr_activate = E_UNEXPECTED;
    ComPtr<IUnknown> unknown;
    HRESULT hr = E_FAIL;
    if (operation) {
      hr = operation->GetActivateResult(&hr_activate, &unknown);
    }
    if (SUCCEEDED(hr)) hr = hr_activate;
    if (SUCCEEDED(hr) && unknown) {
      hr = unknown.As(&client_);
    }
    result_ = hr;
    if (event_) SetEvent(event_);
    return S_OK;
  }

  HRESULT result() const { return result_; }
  ComPtr<IAudioClient> client() const { return client_; }

 private:
  HANDLE event_ = nullptr;
  HRESULT result_ = E_UNEXPECTED;
  ComPtr<IAudioClient> client_;
};

struct FormatCandidate {
  WAVEFORMATEX wfx{};
  bool is_float = false;
  bool direct16k = false;
  bool auto_converted = false;
};

FormatCandidate MakeFormat(int rate, int channels, int bits, bool is_float,
                           bool auto_converted) {
  FormatCandidate c;
  c.is_float = is_float;
  c.direct16k = (rate == 16000 && channels == 1);
  c.auto_converted = auto_converted;
  c.wfx.wFormatTag =
      is_float ? WAVE_FORMAT_IEEE_FLOAT : WAVE_FORMAT_PCM;
  c.wfx.nChannels = static_cast<WORD>(channels);
  c.wfx.nSamplesPerSec = static_cast<DWORD>(rate);
  c.wfx.wBitsPerSample = static_cast<WORD>(bits);
  c.wfx.nBlockAlign =
      static_cast<WORD>(channels * (bits / 8));
  c.wfx.nAvgBytesPerSec = c.wfx.nSamplesPerSec * c.wfx.nBlockAlign;
  c.wfx.cbSize = 0;
  return c;
}

// Linear interpolation resampler used only when the engine cannot directly
// convert to 16 kHz mono float32. It maintains state across packet boundaries.
class LinearResampler {
 public:
  void Configure(int in_rate) {
    step_ = static_cast<double>(in_rate) / 16000.0;
    started_ = false;
    idx_ = 0;
    next_out_ = 0.0;
    prev_ = 0.0f;
  }

  void Process(const float* input, size_t frames, std::vector<float>& out) {
    out.clear();
    if (frames == 0) return;
    if (!started_) {
      if (frames == 0) return;
      started_ = true;
      idx_ = 0;
      next_out_ = 0.0;
      prev_ = input[0];
      // Emit at input index 0.
      out.push_back(prev_);
      next_out_ += step_;
      // Continue from index 1 using normal loop below.
      for (size_t i = 1; i < frames; ++i) {
        uint64_t current_idx = idx_ + 1;
        float current = input[i];
        while (next_out_ <= static_cast<double>(current_idx)) {
          double frac = next_out_ - static_cast<double>(current_idx - 1);
          frac = std::clamp(frac, 0.0, 1.0);
          out.push_back(static_cast<float>(
              prev_ + (current - prev_) * frac));
          next_out_ += step_;
        }
        prev_ = current;
        idx_ = current_idx;
      }
      return;
    }
    for (size_t i = 0; i < frames; ++i) {
      uint64_t current_idx = idx_ + 1;
      float current = input[i];
      while (next_out_ <= static_cast<double>(current_idx)) {
        double frac = next_out_ - static_cast<double>(current_idx - 1);
        frac = std::clamp(frac, 0.0, 1.0);
        out.push_back(static_cast<float>(
            prev_ + (current - prev_) * frac));
        next_out_ += step_;
      }
      prev_ = current;
      idx_ = current_idx;
    }
  }

 private:
  double step_ = 1.0;
  uint64_t idx_ = 0;
  double next_out_ = 0.0;
  float prev_ = 0.0f;
  bool started_ = false;
};

}  // namespace

WasapiCapture::~WasapiCapture() { Stop(); }

void WasapiCapture::ThreadMain(DWORD target_pid) {
  auto finish_init = [&](bool ok, const std::string& code,
                         const std::string& message) {
    std::lock_guard<std::mutex> lock(init_mutex_);
    init_done_ = true;
    init_ok_ = ok;
    init_error_code_ = code;
    init_error_message_ = message;
    init_cv_.notify_all();
  };

  auto fail_and_signal = [&](const std::string& code,
                             const std::string& message) {
    if (!stopping_.load()) {
      std::fprintf(stderr, "[kirami-asr] capture error %s: %s\n",
                   code.c_str(), message.c_str());
      if (on_error_) on_error_(code, message);
    }
  };

  HRESULT co_hr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  bool com_initialized = SUCCEEDED(co_hr);
  if (co_hr == RPC_E_CHANGED_MODE) {
    // Another library initialized this thread differently; COM is still usable.
    com_initialized = false;
  } else if (FAILED(co_hr)) {
    finish_init(false, "AUDIO_INIT_FAILED",
                "COM initialization failed: " + HexHr(co_hr));
    return;
  }

  ComPtr<IAudioClient> audio_client;
  {
    AUDIOCLIENT_ACTIVATION_PARAMS params{};
    params.ActivationType = AUDIOCLIENT_ACTIVATION_TYPE_PROCESS_LOOPBACK;
    params.ProcessLoopbackParams.TargetProcessId = target_pid;
    params.ProcessLoopbackParams.ProcessLoopbackMode =
        PROCESS_LOOPBACK_MODE_INCLUDE_TARGET_PROCESS_TREE;
    PROPVARIANT activate_params{};
    activate_params.vt = VT_BLOB;
    activate_params.blob.cbSize = sizeof(params);
    activate_params.blob.pBlobData =
        reinterpret_cast<BYTE*>(&params);

    ComPtr<ActivationHandler> handler;
    HRESULT hr_make = Microsoft::WRL::MakeAndInitialize<ActivationHandler>(
        &handler, activate_event_);
    if (FAILED(hr_make) || !handler) {
      finish_init(false, "AUDIO_ACTIVATION_FAILED",
                  "failed to create activation handler: " + HexHr(hr_make));
      if (com_initialized) CoUninitialize();
      return;
    }
    ComPtr<IActivateAudioInterfaceAsyncOperation> async_op;
    HRESULT hr = ActivateAudioInterfaceAsync(
        VIRTUAL_AUDIO_DEVICE_PROCESS_LOOPBACK, __uuidof(IAudioClient),
        &activate_params, handler.Get(), &async_op);
    if (FAILED(hr)) {
      finish_init(false, "AUDIO_ACTIVATION_FAILED",
                  "ActivateAudioInterfaceAsync failed: " + HexHr(hr));
      if (com_initialized) CoUninitialize();
      return;
    }
    DWORD wait = WaitForSingleObject(activate_event_, 8000);
    if (wait != WAIT_OBJECT_0) {
      finish_init(false, "AUDIO_ACTIVATION_FAILED",
                  "ActivateAudioInterfaceAsync timed out");
      if (com_initialized) CoUninitialize();
      return;
    }
    hr = handler->result();
    if (FAILED(hr) || !handler->client()) {
      finish_init(false, "AUDIO_ACTIVATION_FAILED",
                  "process loopback activation failed: " + HexHr(hr));
      if (com_initialized) CoUninitialize();
      return;
    }
    audio_client = handler->client();
  }

  // IMPORTANT: the process-loopback virtual device does not implement
  // GetMixFormat (returns E_NOTIMPL). Construct explicit formats and ask
  // AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM | SRC_DEFAULT_QUALITY to deliver
  // 16 kHz mono float32 directly when the engine supports it.
  // Prefer a short event-driven buffer (20-40 ms) to minimize queueing; fall
  // back to a conservative 200 ms buffer if the engine rejects small sizes.
  const DWORD buffer_candidates_hns[] = {200000, 400000, 2000000};
  const DWORD base_flags = AUDCLNT_STREAMFLAGS_LOOPBACK |
                           AUDCLNT_STREAMFLAGS_EVENTCALLBACK;
  const DWORD convert_flags =
      AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM |
      AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY;
  std::vector<FormatCandidate> candidates;
  candidates.push_back(MakeFormat(16000, 1, 32, true, true));
  candidates.push_back(MakeFormat(16000, 1, 16, false, true));
  // Fallbacks matching Microsoft's ApplicationLoopback sample and common
  // WASAPI shared formats; these require in-sidecar resampling.
  candidates.push_back(MakeFormat(48000, 2, 32, true, false));
  candidates.push_back(MakeFormat(48000, 2, 16, false, false));
  candidates.push_back(MakeFormat(44100, 2, 16, false, false));

  FormatCandidate chosen;
  DWORD chosen_buffer_hns = 0;
  bool initialized = false;
  std::string attempts;
  for (const FormatCandidate& candidate : candidates) {
    DWORD flags = base_flags;
    if (candidate.auto_converted) flags |= convert_flags;
    for (DWORD buffer_hns : buffer_candidates_hns) {
      HRESULT hr = audio_client->Initialize(
          AUDCLNT_SHAREMODE_SHARED, flags, buffer_hns, 0, &candidate.wfx,
          nullptr);
      std::string attempt = LogFormat(candidate.wfx) + " flags=0x" + [&] {
        char buf[16];
        std::snprintf(buf, sizeof(buf), "%08X",
                      static_cast<unsigned int>(flags));
        return std::string(buf);
      }() + " buffer_ms=" + std::to_string(buffer_hns / 10000) +
          " hr=" + HexHr(hr);
      if (!attempts.empty()) attempts += "; ";
      attempts += attempt;
      std::fprintf(stderr, "[kirami-asr] audio init attempt: %s\n",
                   attempt.c_str());
      if (SUCCEEDED(hr)) {
        chosen = candidate;
        chosen_buffer_hns = buffer_hns;
        initialized = true;
        break;
      }
    }
    if (initialized) break;
  }
  if (!initialized) {
    finish_init(false, "AUDIO_INIT_FAILED",
                "IAudioClient::Initialize failed for all formats: " + attempts);
    audio_client.Reset();
    if (com_initialized) CoUninitialize();
    return;
  }

  ComPtr<IAudioCaptureClient> capture_client;
  HRESULT hr = audio_client->GetService(
      IID_PPV_ARGS(capture_client.GetAddressOf()));
  if (FAILED(hr) || !capture_client) {
    finish_init(false, "AUDIO_INIT_FAILED",
                "IAudioCaptureClient unavailable: " + HexHr(hr));
    audio_client.Reset();
    if (com_initialized) CoUninitialize();
    return;
  }
  hr = audio_client->SetEventHandle(audio_event_);
  if (FAILED(hr)) {
    finish_init(false, "AUDIO_INIT_FAILED",
                "IAudioClient::SetEventHandle failed: " + HexHr(hr));
    capture_client.Reset();
    audio_client.Reset();
    if (com_initialized) CoUninitialize();
    return;
  }
  hr = audio_client->Start();
  if (FAILED(hr)) {
    finish_init(false, "AUDIO_INIT_FAILED",
                "IAudioClient::Start failed: " + HexHr(hr));
    capture_client.Reset();
    audio_client.Reset();
    if (com_initialized) CoUninitialize();
    return;
  }

  format_info_.sampleRate = static_cast<int>(chosen.wfx.nSamplesPerSec);
  format_info_.channels = static_cast<int>(chosen.wfx.nChannels);
  format_info_.bits = static_cast<int>(chosen.wfx.wBitsPerSample);
  format_info_.bufferDurationMs =
      static_cast<int>(chosen_buffer_hns / 10000);
  format_info_.isFloat = chosen.is_float;
  format_info_.direct16k = chosen.direct16k;
  format_info_.autoConverted = chosen.auto_converted;
  started_.store(true);
  finish_init(true, "", "");

  LinearResampler resampler;
  resampler.Configure(format_info_.sampleRate);
  std::vector<float> mono;
  std::vector<float> resampled;
  HANDLE handles[2] = {audio_event_, stop_event_};
  bool logged_first_audio = false;
  bool logged_first_packet = false;
  const auto capture_epoch_start = GetTickCount64();
  LARGE_INTEGER qpc_freq{};
  QueryPerformanceFrequency(&qpc_freq);
  uint64_t packet_count = 0;
  uint64_t packet_frames_total = 0;
  uint32_t packet_frames_max = 0;
  uint64_t qpc_latency_count = 0;
  double qpc_latency_sum_ms = 0.0;
  double qpc_latency_max_ms = 0.0;

  while (!stopping_.load()) {
    DWORD wait = WaitForMultipleObjects(2, handles, FALSE, 200);
    if (wait == WAIT_OBJECT_0 + 1 || stopping_.load()) break;

    bool device_lost = false;
    std::string lost_message;
    for (;;) {
      UINT32 packet_frames = 0;
      HRESULT next_hr = capture_client->GetNextPacketSize(&packet_frames);
      if (FAILED(next_hr)) {
        device_lost = true;
        lost_message = "GetNextPacketSize failed: " + HexHr(next_hr);
        break;
      }
      if (packet_frames == 0) break;

      BYTE* data = nullptr;
      UINT32 frames = 0;
      DWORD flags = 0;
      UINT64 qpc_position = 0;
      HRESULT get_hr =
          capture_client->GetBuffer(&data, &frames, &flags, nullptr,
                                    &qpc_position);
      if (FAILED(get_hr)) {
        device_lost = true;
        lost_message = "GetBuffer failed: " + HexHr(get_hr);
        break;
      }
      if (frames > 0) {
        ++packet_count;
        packet_frames_total += frames;
        if (frames > packet_frames_max) packet_frames_max = frames;
        double packet_qpc_latency_ms = -1.0;
        if (qpc_position != 0 && qpc_freq.QuadPart > 0) {
          LARGE_INTEGER now_qpc{};
          QueryPerformanceCounter(&now_qpc);
          const double delta_ms =
              static_cast<double>(now_qpc.QuadPart -
                                  static_cast<LONGLONG>(qpc_position)) *
              1000.0 / static_cast<double>(qpc_freq.QuadPart);
          if (delta_ms >= 0.0 && delta_ms < 60000.0) {
            packet_qpc_latency_ms = delta_ms;
            ++qpc_latency_count;
            qpc_latency_sum_ms += delta_ms;
            if (delta_ms > qpc_latency_max_ms) qpc_latency_max_ms = delta_ms;
          }
        }
        if (!logged_first_packet) {
          logged_first_packet = true;
          std::fprintf(stderr,
                       "[kirami-asr] first packet frames=%u flags=0x%08X "
                       "qpc_latency_ms=%.1f\n",
                       static_cast<unsigned int>(frames),
                       static_cast<unsigned int>(flags),
                       packet_qpc_latency_ms);
        }
        const int channels = std::max(1, format_info_.channels);
        mono.resize(frames);
        if ((flags & AUDCLNT_BUFFERFLAGS_SILENT) != 0) {
          // Never read the audio buffer when the SILENT flag is present; the
          // data pointer may be uninitialized/invalid.
          std::fill(mono.begin(), mono.end(), 0.0f);
        } else if (data != nullptr) {
          if (format_info_.isFloat && format_info_.bits == 32) {
            const float* src = reinterpret_cast<const float*>(data);
            for (UINT32 i = 0; i < frames; ++i) {
              float sum = 0.0f;
              for (int c = 0; c < channels; ++c) sum += src[i * channels + c];
              mono[i] = sum / static_cast<float>(channels);
            }
          } else if (!format_info_.isFloat && format_info_.bits == 16) {
            const int16_t* src = reinterpret_cast<const int16_t*>(data);
            for (UINT32 i = 0; i < frames; ++i) {
              float sum = 0.0f;
              for (int c = 0; c < channels; ++c) {
                sum += static_cast<float>(src[i * channels + c]) / 32768.0f;
              }
              mono[i] = sum / static_cast<float>(channels);
            }
          } else if (!format_info_.isFloat && format_info_.bits == 32) {
            const int32_t* src = reinterpret_cast<const int32_t*>(data);
            for (UINT32 i = 0; i < frames; ++i) {
              float sum = 0.0f;
              for (int c = 0; c < channels; ++c) {
                sum += static_cast<float>(
                           static_cast<double>(src[i * channels + c]) /
                           2147483648.0);
              }
              mono[i] = sum / static_cast<float>(channels);
            }
          } else {
            std::fill(mono.begin(), mono.end(), 0.0f);
          }
        } else {
          std::fill(mono.begin(), mono.end(), 0.0f);
        }

        if ((flags & AUDCLNT_BUFFERFLAGS_DATA_DISCONTINUITY) != 0) {
          resampler.Configure(format_info_.sampleRate);
          std::fprintf(stderr, "[kirami-asr] audio data discontinuity\n");
        }
        if (!logged_first_audio && !(flags & AUDCLNT_BUFFERFLAGS_SILENT)) {
          for (float sample : mono) {
            if (sample > 0.002f || sample < -0.002f) {
              logged_first_audio = true;
              FILETIME ft;
              GetSystemTimePreciseAsFileTime(&ft);
              ULARGE_INTEGER uli;
              uli.LowPart = ft.dwLowDateTime;
              uli.HighPart = ft.dwHighDateTime;
              unsigned long long epoch_ms =
                  (uli.QuadPart / 10000ULL) - 11644473600000ULL;
              std::fprintf(stderr,
                           "[kirami-asr] first_non_silent epoch_ms=%llu "
                           "capture_elapsed_ms=%llu\n",
                           epoch_ms,
                           static_cast<unsigned long long>(
                               GetTickCount64() - capture_epoch_start));
              break;
            }
          }
        }
        if (format_info_.direct16k) {
          if (on_audio_) on_audio_(mono.data(), mono.size());
        } else {
          resampler.Process(mono.data(), mono.size(), resampled);
          if (on_audio_ && !resampled.empty()) {
            on_audio_(resampled.data(), resampled.size());
          }
        }
      }
      HRESULT release_hr = capture_client->ReleaseBuffer(frames);
      if (FAILED(release_hr)) {
        device_lost = true;
        lost_message = "ReleaseBuffer failed: " + HexHr(release_hr);
        break;
      }
    }
    if (device_lost && !stopping_.load()) {
      // Cleanly report default-audio-device changes (for example unplugging
      // headphones can return AUDCLNT_E_DEVICE_INVALIDATED).
      if (chosen.wfx.nSamplesPerSec == 0) {
        lost_message = "audio device invalidated";
      }
      audio_client->Stop();
      fail_and_signal("AUDIO_CAPTURE_LOST", lost_message);
      break;
    }
  }

  if (packet_count > 0) {
    std::fprintf(stderr,
                 "[kirami-asr] capture stats: packets=%llu avg_frames=%.1f "
                 "max_frames=%u qpc_latency_count=%llu "
                 "avg_qpc_latency_ms=%.1f max_qpc_latency_ms=%.1f\n",
                 static_cast<unsigned long long>(packet_count),
                 static_cast<double>(packet_frames_total) /
                     static_cast<double>(packet_count),
                 static_cast<unsigned int>(packet_frames_max),
                 static_cast<unsigned long long>(qpc_latency_count),
                 qpc_latency_count > 0
                     ? qpc_latency_sum_ms /
                           static_cast<double>(qpc_latency_count)
                     : -1.0,
                 qpc_latency_max_ms);
    std::fprintf(stderr, "[kirami-asr] capture buffer_ms=%d\n",
                 format_info_.bufferDurationMs);
  }
  if (audio_client) audio_client->Stop();
  started_.store(false);

  {
    std::lock_guard<std::mutex> lock(init_mutex_);
    if (!init_done_) {
      init_done_ = true;
      init_ok_ = false;
      init_error_code_ = "AUDIO_CAPTURE_LOST";
      init_error_message_ = "capture thread exited before initialization";
      init_cv_.notify_all();
    }
  }
  capture_client.Reset();
  audio_client.Reset();
  if (com_initialized) CoUninitialize();
}

bool WasapiCapture::Start(DWORD target_pid, CaptureAudioCallback on_audio,
                          CaptureErrorCallback on_error,
                          CaptureFormatInfo* out_format,
                          std::string* error_code,
                          std::string* error_message) {
  Stop();
  on_audio_ = std::move(on_audio);
  on_error_ = std::move(on_error);
  stopping_.store(false);
  started_.store(false);
  {
    std::lock_guard<std::mutex> lock(init_mutex_);
    init_done_ = false;
    init_ok_ = false;
    init_error_code_.clear();
    init_error_message_.clear();
    format_info_ = {};
  }
  stop_event_ = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  audio_event_ = CreateEventW(nullptr, FALSE, FALSE, nullptr);
  activate_event_ = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  if (!stop_event_ || !audio_event_ || !activate_event_) {
    if (error_code) *error_code = "AUDIO_INIT_FAILED";
    if (error_message) *error_message = "failed to create Win32 events";
    Stop();
    return false;
  }
  thread_ = std::thread(&WasapiCapture::ThreadMain, this, target_pid);
  {
    std::unique_lock<std::mutex> lock(init_mutex_);
    init_cv_.wait(lock, [&] { return init_done_; });
  }
  if (!init_ok_) {
    if (error_code) *error_code = init_error_code_;
    if (error_message) *error_message = init_error_message_;
    Stop();
    return false;
  }
  if (out_format) *out_format = format_info_;
  return true;
}

void WasapiCapture::Stop() {
  std::lock_guard<std::mutex> lock(stop_mutex_);
  stopping_.store(true);
  if (stop_event_) SetEvent(stop_event_);
  if (thread_.joinable()) thread_.join();
  if (audio_event_) {
    CloseHandle(audio_event_);
    audio_event_ = nullptr;
  }
  if (stop_event_) {
    CloseHandle(stop_event_);
    stop_event_ = nullptr;
  }
  if (activate_event_) {
    CloseHandle(activate_event_);
    activate_event_ = nullptr;
  }
  started_.store(false);
}

}  // namespace kasr
