#if defined(__ANDROID__) || defined(FOUNDATION_DEFAULTS_TEST)
// Android Foundation passes an absolute /Apple/Library/Preferences to the
// URL constructor. It overrides the base URL even with CFFIXED_USER_HOME.
// All hosts set HOME to the app's files directory before loading Swift.
#include <errno.h>
#include <limits.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#ifdef __ANDROID__
#include <android/log.h>
#define report(message) __android_log_write(ANDROID_LOG_ERROR, "SwiftHost", message)
#else
#define report(message) fprintf(stderr, "%s\n", message)
#endif

typedef const void *CFTypeRef;
extern signed long CFStringGetLength(CFTypeRef);
extern unsigned char CFStringGetCString(CFTypeRef, char *, signed long, unsigned int);
extern CFTypeRef CFStringCreateWithCString(CFTypeRef, const char *, unsigned int);
extern void CFRelease(CFTypeRef);
extern unsigned char CFPreferencesAppSynchronize(CFTypeRef);

typedef CFTypeRef CreateURL(CFTypeRef, CFTypeRef, signed long, unsigned char, CFTypeRef);
typedef void SetValue(CFTypeRef, CFTypeRef, CFTypeRef);

#ifdef SWIFTUI_STATIC_RUNTIME
// The static SDK and the application are in one library. LLD redirects
// references from CFKnownLocations and UserDefaults with --wrap.
#define create_url __wrap_CFURLCreateWithFileSystemPathRelativeToBase
#define set_value __wrap_CFPreferencesSetAppValue
#define original_url __real_CFURLCreateWithFileSystemPathRelativeToBase
#define original_set __real_CFPreferencesSetAppValue
extern CreateURL original_url;
extern SetValue original_set;
#else
// The standalone engine's debug host loads a separate libFoundation.so.
#include <dlfcn.h>
#define create_url CFURLCreateWithFileSystemPathRelativeToBase
#define set_value CFPreferencesSetAppValue
static CreateURL *original_url;
static SetValue *original_set;
static pthread_once_t once = PTHREAD_ONCE_INIT;
static void resolve(void) {
    original_url = (CreateURL *)dlsym(RTLD_NEXT, "CFURLCreateWithFileSystemPathRelativeToBase");
    original_set = (SetValue *)dlsym(RTLD_NEXT, "CFPreferencesSetAppValue");
    if (!original_url || !original_set) {
        report("Cannot resolve Foundation preferences functions");
        abort();
    }
}
#endif

static const unsigned int utf8 = 0x08000100;

#ifdef SWIFTUI_STATIC_RUNTIME
// CFPreferences uses the main bundle ID if present (standalone engine).
// Only CFPreferences in the static SDK calls this fallback. In the Flutter
// host use the application ID instead of app_process32 or app_process64.
// Leave the actual process name, bundle and other storage paths unchanged.
extern CFTypeRef __real__CFProcessNameString(void);
static CFTypeRef application_id;
static pthread_once_t id_once = PTHREAD_ONCE_INIT;
static void load_application_id(void) {
    const char *name = getenv("SWIFT_HOST_APPLICATION_ID");
    if (name && name[0]) application_id = CFStringCreateWithCString(NULL, name, utf8);
}

__attribute__((visibility("default")))
CFTypeRef __wrap__CFProcessNameString(void) {
    pthread_once(&id_once, load_application_id);
    return application_id ? application_id : __real__CFProcessNameString();
}
#endif

static int preferences_directory(CFTypeRef path, char *moved, size_t capacity) {
    char value[64];
    if (!path || CFStringGetLength(path) >= (signed long)sizeof value ||
        !CFStringGetCString(path, value, sizeof value, utf8)) return 0;
    if (strcmp(value, "/Apple/Library/Preferences") &&
        strcmp(value, "/Apple/Library/Preferences/AnyUser") &&
        strcmp(value, "/Apple/Library/Preferences/ByUser")) return 0;

    const char *home = getenv("HOME");
    if (!home || home[0] != '/' || !home[1]) {
        report("Missing private HOME for UserDefaults");
        return 0;
    }
    int length = snprintf(moved, capacity, "%s%s", home, value + strlen("/Apple"));
    if (length < 0 || (size_t)length >= capacity) {
        report("Private UserDefaults path too long");
        return 0;
    }
    // HOME already exists. Create only the known directories below it.
    for (char *p = moved + strlen(home) + 1; ; p++) {
        if (*p && *p != '/') continue;
        char end = *p;
        *p = 0;
        if (mkdir(moved, 0700) && errno != EEXIST) {
            report("Cannot create private UserDefaults directory");
        }
        *p = end;
        if (!end) break;
    }
    return 1;
}

__attribute__((visibility("default")))
CFTypeRef create_url(CFTypeRef allocator, CFTypeRef path, signed long style, unsigned char directory, CFTypeRef base) {
#ifndef SWIFTUI_STATIC_RUNTIME
    pthread_once(&once, resolve);
#endif
    char moved[PATH_MAX];
    if (style != 0 || !directory || !preferences_directory(path, moved, sizeof moved))
        return original_url(allocator, path, style, directory, base);
    CFTypeRef string = CFStringCreateWithCString(allocator, moved, utf8);
    CFTypeRef url = original_url(allocator, string, style, directory, NULL);
    CFRelease(string);
    return url;
}

__attribute__((visibility("default")))
void set_value(CFTypeRef key, CFTypeRef value, CFTypeRef application) {
#ifndef SWIFTUI_STATIC_RUNTIME
    pthread_once(&once, resolve);
#endif
    original_set(key, value, application);
    // Foundation caches writes until synchronization. A killed process has
    // no final callback. Flush the actual suite, including a key removal.
    if (!CFPreferencesAppSynchronize(application)) report("Cannot persist UserDefaults change");
}
#endif
