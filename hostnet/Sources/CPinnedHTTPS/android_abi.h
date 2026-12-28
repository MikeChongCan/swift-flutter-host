// The Swift Android SDK ships static curl and BoringSSL without their C
// headers. Only the stable easy API options and opaque handles used here.
typedef int64_t curl_off_t;
typedef void CURL;
typedef int CURLcode;
struct curl_slist;
CURL *curl_easy_init(void);
void curl_easy_cleanup(CURL *);
CURLcode curl_easy_perform(CURL *);
CURLcode curl_easy_setopt(CURL *, int, ...);
CURLcode curl_easy_getinfo(CURL *, int, ...);
struct curl_slist *curl_slist_append(struct curl_slist *, const char *);
void curl_slist_free_all(struct curl_slist *);
enum {
    CURLE_OK = 0, CURL_SSLVERSION_TLSv1_2 = 6,
    CURLOPT_NOPROGRESS = 43, CURLOPT_XFERINFODATA = 10057, CURLOPT_XFERINFOFUNCTION = 20219,
    CURLOPT_SSLVERSION = 32, CURLOPT_POSTFIELDSIZE = 60, CURLOPT_SSL_VERIFYPEER = 64,
    CURLOPT_SSL_VERIFYHOST = 81, CURLOPT_NOSIGNAL = 99, CURLOPT_TIMEOUT_MS = 155,
    CURLOPT_HEADERDATA = 10029, CURLOPT_HEADERFUNCTION = 20079,
    CURLOPT_WRITEDATA = 10001, CURLOPT_URL = 10002, CURLOPT_PROXY = 10004,
    CURLOPT_POSTFIELDS = 10015, CURLOPT_HTTPHEADER = 10023, CURLOPT_CUSTOMREQUEST = 10036,
    CURLOPT_SSL_CTX_DATA = 10109, CURLOPT_PREREQDATA = 10313, CURLOPT_PROTOCOLS_STR = 10318,
    CURLOPT_WRITEFUNCTION = 20011, CURLOPT_SSL_CTX_FUNCTION = 20108,
    CURLOPT_PREREQFUNCTION = 20312, CURLINFO_RESPONSE_CODE = 0x200002
};
typedef struct ssl_ctx_st SSL_CTX;
typedef struct x509_store_ctx_st X509_STORE_CTX;
typedef struct x509_st X509;
typedef struct stack_st STACK_OF_X509;
enum { X509_V_OK = 0, X509_V_ERR_APPLICATION_VERIFICATION = 50 };
void X509_STORE_CTX_set_error(X509_STORE_CTX *, int);
enum { SSL_VERIFY_PEER = 1 };
void SSL_CTX_set_verify(SSL_CTX *, int, int (*)(int, X509_STORE_CTX *));
void SSL_CTX_set_cert_verify_callback(SSL_CTX *, int (*)(X509_STORE_CTX *, void *), void *);
X509 *X509_STORE_CTX_get0_cert(const X509_STORE_CTX *);
STACK_OF_X509 *X509_STORE_CTX_get0_untrusted(const X509_STORE_CTX *);
int i2d_X509(const X509 *, unsigned char **);
size_t sk_num(const STACK_OF_X509 *);
void *sk_value(const STACK_OF_X509 *, size_t);
#define sk_X509_num sk_num
#define sk_X509_value sk_value
