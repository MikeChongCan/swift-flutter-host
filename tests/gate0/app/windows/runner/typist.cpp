#include "typist.h"

#include <flutter/standard_method_codec.h>
#include <imm.h>
#include <wct.h>

#include <algorithm>
#include <cstring>

#include "dumps.h"

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;

namespace {

constexpr UINT kNextStep = WM_APP + 17;
constexpr UINT_PTR kRestore = 17;

// What an input method would hold. Without one the system gives no text, so Flutter's two calls for it come here (see Replace).
std::wstring composition, committed;
constexpr intptr_t kNoContext = 1;

HIMC WINAPI GetContext(HWND window) {
  HIMC context = ::ImmGetContext(window);
  return context ? context : reinterpret_cast<HIMC>(kNoContext);
}

LONG WINAPI GetComposition(HIMC, DWORD what, void* buffer, DWORD size) {
  if (what == GCS_CURSORPOS) return static_cast<LONG>(composition.size());
  if (what != GCS_COMPSTR && what != GCS_RESULTSTR) return 0;
  const std::wstring& text = what == GCS_COMPSTR ? composition : committed;
  const DWORD bytes = static_cast<DWORD>(text.size() * sizeof(wchar_t));
  if (buffer) std::memcpy(buffer, text.data(), (std::min)(bytes, size));
  return static_cast<LONG>(bytes);
}

// Sends a module's calls of an imported function to another one.
bool Replace(const wchar_t* module_name, const char* function, void* replacement) {
  auto* base = reinterpret_cast<BYTE*>(::GetModuleHandleW(module_name));
  if (!base) return false;
  auto* headers = reinterpret_cast<IMAGE_NT_HEADERS*>(base + reinterpret_cast<IMAGE_DOS_HEADER*>(base)->e_lfanew);
  const auto& directory = headers->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT];
  if (!directory.VirtualAddress) return false;
  for (auto* library = reinterpret_cast<IMAGE_IMPORT_DESCRIPTOR*>(base + directory.VirtualAddress); library->Name; library++) {
    auto* name = reinterpret_cast<IMAGE_THUNK_DATA*>(base + library->OriginalFirstThunk);
    auto* address = reinterpret_cast<IMAGE_THUNK_DATA*>(base + library->FirstThunk);
    for (; name->u1.AddressOfData; name++, address++) {
      if (IMAGE_SNAP_BY_ORDINAL(name->u1.Ordinal)) continue;
      if (std::strcmp(reinterpret_cast<IMAGE_IMPORT_BY_NAME*>(base + name->u1.AddressOfData)->Name, function) != 0) continue;
      DWORD protection;
      ::VirtualProtect(&address->u1.Function, sizeof(void*), PAGE_READWRITE, &protection);
      address->u1.Function = reinterpret_cast<ULONG_PTR>(replacement);
      ::VirtualProtect(&address->u1.Function, sizeof(void*), protection, &protection);
      return true;
    }
  }
  return false;
}

// The first wait chain session of the Swift library's preparation, 2 s late: so an attach that does not wait for it is seen.
HWCT WINAPI OpenLateSession(DWORD flags, PWAITCHAINCALLBACK callback) {
  ::Sleep(2000);
  return ::OpenThreadWaitChainSession(flags, callback);
}

std::wstring Wide(const std::string& text) {
  std::wstring result(::MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), result.data(), static_cast<int>(result.size()));
  return result;
}

template <typename T>
T Get(const EncodableMap& map, const char* key, T otherwise) {
  auto found = map.find(EncodableValue(key));
  if (found == map.end()) return otherwise;
  const T* value = std::get_if<T>(&found->second);
  return value ? *value : otherwise;
}

double CpuTime() {
  FILETIME created, exited, kernel, user;
  ::GetProcessTimes(::GetCurrentProcess(), &created, &exited, &kernel, &user);
  auto seconds = [](FILETIME time) { return ((static_cast<ULONGLONG>(time.dwHighDateTime) << 32) | time.dwLowDateTime) / 1e7; };
  return seconds(kernel) + seconds(user);
}

}  // namespace

Typist::Typist(flutter::BinaryMessenger* messenger, HWND window, HWND view) : window_(window), view_(view) {
  channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(messenger, "gate0", &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const Call& call, std::unique_ptr<Result> result) { OnCall(call, std::move(result)); });
}

void Typist::OnCall(const Call& call, std::unique_ptr<Result> result) {
  const std::string& name = call.method_name();
  if (name == "info") {
    const bool text = Replace(L"flutter_windows.dll", "ImmGetCompositionStringW", reinterpret_cast<void*>(GetComposition));
    const bool context = Replace(L"flutter_windows.dll", "ImmGetContext", reinterpret_cast<void*>(GetContext));
    if (!text || !context) {
      result->Error("ime", "Flutter does not import the IME functions");
      return;
    }
    result->Success(EncodableValue("device=Windows session=" + std::to_string(::GetSystemMetrics(SM_REMOTESESSION) ? 1 : 0)));
  } else if (name == "cpu") {
    result->Success(EncodableValue(CpuTime()));
  } else if (name == "chain") {
    // What dispatch's manager thread would wait now, in milliseconds.
    LARGE_INTEGER start, end, frequency;
    ::QueryPerformanceFrequency(&frequency);
    ::QueryPerformanceCounter(&start);
    HWCT session = ::OpenThreadWaitChainSession(0, nullptr);
    ::QueryPerformanceCounter(&end);
    if (!session) {
      result->Error("chain", "OpenThreadWaitChainSession failed");
      return;
    }
    ::CloseThreadWaitChainSession(session);
    result->Success(EncodableValue(1000.0 * (end.QuadPart - start.QuadPart) / frequency.QuadPart));
  } else if (name == "delay") {
    result->Success(EncodableValue(::LoadLibraryW(L"gate0.dll") &&
                                   Replace(L"gate0.dll", "OpenThreadWaitChainSession", reinterpret_cast<void*>(OpenLateSession))));
  } else if (name == "dump") {
    result->Success(EncodableValue(WriteDump(std::get<std::string>(*call.arguments()))));
  } else if (name == "focus") {
    // Windows lets a program that was started in the background take the focus only with a window that comes back.
    if (!::SetForegroundWindow(window_) || ::GetForegroundWindow() != window_) {
      ::ShowWindow(window_, SW_MINIMIZE);
      ::ShowWindow(window_, SW_RESTORE);
    }
    result->Success();
  } else if (name == "cover" || name == "hide") {
    ::ShowWindow(window_, name == "hide" ? SW_HIDE : SW_MINIMIZE);
    ::SetTimer(window_, kRestore, static_cast<UINT>(std::get<int32_t>(*call.arguments())), [](HWND window, UINT, UINT_PTR id, DWORD) {
      ::KillTimer(window, id);
      ::ShowWindow(window, ::IsIconic(window) ? SW_RESTORE : SW_SHOW);
    });
    result->Success();
  } else if (name == "script") {
    ::SetFocus(view_);
    for (const auto& step : std::get<EncodableList>(*call.arguments())) steps_.push_back(std::get<EncodableMap>(step));
    result_ = std::move(result);
    ::PostMessageW(window_, kNextStep, 0, 0);
  } else {
    result->NotImplemented();
  }
}

bool Typist::Handle(UINT message) {
  if (message != kNextStep) return false;
  Next();
  return true;
}

// Each step is a message of its own in the queue, as a key is: what an earlier step posted comes before it.
void Typist::Next() {
  if (steps_.empty()) {
    if (auto result = std::move(result_)) result->Success(EncodableValue(EncodableMap{}));
    return;
  }
  const EncodableMap step = steps_.front();
  steps_.pop_front();
  Do(step);
  ::PostMessageW(window_, kNextStep, 0, 0);
}

void Typist::Do(const EncodableMap& step) {
  const std::string what = Get<std::string>(step, "do", "");
  const std::wstring text = Wide(Get<std::string>(step, "text", ""));
  auto start = [this] {
    if (!is_composing_) ::SendMessageW(view_, WM_IME_STARTCOMPOSITION, 0, 0);
    is_composing_ = true;
  };
  auto end = [this] {
    if (is_composing_) ::SendMessageW(view_, WM_IME_ENDCOMPOSITION, 0, 0);
    is_composing_ = false;
    composition.clear();
    committed.clear();
  };
  if (what == "touch") {
    const LPARAM at = MAKELPARAM(static_cast<int>(Get<double>(step, "x", 0)), static_cast<int>(Get<double>(step, "y", 0)));
    ::SendMessageW(view_, WM_LBUTTONDOWN, MK_LBUTTON, at);
    ::SendMessageW(view_, WM_LBUTTONUP, 0, at);
  } else if (what == "compose") {
    start();
    composition = text;
    ::SendMessageW(view_, WM_IME_COMPOSITION, 0, GCS_COMPSTR | GCS_CURSORPOS);
  } else if (what == "commit" && (is_composing_ || std::any_of(text.begin(), text.end(), [](wchar_t unit) { return unit > 127; }))) {
    start();
    composition.clear();
    committed = text;
    ::SendMessageW(view_, WM_IME_COMPOSITION, 0, GCS_RESULTSTR);
    end();
  } else if (what == "commit") {
    for (wchar_t unit : text) ::SendMessageW(view_, WM_CHAR, unit, 1);
  } else if (what == "cancelled") {
    // An input method ends its composition when Flutter cancels it.
    end();
  }
}
