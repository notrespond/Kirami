#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  // Named for both Inno Setup's AppMutex and single-instance enforcement.
  // If another Kirami instance is already running, focus its window and exit.
  HANDLE app_mutex =
      ::CreateMutexW(nullptr, FALSE, L"Kirami_SingleInstance_Mutex");
  const DWORD mutex_error = ::GetLastError();
  if ((app_mutex != nullptr && mutex_error == ERROR_ALREADY_EXISTS) ||
      (app_mutex == nullptr && mutex_error == ERROR_ACCESS_DENIED)) {
    HWND existing = nullptr;
    for (int attempt = 0; attempt < 15 && existing == nullptr; ++attempt) {
      existing = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"Kirami");
      if (existing == nullptr) {
        ::Sleep(40);
      }
    }
    if (existing != nullptr) {
      if (::IsIconic(existing)) {
        ::ShowWindow(existing, SW_RESTORE);
      } else if (!::IsWindowVisible(existing)) {
        ::ShowWindow(existing, SW_SHOW);
      }
      if (!::SetForegroundWindow(existing)) {
        const HWND foreground = ::GetForegroundWindow();
        const DWORD fg_thread = foreground != nullptr
            ? ::GetWindowThreadProcessId(foreground, nullptr)
            : 0;
        const DWORD cur_thread = ::GetCurrentThreadId();
        if (fg_thread != 0 && fg_thread != cur_thread) {
          ::AttachThreadInput(cur_thread, fg_thread, TRUE);
          ::SetForegroundWindow(existing);
          ::AttachThreadInput(cur_thread, fg_thread, FALSE);
        }
      }
      ::BringWindowToTop(existing);
    }
    if (app_mutex != nullptr) {
      ::CloseHandle(app_mutex);
    }
    ::CoUninitialize();
    return EXIT_SUCCESS;
  }

  flutter::DartProject project(L"data");
  project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1120, 720);
  if (!window.Create(L"Kirami", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  if (app_mutex != nullptr) {
    ::CloseHandle(app_mutex);
    app_mutex = nullptr;
  }
  ::CoUninitialize();
  // All Flutter, plugin, COM and mutex resources are already torn down above.
  // Terminate the process directly so third-party DLL_PROCESS_DETACH hooks
  // (e.g. WebView2Loader / libmpv) cannot hang ExitProcess and leave a zombie
  // Kirami.exe locking Release DLLs.
  ::TerminateProcess(::GetCurrentProcess(), EXIT_SUCCESS);
  return EXIT_SUCCESS;
}
