#include "secret_store_bridge.h"

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>
#include <wincrypt.h>

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

namespace {

constexpr const char* kChannelName = "bilipure/secret_store";
constexpr size_t kMaxSecretBytes = 64 * 1024;

DATA_BLOB MakeBlob(const void* data, size_t size) {
  DATA_BLOB blob{};
  blob.cbData = static_cast<DWORD>(size);
  blob.pbData =
      size == 0 ? nullptr : static_cast<BYTE*>(const_cast<void*>(data));
  return blob;
}

const flutter::EncodableValue* FindArg(const flutter::EncodableMap& map,
                                       const char* key) {
  auto it = map.find(flutter::EncodableValue(key));
  return it == map.end() ? nullptr : &it->second;
}

void HandleProtect(
    const flutter::EncodableMap& args,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto* plaintext_val = FindArg(args, "plaintext");
  const auto* entropy_val = FindArg(args, "entropy");
  const auto* plaintext_ptr =
      plaintext_val ? std::get_if<std::string>(plaintext_val) : nullptr;
  const auto* entropy_ptr =
      entropy_val ? std::get_if<std::string>(entropy_val) : nullptr;
  if (!plaintext_ptr) {
    result->Error("invalid_arguments", "Expected plaintext string.");
    return;
  }
  if (plaintext_ptr->size() > kMaxSecretBytes) {
    result->Error("secret_too_large", "Secret exceeds 64 KiB limit.");
    return;
  }

  std::string plaintext = *plaintext_ptr;
  std::string entropy = entropy_ptr ? *entropy_ptr : std::string();
  DATA_BLOB in_blob = MakeBlob(plaintext.data(), plaintext.size());
  DATA_BLOB entropy_blob = MakeBlob(entropy.data(), entropy.size());
  DATA_BLOB out_blob{};

  BOOL ok = CryptProtectData(
      &in_blob, L"Kirami API Secret", entropy.empty() ? nullptr : &entropy_blob,
      nullptr, nullptr, CRYPTPROTECT_UI_FORBIDDEN, &out_blob);

  if (!plaintext.empty()) {
    SecureZeroMemory(plaintext.data(), plaintext.size());
  }

  if (!ok || !out_blob.pbData) {
    result->Error("dpapi_protect_failed",
                  "CryptProtectData failed with error " +
                      std::to_string(GetLastError()));
    return;
  }

  std::vector<uint8_t> cipher(out_blob.pbData,
                              out_blob.pbData + out_blob.cbData);
  LocalFree(out_blob.pbData);
  result->Success(flutter::EncodableValue(cipher));
}

void HandleUnprotect(
    const flutter::EncodableMap& args,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto* cipher_val = FindArg(args, "ciphertext");
  const auto* entropy_val = FindArg(args, "entropy");
  const auto* cipher_ptr =
      cipher_val ? std::get_if<std::vector<uint8_t>>(cipher_val) : nullptr;
  const auto* entropy_ptr =
      entropy_val ? std::get_if<std::string>(entropy_val) : nullptr;
  if (!cipher_ptr || cipher_ptr->empty()) {
    result->Error("invalid_arguments", "Expected non-empty ciphertext bytes.");
    return;
  }
  if (cipher_ptr->size() > kMaxSecretBytes * 4) {
    result->Error("secret_too_large", "Ciphertext exceeds allowed limit.");
    return;
  }

  std::string entropy = entropy_ptr ? *entropy_ptr : std::string();
  DATA_BLOB in_blob = MakeBlob(cipher_ptr->data(), cipher_ptr->size());
  DATA_BLOB entropy_blob = MakeBlob(entropy.data(), entropy.size());
  DATA_BLOB out_blob{};

  BOOL ok = CryptUnprotectData(
      &in_blob, nullptr, entropy.empty() ? nullptr : &entropy_blob, nullptr,
      nullptr, CRYPTPROTECT_UI_FORBIDDEN, &out_blob);

  if (!ok || (!out_blob.pbData && out_blob.cbData > 0)) {
    result->Error("dpapi_unprotect_failed",
                  "CryptUnprotectData failed with error " +
                      std::to_string(GetLastError()));
    return;
  }

  std::string plaintext;
  if (out_blob.pbData && out_blob.cbData > 0) {
    plaintext.assign(reinterpret_cast<const char*>(out_blob.pbData),
                     out_blob.cbData);
    SecureZeroMemory(out_blob.pbData, out_blob.cbData);
  }
  if (out_blob.pbData) {
    LocalFree(out_blob.pbData);
  }

  result->Success(flutter::EncodableValue(plaintext));
  if (!plaintext.empty()) {
    SecureZeroMemory(plaintext.data(), plaintext.size());
  }
}

}  // namespace

class SecretStoreBridge {
 public:
  explicit SecretStoreBridge(flutter::BinaryMessenger* messenger)
      : channel_(
            std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
                messenger, kChannelName,
                &flutter::StandardMethodCodec::GetInstance())) {
    channel_->SetMethodCallHandler(
        [](const flutter::MethodCall<flutter::EncodableValue>& call,
           std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
               result) {
          const auto* args =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (call.method_name() == "protect") {
            if (!args) {
              result->Error("invalid_arguments", "Expected argument map.");
              return;
            }
            HandleProtect(*args, std::move(result));
            return;
          }
          if (call.method_name() == "unprotect") {
            if (!args) {
              result->Error("invalid_arguments", "Expected argument map.");
              return;
            }
            HandleUnprotect(*args, std::move(result));
            return;
          }
          result->NotImplemented();
        });
  }

 private:
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

SecretStoreBridge* CreateSecretStoreBridge(
    flutter::BinaryMessenger* messenger) {
  return new SecretStoreBridge(messenger);
}

void DestroySecretStoreBridge(SecretStoreBridge* bridge) { delete bridge; }
