"""Exercise the generated Windows message handler without changing monitor power."""
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
RUNNER = ROOT / "cli/Templates/Project/flutter/app/windows/runner"


@unittest.skipUnless(shutil.which("cl"), "requires the Windows C++ developer shell")
class WindowsDisplayTest(unittest.TestCase):
    def test_one_redraw_per_display_wake(self):
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            for name in ("flutter_window.cpp", "flutter_window.h"):
                shutil.copyfile(RUNNER / name, work / name)
            (work / "flutter").mkdir()
            for name in ("dart_project.h", "flutter_view_controller.h", "generated_plugin_registrant.h"):
                (work / "flutter" / name).touch()
            (work / "win32_window.h").touch()
            (work / "test.cpp").write_text(HARNESS)
            subprocess.run(["cl", "/nologo", "/std:c++17", "/EHsc", "/I.", "test.cpp",
                            "uuid.lib", "user32.lib"], cwd=work, check=True)
            subprocess.run([str(work / "test.exe")], cwd=work, check=True, timeout=10)


# Use the Windows SDK's real messages, GUIDs and payload layout. The two stubs
# count requests at the Flutter and Windows boundaries without showing a window.
HARNESS = r"""
#include <windows.h>
#include <cstdio>
#include <cstring>
#include <optional>

static unsigned draws, subscriptions, releases;
static HWND window = reinterpret_cast<HWND>(1);
static HPOWERNOTIFY token = reinterpret_cast<HPOWERNOTIFY>(2);
static HPOWERNOTIFY Subscribe(HANDLE h, LPCGUID guid, DWORD flags) {
  if (h != window || *guid != GUID_SESSION_DISPLAY_STATUS ||
      flags != DEVICE_NOTIFY_WINDOW_HANDLE) return nullptr;
  ++subscriptions;
  return token;
}
static BOOL Release(HPOWERNOTIFY h) {
  if (h == token) ++releases;
  return TRUE;
}
#define RegisterPowerSettingNotification Subscribe
#define UnregisterPowerSettingNotification Release

class Win32Window {
 public:
  virtual ~Win32Window() = default;
  virtual bool OnCreate() { return true; }
  virtual void OnDestroy() {}
  virtual LRESULT MessageHandler(HWND, UINT, WPARAM, LPARAM) noexcept { return 0; }
  HWND GetHandle() { return window; }
  RECT GetClientArea() { return {0, 0, 640, 480}; }
  void SetChildContent(HWND) {}
  bool Show() { return true; }
};
namespace flutter {
struct DartProject {};
struct FlutterViewController {
  FlutterViewController(int, int, const DartProject&) {}
  FlutterViewController* view() { return this; }
  FlutterViewController* engine() { return this; }
  HWND GetNativeWindow() { return nullptr; }
  template<typename F> void SetNextFrameCallback(F) {}
  void ForceRedraw() { ++draws; }
  void ReloadSystemFonts() {}
  std::optional<LRESULT> HandleTopLevelWindowProc(HWND, UINT, WPARAM, LPARAM) { return {}; }
};
}
void RegisterPlugins(flutter::FlutterViewController*) {}
#include "flutter_window.cpp"

struct Window : FlutterWindow {
  Window() : FlutterWindow(flutter::DartProject{}) {}
  using FlutterWindow::OnCreate;
  using FlutterWindow::OnDestroy;
  void notify(DWORD state, GUID guid = GUID_SESSION_DISPLAY_STATUS, DWORD length = 4) {
    alignas(POWERBROADCAST_SETTING) BYTE bytes[sizeof(POWERBROADCAST_SETTING) + sizeof(DWORD)]{};
    auto& payload = *reinterpret_cast<POWERBROADCAST_SETTING*>(bytes);
    payload.PowerSetting = guid;
    payload.DataLength = length;
    std::memcpy(payload.Data, &state, sizeof(state));
    MessageHandler(window, WM_POWERBROADCAST, PBT_POWERSETTINGCHANGE,
                   reinterpret_cast<LPARAM>(&payload));
  }
};

#define CHECK(condition) if (!(condition)) { std::fprintf(stderr, "Failed: %s\n", #condition); return 1; }
int main() {
  Window w;
  CHECK(w.OnCreate());
  const unsigned initial = draws;
  w.notify(1);  // Registration reports the current state.
  w.notify(0);
  w.notify(1, GUID_CONSOLE_DISPLAY_STATE);
  w.notify(1, GUID_SESSION_DISPLAY_STATUS, 1);
  CHECK(draws == initial);
  w.notify(1);
  CHECK(draws == initial + 1);
  w.notify(1);
  CHECK(draws == initial + 1);
  w.notify(0);
  w.notify(1);
  CHECK(draws == initial + 2);
  CHECK(subscriptions == 1);
  w.OnDestroy();
  w.OnDestroy();
  CHECK(releases == 1);
  return 0;
}
"""

if __name__ == "__main__":
    unittest.main()
