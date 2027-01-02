#include "host.h"

#ifdef _WIN32
#include <windows.h>
#include <process.h>
#include <wct.h>
static SRWLOCK lock = SRWLOCK_INIT;
static CONDITION_VARIABLE changed = CONDITION_VARIABLE_INIT;
#define LOCK() AcquireSRWLockExclusive(&lock)
#define UNLOCK() ReleaseSRWLockExclusive(&lock)
#define WAIT_FOR_CHANGE() SleepConditionVariableSRW(&changed, &lock, INFINITE, 0)
#define SIGNAL_CHANGE() WakeAllConditionVariable(&changed)
#else
#include <errno.h>
#include <poll.h>
#include <pthread.h>
#include <unistd.h>
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t changed = PTHREAD_COND_INITIALIZER;
#define LOCK() pthread_mutex_lock(&lock)
#define UNLOCK() pthread_mutex_unlock(&lock)
#define WAIT_FOR_CHANGE() pthread_cond_wait(&changed, &lock)
#define SIGNAL_CHANGE() pthread_cond_broadcast(&changed)
#endif

/// The part of Dart_CObject (dart_native_api.h) that an integer message uses. The union's largest member has five words.
typedef struct {
    int32_t type;
    union { int64_t as_int64; void *words[5]; } value;
} dart_message;
enum { DART_INT64 = 3 };

// Everything below is guarded by `lock`.
static bool started;
static intptr_t handle;
static sf_pump_state state = SF_PUMP_NO_PORT;
static sf_post_fn post;
static int64_t port, engine;
static sf_pump_stats stats;
/// The thread saw a signal while there was no session. An auto-reset event is gone after that, so this remembers it.
static bool is_signaled;

static void set_state(sf_pump_state next) {
    state = next;
    stats.state = next;
    stats.outstanding = next == SF_PUMP_OUTSTANDING;
    SIGNAL_CHANGE();
}

/// Returns when there is work. A file descriptor stays readable until sf_pump_begin_drain reads it.
static void wait_for_work(void) {
#ifdef _WIN32
    WaitForSingleObject((HANDLE)handle, INFINITE);
#else
    struct pollfd descriptor = { .fd = (int)handle, .events = POLLIN };
    while (poll(&descriptor, 1, -1) < 0 && errno == EINTR) {}
#endif
}

static void run(void) {
    for (;;) {
        LOCK();
        while (state != SF_PUMP_WAITING) WAIT_FOR_CHANGE();
        if (!is_signaled) {
            UNLOCK();
            wait_for_work();
            LOCK();
            is_signaled = true;
        }
        // Else the session ended meanwhile: the signal is for the next one.
        if (state == SF_PUMP_WAITING) {
            is_signaled = false;
            dart_message message = { .type = DART_INT64, .value.as_int64 = 0 };
            if (post(port, &message)) {
                stats.posted++;
                set_state(SF_PUMP_OUTSTANDING);
            } else {
                // The isolate is gone.
                stats.failed++;
                set_state(SF_PUMP_NO_PORT);
            }
        }
        UNLOCK();
    }
}

#ifdef _WIN32
static unsigned __stdcall thread_main(void *unused) { run(); return 0; }

/// Once a second dispatch's manager thread looks at its busy worker threads, and all timers of dispatch wait for it: asyncAfter,
/// Task.sleep. Its first look opens a wait chain session, and the first one of a process takes a quarter of a second. Later ones are free.
///
/// Two threads must not open their first session at the same time: the second one empties Windows' list of sessions (WctInitPackage looks
/// whether that was done only before it waits for its lock). The first session is then unknown: closing it is an access violation, and
/// GetThreadWaitChain refuses it for ever. Dispatch looks for the first time when it has its first worker thread, so sf_pump_start waits
/// until this has ended, before any code of the app runs.
static BOOL CALLBACK open_first_wait_chain_session(INIT_ONCE *once, void *unused, void **result) {
    HWCT session = OpenThreadWaitChainSession(0, NULL);
    if (session) CloseThreadWaitChainSession(session);
    // Done also if it has failed. This thread is out of the function, so dispatch's first call is alone. A second try, with the next attach,
    // could run at the same time as dispatch's: that is the crash which this prevents.
    return TRUE;
}

static void finish_preparation(void) {
    static INIT_ONCE once = INIT_ONCE_STATIC_INIT;
    InitOnceExecuteOnce(&once, open_first_wait_chain_session, NULL, NULL);
}

static unsigned __stdcall prepare_main(void *unused) { finish_preparation(); return 0; }

void sf_prepare(void) {
    static LONG is_called;
    if (InterlockedExchange(&is_called, 1)) return;
    HANDLE thread = (HANDLE)_beginthreadex(NULL, 0, prepare_main, NULL, 0, NULL);
    if (thread) CloseHandle(thread);
    sf_prepare_time_zone();
}
#else
static void *thread_main(void *unused) { run(); return NULL; }
static void finish_preparation(void) {}
void sf_prepare(void) {}
#endif

bool sf_pump_start(intptr_t work_handle) {
    finish_preparation();
    LOCK();
    if (!started) {
        handle = work_handle;
#ifdef _WIN32
        HANDLE thread = (HANDLE)_beginthreadex(NULL, 0, thread_main, NULL, 0, NULL);
        started = thread != NULL;
        if (started) CloseHandle(thread);
#else
        pthread_t thread;
        started = pthread_create(&thread, NULL, thread_main, NULL) == 0;
        if (started) pthread_detach(thread);
#endif
    }
    bool runs = started;
    UNLOCK();
    return runs;
}

void sf_pump_attach(sf_post_fn new_post, int64_t new_port, int64_t new_engine) {
    LOCK();
    post = new_post;
    port = new_port;
    engine = new_engine;
    set_state(SF_PUMP_WAITING);
    UNLOCK();
}

/// Under `lock`.
static void disconnect(void) {
    set_state(SF_PUMP_NO_PORT);
    post = NULL;
    port = engine = 0;
}

void sf_pump_detach(void) {
    LOCK();
    disconnect();
    UNLOCK();
}

void sf_engine_ended(int64_t ended) {
    LOCK();
    if (ended != 0 && ended == engine) disconnect();
    UNLOCK();
}

bool sf_pump_begin_drain(void) {
    LOCK();
    bool answers = state == SF_PUMP_OUTSTANDING;
    is_signaled = false;
    UNLOCK();
    if (started) {
#ifdef _WIN32
        WaitForSingleObject((HANDLE)handle, 0);
#else
        struct pollfd descriptor = { .fd = (int)handle, .events = POLLIN };
        uint64_t value;
        if (poll(&descriptor, 1, 0) == 1) (void)!read((int)handle, &value, sizeof value);
#endif
    }
    return answers;
}

void sf_pump_end_drain(bool answers) {
    LOCK();
    if (answers && state == SF_PUMP_OUTSTANDING) {
        stats.answered++;
        set_state(SF_PUMP_WAITING);
    }
    UNLOCK();
}

void sf_pump_count_extra_wake(void) {
    LOCK();
    stats.extra++;
    UNLOCK();
}

void sf_pump_read_stats(sf_pump_stats *result) {
    LOCK();
    *result = stats;
    UNLOCK();
}
