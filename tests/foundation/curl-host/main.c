// Count only libcurl's allocations. This process has no other curl users.
#include <curl/curl.h>
#include <dlfcn.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

extern int CFURLSessionCurlHostIsEqual(const char *url, const char *host);
static int (*compare)(const char *, const char *) = CFURLSessionCurlHostIsEqual;

typedef union { size_t size; max_align_t alignment; } Header;
static size_t blocks, bytes, attempts, fail_at;

static void *allocate(size_t n) {
    if (++attempts == fail_at || n > SIZE_MAX - sizeof(Header)) return NULL;
    Header *h = malloc(sizeof *h + n);
    if (!h) return NULL;
    h->size = n;
    ++blocks;
    bytes += n;
    return h + 1;
}

static void release(void *p) {
    if (!p) return;
    Header *h = (Header *)p - 1;
    --blocks;
    bytes -= h->size;
    free(h);
}

static void *resize(void *p, size_t n) {
    if (!n) { release(p); return NULL; }
    void *q = allocate(n);
    if (q && p) {
        size_t size = ((Header *)p - 1)->size;
        memcpy(q, p, size < n ? size : n);
        release(p);
    }
    return q;
}

static void *zeroed(size_t n, size_t size) {
    if (size && n > SIZE_MAX / size) return NULL;
    void *p = allocate(n * size);
    return p ? memset(p, 0, n * size) : NULL;
}

static char *duplicate(const char *s) {
    size_t n = strlen(s) + 1;
    char *p = allocate(n);
    return p ? memcpy(p, s, n) : NULL;
}

static int failed;

static void check(const char *url, const char *host, int expected, int count, size_t fail) {
    size_t b = blocks, n = bytes;
    attempts = 0;
    fail_at = fail;
    int wrong = 0;
    for (int i = 0; i < count; ++i)
        wrong += compare(url, host) != expected;
    int error = wrong || blocks != b || bytes != n || !attempts || attempts < fail;
    if (count > 1 || error)
        printf("%s vs %s x%d, fail at %zu, wrong %d, live %zu blocks / %zu bytes\n",
               url, host, count, fail, wrong, blocks - b, bytes - n);
    if (error) failed = 1;
}

int main(int argc, char **argv) {
    // A direct call from this executable would use --wrap in both modes.
    // Shared FoundationNetworking resolves the original name at load time.
    if (argc != 2) return 2;
    if (!strcmp(argv[1], "shared")) {
        compare = dlsym(RTLD_DEFAULT, "CFURLSessionCurlHostIsEqual");
        if (!compare) return 2;
    } else if (strcmp(argv[1], "static")) return 2;
    if (curl_global_init_mem(CURL_GLOBAL_ALL, allocate, release, resize, duplicate, zeroed) != CURLE_OK)
        return 2;
    check("https://example.test:1234/path/to/log.json", "example.test", 1, 10000, 0);
    check("http://[", "example.test", 0, 10000, 0);
    check("file:///note", "", 0, 10000, 0);
    check("http://example.test/", "EXAMPLE.TEST", 0, 1, 0);
    check("http://EXAMPLE.test/", "example.test", 0, 1, 0);
    check("http://example.test/", "example", 0, 1, 0);
    check("http://example.test:80/", "example.test:80", 0, 1, 0);
    check("http://[::1]:8000/", "[::1]", 1, 1, 0);
    check("http://[::1]/", "::1", 0, 1, 0);
    check("http://member@localhost:8080/", "localhost", 1, 1, 0);
    check("http://member@localhost/", "member", 0, 1, 0);
    const char *url = "https://example.test:8443/entry/123?link=bar#fragment";
    check(url, "example.test", 1, 1, 0);
    size_t total = attempts;
    for (size_t i = 1; i <= total; ++i) check(url, "example.test", 0, 1, i);
    printf("Tried %zu allocation failures\n", total);
    curl_global_cleanup();
    return failed;
}
