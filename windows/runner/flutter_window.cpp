#include "flutter_window.h"

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "secret_store_bridge.h"
#include "vip_cookie_bridge.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  file_dialog_bridge_ = CreateFileDialogBridge(
      flutter_controller_->engine()->messenger(), GetHandle());
  secret_store_bridge_ =
      CreateSecretStoreBridge(flutter_controller_->engine()->messenger());
  vip_cookie_bridge_ = CreateVipCookieBridge(
      flutter_controller_->engine()->messenger(), GetHandle());
  window_lifecycle_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "bilipure/window_lifecycle",
          &flutter::StandardMethodCodec::GetInstance());
  window_lifecycle_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<
                 flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() != "setWindowBackgroundColor") {
          result->NotImplemented();
          return;
        }
        const auto* arguments = call.arguments();
        int64_t argb = 0;
        if (const auto* value32 = std::get_if<int32_t>(arguments)) {
          argb = *value32;
        } else if (const auto* value64 = std::get_if<int64_t>(arguments)) {
          argb = *value64;
        } else {
          result->Error("invalid_arguments", "Expected an ARGB int");
          return;
        }
        const uint32_t argb_value = static_cast<uint32_t>(argb);
        bg_color_ = RGB((argb_value >> 16) & 0xFF, (argb_value >> 8) & 0xFF,
                        argb_value & 0xFF);
        result->Success();
      });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  window_lifecycle_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }
  DestroyFileDialogBridge(file_dialog_bridge_);
  file_dialog_bridge_ = nullptr;
  DestroySecretStoreBridge(secret_store_bridge_);
  secret_store_bridge_ = nullptr;
  DestroyVipCookieBridge(vip_cookie_bridge_);
  vip_cookie_bridge_ = nullptr;

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Match the native sizing cycle so Dart can freeze heavy layouts instead of
  // guessing with a metrics debounce. WM_SIZING fires only for resize drags,
  // not for moves of the window.
  if (message == WM_SIZING) {
    if (!is_resizing_) {
      is_resizing_ = true;
      if (window_lifecycle_channel_) {
        window_lifecycle_channel_->InvokeMethod("onWindowResizeStart", nullptr);
      }
    }
    if (window_lifecycle_channel_) {
      window_lifecycle_channel_->InvokeMethod("onWindowResizeTick", nullptr);
    }
  } else if (message == WM_EXITSIZEMOVE) {
    if (is_resizing_) {
      is_resizing_ = false;
      if (window_lifecycle_channel_) {
        window_lifecycle_channel_->InvokeMethod("onWindowResizeEnd", nullptr);
      }
    }
  } else if (message == kWmFileDialogBridgeDone) {
    HandleFileDialogBridgeMessage(file_dialog_bridge_);
    return 0;
  } else if (message == WM_ERASEBKGND) {
    // Fill with the current theme surface instead of the default white erase.
    HDC dc = reinterpret_cast<HDC>(wparam);
    RECT client;
    GetClientRect(hwnd, &client);
    HBRUSH brush = CreateSolidBrush(bg_color_);
    FillRect(dc, &client, brush);
    DeleteObject(brush);
    return 1;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      if (flutter_controller_ && flutter_controller_->engine()) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
