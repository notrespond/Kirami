#include "sidecar_utils.h"

#include <fcntl.h>
#include <io.h>

#include <cstdio>
#include <mutex>
#include <thread>

#include "json.h"

namespace kasr {
namespace {

std::mutex g_output_mutex;

}  // namespace

void WriteProtocolLine(const std::string& line) {
  std::lock_guard<std::mutex> lock(g_output_mutex);
  std::fwrite(line.data(), 1, line.size(), stdout);
  std::fputc('\n', stdout);
  std::fflush(stdout);
}

void WriteErrorLine(int epoch, const std::string& code,
                    const std::string& message, bool fatal) {
  WriteProtocolLine("{\"type\":\"error\",\"epoch\":" +
                    std::to_string(epoch) + ",\"code\":\"" +
                    kjson::Escape(code) + "\",\"message\":\"" +
                    kjson::Escape(message) + "\",\"fatal\":" +
                    (fatal ? "true" : "false") + "}");
}

void LogSidecar(const char* prefix, const std::string& message) {
  std::fprintf(stderr, "[%s] %s\n", prefix, message.c_str());
  std::fflush(stderr);
}

DWORD ParseParentPidArg(int argc, wchar_t** argv) {
  for (int i = 1; i < argc; ++i) {
    std::wstring arg = argv[i];
    const std::wstring prefix = L"--parent-pid=";
    if (arg.rfind(prefix, 0) == 0) {
      std::wstring value = arg.substr(prefix.size());
      try {
        return static_cast<DWORD>(std::stoul(value));
      } catch (...) {
        return 0;
      }
    }
  }
  return 0;
}

void StartParentWatchdog(DWORD parent_pid, const char* log_prefix) {
  if (parent_pid == 0) return;
  HANDLE parent = OpenProcess(SYNCHRONIZE, FALSE, parent_pid);
  if (!parent) {
    DWORD err = GetLastError();
    LogSidecar(log_prefix, "parent process " + std::to_string(parent_pid) +
                               " is unavailable at startup (error=" +
                               std::to_string(err) + "); exiting");
    ExitProcess(0);
  }
  std::thread([parent]() {
    WaitForSingleObject(parent, INFINITE);
    // Parent exited or was killed: terminate immediately so the OS reclaims
    // all RAM/VRAM and no sidecar can outlive Kirami.
    ExitProcess(0);
  }).detach();
}

void TuneConsoleEncoding() {
  SetConsoleOutputCP(CP_UTF8);
  SetConsoleCP(CP_UTF8);
  _setmode(_fileno(stdin), _O_BINARY);
  _setmode(_fileno(stdout), _O_BINARY);
  _setmode(_fileno(stderr), _O_BINARY);
}

std::wstring Utf8ToWide(const std::string& value) {
  if (value.empty()) return {};
  int len = MultiByteToWideChar(CP_UTF8, 0, value.data(),
                                static_cast<int>(value.size()), nullptr, 0);
  if (len <= 0) return {};
  std::wstring out(static_cast<size_t>(len), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, value.data(),
                      static_cast<int>(value.size()), out.data(), len);
  return out;
}

bool GetWindowsBuildVersion(DWORD* major, DWORD* build) {
  using RtlGetVersionFn = LONG(WINAPI*)(OSVERSIONINFOEXW*);
  HMODULE ntdll = GetModuleHandleW(L"ntdll.dll");
  if (!ntdll) return false;
  auto fn =
      reinterpret_cast<RtlGetVersionFn>(GetProcAddress(ntdll, "RtlGetVersion"));
  if (!fn) return false;
  OSVERSIONINFOEXW info = {};
  info.dwOSVersionInfoSize = sizeof(info);
  if (fn(&info) != 0) return false;
  if (major) *major = info.dwMajorVersion;
  if (build) *build = info.dwBuildNumber;
  return true;
}

}  // namespace kasr
