#include "dumps.h"

#include <windows.h>
#include <dbghelp.h>

#include <mutex>

namespace {

struct Order {
  std::string file;
  MINIDUMP_EXCEPTION_INFORMATION exception{};
  bool is_written = false;
};

std::string folder;
std::mutex one_at_a_time;
Order order;
HANDLE ordered, finished;

// A thread of its own: the one that crashed may have no stack left. It runs also while the computer is full.
DWORD WINAPI Writer(void*) {
  for (;;) {
    ::WaitForSingleObject(ordered, INFINITE);
    HANDLE file = ::CreateFileA(order.file.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file != INVALID_HANDLE_VALUE) {
      const auto type = static_cast<MINIDUMP_TYPE>(MiniDumpWithFullMemory | MiniDumpWithThreadInfo | MiniDumpWithHandleData | MiniDumpWithUnloadedModules);
      order.is_written = ::MiniDumpWriteDump(::GetCurrentProcess(), ::GetCurrentProcessId(), file, type,
                                             order.exception.ExceptionPointers ? &order.exception : nullptr, nullptr, nullptr);
      ::CloseHandle(file);
    }
    ::SetEvent(finished);
  }
}

bool Write(const std::string& name, EXCEPTION_POINTERS* exception) {
  std::lock_guard<std::mutex> guard(one_at_a_time);
  order = {folder + "\\" + name + ".dmp", {::GetCurrentThreadId(), exception, FALSE}, false};
  ::SetEvent(ordered);
  ::WaitForSingleObject(finished, INFINITE);
  return order.is_written;
}

// First in line, before Dart, Flutter and Swift. It changes nothing: the search for a handler goes on.
LONG CALLBACK OnException(EXCEPTION_POINTERS* exception) {
  static volatile LONG count = 0;
  switch (exception->ExceptionRecord->ExceptionCode) {
    case EXCEPTION_ACCESS_VIOLATION:
    case EXCEPTION_ILLEGAL_INSTRUCTION:
    case EXCEPTION_STACK_OVERFLOW:
    case EXCEPTION_BREAKPOINT: {
      const LONG number = ::InterlockedIncrement(&count);
      if (number <= 3) Write("crash-" + std::to_string(::GetCurrentProcessId()) + "-" + std::to_string(number), exception);
    }
  }
  return EXCEPTION_CONTINUE_SEARCH;
}

}  // namespace

void StartDumps() {
  char path[MAX_PATH];
  const DWORD length = ::GetEnvironmentVariableA("GATE_DUMPS", path, MAX_PATH);
  if (length == 0 || length >= MAX_PATH) return;
  ordered = ::CreateEventW(nullptr, FALSE, FALSE, nullptr);
  finished = ::CreateEventW(nullptr, FALSE, FALSE, nullptr);
  HANDLE thread = ::CreateThread(nullptr, 0, Writer, nullptr, 0, nullptr);
  if (!ordered || !finished || !thread) return;
  ::SetThreadPriority(thread, THREAD_PRIORITY_TIME_CRITICAL);
  ::CloseHandle(thread);
  folder = path;
  ::AddVectoredExceptionHandler(1, OnException);
}

bool WriteDump(const std::string& name) {
  return !folder.empty() && Write(name + "-" + std::to_string(::GetCurrentProcessId()), nullptr);
}
