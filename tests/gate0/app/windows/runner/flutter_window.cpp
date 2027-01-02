#include "flutter_window.h"

#include <cstring>
#include <optional>

#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

void FlutterWindow::RestoreControlScanCode(MSG& msg) {
  // Virtual-key input can omit scan codes. Flutter tracks pressed keys by
  // scan code and would release Control when a second zero code arrives.
  if ((msg.message == WM_KEYDOWN || msg.message == WM_KEYUP ||
       msg.message == WM_SYSKEYDOWN || msg.message == WM_SYSKEYUP) &&
      msg.wParam == VK_CONTROL && (msg.lParam & 0x00ff0000) == 0) {
    msg.lParam |= static_cast<LPARAM>(::MapVirtualKeyW(VK_CONTROL, MAPVK_VK_TO_VSC)) << 16;
  }
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  typist_ = std::make_unique<Typist>(flutter_controller_->engine()->messenger(),
                                     GetHandle(), flutter_controller_->view()->GetNativeWindow());
  display_notification_ = RegisterPowerSettingNotification(
      GetHandle(), &GUID_SESSION_DISPLAY_STATUS, DEVICE_NOTIFY_WINDOW_HANDLE);

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  typist_ = nullptr;
  if (display_notification_) {
    UnregisterPowerSettingNotification(display_notification_);
    display_notification_ = nullptr;
  }
  display_on_ = true;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (typist_ && typist_->Handle(message)) return 0;

  std::optional<LRESULT> result;
  if (flutter_controller_) {
    // Flutter tracks both HWNDs. Hiding the parent without resizing it leaves
    // the child registered as visible unless it gets the same notification.
    if (message == WM_SHOWWINDOW) {
      const auto view = flutter_controller_->view()->GetNativeWindow();
      flutter_controller_->engine()->ProcessExternalWindowMessage(
          view, message, wparam, lparam);
    }
    result = flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                          lparam);
  }

  // A plugin can handle the same broadcast. Still honor our subscription
  // before returning its result.
  if (message == WM_POWERBROADCAST && wparam == PBT_POWERSETTINGCHANGE &&
      lparam && flutter_controller_) {
    const auto* setting = reinterpret_cast<const POWERBROADCAST_SETTING*>(lparam);
    if (setting->PowerSetting == GUID_SESSION_DISPLAY_STATUS &&
        setting->DataLength == sizeof(DWORD)) {
      DWORD state;
      std::memcpy(&state, setting->Data, sizeof(state));
      // A static view may have submitted its last frame with the display off.
      const bool was_on = display_on_;
      display_on_ = state == 1;
      if (display_on_ && !was_on) {
        flutter_controller_->ForceRedraw();
      }
      return result.value_or(TRUE);
    }
  }
  if (!result && message == WM_FONTCHANGE && flutter_controller_) {
    flutter_controller_->engine()->ReloadSystemFonts();
  }
  const auto response = result ? *result : Win32Window::MessageHandler(hwnd, message, wparam, lparam);
  // SW_HIDE can send WM_SIZE with SIZE_RESTORED after WM_SHOWWINDOW(FALSE).
  // Flutter counts a nonzero resize as a show, including the child's resize
  // during MoveWindow. Reconcile both handles after the resize has finished.
  if (message == WM_SIZE && flutter_controller_ && !IsWindowVisible(hwnd)) {
    auto* engine = flutter_controller_->engine();
    engine->ProcessExternalWindowMessage(
        flutter_controller_->view()->GetNativeWindow(), WM_SHOWWINDOW, FALSE, 0);
    engine->ProcessExternalWindowMessage(hwnd, WM_SHOWWINDOW, FALSE, 0);
  }
  return response;
}
