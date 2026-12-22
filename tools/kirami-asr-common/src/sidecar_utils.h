#pragma once

#include <windows.h>

#include <string>

namespace kasr {

void WriteProtocolLine(const std::string& line);
void WriteErrorLine(int epoch, const std::string& code,
                    const std::string& message, bool fatal = false);
void LogSidecar(const char* prefix, const std::string& message);
DWORD ParseParentPidArg(int argc, wchar_t** argv);
void StartParentWatchdog(DWORD parent_pid, const char* log_prefix);
void TuneConsoleEncoding();
std::wstring Utf8ToWide(const std::string& value);
bool GetWindowsBuildVersion(DWORD* major, DWORD* build);

}  // namespace kasr
