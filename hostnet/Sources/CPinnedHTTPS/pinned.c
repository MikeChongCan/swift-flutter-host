#include "pinned.h"
#include <stdlib.h>
#include <string.h>
#if defined(__ANDROID__)
#include "android_abi.h"
#elif defined(__linux__)
#include <curl/curl.h>
#include <openssl/ssl.h>
#endif

#if defined(__ANDROID__) || defined(__linux__)
typedef struct {
    sf_pin_callbacks cb;
    int approved;
} transfer;

static int offer(transfer *t, X509 *cert) {
    if (!cert) return 0;
    int n = i2d_X509(cert, NULL);
    if (n <= 0 || n > 1024 * 1024) return 0;
    unsigned char *der = malloc(n), *p = der;
    if (!der) return 0;
    int ok = i2d_X509(cert, &p) == n && t->cb.certificate(t->cb.context, der, n);
    free(der);
    return ok;
}

// This decision belongs to the TLS socket that will carry the request.
// No preliminary connection, session sharing, proxy or redirect.
static int verify(X509_STORE_CTX *store, void *context) {
    transfer *t = context;
    t->approved = 0;
    X509_STORE_CTX_set_error(store, X509_V_ERR_APPLICATION_VERIFICATION);
    X509 *leaf = X509_STORE_CTX_get0_cert(store);
    if (!offer(t, leaf)) return 0;
    const void *others = X509_STORE_CTX_get0_untrusted(store);
    if (others) {
        int count = (int)sk_X509_num(others);
        if (count < 0 || count > 32) return 0;
        for (int i = 0; i < count; i++) {
            X509 *next = sk_X509_value(others, i);
            if (next != leaf && !offer(t, next)) return 0;
        }
    }
    t->approved = t->cb.accept(t->cb.context);
    if (t->approved) X509_STORE_CTX_set_error(store, X509_V_OK);
    return t->approved;
}

static CURLcode install(CURL *easy, void *ssl, void *context) {
    SSL_CTX_set_verify(ssl, SSL_VERIFY_PEER, NULL);
    SSL_CTX_set_cert_verify_callback(ssl, verify, context);
    return CURLE_OK;
}

static int progress(void *context, curl_off_t total_in, curl_off_t in, curl_off_t total_out, curl_off_t out) {
    transfer *t = context;
    return t->cb.cancelled(t->cb.context);
}

static int before_send(void *context, char *remote, char *local, int port, int local_port) {
    transfer *t = context;
    return !t->approved || t->cb.cancelled(t->cb.context);
}

static size_t header(char *bytes, size_t size, size_t count, void *context) {
    transfer *t = context;
    t->cb.header(t->cb.context, (uint8_t *)bytes, count * size);
    return count * size;
}

static size_t receive(char *bytes, size_t size, size_t count, void *context) {
    transfer *t = context;
    size_t n = count * size;
    return t->cb.receive(t->cb.context, (uint8_t *)bytes, n) ? n : 0;
}

int sf_pin_request(sf_pin_callbacks callbacks, const char *url, const char *method,
                   const char *headers, const uint8_t *body, long length, long timeout_ms) {
    transfer t = { callbacks, 0 };
    long status = 0;
#if !defined(__ANDROID__)
    // A different TLS backend has a different context type.
    const curl_version_info_data *version = curl_version_info(CURLVERSION_NOW);
    if (!version || !version->ssl_version || strncmp(version->ssl_version, "OpenSSL/", 8)) return 0;
#endif
    CURL *easy = curl_easy_init();
    if (!easy) return 0;
    struct curl_slist *list = NULL;
    char *cursor = strdup(headers), *copy = cursor;
    if (!copy) goto done;
    while (*cursor) {
        char *line = strsep(&cursor, "\n");
        struct curl_slist *more = curl_slist_append(list, line);
        if (!more) goto done;
        list = more;
        if (!cursor) break;
    }
#define SET(key, value) if (curl_easy_setopt(easy, CURLOPT_##key, value) != CURLE_OK) goto done
    SET(PROTOCOLS_STR, "https");
    SET(URL, url);
    SET(PROXY, "");
    SET(NOSIGNAL, 1L);
    SET(TIMEOUT_MS, timeout_ms);
    SET(SSLVERSION, (long)CURL_SSLVERSION_TLSv1_2);
    SET(SSL_VERIFYPEER, 1L);
    // Identity here is exclusively the delegate's certificate pin.
    SET(SSL_VERIFYHOST, 0L);
    SET(SSL_CTX_FUNCTION, install);
    SET(SSL_CTX_DATA, &t);
    SET(NOPROGRESS, 0L);
    SET(XFERINFOFUNCTION, progress);
    SET(XFERINFODATA, &t);
    SET(PREREQFUNCTION, before_send);
    SET(PREREQDATA, &t);
    SET(HTTPHEADER, list);
    if (body) {
        SET(POSTFIELDSIZE, length);
        SET(POSTFIELDS, body);
    }
    SET(CUSTOMREQUEST, method);
    SET(HEADERFUNCTION, header);
    SET(HEADERDATA, &t);
    SET(WRITEFUNCTION, receive);
    SET(WRITEDATA, &t);
    if (curl_easy_perform(easy) == CURLE_OK && t.approved)
        curl_easy_getinfo(easy, CURLINFO_RESPONSE_CODE, &status);
done:
    curl_easy_cleanup(easy);
    curl_slist_free_all(list);
    free(copy);
    return (int)status;
}
#endif
