#include "dumps.h"

#include <windows.h>
#include <dbghelp.h>

#include <cstdio>

namespace {

struct Order {
  const char* file;
  MINIDUMP_EXCEPTION_INFORMATION exception;
  bool is_written;
};

// The thread that crashed may hold the lock of the heap, or have little stack left. So what it needs is ready before, and nothing here
// has a destructor.
constexpr int kCrashes = 3;
char folder[MAX_PATH], crash_files[kCrashes][MAX_PATH + 64];
SRWLOCK one_at_a_time = SRWLOCK_INIT;
Order order;
DWORD writer;
HANDLE ordered, finished;

// Runs also while the computer is full.
DWORD WINAPI Writer(void*) {
  for (;;) {
    ::WaitForSingleObject(ordered, INFINITE);
    HANDLE file = ::CreateFileA(order.file, GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file != INVALID_HANDLE_VALUE) {
      const auto type = static_cast<MINIDUMP_TYPE>(MiniDumpWithFullMemory | MiniDumpWithThreadInfo | MiniDumpWithHandleData | MiniDumpWithUnloadedModules);
      order.is_written = ::MiniDumpWriteDump(::GetCurrentProcess(), ::GetCurrentProcessId(), file, type,
                                             order.exception.ExceptionPointers ? &order.exception : nullptr, nullptr, nullptr);
      ::CloseHandle(file);
    }
    ::SetEvent(finished);
  }
}

bool Write(const char* file, EXCEPTION_POINTERS* exception) {
  ::AcquireSRWLockExclusive(&one_at_a_time);
  order = {file, {::GetCurrentThreadId(), exception, FALSE}, false};
  ::SetEvent(ordered);
  // The writer itself can need a lock that the crashed thread holds. Then the crash goes on without a dump, and no other one is written.
  if (::WaitForSingleObject(finished, 180000) != WAIT_OBJECT_0) return false;
  const bool is_written = order.is_written;
  ::ReleaseSRWLockExclusive(&one_at_a_time);
  return is_written;
}

// First in line, before Dart, Flutter and Swift. It changes nothing: the search for a handler goes on.
LONG CALLBACK OnException(EXCEPTION_POINTERS* exception) {
  static volatile LONG count = 0;
  if (::GetCurrentThreadId() == writer) return EXCEPTION_CONTINUE_SEARCH;
  switch (exception->ExceptionRecord->ExceptionCode) {
    case EXCEPTION_ACCESS_VIOLATION:
    case EXCEPTION_ILLEGAL_INSTRUCTION:
    case EXCEPTION_STACK_OVERFLOW:
    case EXCEPTION_BREAKPOINT: {
      const LONG number = ::InterlockedIncrement(&count);
      if (number <= kCrashes) Write(crash_files[number - 1], exception);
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
  if (!ordered || !finished) return;
  HANDLE thread = ::CreateThread(nullptr, 0, Writer, nullptr, 0, &writer);
  if (!thread) return;
  ::SetThreadPriority(thread, THREAD_PRIORITY_TIME_CRITICAL);
  ::CloseHandle(thread);
  std::snprintf(folder, sizeof folder, "%s", path);
  for (int i = 0; i < kCrashes; i++) std::snprintf(crash_files[i], sizeof crash_files[i], "%s\\crash-%lu-%d.dmp", path, ::GetCurrentProcessId(), i + 1);
  ::AddVectoredExceptionHandler(1, OnException);
}

bool WriteDump(const std::string& name) {
  if (!folder[0]) return false;
  const std::string file = std::string(folder) + "\\" + name + "-" + std::to_string(::GetCurrentProcessId()) + ".dmp";
  return Write(file.c_str(), nullptr);
}
