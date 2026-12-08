#include <windows.h>
#include <shobjidl.h>
#include <shellapi.h>

#include <cstdlib>

int WINAPI wWinMain(HINSTANCE, HINSTANCE, PWSTR, int) {
  int argc = 0;
  LPWSTR* argv = CommandLineToArgvW(GetCommandLineW(), &argc);
  if (!argv || argc < 3) {
    if (argv) LocalFree(argv);
    return 2;
  }

  HWND owner = reinterpret_cast<HWND>(
      static_cast<ULONG_PTR>(_wcstoui64(argv[1], nullptr, 10)));
  const wchar_t* out_file = argv[2];
  const wchar_t* initial_dir = argc >= 4 ? argv[3] : L"";

  HRESULT hr_init = CoInitializeEx(
      nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
  IFileOpenDialog* dialog = nullptr;
  HRESULT hr = CoCreateInstance(
      CLSID_FileOpenDialog,
      nullptr,
      CLSCTX_INPROC_SERVER,
      IID_PPV_ARGS(&dialog));
  int exit_code = 1;
  if (SUCCEEDED(hr) && dialog) {
    DWORD options = 0;
    if (SUCCEEDED(dialog->GetOptions(&options))) {
      dialog->SetOptions(
          options | FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST);
    }
    dialog->SetTitle(L"选择 Kirami 安装文件夹");
    if (initial_dir && initial_dir[0] != L'\0') {
      IShellItem* folder_item = nullptr;
      if (SUCCEEDED(SHCreateItemFromParsingName(
              initial_dir, nullptr, IID_PPV_ARGS(&folder_item))) &&
          folder_item) {
        dialog->SetFolder(folder_item);
        folder_item->Release();
      }
    }
    if (SUCCEEDED(dialog->Show(owner))) {
      IShellItem* result = nullptr;
      if (SUCCEEDED(dialog->GetResult(&result)) && result) {
        PWSTR path = nullptr;
        if (SUCCEEDED(result->GetDisplayName(SIGDN_FILESYSPATH, &path)) &&
            path) {
          int utf8_len = WideCharToMultiByte(
              CP_UTF8, 0, path, -1, nullptr, 0, nullptr, nullptr);
          if (utf8_len > 1) {
            char* utf8_buf = static_cast<char*>(std::malloc(utf8_len));
            if (utf8_buf) {
              WideCharToMultiByte(
                  CP_UTF8, 0, path, -1, utf8_buf, utf8_len, nullptr, nullptr);
              HANDLE file = CreateFileW(
                  out_file,
                  GENERIC_WRITE,
                  0,
                  nullptr,
                  CREATE_ALWAYS,
                  FILE_ATTRIBUTE_NORMAL,
                  nullptr);
              if (file != INVALID_HANDLE_VALUE) {
                DWORD written = 0;
                WriteFile(file, utf8_buf, static_cast<DWORD>(utf8_len - 1),
                          &written, nullptr);
                CloseHandle(file);
                exit_code = 0;
              }
              std::free(utf8_buf);
            }
          }
          CoTaskMemFree(path);
        }
        result->Release();
      }
    }
    dialog->Release();
  }
  if (SUCCEEDED(hr_init)) {
    CoUninitialize();
  }
  LocalFree(argv);
  return exit_code;
}
