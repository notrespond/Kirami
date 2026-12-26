#include "mpv_audio_feeder.h"

#include <algorithm>
#include <cstdio>
#include <vector>

#include "sidecar_utils.h"
#include "text_utils.h"

namespace kasr {
namespace {

constexpr const char* kLogPrefix = "mpv-feeder";
constexpr int kEventShutdown = 1;
constexpr int kEventLogMessage = 2;
constexpr int kEventEndFile = 7;
constexpr int kEndFileReasonEof = 0;
constexpr int kEndFileReasonError = 4;

struct MpvEvent {
  int event_id;
  int error;
  uint64_t reply_userdata;
  void* data;
};

struct MpvEventLogMessage {
  const char* prefix;
  const char* level;
  const char* text;
  int log_level;
};

struct MpvEventEndFile {
  int reason;
  int error;
  int64_t playlist_entry_id;
  int64_t playlist_insert_id;
  int playlist_insert_num_entries;
};

using FnCreate = void* (*)();
using FnInit = int (*)(void*);
using FnTerminate = void (*)(void*);
using FnSetOptionString = int (*)(void*, const char*, const char*);
using FnSetPropertyString = int (*)(void*, const char*, const char*);
using FnSetPropertyAsync = int (*)(void*, uint64_t, const char*, int, void*);
using FnCommand = int (*)(void*, const char**);
constexpr int kMpvFormatFlag = 3;
using FnWaitEvent = MpvEvent* (*)(void*, double);
using FnErrorString = const char* (*)(int);
using FnRequestLog = int (*)(void*, const char*);

}  // namespace

struct MpvAudioFeeder::Api {
  HMODULE mod = nullptr;
  std::string loaded_path;
  FnCreate create = nullptr;
  FnInit initialize = nullptr;
  FnTerminate terminate_destroy = nullptr;
  FnSetOptionString set_option_string = nullptr;
  FnSetPropertyString set_property_string = nullptr;
  FnSetPropertyAsync set_property_async = nullptr;
  FnCommand command = nullptr;
  FnWaitEvent wait_event = nullptr;
  FnErrorString error_string = nullptr;
  FnRequestLog request_log_messages = nullptr;
};

MpvAudioFeeder::~MpvAudioFeeder() {
  Stop();
  std::lock_guard<std::mutex> lock(op_mutex_);
  if (api_) {
    if (api_->mod) FreeLibrary(api_->mod);
    delete api_;
    api_ = nullptr;
  }
}

bool MpvAudioFeeder::LoadLibraryIfNeeded(const std::string& dll_path,
                                         std::string* error_code,
                                         std::string* error_message) {
  if (api_ && api_->mod && api_->loaded_path == dll_path) {
    return true;
  }
  if (api_) {
    if (api_->mod) FreeLibrary(api_->mod);
    delete api_;
    api_ = nullptr;
  }
  if (dll_path.empty()) {
    if (error_code) *error_code = "LIBMPV_PATH_MISSING";
    if (error_message) *error_message = "lookahead mode requires libmpvPath";
    return false;
  }
  std::wstring wide_path = Utf8ToWide(dll_path);
  HMODULE mod = LoadLibraryW(wide_path.c_str());
  if (!mod) {
    if (error_code) *error_code = "LIBMPV_LOAD_FAILED";
    if (error_message) {
      *error_message = "LoadLibraryW failed for libmpv-2.dll (err=" +
                       std::to_string(GetLastError()) + ")";
    }
    return false;
  }
  auto* api = new Api();
  api->mod = mod;
  api->loaded_path = dll_path;
  auto load_sym = [&](const char* name) -> FARPROC {
    return GetProcAddress(mod, name);
  };
  api->create = reinterpret_cast<FnCreate>(load_sym("mpv_create"));
  api->initialize = reinterpret_cast<FnInit>(load_sym("mpv_initialize"));
  api->terminate_destroy =
      reinterpret_cast<FnTerminate>(load_sym("mpv_terminate_destroy"));
  api->set_option_string =
      reinterpret_cast<FnSetOptionString>(load_sym("mpv_set_option_string"));
  api->set_property_string =
      reinterpret_cast<FnSetPropertyString>(load_sym("mpv_set_property_string"));
  api->set_property_async =
      reinterpret_cast<FnSetPropertyAsync>(load_sym("mpv_set_property_async"));
  api->command = reinterpret_cast<FnCommand>(load_sym("mpv_command"));
  api->wait_event = reinterpret_cast<FnWaitEvent>(load_sym("mpv_wait_event"));
  api->error_string =
      reinterpret_cast<FnErrorString>(load_sym("mpv_error_string"));
  api->request_log_messages =
      reinterpret_cast<FnRequestLog>(load_sym("mpv_request_log_messages"));
  if (!api->create || !api->initialize || !api->terminate_destroy ||
      !api->set_option_string || !api->set_property_string || !api->command ||
      !api->wait_event || !api->error_string) {
    FreeLibrary(mod);
    delete api;
    if (error_code) *error_code = "LIBMPV_SYMBOLS_MISSING";
    if (error_message) *error_message = "libmpv-2.dll missing required C API symbols";
    return false;
  }
  api_ = api;
  return true;
}

void MpvAudioFeeder::StopStreamLocked() {
  stream_stop_.store(true);
  running_.store(false);
  paused_.store(false);
  if (on_abort_) on_abort_();

  // Send quit first so event_thread_ wakes immediately from mpv_wait_event,
  // join event_thread_ BEFORE mpv_terminate_destroy (no UAF on mpv_), then
  // destroy mpv_ so ao-pcm closes the pipe write end and unblocks ReadFile
  // BEFORE joining pipe_thread_.
  if (mpv_ && api_) {
    const char* quit_cmd[] = {"quit", nullptr};
    api_->command(mpv_, quit_cmd);
  }
  if (event_thread_.joinable()) {
    event_thread_.join();
  }
  if (mpv_ && api_) {
    api_->terminate_destroy(mpv_);
    mpv_ = nullptr;
  }
  if (!pipe_name_.empty()) {
    // Wake ConnectNamedPipe if it was still waiting for mpv to connect.
    HANDLE wake = CreateFileA(pipe_name_.c_str(), GENERIC_WRITE, 0, nullptr,
                              OPEN_EXISTING, 0, nullptr);
    if (wake != INVALID_HANDLE_VALUE) CloseHandle(wake);
  }
  if (pipe_thread_.joinable()) {
    pipe_thread_.join();
  }
  pipe_name_.clear();
}

bool MpvAudioFeeder::StartStreamLocked(const std::string& url, int64_t start_ms,
                                       bool allow_backup_retry,
                                       std::string* error_code,
                                       std::string* error_message) {
  if (url.empty()) {
    if (error_code) *error_code = "LOOKAHEAD_URL_MISSING";
    if (error_message) *error_message = "lookahead mediaUrl is empty";
    return false;
  }
  StopStreamLocked();

  const uint64_t gen = stream_gen_.fetch_add(1) + 1;
  base_ms_.store(std::max<int64_t>(0, start_ms));
  decoded_samples_.store(0);
  got_first_pcm_.store(false);
  stream_stop_.store(false);
  paused_.store(false);

  pipe_name_ = "\\\\.\\pipe\\kirami-asr-pcm-" +
               std::to_string(GetCurrentProcessId()) + "-" +
               std::to_string(gen);

  HANDLE ready_event = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  if (!ready_event) {
    if (error_code) *error_code = "PIPE_CREATE_FAILED";
    if (error_message) *error_message = "CreateEventW failed";
    return false;
  }

  std::string pipe_name_copy = pipe_name_;
  pipe_thread_ = std::thread([this, pipe_name_copy, gen, ready_event]() {
    HANDLE pipe = CreateNamedPipeA(
        pipe_name_copy.c_str(), PIPE_ACCESS_INBOUND,
        PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT, 1, 0, 262144, 0,
        nullptr);
    SetEvent(ready_event);
    if (pipe == INVALID_HANDLE_VALUE) {
      LogSidecar(kLogPrefix, "CreateNamedPipe failed err=" +
                                 std::to_string(GetLastError()));
      return;
    }
    BOOL connected = ConnectNamedPipe(pipe, nullptr)
                         ? TRUE
                         : (GetLastError() == ERROR_PIPE_CONNECTED);
    if (!connected || stream_stop_.load() || stream_gen_.load() != gen) {
      CloseHandle(pipe);
      return;
    }
    std::vector<uint8_t> raw(32768);
    size_t carry_bytes = 0;
    uint8_t carry[4] = {};
    DWORD bytes_read = 0;
    while (!stream_stop_.load() && stream_gen_.load() == gen) {
      if (!ReadFile(pipe, raw.data(), static_cast<DWORD>(raw.size()),
                    &bytes_read, nullptr) ||
          bytes_read == 0) {
        break;
      }
      if (stream_stop_.load() || stream_gen_.load() != gen) break;
      const uint8_t* ptr = raw.data();
      size_t avail = bytes_read;
      if (carry_bytes > 0) {
        const size_t need = 4 - carry_bytes;
        const size_t copy = std::min(need, avail);
        for (size_t i = 0; i < copy; ++i) carry[carry_bytes + i] = ptr[i];
        carry_bytes += copy;
        ptr += copy;
        avail -= copy;
        if (carry_bytes == 4) {
          float sample = 0.0f;
          std::memcpy(&sample, carry, 4);
          carry_bytes = 0;
          got_first_pcm_.store(true);
          decoded_samples_.fetch_add(1);
          if (on_pcm_) on_pcm_(gen, &sample, 1);
        }
      }
      const size_t floats = avail / 4;
      if (floats > 0) {
        got_first_pcm_.store(true);
        decoded_samples_.fetch_add(floats);
        if (on_pcm_) {
          on_pcm_(gen, reinterpret_cast<const float*>(ptr), floats);
        }
        const size_t rem = avail - floats * 4;
        if (rem > 0) {
          for (size_t i = 0; i < rem; ++i) carry[i] = ptr[floats * 4 + i];
          carry_bytes = rem;
        }
      } else if (avail > 0) {
        for (size_t i = 0; i < avail; ++i) carry[i] = ptr[i];
        carry_bytes = avail;
      }
    }
    DisconnectNamedPipe(pipe);
    CloseHandle(pipe);
  });

  WaitForSingleObject(ready_event, 2000);
  CloseHandle(ready_event);

  void* mpv = api_->create();
  if (!mpv) {
    StopStreamLocked();
    if (error_code) *error_code = "LIBMPV_CREATE_FAILED";
    if (error_message) *error_message = "mpv_create returned null";
    return false;
  }
  auto set_opt = [&](const char* k, const char* v) {
    api_->set_option_string(mpv, k, v);
  };
  set_opt("vid", "no");
  set_opt("vo", "null");
  set_opt("audio-display", "no");
  set_opt("ao", "pcm");
  set_opt("ao-pcm-file", pipe_name_.c_str());
  set_opt("ao-pcm-waveheader", "no");
  set_opt("ao-pcm-append", "no");
  set_opt("audio-samplerate", "16000");
  set_opt("audio-channels", "mono");
  set_opt("audio-format", "float");
  set_opt("untimed", "yes");
  set_opt("hr-seek", "yes");
  set_opt("demuxer-max-bytes", "16MiB");
  set_opt("demuxer-readahead-secs", "10");
  set_opt("network-timeout", "10");
  set_opt("cache", "yes");
  set_opt("ytdl", "no");
  set_opt("config", "no");
  set_opt("load-scripts", "no");
  if (!config_.user_agent.empty()) {
    set_opt("user-agent", config_.user_agent.c_str());
  }
  if (!config_.referer.empty()) {
    set_opt("referrer", config_.referer.c_str());
  }
  if (start_ms > 0) {
    char start_buf[64];
    std::snprintf(start_buf, sizeof(start_buf), "%.3f",
                  static_cast<double>(start_ms) / 1000.0);
    set_opt("start", start_buf);
  }
  if (api_->request_log_messages) api_->request_log_messages(mpv, "error");

  const int init_r = api_->initialize(mpv);
  if (init_r < 0) {
    api_->terminate_destroy(mpv);
    StopStreamLocked();
    if (error_code) *error_code = "LIBMPV_INIT_FAILED";
    if (error_message) {
      *error_message =
          std::string("mpv_initialize failed: ") + api_->error_string(init_r);
    }
    return false;
  }

  if (!config_.cookie.empty()) {
    const std::string cookie_header = "Cookie: " + config_.cookie;
    const char* hdr_cmd[] = {"change-list", "http-header-fields", "append",
                             cookie_header.c_str(), nullptr};
    api_->command(mpv, hdr_cmd);
  }
  for (const auto& header : config_.extra_headers) {
    if (header.empty()) continue;
    const char* hdr_cmd[] = {"change-list", "http-header-fields", "append",
                             header.c_str(), nullptr};
    api_->command(mpv, hdr_cmd);
  }

  const char* load_cmd[] = {"loadfile", url.c_str(), "replace", nullptr};
  const int load_r = api_->command(mpv, load_cmd);
  if (load_r < 0) {
    api_->terminate_destroy(mpv);
    StopStreamLocked();
    if (error_code) *error_code = "LOOKAHEAD_LOAD_FAILED";
    if (error_message) {
      *error_message =
          std::string("mpv loadfile failed: ") + api_->error_string(load_r);
    }
    return false;
  }

  mpv_ = mpv;
  running_.store(true);

  (void)allow_backup_retry;
  event_thread_ = std::thread([this, mpv, gen]() {
    while (!stream_stop_.load() && stream_gen_.load() == gen) {
      MpvEvent* ev = api_->wait_event(mpv, 0.05);
      if (!ev) continue;
      if (ev->event_id == kEventLogMessage) {
        auto* lm = reinterpret_cast<MpvEventLogMessage*>(ev->data);
        if (lm && lm->text) {
          std::string msg = lm->text;
          while (!msg.empty() && (msg.back() == '\n' || msg.back() == '\r')) {
            msg.pop_back();
          }
          if (!msg.empty()) LogSidecar(kLogPrefix, msg);
        }
      } else if (ev->event_id == kEventEndFile) {
        auto* ef = reinterpret_cast<MpvEventEndFile*>(ev->data);
        const int reason = ef ? ef->reason : -1;
        const int err = ef ? ef->error : 0;
        if (stream_stop_.load() || stream_gen_.load() != gen) break;
        if (reason == kEndFileReasonEof) {
          if (on_eof_) on_eof_(gen);
        } else if (reason == kEndFileReasonError) {
          const std::string err_text =
              api_->error_string ? api_->error_string(err) : "load error";
          if (on_error_) {
            on_error_(gen, "LOOKAHEAD_OPEN_FAILED",
                      "audio stream error: " + err_text);
          }
        }
        break;
      } else if (ev->event_id == kEventShutdown) {
        break;
      }
    }
  });

  return true;
}

bool MpvAudioFeeder::Start(const MpvFeederConfig& config, PcmCallback on_pcm,
                           EofCallback on_eof, ErrorCallback on_error,
                           std::string* error_code,
                           std::string* error_message) {
  std::lock_guard<std::mutex> lock(op_mutex_);
  if (!LoadLibraryIfNeeded(config.libmpv_path, error_code, error_message)) {
    return false;
  }
  config_ = config;
  on_pcm_ = std::move(on_pcm);
  on_eof_ = std::move(on_eof);
  on_error_ = std::move(on_error);
  return StartStreamLocked(config_.media_url, config_.start_ms,
                           !config_.backup_url.empty(), error_code,
                           error_message);
}

uint64_t MpvAudioFeeder::Seek(int64_t target_ms, std::string* error_message) {
  std::lock_guard<std::mutex> lock(op_mutex_);
  if (!api_ || !api_->mod) {
    if (error_message) *error_message = "libmpv is not loaded";
    return 0;
  }
  const int64_t clamped = std::max<int64_t>(0, target_ms);
  config_.start_ms = clamped;
  std::string ec;
  if (!StartStreamLocked(config_.media_url, clamped, !config_.backup_url.empty(),
                         &ec, error_message)) {
    return 0;
  }
  return stream_gen_.load();
}

void MpvAudioFeeder::SetPaused(bool paused) {
  if (paused_.exchange(paused) == paused) return;
  std::lock_guard<std::mutex> lock(op_mutex_);
  if (mpv_ && api_ && running_.load()) {
    // Use mpv_set_property_async so WorkerMain never deadlocks against a
    // blocked ao=pcm writer when pipe_thread_ is waiting in OnLookaheadAudio.
    if (api_->set_property_async) {
      int flag = paused ? 1 : 0;
      api_->set_property_async(mpv_, 0, "pause", kMpvFormatFlag, &flag);
    }
  }
}

void MpvAudioFeeder::Stop() {
  std::lock_guard<std::mutex> lock(op_mutex_);
  StopStreamLocked();
}

}  // namespace kasr
