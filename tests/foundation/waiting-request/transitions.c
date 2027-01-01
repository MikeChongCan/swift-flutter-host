// Drive the same callback through interest changes that depend on the curl
// version and are hard to force on a loopback socket. No Swift object layout.
#define SWIFTUI_STATIC_RUNTIME
#include "../../../hostnet/Sources/CCurlHost/sockets.c"
#include <assert.h>
#include <stdarg.h>
#include <stdio.h>

enum { read_only = 1, write_only = 2, both = 3, fd = 100001 };
struct Session {
    SocketCallback callback;
    void *assigned;
    int live, registrations, removals, fail;
};

int curl_multi_setopt(void *multi, int option, ...) {
    assert(option == CURLMOPT_SOCKETFUNCTION);
    va_list arguments;
    va_start(arguments, option);
    ((struct Session *)multi)->callback = va_arg(arguments, SocketCallback);
    va_end(arguments);
    return 0;
}

int curl_multi_cleanup(void *multi) {
    assert(!((struct Session *)multi)->callback);
    return 0;
}

int curl_multi_assign(void *multi, int socket, void *assigned) {
    struct Session *session = multi;
    assert(socket == fd);
    if (session->fail) return 1;
    session->assigned = assigned;
    return 0;
}

// Foundation adds sources and holds one retained pointer until REMOVE.
static int notify(void *easy, int socket, int events, void *user, void *sources) {
    struct Session *s = user;
    assert(easy == user && socket == fd);
    if (events == CURL_POLL_REMOVE) {
        assert(sources == &s->live && s->live);
        s->live = 0;
        ++s->removals;
    } else {
        if (!sources) {
            assert(!s->live);
            ++s->registrations;
            __wrap_CFURLSessionMultiHandleAssign(s, socket, &s->live);
        } else assert(sources == &s->live && s->live);
        s->live |= events;
    }
    return 0;
}

static void change(struct Session *s, int events) {
    assert(s->callback(s, fd, events, s, s->assigned) == (s->fail ? -1 : 0));
    if (events == CURL_POLL_REMOVE) s->assigned = NULL;
    assert(s->live == (events & both) * !s->fail);
}

int main(void) {
    struct Session first = {0}, second = {0};
    Option option = {CURLMOPT_SOCKETFUNCTION};
    assert(!__wrap_CFURLSession_multi_setopt_sf(&first, option, notify).value);
    assert(!__wrap_CFURLSession_multi_setopt_sf(&second, option, notify).value);
    change(&first, write_only);
    change(&second, read_only);
    change(&first, read_only);
    change(&first, read_only);
    change(&first, both);
    assert(first.removals == 1 && second.removals == 0);
    change(&first, write_only);
    change(&second, write_only);
    change(&first, CURL_POLL_NONE);
    change(&first, CURL_POLL_NONE);
    change(&first, both);
    change(&first, read_only);
    change(&first, CURL_POLL_NONE);
    change(&first, CURL_POLL_REMOVE);
    change(&second, CURL_POLL_REMOVE);
    first.fail = 1;
    change(&first, read_only);
    first.fail = 0;
    change(&first, read_only);
    change(&first, CURL_POLL_REMOVE);
    assert(first.registrations == first.removals && second.registrations == second.removals);
    assert(!__wrap_CFURLSessionMultiHandleDeinit(&first).value);
    assert(!__wrap_CFURLSessionMultiHandleDeinit(&second).value);
    puts("Socket interest changes, assignment ownership and teardown passed");
}
