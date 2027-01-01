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

  // Swift dispatch takes the loading thread as its main thread.
  if (HMODULE library = ::LoadLibraryW(L"app_bridge.dll")) {
    if (auto prepare = reinterpret_cast<void (*)()>(::GetProcAddress(library, "sf_prepare"))) prepare();
  }

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"__NAME__", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    // Virtual-key input can omit scan codes. Flutter tracks pressed keys by
    // scan code and would release Control when a second zero code arrives.
    if ((msg.message == WM_KEYDOWN || msg.message == WM_KEYUP ||
         msg.message == WM_SYSKEYDOWN || msg.message == WM_SYSKEYUP) &&
        msg.wParam == VK_CONTROL && (msg.lParam & 0x00ff0000) == 0) {
      msg.lParam |= static_cast<LPARAM>(::MapVirtualKeyW(VK_CONTROL, MAPVK_VK_TO_VSC)) << 16;
    }
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
