#if defined(__linux__) || defined(__ANDROID__)
#include <stdatomic.h>
#include <stdlib.h>

// Swift 6.4.4's _CFURLSessionInterface passes an option and returns a code
// as single-int structs. The SDK doesn't ship libcurl's development headers.
typedef struct { int value; } Option;
typedef struct { int value; } Code;
typedef int (*SocketCallback)(void *easy, int fd, int events, void *user, void *assigned);
enum { CURLMOPT_SOCKETFUNCTION = 20001, CURL_POLL_NONE = 0, CURL_POLL_REMOVE = 4 };
int curl_multi_setopt(void *, int, ...);
int curl_multi_assign(void *, int, void *);
int curl_multi_cleanup(void *);

#if !defined(SWIFTUI_STATIC_RUNTIME)
#define SHARED(name) __attribute__((visibility("default"), weak, alias("__wrap_" #name))) __typeof__(__wrap_##name) name
#else
#define SHARED(name)
#endif

// The Foundation callback is a single non-capturing function. Its session
// is the user pointer. curl owns the association for each (multi, socket),
// including when several HTTP/2 streams share a connection.
static _Atomic(SocketCallback) foundation;
struct Watch { void *sources; int events; };

// Foundation calls Assign synchronously when it creates _SocketSources.
// Keep its retained pointer together with the interest that created it.
// Only this call is thread-local. A session can move between worker threads.
struct Assignment { void *multi, *sources; };
static _Thread_local struct Assignment *installing;

__attribute__((visibility("default")))
Code __wrap_CFURLSessionMultiHandleAssign(void *multi, int fd, void *sources) {
    if (!installing) return (Code){curl_multi_assign(multi, fd, sources)};
    *installing = (struct Assignment){multi, sources};
    return (Code){0};
}
SHARED(CFURLSessionMultiHandleAssign);

// Match swiftlang/swift-corelibs-foundation#5669 until the pinned Swift
// release includes it. On losing either interest, let Foundation tear down
// BOTH sources. Its socket reference delays recreation and close until the
// cancellation handlers finish. No descriptor numbers survive a REMOVE.
static int watch(void *easy, int fd, int events, void *user, void *assigned) {
    SocketCallback notify = atomic_load(&foundation);
    struct Watch *old = assigned;
    if (old && old->sources && (old->events & ~events)) {
        notify(easy, fd, CURL_POLL_REMOVE, user, old->sources);
        old->sources = NULL;
    }
    if (events == CURL_POLL_REMOVE) {
        free(old);
        return 0;
    }
    // NONE leaves the socket assigned but without a retained Swift object.
    if (events == CURL_POLL_NONE) return 0;
    if (old && old->sources) {
        old->events = events;
        return notify(easy, fd, events, user, old->sources);
    }

    struct Assignment binding = {0}, *outer = installing;
    installing = &binding;
    int result = notify(easy, fd, events, user, NULL);
    installing = outer;
    if (!binding.sources) return -1;
    struct Watch *next = old ? old : malloc(sizeof *next);
    if (!next || (!old && curl_multi_assign(binding.multi, fd, next))) {
        notify(easy, fd, CURL_POLL_REMOVE, user, binding.sources);
        free(next);
        return -1;
    }
    *next = (struct Watch){binding.sources, events};
    return result;
}

__attribute__((visibility("default")))
Code __wrap_CFURLSession_multi_setopt_sf(void *multi, Option option, SocketCallback callback) {
    if (callback) atomic_store(&foundation, callback);
    // Use libcurl directly. Older apps define a __real_ alias for the SDK
    // entry point, which can resolve back to this wrapper.
    return (Code){curl_multi_setopt(multi, option.value, callback ? watch : NULL)};
}
SHARED(CFURLSession_multi_setopt_sf);

__attribute__((visibility("default")))
Code __wrap_CFURLSessionMultiHandleDeinit(void *multi) {
    // The easy handles are already removed. During TLS shutdown curl can
    // still request a NEW read source. Its asynchronous cancellation would
    // retain the Swift multi handle from inside that handle's deinitializer.
    curl_multi_setopt(multi, CURLMOPT_SOCKETFUNCTION, (SocketCallback)NULL);
    return (Code){curl_multi_cleanup(multi)};
}
SHARED(CFURLSessionMultiHandleDeinit);
#endif
