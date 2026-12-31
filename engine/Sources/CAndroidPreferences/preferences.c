#if defined(__ANDROID__) || defined(FOUNDATION_DEFAULTS_TEST)
// Android Foundation passes an absolute /Apple/Library/Preferences to the
// URL constructor. It overrides the base URL even with CFFIXED_USER_HOME.
// All hosts set HOME to the app's files directory before loading Swift.
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>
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
extern signed long CFDataGetLength(CFTypeRef);
extern unsigned char CFURLGetFileSystemRepresentation(CFTypeRef, unsigned char, unsigned char *, signed long);
extern CFTypeRef CFURLCreateFromFileSystemRepresentation(CFTypeRef, const unsigned char *, signed long, unsigned char);

typedef CFTypeRef CreateURL(CFTypeRef, CFTypeRef, signed long, unsigned char, CFTypeRef);
typedef void SetValue(CFTypeRef, CFTypeRef, CFTypeRef);
typedef unsigned char Synchronize(CFTypeRef);
typedef unsigned char WriteResource(CFTypeRef, CFTypeRef, CFTypeRef, int32_t *);

#ifdef SWIFTUI_STATIC_RUNTIME
// The static SDK and the application are in one library. LLD redirects
// references from CFKnownLocations and UserDefaults with --wrap.
#define create_url __wrap_CFURLCreateWithFileSystemPathRelativeToBase
#define set_value __wrap_CFPreferencesSetAppValue
#define synchronize __wrap_CFPreferencesAppSynchronize
#define write_resource __wrap_CFURLWriteDataAndPropertiesToResource
#define original_url __real_CFURLCreateWithFileSystemPathRelativeToBase
#define original_set __real_CFPreferencesSetAppValue
#define original_sync __real_CFPreferencesAppSynchronize
#define original_write __real_CFURLWriteDataAndPropertiesToResource
extern CreateURL original_url;
extern SetValue original_set;
extern Synchronize original_sync;
extern WriteResource original_write;
#else
// The standalone engine's debug host loads a separate libFoundation.so.
#include <dlfcn.h>
#define create_url CFURLCreateWithFileSystemPathRelativeToBase
#define set_value CFPreferencesSetAppValue
#define synchronize CFPreferencesAppSynchronize
#define write_resource CFURLWriteDataAndPropertiesToResource
static CreateURL *original_url;
static SetValue *original_set;
static Synchronize *original_sync;
static WriteResource *original_write;
static pthread_once_t once = PTHREAD_ONCE_INIT;
static void resolve(void) {
    original_url = (CreateURL *)dlsym(RTLD_NEXT, "CFURLCreateWithFileSystemPathRelativeToBase");
    original_set = (SetValue *)dlsym(RTLD_NEXT, "CFPreferencesSetAppValue");
    original_sync = (Synchronize *)dlsym(RTLD_NEXT, "CFPreferencesAppSynchronize");
    original_write = (WriteResource *)dlsym(RTLD_NEXT, "CFURLWriteDataAndPropertiesToResource");
    if (!original_url || !original_set || !original_sync || !original_write) {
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

// Foundation merges the dirty keys with the file during synchronization.
// Another process must not read the old file and publish its own merge
// between those two steps. Include explicit synchronize() calls and retries.
static _Thread_local int saving;

// Domain replacement includes reading the keys to remove. Hold the same
// lock from that read through the final sync. Swift calls these two helpers.
__attribute__((swiftcall, visibility("hidden")))
int swiftui_defaults_lock(void) {
    if (saving) return -1;
#ifdef FOUNDATION_DEFAULTS_TEST
    const char *home = getenv("XDG_CONFIG_HOME");
#else
    const char *home = getenv("HOME");
#endif
    char path[PATH_MAX];
    if (!home || home[0] != '/' || !home[1]) return -1;
    int length = snprintf(path, sizeof path, "%s/.swift-host-defaults.lock", home);
    if (length < 0 || (size_t)length >= sizeof path) return -1;
    int fd = open(path, O_CREAT | O_CLOEXEC | O_RDWR, 0600);
    if (fd < 0) return -1;
    while (flock(fd, LOCK_EX)) {
        if (errno == EINTR) continue;
        close(fd);
        return -1;
    }
    saving = 1;
    return fd;
}

__attribute__((swiftcall, visibility("hidden")))
void swiftui_defaults_unlock(int fd) {
    saving = 0;
    close(fd);
}

__attribute__((visibility("default")))
unsigned char synchronize(CFTypeRef application) {
#ifndef SWIFTUI_STATIC_RUNTIME
    pthread_once(&once, resolve);
#endif
    int fd = saving ? -1 : swiftui_defaults_lock();
    unsigned char ok = saving && original_sync(application);
    if (fd >= 0) swiftui_defaults_unlock(fd);
    if (!ok) report("Cannot persist UserDefaults change");
    return ok;
}

// The SDK writes directly over the last good plist. Give that writer a
// sibling instead, so an interrupted or short write leaves the old file
// readable. The lock above also protects reuse after a killed process.
__attribute__((visibility("default")))
unsigned char write_resource(CFTypeRef url, CFTypeRef data, CFTypeRef properties, int32_t *error) {
#ifndef SWIFTUI_STATIC_RUNTIME
    pthread_once(&once, resolve);
#endif
    if (!saving || !data) return original_write(url, data, properties, error);
    char path[PATH_MAX], temporary[PATH_MAX];
    if (!CFURLGetFileSystemRepresentation(url, 1, (unsigned char *)path, sizeof path)) return 0;
    char *slash = strrchr(path, '/');
    if (!slash) return 0;
    int n = snprintf(temporary, sizeof temporary, "%.*s/.swift-host-defaults.tmp", (int)(slash - path), path);
    if (n < 0 || (size_t)n >= sizeof temporary) return 0;
    CFTypeRef sibling = CFURLCreateFromFileSystemRepresentation(NULL, (unsigned char *)temporary, n, 0);
    if (!sibling) return 0;
    int ok = original_write(sibling, data, properties, error);
    CFRelease(sibling);
    if (ok) {
        int fd = open(temporary, O_RDONLY | O_CLOEXEC);
        struct stat info;
        ok = fd >= 0 && !fstat(fd, &info) && info.st_size == CFDataGetLength(data) && !fsync(fd);
        if (fd >= 0) close(fd);
    }
    if (ok && !rename(temporary, path)) return 1;
    unlink(temporary);
    return 0;
}

__attribute__((visibility("default")))
void set_value(CFTypeRef key, CFTypeRef value, CFTypeRef application) {
#ifndef SWIFTUI_STATIC_RUNTIME
    pthread_once(&once, resolve);
#endif
    original_set(key, value, application);
    // Foundation caches writes until synchronization. A killed process has
    // no final callback. Flush the actual suite, including a key removal.
    synchronize(application);
}
#endif
