#include "file_dialog_bridge.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shobjidl.h>
#include <wrl/client.h>

#include <cstdio>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <thread>
#include <utility>
#include <vector>

using Microsoft::WRL::ComPtr;
using Value = flutter::EncodableValue;
using Map = flutter::EncodableMap;
using Result = flutter::MethodResult<Value>;

namespace {

std::wstring WideFromUtf8(const std::string& input) {
  if (input.empty()) return std::wstring();
  const int length = MultiByteToWideChar(
      CP_UTF8, 0, input.data(), static_cast<int>(input.size()), nullptr, 0);
  if (length <= 0) return std::wstring();
  std::wstring result(length, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, input.data(), static_cast<int>(input.size()),
                      result.data(), length);
  return result;
}

std::string Utf8FromWide(const std::wstring& input) {
  if (input.empty()) return std::string();
  const int length = WideCharToMultiByte(CP_UTF8, 0, input.data(),
                                         static_cast<int>(input.size()), nullptr,
                                         0, nullptr, nullptr);
  if (length <= 0) return std::string();
  std::string result(length, '\0');
  WideCharToMultiByte(CP_UTF8, 0, input.data(), static_cast<int>(input.size()),
                      result.data(), length, nullptr, nullptr);
  return result;
}

std::string OptionalStringField(const Map& map, const char* key) {
  const auto it = map.find(Value(key));
  if (it == map.end()) return std::string();
  const auto* text = std::get_if<std::string>(&it->second);
  return text ? *text : std::string();
}

std::vector<std::wstring> StringListField(const Map& map, const char* key) {
  std::vector<std::wstring> items;
  const auto it = map.find(Value(key));
  if (it == map.end()) return items;
  const auto* list = std::get_if<flutter::EncodableList>(&it->second);
  if (list == nullptr) return items;
  items.reserve(list->size());
  for (const auto& entry : *list) {
    const auto* text = std::get_if<std::string>(&entry);
    if (text == nullptr || text->empty()) continue;
    std::wstring wide = WideFromUtf8(*text);
    if (!wide.empty()) items.push_back(std::move(wide));
  }
  return items;
}

std::string FormatHResult(HRESULT hr) {
  char buf[32];
  std::snprintf(buf, sizeof(buf), "0x%08X", static_cast<unsigned int>(hr));
  return std::string(buf);
}

enum class DialogMode { kSaveFile, kPickDirectory, kOpenFile };

struct DialogRequest {
  DialogMode mode = DialogMode::kSaveFile;
  std::wstring title;
  std::wstring suggested_name;
  std::wstring confirm_label;
  std::wstring default_extension;
  std::wstring filter_label;
  std::wstring initial_directory;
  std::vector<std::wstring> extensions;
};

struct BridgeState {
  std::mutex mutex;
  bool alive = true;
  bool busy = false;
  HWND host_hwnd = nullptr;
  std::unique_ptr<Result> pending_result;
  bool has_error = false;
  std::string error_code;
  std::string error_message;
  std::optional<std::string> selected_path;
};

void RunDialogWorker(const std::shared_ptr<BridgeState>& state,
                     DialogRequest req) {
  bool has_error = false;
  std::string error_code;
  std::string error_message;
  std::optional<std::string> selected_path;

  const HRESULT hr_com = ::CoInitializeEx(
      nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
  if (FAILED(hr_com) && hr_com != RPC_E_CHANGED_MODE) {
    has_error = true;
    error_code = "com_init_failed";
    error_message = "CoInitializeEx failed: " + FormatHResult(hr_com);
  } else {
    {
      ComPtr<IFileDialog> dialog;
      HRESULT hr = E_FAIL;
      if (req.mode == DialogMode::kSaveFile) {
        ComPtr<IFileSaveDialog> save_dialog;
        hr = ::CoCreateInstance(CLSID_FileSaveDialog, nullptr,
                                CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&save_dialog));
        dialog = save_dialog;
      } else {
        ComPtr<IFileOpenDialog> open_dialog;
        hr = ::CoCreateInstance(CLSID_FileOpenDialog, nullptr,
                                CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&open_dialog));
        dialog = open_dialog;
      }
      if (FAILED(hr) || !dialog) {
        has_error = true;
        error_code = "dialog_create_failed";
        error_message = "CoCreateInstance(IFileDialog) failed: " +
                        FormatHResult(hr);
      } else {
        DWORD options = 0;
        if (SUCCEEDED(dialog->GetOptions(&options))) {
          DWORD flags =
              FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST | FOS_NOCHANGEDIR;
          if (req.mode == DialogMode::kSaveFile) {
            flags |= FOS_OVERWRITEPROMPT;
          } else if (req.mode == DialogMode::kPickDirectory) {
            flags |= FOS_PICKFOLDERS;
          } else {
            flags |= FOS_FILEMUSTEXIST;
          }
          dialog->SetOptions(options | flags);
        }
        if (!req.title.empty()) {
          dialog->SetTitle(req.title.c_str());
        } else if (req.mode == DialogMode::kSaveFile) {
          dialog->SetTitle(L"\x4FDD\x5B58\x56FE\x7247");
        } else if (req.mode == DialogMode::kPickDirectory) {
          dialog->SetTitle(L"\x9009\x62E9\x6587\x4EF6\x5939");
        } else {
          dialog->SetTitle(L"\x9009\x62E9\x6587\x4EF6");
        }
        if (!req.confirm_label.empty()) {
          dialog->SetOkButtonLabel(req.confirm_label.c_str());
        }
        if (!req.suggested_name.empty()) {
          dialog->SetFileName(req.suggested_name.c_str());
        }
        if (!req.initial_directory.empty()) {
          ComPtr<IShellItem> folder;
          if (SUCCEEDED(::SHCreateItemFromParsingName(
                  req.initial_directory.c_str(), nullptr,
                  IID_PPV_ARGS(&folder))) &&
              folder) {
            dialog->SetFolder(folder.Get());
          }
        }

        if (req.mode == DialogMode::kSaveFile ||
            (req.mode == DialogMode::kOpenFile &&
             (!req.extensions.empty() || !req.filter_label.empty()))) {
          std::wstring spec;
          if (req.extensions.empty()) {
            spec = L"*.*";
          } else {
            for (const auto& ext : req.extensions) {
              if (!spec.empty()) spec += L";";
              spec += L"*." + ext;
            }
          }
          std::wstring label = req.filter_label.empty()
                                   ? (req.mode == DialogMode::kSaveFile
                                          ? std::wstring(
                                                L"\x56FE\x7247\x6587\x4EF6")
                                          : std::wstring(L"\x6587\x4EF6"))
                                   : req.filter_label;
          const COMDLG_FILTERSPEC filter_spec{label.c_str(), spec.c_str()};
          dialog->SetFileTypes(1, &filter_spec);
          dialog->SetFileTypeIndex(1);

          if (!req.default_extension.empty()) {
            dialog->SetDefaultExtension(req.default_extension.c_str());
          }
        }

        // Show without a cross-thread owner HWND so Windows runs this modal
        // loop purely inside the worker STA thread without attaching or
        // deadlocking Flutter's merged UI/platform thread.
        hr = dialog->Show(nullptr);
        if (SUCCEEDED(hr)) {
          ComPtr<IShellItem> item;
          hr = dialog->GetResult(&item);
          if (SUCCEEDED(hr) && item) {
            PWSTR wide_path = nullptr;
            hr = item->GetDisplayName(SIGDN_FILESYSPATH, &wide_path);
            if (SUCCEEDED(hr) && wide_path != nullptr) {
              selected_path = Utf8FromWide(std::wstring(wide_path));
              ::CoTaskMemFree(wide_path);
            } else {
              has_error = true;
              error_code = "dialog_result_failed";
              error_message = "GetDisplayName failed: " + FormatHResult(hr);
            }
          }
        } else if (hr != HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
          has_error = true;
          error_code = "dialog_show_failed";
          error_message = "IFileDialog::Show failed: " + FormatHResult(hr);
        }
      }
    }
    if (SUCCEEDED(hr_com)) {
      ::CoUninitialize();
    }
  }

  HWND target = nullptr;
  {
    std::lock_guard<std::mutex> lock(state->mutex);
    if (!state->alive) return;
    state->has_error = has_error;
    state->error_code = std::move(error_code);
    state->error_message = std::move(error_message);
    state->selected_path = std::move(selected_path);
    target = state->host_hwnd;
  }

  if (target == nullptr ||
      !::PostMessageW(target, kWmFileDialogBridgeDone, 0, 0)) {
    std::lock_guard<std::mutex> lock(state->mutex);
    state->busy = false;
    state->pending_result.reset();
  }
}

}  // namespace

class FileDialogBridge {
 public:
  FileDialogBridge(flutter::BinaryMessenger* messenger, HWND parent)
      : state_(std::make_shared<BridgeState>()) {
    state_->host_hwnd = parent;
    channel_ = std::make_unique<flutter::MethodChannel<Value>>(
        messenger, "bilipure/file_dialogs",
        &flutter::StandardMethodCodec::GetInstance());
    channel_->SetMethodCallHandler([this](const auto& call, auto result) {
      HandleCall(call, std::move(result));
    });
  }

  ~FileDialogBridge() {
    std::lock_guard<std::mutex> lock(state_->mutex);
    state_->alive = false;
    state_->host_hwnd = nullptr;
    state_->pending_result.reset();
  }

  void HandleCompletionOnMainThread() {
    std::unique_ptr<Result> result;
    bool has_error = false;
    std::string error_code;
    std::string error_message;
    std::optional<std::string> selected_path;
    HWND host = nullptr;

    {
      std::lock_guard<std::mutex> lock(state_->mutex);
      if (!state_->alive) return;
      result = std::move(state_->pending_result);
      has_error = state_->has_error;
      error_code = std::move(state_->error_code);
      error_message = std::move(state_->error_message);
      selected_path = std::move(state_->selected_path);
      host = state_->host_hwnd;

      state_->busy = false;
      state_->has_error = false;
      state_->error_code.clear();
      state_->error_message.clear();
      state_->selected_path.reset();
    }

    if (host != nullptr && ::IsWindow(host) && ::IsWindowVisible(host) &&
        !::IsIconic(host)) {
      ::SetForegroundWindow(host);
    }

    if (!result) return;
    if (has_error) {
      result->Error(error_code, error_message);
    } else if (selected_path.has_value() && !selected_path->empty()) {
      result->Success(Value(*selected_path));
    } else {
      result->Success(Value());
    }
  }

 private:
  void HandleCall(const flutter::MethodCall<Value>& call,
                  std::unique_ptr<Result> result) {
    DialogMode mode;
    const auto& method = call.method_name();
    if (method == "showSaveFileDialog") {
      mode = DialogMode::kSaveFile;
    } else if (method == "showDirectoryDialog") {
      mode = DialogMode::kPickDirectory;
    } else if (method == "showOpenFileDialog") {
      mode = DialogMode::kOpenFile;
    } else {
      result->NotImplemented();
      return;
    }

    DialogRequest req;
    req.mode = mode;
    if (const auto* map =
            call.arguments() ? std::get_if<Map>(call.arguments()) : nullptr) {
      req.title = WideFromUtf8(OptionalStringField(*map, "title"));
      req.suggested_name =
          WideFromUtf8(OptionalStringField(*map, "suggestedName"));
      req.confirm_label =
          WideFromUtf8(OptionalStringField(*map, "confirmButtonText"));
      req.default_extension =
          WideFromUtf8(OptionalStringField(*map, "defaultExtension"));
      req.filter_label =
          WideFromUtf8(OptionalStringField(*map, "filterLabel"));
      req.initial_directory =
          WideFromUtf8(OptionalStringField(*map, "initialDirectory"));
      req.extensions = StringListField(*map, "extensions");
    }

    {
      std::lock_guard<std::mutex> lock(state_->mutex);
      if (!state_->alive) {
        result->Error("disposed", "FileDialogBridge has been disposed");
        return;
      }
      if (state_->busy) {
        result->Error("busy", "A native file dialog is already open");
        return;
      }
      state_->busy = true;
      state_->has_error = false;
      state_->error_code.clear();
      state_->error_message.clear();
      state_->selected_path.reset();
      state_->pending_result = std::move(result);
    }

    std::thread(RunDialogWorker, state_, std::move(req)).detach();
  }

  std::shared_ptr<BridgeState> state_;
  std::unique_ptr<flutter::MethodChannel<Value>> channel_;
};

FileDialogBridge* CreateFileDialogBridge(flutter::BinaryMessenger* messenger,
                                         HWND parent) {
  return new FileDialogBridge(messenger, parent);
}

void HandleFileDialogBridgeMessage(FileDialogBridge* bridge) {
  if (bridge != nullptr) {
    bridge->HandleCompletionOnMainThread();
  }
}

void DestroyFileDialogBridge(FileDialogBridge* bridge) {
  delete bridge;
}
