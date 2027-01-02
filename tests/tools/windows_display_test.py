"""Exercise runner visibility, display and key messages without changing monitor power."""
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
RUNNER = ROOT / "cli/Templates/Project/flutter/app/windows/runner"


class WindowsRunnersTest(unittest.TestCase):
    def test_runners_handle_the_same_messages(self):
        # Only the gate has a keyboard and window test driver.
        todo = ROOT / "examples/todo/flutter/app/windows/runner"
        fieldnotes = ROOT / "examples/fieldnotes/flutter/app/windows/runner"
        gate = ROOT / "tests/gate0/app/windows/runner"
        for name in ("flutter_window.cpp", "flutter_window.h"):
            template = (RUNNER / name).read_text()
            self.assertEqual((todo / name).read_text(), template)
            self.assertEqual((fieldnotes / name).read_text(), template)
            gate_source = re.sub(r"  typist_ = std::make_unique<Typist>\([^;]+;\n", "",
                                 (gate / name).read_text())
            gate_source = gate_source.replace('#include "typist.h"\n', "")
            gate_source = gate_source.replace("  std::unique_ptr<Typist> typist_;\n", "")
            gate_source = gate_source.replace("  typist_ = nullptr;\n", "")
            gate_source = gate_source.replace("  if (typist_ && typist_->Handle(message)) return 0;\n\n", "")
            self.assertEqual(gate_source, template)

        def pump(directory):
            source = (directory / "main.cpp").read_text()
            return source[source.index("  ::MSG msg;"):source.index("  ::CoUninitialize();")]

        loop = pump(RUNNER)
        self.assertEqual(pump(gate), loop)
        self.assertEqual(pump(todo), loop)
        self.assertEqual(pump(fieldnotes), loop)
        self.assertLess(loop.index("RestoreControlScanCode(msg)"), loop.index("::TranslateMessage"))
        self.assertLess(loop.index("::TranslateMessage"), loop.index("::DispatchMessage"))


@unittest.skipUnless(sys.platform == "win32", "requires the Windows C++ developer shell")
class WindowsDisplayTest(unittest.TestCase):
    def test_window_messages_and_control_scan_codes(self):
        self.assertIsNotNone(shutil.which("cl"), "Run in a Visual Studio developer command prompt")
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
#include <initializer_list>
#include <optional>

static unsigned draws, subscriptions, releases, forwards, topLevels;
static HWND window = reinterpret_cast<HWND>(1);
static HPOWERNOTIFY token = reinterpret_cast<HPOWERNOTIFY>(2);
static HWND child = reinterpret_cast<HWND>(3);
static bool handled, wrongOrder;
static bool shown, parentVisible, childVisible;
static unsigned resizes;
#define IsWindowVisible(hwnd) (shown)
static WPARAM visible;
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
  virtual LRESULT MessageHandler(HWND, UINT msg, WPARAM, LPARAM) noexcept {
    if (msg == WM_SIZE) {
      ++resizes;
      childVisible = true;  // MoveWindow sends the child a nonzero WM_SIZE.
    }
    return 0;
  }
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
  HWND GetNativeWindow() { return child; }
  template<typename F> void SetNextFrameCallback(F) {}
  void ForceRedraw() { ++draws; }
  void ReloadSystemFonts() {}
  std::optional<LRESULT> ProcessExternalWindowMessage(HWND hwnd, UINT msg, WPARAM w, LPARAM l) {
    if (msg == WM_SHOWWINDOW && !w && !l) {
      if (hwnd == window) parentVisible = false;
      if (hwnd == child) childVisible = false;
      return {};
    }
    if (hwnd != child || msg != WM_SHOWWINDOW || forwards != topLevels || l != 17) wrongOrder = true;
    visible = w;
    ++forwards;
    return {};
  }
  std::optional<LRESULT> HandleTopLevelWindowProc(HWND hwnd, UINT msg, WPARAM w, LPARAM l) {
    if (msg == WM_SIZE && (w == SIZE_RESTORED || w == SIZE_MAXIMIZED)) parentVisible = true;
    if (msg == WM_SHOWWINDOW) {
      ++topLevels;
      if (hwnd != window || forwards != topLevels || w != visible || l != 17) wrongOrder = true;
    }
    if (handled) return 23;
    return {};
  }
};
}
void RegisterPlugins(flutter::FlutterViewController*) {}
#include "flutter_window.cpp"

struct Window : FlutterWindow {
  Window() : FlutterWindow(flutter::DartProject{}) {}
  using FlutterWindow::OnCreate;
  using FlutterWindow::OnDestroy;
  using FlutterWindow::MessageHandler;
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
  const LPARAM scan = static_cast<LPARAM>(MapVirtualKeyW(VK_CONTROL, MAPVK_VK_TO_VSC)) << 16;
  CHECK(scan != 0);
  for (UINT key : {WM_KEYDOWN, WM_KEYUP, WM_SYSKEYDOWN, WM_SYSKEYUP}) {
    MSG msg{};
    msg.message = key;
    msg.wParam = VK_CONTROL;
    // Keep the extended flag on right Control as well as repeat and release bits.
    for (LPARAM bits : {1L, 0x01000001L, static_cast<long>(0xc1000001)}) {
      msg.lParam = bits;
      FlutterWindow::RestoreControlScanCode(msg);
      CHECK(msg.lParam == (bits | scan));
    }
    msg.lParam = 0x002a0001;
    FlutterWindow::RestoreControlScanCode(msg);
    CHECK(msg.lParam == 0x002a0001);
    msg.wParam = 'A';
    msg.lParam = 1;
    FlutterWindow::RestoreControlScanCode(msg);
    CHECK(msg.lParam == 1);
  }
  MSG other{};
  other.message = WM_CHAR;
  other.wParam = VK_CONTROL;
  FlutterWindow::RestoreControlScanCode(other);
  CHECK(other.lParam == 0);

  Window w;
  CHECK(w.OnCreate());
  const unsigned initial = draws;
  w.MessageHandler(window, WM_SHOWWINDOW, FALSE, 17);
  CHECK(visible == FALSE && forwards == 1 && topLevels == 1);
  // After SW_HIDE Windows can still report the old nonzero client size.
  w.MessageHandler(window, WM_SIZE, SIZE_RESTORED, MAKELPARAM(640, 480));
  CHECK(resizes == 1 && !parentVisible && !childVisible);
  handled = true;
  CHECK(w.MessageHandler(window, WM_SIZE, SIZE_MAXIMIZED, MAKELPARAM(800, 600)) == 23);
  CHECK(resizes == 1 && !parentVisible && !childVisible);
  handled = false;
  shown = true;
  w.MessageHandler(window, WM_SIZE, SIZE_RESTORED, MAKELPARAM(640, 480));
  CHECK(resizes == 2 && parentVisible && childVisible);
  handled = true;
  CHECK(w.MessageHandler(window, WM_SHOWWINDOW, TRUE, 17) == 23);
  CHECK(visible == TRUE && forwards == 2 && topLevels == 2 && !wrongOrder);
  handled = false;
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
  // An unrelated plugin may also handle this broadcast.
  handled = true;
  w.notify(0);
  w.notify(1);
  CHECK(draws == initial + 3);
  CHECK(forwards == 2 && !wrongOrder);
  CHECK(subscriptions == 1);
  w.OnDestroy();
  w.OnDestroy();
  CHECK(releases == 1);
  w.MessageHandler(window, WM_SHOWWINDOW, FALSE, 17);
  w.notify(0);
  w.notify(1);
  CHECK(forwards == 2 && draws == initial + 3);
  return 0;
}
"""

if __name__ == "__main__":
    unittest.main()
