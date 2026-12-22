#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <cwchar>

#include "flutter_window.h"
#include "utils.h"

namespace {

constexpr const wchar_t kWindowTitle[] =
    L"A.U.R.A. - Artificial Unbound Reasoning Arena";

// Same name checked by the installer (AppMutex / CheckForMutexes).
constexpr const wchar_t kSingleInstanceMutex[] =
    L"AURA_APPLICATION_SINGLE_INSTANCE_MUTEX";

// Held by the installer while it replaces the files (tool/aura_installer.iss).
// Contract between app versions: do not rename.
constexpr const wchar_t kUpdateInProgressMutex[] =
    L"AURA_UPDATE_IN_PROGRESS_MUTEX";

// True when an update is running and this process was not started by it. The
// installer reopens the app with --after-update while its mutex still exists.
bool MustYieldToUpdate(const wchar_t* command_line) {
  HANDLE update_mutex =
      ::OpenMutexW(SYNCHRONIZE, FALSE, kUpdateInProgressMutex);
  if (update_mutex == nullptr) {
    return false;
  }
  ::CloseHandle(update_mutex);
  return ::wcsstr(command_line, L"--after-update") == nullptr;
}

// Brings the window of an already running instance to the foreground.
void ActivateExistingInstance() {
  HWND existing = ::FindWindowW(nullptr, kWindowTitle);
  if (existing == nullptr) {
    return;
  }
  if (::IsIconic(existing)) {
    ::ShowWindow(existing, SW_RESTORE);
  }
  ::SetForegroundWindow(existing);
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // No window here: a running app would lock the files being replaced, and the
  // installer already shows its progress.
  if (MustYieldToUpdate(command_line)) {
    return EXIT_SUCCESS;
  }

  // A second instance would start its own managed llama-server processes
  // and compete for VRAM and session files: hand focus to the first one.
  HANDLE single_instance_mutex =
      ::CreateMutexW(nullptr, TRUE, kSingleInstanceMutex);
  if (single_instance_mutex != nullptr &&
      ::GetLastError() == ERROR_ALREADY_EXISTS) {
    ActivateExistingInstance();
    ::CloseHandle(single_instance_mutex);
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

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(kWindowTitle, origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  if (single_instance_mutex != nullptr) {
    ::ReleaseMutex(single_instance_mutex);
    ::CloseHandle(single_instance_mutex);
  }
  return EXIT_SUCCESS;
}
