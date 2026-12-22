#include "vip_cookie_bridge.h"

#include <WebView2.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <wrl.h>

#include <cmath>
#include <memory>
#include <string>
#include <vector>

using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;
using Value = flutter::EncodableValue;
using Map = flutter::EncodableMap;
using Result = flutter::MethodResult<Value>;

std::wstring Wide(const std::string& input) {
  const int length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                                         input.data(), static_cast<int>(input.size()), nullptr, 0);
  std::wstring result(length, L'\0');
  if (length > 0) MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, input.data(),
                                     static_cast<int>(input.size()), result.data(), length);
  return result;
}

std::string Utf8(const std::wstring& input) {
  const int length = WideCharToMultiByte(CP_UTF8, 0, input.data(),
      static_cast<int>(input.size()), nullptr, 0, nullptr, nullptr);
  std::string result(length, '\0');
  if (length > 0) WideCharToMultiByte(CP_UTF8, 0, input.data(),
      static_cast<int>(input.size()), result.data(), length, nullptr, nullptr);
  return result;
}

const Value* Field(const Map& map, const char* name) {
  const auto it = map.find(Value(name));
  return it == map.end() ? nullptr : &it->second;
}
std::string Text(const Map& map, const char* name) {
  const auto* value = Field(map, name);
  const auto* text = value ? std::get_if<std::string>(value) : nullptr;
  return text ? *text : "";
}
bool Boolean(const Map& map, const char* name) {
  const auto* value = Field(map, name);
  const auto* flag = value ? std::get_if<bool>(value) : nullptr;
  return flag && *flag;
}
struct Cookie {
  std::wstring name, value, domain, path;
  bool secure, http_only;
  double expires = -1;
};

struct Browser {
  ComPtr<ICoreWebView2Environment> environment;
  ComPtr<ICoreWebView2Controller> controller;
  ComPtr<ICoreWebView2CookieManager> cookies;
  std::string profile;
  bool busy = false;
  bool alive = true;
};

class VipCookieBridge {
 public:
  VipCookieBridge(flutter::BinaryMessenger* messenger, HWND parent)
      : parent_(parent), browser_(std::make_shared<Browser>()) {
    channel_ = std::make_unique<flutter::MethodChannel<Value>>(
        messenger, "bilipure/webview_cookies",
        &flutter::StandardMethodCodec::GetInstance());
    channel_->SetMethodCallHandler(
        [this](const auto& call, auto result) {
          Handle(call, std::move(result));
        });
  }
  ~VipCookieBridge() {
    browser_->alive = false;
    if (browser_->controller) browser_->controller->Close();
  }

  void Handle(const flutter::MethodCall<Value>& call, std::unique_ptr<Result> result) {
    if (call.method_name() == "releaseIdle") {
      if (browser_->busy) {
        result->Success(Value(false));
        return;
      }
      const bool had_browser =
          browser_->controller || browser_->cookies || browser_->environment;
      if (browser_->controller) {
        browser_->controller->Close();
        browser_->controller.Reset();
      }
      browser_->cookies.Reset();
      browser_->environment.Reset();
      browser_->profile.clear();
      result->Success(Value(had_browser));
      return;
    }
    if (call.method_name() != "replaceCookies" && call.method_name() != "cookieMetadata") {
      result->NotImplemented(); return;
    }
    const auto* map = call.arguments() ? std::get_if<Map>(call.arguments()) : nullptr;
    if (!map || Text(*map, "profile").empty()) {
      result->Error("invalid_arguments", "Missing WebView profile"); return;
    }
    const auto profile = Text(*map, "profile");
    const auto metadata = call.method_name() == "cookieMetadata";
    std::vector<Cookie> cookies;
    if (!metadata) {
      const auto* input = Field(*map, "cookies");
      const auto* list = input ? std::get_if<flutter::EncodableList>(input) : nullptr;
      if (!list || list->size() > 100) { result->Error("invalid_arguments", "Invalid cookie list"); return; }
      for (const auto& value : *list) {
        const auto* item = std::get_if<Map>(&value);
        if (!item) { result->Error("invalid_arguments", "Invalid cookie"); return; }
        const auto domain = Text(*item, "domain");
        if ((domain != ".bilibili.com" && domain != "bilibili.com" && domain != "account.bilibili.com") ||
            Text(*item, "name").empty() || Text(*item, "path") != "/") {
          result->Error("invalid_arguments", "Cookie outside Bilibili domain"); return;
        }
        Cookie cookie{Wide(Text(*item, "name")), Wide(Text(*item, "value")),
                      Wide(domain), L"/", Boolean(*item, "secure"), Boolean(*item, "httpOnly")};
        if (const auto* expires = Field(*item, "expires")) {
          const auto* number = std::get_if<double>(expires);
          if (!number || !std::isfinite(*number)) { result->Error("invalid_arguments", "Invalid cookie expiry"); return; }
          cookie.expires = *number;
        }
        cookies.push_back(std::move(cookie));
      }
    }
    if (browser_->busy) { result->Error("busy", "Cookie synchronization in progress"); return; }
    if (!browser_->profile.empty() && browser_->profile != profile) {
      result->Error("invalid_profile", "WebView profile changed"); return;
    }
    browser_->busy = true;
    auto browser = browser_;
    std::shared_ptr<Result> reply = std::move(result);
    auto finish = [browser, cookies = std::move(cookies), reply, metadata]() {
      if (!browser->alive) { browser->busy = false; reply->Error("closed", "Window closed"); return; }
      if (metadata) {
        const auto hr = browser->cookies->GetCookies(L"https://account.bilibili.com",
          Callback<ICoreWebView2GetCookiesCompletedHandler>([browser, reply](HRESULT error, ICoreWebView2CookieList* list) -> HRESULT {
            browser->busy = false;
            if (FAILED(error) || !list) { reply->Error("cookies_failed", "Cannot inspect cookies"); return S_OK; }
            UINT count = 0;
            list->get_Count(&count);
            flutter::EncodableList output;
            for (UINT i = 0; i < count; ++i) {
              ComPtr<ICoreWebView2Cookie> cookie;
              if (FAILED(list->GetValueAtIndex(i, &cookie)) || !cookie) {
                reply->Error("cookies_failed", "Cannot inspect cookie"); return S_OK;
              }
              LPWSTR name = nullptr;
              BOOL secure = FALSE, http_only = FALSE, session = FALSE;
              cookie->get_Name(&name);
              cookie->get_IsSecure(&secure);
              cookie->get_IsHttpOnly(&http_only);
              cookie->get_IsSession(&session);
              std::wstring wide_name(name ? name : L"");
              CoTaskMemFree(name);
              const auto narrow = Utf8(wide_name);
              output.emplace_back(Map{{Value("name"), Value(narrow)}, {Value("secure"), Value(!!secure)},
                {Value("httpOnly"), Value(!!http_only)}, {Value("session"), Value(!!session)}});
            }
            reply->Success(Value(output)); return S_OK;
          }).Get());
        if (FAILED(hr)) { browser->busy = false; reply->Error("cookies_failed", "Cannot inspect cookies"); }
        return;
      }
      // This profile belongs exclusively to the VIP checkout. Clear all its
      // cookies before replacing the account, including host-only/subdomain
      // variants the official site may have created during navigation.
      if (FAILED(browser->cookies->DeleteAllCookies())) {
        browser->busy = false; reply->Error("cookies_failed", "Cannot clear previous session"); return;
      }
      for (const auto& item : cookies) {
        ComPtr<ICoreWebView2Cookie> cookie;
        auto hr = browser->cookies->CreateCookie(item.name.c_str(), item.value.c_str(), item.domain.c_str(), item.path.c_str(), &cookie);
        if (SUCCEEDED(hr)) hr = cookie->put_IsSecure(item.secure);
        if (SUCCEEDED(hr)) hr = cookie->put_IsHttpOnly(item.http_only);
        if (SUCCEEDED(hr) && item.expires >= 0) hr = cookie->put_Expires(item.expires);
        if (SUCCEEDED(hr)) hr = browser->cookies->AddOrUpdateCookie(cookie.Get());
        if (FAILED(hr)) { browser->busy = false; reply->Error("cookies_failed", "Cannot synchronize session"); return; }
      }
      browser->busy = false;
      reply->Success();
    };
    if (browser->cookies) { finish(); return; }
    browser->profile = profile;
    const auto parent = parent_;
    auto hr = CreateCoreWebView2EnvironmentWithOptions(nullptr, Wide(profile).c_str(), nullptr,
      Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
        [browser, reply, finish, parent](HRESULT error, ICoreWebView2Environment* environment) -> HRESULT {
          if (FAILED(error) || !environment || !browser->alive) {
            browser->busy = false; browser->profile.clear(); reply->Error("environment_failed", "Cannot open WebView2 profile"); return S_OK;
          }
          browser->environment = environment;
          const auto hr = environment->CreateCoreWebView2Controller(parent,
            Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
              [browser, reply, finish](HRESULT error, ICoreWebView2Controller* controller) -> HRESULT {
                if (FAILED(error) || !controller || !browser->alive) {
                  browser->busy = false; reply->Error("controller_failed", "Cannot access WebView2 cookies"); return S_OK;
                }
                browser->controller = controller;
                controller->put_IsVisible(FALSE);
                ComPtr<ICoreWebView2> view;
                controller->get_CoreWebView2(&view);
                ComPtr<ICoreWebView2_2> view2;
                if (!view || FAILED(view.As(&view2)) || FAILED(view2->get_CookieManager(&browser->cookies))) {
                  browser->busy = false; reply->Error("runtime_unsupported", "WebView2 cookie API unavailable"); return S_OK;
                }
                finish(); return S_OK;
              }).Get());
          if (FAILED(hr)) { browser->busy = false; reply->Error("controller_failed", "Cannot create cookie controller"); }
          return S_OK;
        }).Get());
    if (FAILED(hr)) { browser->busy = false; browser->profile.clear(); reply->Error("runtime_missing", "WebView2 Runtime unavailable"); }
  }
 private:
  HWND parent_;
  std::unique_ptr<flutter::MethodChannel<Value>> channel_;
  std::shared_ptr<Browser> browser_;
};
VipCookieBridge* CreateVipCookieBridge(
    flutter::BinaryMessenger* messenger, HWND parent) {
  return new VipCookieBridge(messenger, parent);
}

void DestroyVipCookieBridge(VipCookieBridge* bridge) {
  delete bridge;
}
