#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <string>
#include <vector>

#include "flutter_window.h"
#include "utils.h"

namespace {
constexpr wchar_t kSingleInstanceMutex[] = L"Local\\V2connect_SingleInstance_Mutex";
constexpr ULONG_PTR kCopyDataOpenVC = 0x56324331;  // 'V2C1'
constexpr UINT kWmShowExisting = WM_APP + 102;
}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  std::vector<std::string> command_line_arguments = GetCommandLineArguments();

  bool is_elevated_handoff = false;
  bool start_minimized = false;
  std::string vc_file_arg;
  for (const auto& arg : command_line_arguments) {
    if (arg == "--elevated") {
      is_elevated_handoff = true;
    } else if (arg == "--minimized") {
      start_minimized = true;
    } else if (arg.size() > 3) {
      std::string tail = arg.substr(arg.size() - 3);
      if (tail == ".vc" || tail == ".VC" || tail == ".Vc" || tail == ".vC") {
        vc_file_arg = arg;
      }
    }
  }

  // Enforce single instance (with brief retry if handing off from non-admin -> admin).
  HANDLE single_mutex = nullptr;
  for (int attempt = 0; attempt < (is_elevated_handoff ? 15 : 1); ++attempt) {
    single_mutex = ::CreateMutexW(nullptr, TRUE, kSingleInstanceMutex);
    if (single_mutex && ::GetLastError() != ERROR_ALREADY_EXISTS) {
      break;
    }
    if (is_elevated_handoff) {
      if (single_mutex) {
        ::CloseHandle(single_mutex);
        single_mutex = nullptr;
      }
      ::Sleep(200);
      continue;
    }
    // Forward focus & any .vc file path to the already-running V2connect window.
    HWND existing = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"V2connect");
    if (existing) {
      if (!vc_file_arg.empty()) {
        COPYDATASTRUCT cds{};
        cds.dwData = kCopyDataOpenVC;
        cds.cbData = static_cast<DWORD>(vc_file_arg.size() + 1);
        cds.lpData = const_cast<char*>(vc_file_arg.c_str());
        ::SendMessageW(existing, WM_COPYDATA, 0, reinterpret_cast<LPARAM>(&cds));
      }
      ::PostMessageW(existing, kWmShowExisting, 0, 0);
    }
    if (single_mutex) ::CloseHandle(single_mutex);
    return EXIT_SUCCESS;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");
  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project, start_minimized);
  Win32Window::Point origin(0, 0);
  Win32Window::Size size(400, 700);
  if (!window.Create(L"V2connect", origin, size)) {
    if (single_mutex) ::CloseHandle(single_mutex);
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  if (single_mutex) {
    ::ReleaseMutex(single_mutex);
    ::CloseHandle(single_mutex);
  }
  return EXIT_SUCCESS;
}
