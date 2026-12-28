// Included only when the app explicitly limits ICU languages. Keep ICU's own
// fallback and status codes. A missing language must be visible in release logs.
#ifdef __ANDROID__
#include <android/log.h>
#define warn(...) __android_log_print(ANDROID_LOG_WARN, "SwiftHost", __VA_ARGS__)
#else
#include <stdio.h>
#define warn(...) fprintf(stderr, __VA_ARGS__)
#endif
#include <stdatomic.h>
#include <stdint.h>
#include <string.h>

extern const char *swift_uloc_getDefault(void);
static void check_language(const char *locale) {
    if (!locale) locale = swift_uloc_getDefault();
    if (!locale) return;
    size_t length = strcspn(locale, "-_@.");
    if (length != 2 && length != 3) return;
    char key[6] = {','};
    unsigned index = 0;
    for (size_t i = 0; i < length; i++) {
        char c = locale[i] | 32;
        if (c < 'a' || c > 'z') return;
        key[i + 1] = c;
        index = index * 27 + c - 'a' + 1;
    }
    key[length + 1] = ',';
    if (strstr(SF_LANGUAGES, key)) return;
    static atomic_uint seen[616];
    unsigned bit = 1u << (index % 32);
    if (!(atomic_fetch_or(&seen[index / 32], bit) & bit))
        warn("Unsupported ICU language %.*s, formatting may fall back\n", (int)length, locale);
}

#define INTERPOSE(name) \
    extern void *__real_##name(const char *, const char *, int32_t *); \
    void *__wrap_##name(const char *package, const char *locale, int32_t *error) { \
        check_language(locale); \
        return __real_##name(package, locale, error); \
    }

INTERPOSE(swift_ures_open)
INTERPOSE(swift_ures_openDirect)
INTERPOSE(swift_ures_openNoDefault)
