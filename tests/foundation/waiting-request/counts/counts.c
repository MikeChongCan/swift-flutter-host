// Test process only. Observe disposal, not just requests to cancel.
#include "Counts.h"
#include <curl/curl.h>
#include <dispatch/dispatch.h>
#include <dirent.h>
#include <dlfcn.h>
#include <pthread.h>
#include <stdlib.h>
#include <sys/socket.h>
#include <time.h>

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t released = PTHREAD_COND_INITIALIZER;
static int created, live, disposed_sessions;

static void disposed(void *context) {
    pthread_mutex_lock(&lock);
    if (!--live) pthread_cond_signal(&released);
    pthread_mutex_unlock(&lock);
}

int live_sources(void) {
    pthread_mutex_lock(&lock);
    int count = live;
    pthread_mutex_unlock(&lock);
    return count;
}

int created_sources(void) {
    pthread_mutex_lock(&lock);
    int count = created;
    pthread_mutex_unlock(&lock);
    return count;
}

// The last source can disappear before the connection cache closes.
// Wait for curl's disposal too, without sleeping between snapshots.
CURLMcode curl_multi_cleanup(CURLM *multi) {
    CURLMcode (*cleanup)(CURLM *) = dlsym(RTLD_NEXT, "curl_multi_cleanup");
    CURLMcode code = cleanup(multi);
    pthread_mutex_lock(&lock);
    ++disposed_sessions;
    pthread_cond_signal(&released);
    pthread_mutex_unlock(&lock);
    return code;
}

int open_connections(void) {
    // Exclude the process's Unix sockets, including the test pipes.
    DIR *directory = opendir("/proc/self/fd");
    if (!directory) return -1;
    int count = 0;
    struct dirent *entry;
    while ((entry = readdir(directory))) {
        if (entry->d_name[0] == '.') continue;
        int domain;
        socklen_t size = sizeof domain;
        if (!getsockopt(atoi(entry->d_name), SOL_SOCKET, SO_DOMAIN, &domain, &size) &&
            (domain == AF_INET || domain == AF_INET6)) ++count;
    }
    closedir(directory);
    return count;
}

int wait_for_release(int expected) {
    struct timespec end;
    clock_gettime(CLOCK_REALTIME, &end);
    end.tv_sec += 5;
    pthread_mutex_lock(&lock);
    while ((live || disposed_sessions < expected) && !pthread_cond_timedwait(&released, &lock, &end)) {}
    int count = disposed_sessions == expected ? live : -1;
    pthread_mutex_unlock(&lock);
    return count;
}

#ifdef STATIC_SWIFT
extern __typeof__(dispatch_source_create) __real_dispatch_source_create;
#define create __real_dispatch_source_create
#else
__attribute__((visibility("default"), alias("__wrap_dispatch_source_create")))
__typeof__(dispatch_source_create) dispatch_source_create;
#endif

dispatch_source_t __wrap_dispatch_source_create(dispatch_source_type_t type, uintptr_t handle,
                                               unsigned long mask, dispatch_queue_t queue) {
#ifndef STATIC_SWIFT
    __typeof__(&dispatch_source_create) create = dlsym(RTLD_NEXT, "dispatch_source_create");
#endif
    dispatch_source_t source = create(type, handle, mask, queue);
    if (source && (type == DISPATCH_SOURCE_TYPE_READ || type == DISPATCH_SOURCE_TYPE_WRITE)) {
        pthread_mutex_lock(&lock);
        ++live;
        ++created;
        pthread_mutex_unlock(&lock);
        // A finalizer runs only for a non-null context. Swift uses block handlers.
        dispatch_set_context(source, &live);
        dispatch_set_finalizer_f(source, disposed);
    }
    return source;
}

int has_http2(void) {
    return !!(curl_version_info(CURLVERSION_NOW)->features & CURL_VERSION_HTTP2);
}

// Trust just the disposable loopback certificate in this test, including
// when the Swift runtime links the system curl with a built-in CA path.
__attribute__((visibility("default"), alias("__wrap_curl_easy_init")))
CURL *curl_easy_init(void);

CURL *__wrap_curl_easy_init(void) {
    CURL *(*create_easy)(void) = dlsym(RTLD_NEXT, "curl_easy_init");
    CURL *easy = create_easy();
    if (!easy || curl_easy_setopt(easy, CURLOPT_CAINFO, getenv("TEST_CA")) != CURLE_OK) abort();
    return easy;
}
