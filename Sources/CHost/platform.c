#ifdef _WIN32
#define _CRT_SECURE_NO_WARNINGS
#endif
#include "host.h"
#include <stdio.h>
#include <stdlib.h>

#ifdef __ANDROID__
#include <android/log.h>
void sf_log(const char *line) { __android_log_write(ANDROID_LOG_INFO, "GATE", line); }

void sf_startup_mark(const char *event) {
    const char *enabled = getenv("SWIFT_HOST_STARTUP_TRACE");
    if (enabled && enabled[0] == '1' && enabled[1] == '\0') {
        long long milliseconds = (long long)(sf_monotonic_time() * 1000);
        __android_log_print(ANDROID_LOG_DEBUG, "SwiftHostStartup", "%s uptime_ms=%lld", event, milliseconds);
    }
}
#else
void sf_log(const char *line) {
#ifdef _WIN32
    // A program with a window has no standard error. SWIFT_HOST_LOG names a file.
    const char *path = getenv("SWIFT_HOST_LOG");
    FILE *file = path ? fopen(path, "a") : NULL;
    if (file) {
        fprintf(file, "%s\n", line);
        fclose(file);
        return;
    }
#endif
    fprintf(stderr, "%s\n", line);
    fflush(stderr);
}
#endif

#ifdef _WIN32
#include <windows.h>
#include <tlhelp32.h>

int64_t sf_thread_id(void) { return GetCurrentThreadId(); }

/// Windows does not name it: it is the oldest thread of the process. Asked once, because thread times follow the wall clock.
static DWORD oldest_thread(void) {
    HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0);
    if (snapshot == INVALID_HANDLE_VALUE) return 0;
    DWORD process = GetCurrentProcessId(), oldest = 0;
    ULONGLONG oldest_time = ~0ull;
    THREADENTRY32 entry = { .dwSize = sizeof entry };
    for (BOOL more = Thread32First(snapshot, &entry); more; more = Thread32Next(snapshot, &entry)) {
        if (entry.th32OwnerProcessID != process) continue;
        HANDLE thread = OpenThread(THREAD_QUERY_LIMITED_INFORMATION, FALSE, entry.th32ThreadID);
        if (!thread) continue;
        FILETIME created, exited, kernel, user;
        if (GetThreadTimes(thread, &created, &exited, &kernel, &user)) {
            ULONGLONG time = ((ULONGLONG)created.dwHighDateTime << 32) | created.dwLowDateTime;
            if (time < oldest_time) { oldest_time = time; oldest = entry.th32ThreadID; }
        }
        CloseHandle(thread);
    }
    CloseHandle(snapshot);
    return oldest;
}

bool sf_is_process_main_thread(void) {
    static volatile LONG known;
    if (!known) InterlockedCompareExchange(&known, (LONG)oldest_thread(), 0);
    return (DWORD)known == GetCurrentThreadId();
}

double sf_monotonic_time(void) {
    LARGE_INTEGER count, frequency;
    QueryPerformanceCounter(&count);
    QueryPerformanceFrequency(&frequency);
    return (double)count.QuadPart / (double)frequency.QuadPart;
}

// Used on the message loop's thread only.
static UINT_PTR timer;
static double due;
static void (*callback)(void);

static void CALLBACK timer_fired(HWND window, UINT message, UINT_PTR id, DWORD time) {
    // A message of a timer that was cancelled after it was due. Windows may have given its number to somebody else's timer.
    if (id != timer) return;
    KillTimer(NULL, id);
    timer = 0;
    if (callback) callback();
}

void sf_native_timer_arm(double delay, void (*fire)(void)) {
    if (delay < USER_TIMER_MINIMUM / 1000.0) delay = USER_TIMER_MINIMUM / 1000.0;
    if (delay > 86400) delay = 86400;
    double at = sf_monotonic_time() + delay;
    callback = fire;
    // SetTimer starts a running timer anew: steady calls would put it off for ever.
    if (timer && due <= at) return;
    due = at;
    timer = SetTimer(NULL, timer, (UINT)(delay * 1000), timer_fired);
}

void sf_native_timer_cancel(void) {
    if (timer) KillTimer(NULL, timer);
    timer = 0;
    callback = NULL;
}

#else
#include <pthread.h>
#include <time.h>
#include <unistd.h>

#ifdef __APPLE__
int64_t sf_thread_id(void) {
    uint64_t id;
    pthread_threadid_np(NULL, &id);
    return (int64_t)id;
}
bool sf_is_process_main_thread(void) { return pthread_main_np() != 0; }
#else
#ifndef __ANDROID__
#include <sys/syscall.h>
int64_t sf_thread_id(void) { return syscall(SYS_gettid); }
#else
int64_t sf_thread_id(void) { return gettid(); }
#endif
bool sf_is_process_main_thread(void) { return sf_thread_id() == getpid(); }
#endif

double sf_monotonic_time(void) {
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    return (double)now.tv_sec + (double)now.tv_nsec / 1e9;
}

// Dart's own timer does this on Android.
void sf_native_timer_arm(double delay, void (*fire)(void)) {}
void sf_native_timer_cancel(void) {}
#endif

#ifdef _WIN32
// The functions that FlutterBackend writes in Swift with @_cdecl. Swift marks them for export only in the module that is the DLL itself.
#pragma comment(linker, "/EXPORT:sf_attach")
#pragma comment(linker, "/EXPORT:sf_check_threads")
#pragma comment(linker, "/EXPORT:sf_detach")
#pragma comment(linker, "/EXPORT:sf_drain")
#pragma comment(linker, "/EXPORT:sf_edit")
#pragma comment(linker, "/EXPORT:sf_event")
#pragma comment(linker, "/EXPORT:sf_frame")
#pragma comment(linker, "/EXPORT:sf_back")
#pragma comment(linker, "/EXPORT:sf_phase")
#pragma comment(linker, "/EXPORT:sf_read_session_stats")
#pragma comment(linker, "/EXPORT:sf_timers")
#endif
