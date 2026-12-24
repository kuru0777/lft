#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <algorithm>

#include "flutter_window.h"
#include "shell.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  std::vector<std::string> command_line_arguments = GetCommandLineArguments();
  const bool hidden =
      std::find(command_line_arguments.begin(), command_line_arguments.end(),
                kHiddenFlag) != command_line_arguments.end();
  // Başlatıldığımız klasör açık kalmasın; orası bir USB bellekse çıkarılamazdı.
  ::SetCurrentDirectoryW(SystemDirectory().c_str());

  // Tek kopya çalışır: ikisi aynı kimliği kullanır ve ağda birbirini gizlerdi.
  // Kurulum da bu mutex'e bakar.
  const HANDLE single =
      ::CreateMutexW(nullptr, TRUE, L"LFT_SingleInstance");
  if (::GetLastError() == ERROR_ALREADY_EXISTS) {
    // Çalışan kopya kapanmak üzereyse dosyaları almaz, yerine biz geçeriz.
    const ULONGLONG deadline = ::GetTickCount64() + 10000;
    for (DWORD state = WAIT_TIMEOUT; state == WAIT_TIMEOUT;
         state = ::WaitForSingleObject(single, 100)) {
      if (hidden || ForwardToRunningInstance(command_line_arguments)) {
        return EXIT_SUCCESS;
      }
      if (::GetTickCount64() > deadline) {
        return EXIT_FAILURE;
      }
    }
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

  FlutterWindow window(project, hidden);
  if (!window.Create(L"LFT", Win32Window::Size(1040, 720))) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
