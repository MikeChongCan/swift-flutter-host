#if defined(__linux__) || defined(__ANDROID__)
#ifdef RECHECK_CURL_HOST
#error "Recheck CFURLSessionCurlHostIsEqual with tests/foundation/check-curl-host before changing Swift 6.4.4. Remove CCurlHost if the SDK now frees the URL."
#endif
#include <string.h>

// The Swift Android SDK and Linux systems with only the curl runtime
// provide the URL API without the development headers.
typedef struct Curl_URL CURLU;
enum { CURLUE_OK = 0, CURLUPART_URL = 0, CURLUPART_HOST = 5 };
CURLU *curl_url(void);
int curl_url_set(CURLU *, int, const char *, unsigned);
int curl_url_get(const CURLU *, int, char **, unsigned);
void curl_url_cleanup(CURLU *);
void curl_free(void *);

// Use the same libcurl as FoundationNetworking. Linux links libcurl.so.4
// directly. Android gets curl from the Swift SDK.

// Static FoundationNetworking calls the wrapper. Its shared library calls
// the original name through the PLT. A weak alias lets the SDK's strong
// definition coexist with the wrapper in a static Linux executable.
#if !defined(__ANDROID__) || !defined(SWIFTUI_STATIC_RUNTIME)
__attribute__((visibility("default"), weak, alias("__wrap_CFURLSessionCurlHostIsEqual")))
int CFURLSessionCurlHostIsEqual(const char *, const char *);
#endif

__attribute__((visibility("default")))
int __wrap_CFURLSessionCurlHostIsEqual(const char *url, const char *host) {
    CURLU *handle = curl_url();
    if (!handle) return 0;
    char *part = NULL;
    int equal = curl_url_set(handle, CURLUPART_URL, url, 0) == CURLUE_OK &&
                curl_url_get(handle, CURLUPART_HOST, &part, 0) == CURLUE_OK &&
                strcmp(part, host) == 0;
    curl_free(part);
    curl_url_cleanup(handle);
    return equal;
}
#endif
