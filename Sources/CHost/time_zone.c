#ifdef _WIN32
#define _CRT_SECURE_NO_WARNINGS
#endif
#include "host.h"

#if defined(__ANDROID__)
#include <jni.h>

// This is the same CoreFoundation linked into the Android app. Let it read
// the zone index it actually uses instead of searching a copy for a substring.
extern const void *CFStringCreateWithCString(const void *, const char *, unsigned int);
extern const void *CFTimeZoneCreateWithName(const void *, const void *, unsigned char);
extern void CFRelease(const void *);

bool sf_formatter_zone_known(const char *name) {
    const void *key = CFStringCreateWithCString(NULL, name, 0x08000100); // UTF-8
    if (!key) return false;
    const void *zone = CFTimeZoneCreateWithName(NULL, key, true);
    CFRelease(key);
    if (!zone) return false;
    CFRelease(zone);
    return true;
}

// The plugin starts watching before Dart attaches. All accesses are on the main thread.
static int32_t pending;
static void (*on_change)(int32_t);

static void JNICALL changed(JNIEnv *env, jclass class, jint changes) {
    if (on_change) on_change(changes);
    else pending |= changes;
}

bool sf_time_zone_register(void *java) {
    JNIEnv *env = java;
    jclass class = (*env)->FindClass(env, "dev/swift_host/SystemTimeZone");
    if (!class) return false;
    JNINativeMethod native = {"changed", "(I)V", (void *)changed};
    bool registered = (*env)->RegisterNatives(env, class, &native, 1) == JNI_OK;
    (*env)->DeleteLocalRef(env, class);
    return registered;
}

void sf_time_zone_changes(void (*callback)(int32_t)) {
    on_change = callback;
    if (pending && callback) {
        int32_t changes = pending;
        pending = 0;
        callback(changes);
    }
}
#elif defined(_WIN32)
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

// These are the public ICU calendar APIs of the Swift runtime already loaded
// with the app. The copy in Windows itself has different data and a separate cache.
typedef int32_t (__cdecl *map_zone_fn)(const WCHAR *, int32_t, const char *, WCHAR *, int32_t, int32_t *);
typedef const char *(__cdecl *version_fn)(int32_t *);
static map_zone_fn map_zone;
static char selected[128];
static void (*on_change)(int32_t);

// Swift ICU on Win32 uses getenv followed by CreateFileA. A successful
// _wputenv_s can still leave a different path in the narrow environment.
static bool set_rules_directory(const WCHAR *directory) {
    if (_wputenv_s(L"ICU_TIMEZONE_FILES_DIR", directory)) return false;
    const char *path = getenv("ICU_TIMEZONE_FILES_DIR");
    WCHAR actual[32768];
    return path && MultiByteToWideChar(CP_ACP, 0, path, -1, actual, _countof(actual)) &&
        wcscmp(actual, directory) == 0;
}

static void prepare_rules(HMODULE icu) {
    if (getenv("ICU_TIMEZONE_FILES_DIR")) return; // An explicit caller override.
    WCHAR file[32768];
    DWORD size = GetModuleFileNameW(NULL, file, _countof(file));
    WCHAR *end = size && size < _countof(file) ? wcsrchr(file, L'\\') : NULL;
    if (!end || end - file + _countof(L"\\swift-host-tz\\timezoneTypes.res") > _countof(file)) {
        sf_log("error: cannot locate the Windows app's time zone rules");
        return;
    }
    wcscpy(end, L"\\swift-host-tz");
    end += wcslen(end);
    // Do not point ICU at a partial installation. It falls back per resource.
    const WCHAR *files[] = {L"\\metaZones.res", L"\\timezoneTypes.res", L"\\windowsZones.res", L"\\zoneinfo64.res"};
    for (int i = 0; i < _countof(files); ++i) {
        wcscpy(end, files[i]);
        if (GetFileAttributesW(file) == INVALID_FILE_ATTRIBUTES) {
            sf_log("error: incomplete swift-host-tz beside the executable. Rebuild the Windows app with its time zone rules");
            return;
        }
    }
    wcscpy(end, L"\\pin.properties");
    FILE *manifest = _wfopen(file, L"r");
    char pin[32] = {0};
    if (manifest) {
        if (fscanf(manifest, "version=%31s", pin) != 1) pin[0] = 0;
        fclose(manifest);
    }
    *end = 0;
    if (!pin[0]) {
        sf_log("error: missing swift-host-tz beside the executable. Rebuild the Windows app with its time zone rules");
        return;
    }
    if (!set_rules_directory(file)) {
        DWORD count = GetShortPathNameW(file, file, _countof(file));
        if (!count || count >= _countof(file) || !set_rules_directory(file)) {
            _wputenv_s(L"ICU_TIMEZONE_FILES_DIR", L"");
            sf_log("error: Swift ICU cannot read the Windows path to swift-host-tz. Move the app to a folder with an ASCII path");
            return;
        }
    }
    // ICU caches the directory on its first lookup, including a Windows key lookup.
    version_fn version = (version_fn)GetProcAddress(icu, "swift_ucal_getTZDataVersion");
    int32_t error = 0;
    const char *actual = version ? version(&error) : NULL;
    if (error > 0 || !actual || strcmp(actual, pin)) {
        char line[196];
        snprintf(line, sizeof line, "error: Swift loaded time zone rules %s, expected %s from swift-host-tz",
                 actual && actual[0] ? actual : "(unknown)", pin);
        sf_log(line);
    }
}

// The home territory distinguishes e.g. US Eastern time from Canadian Eastern
// time. ICU falls back to the world entry when the territory has no mapping.
static bool mapped(const WCHAR *key, char *name, int capacity) {
    WCHAR country[3], id[128];
    char region[3] = "";
    GEOID geo = GetUserGeoID(GEOCLASS_NATION);
    if (geo != GEOID_NOT_AVAILABLE && GetGeoInfoW(geo, GEO_ISO2, country, 3, 0) == 3) {
        region[0] = (char)country[0];
        region[1] = (char)country[1];
    }
    int32_t error = 0;
    int32_t count = map_zone ? map_zone(key, -1, region[0] ? region : NULL, id, _countof(id), &error) : 0;
    return error <= 0 && count > 0 && count < _countof(id) &&
        WideCharToMultiByte(CP_UTF8, 0, id, -1, name, capacity, NULL, NULL) > 0;
}

bool sf_refresh_time_zone(void) {
    // A TZFILE or TZ supplied by the caller takes priority, even after a change.
    const char *current = getenv("TZFILE");
    if ((current && strcmp(current, selected)) || getenv("TZ")) return false;
    DYNAMIC_TIME_ZONE_INFORMATION zone = {0};
    DWORD state = GetDynamicTimeZoneInformation(&zone);
    char next[sizeof selected];
    if (state == TIME_ZONE_ID_INVALID || zone.DynamicDaylightTimeDisabled ||
        !zone.TimeZoneKeyName[0] || !mapped(zone.TimeZoneKeyName, next, sizeof next)) {
        // A custom key, or a PC that ignores daylight time, does not specify
        // an IANA history. Preserve its current wall time instead of guessing.
        LONG minutes = state == TIME_ZONE_ID_INVALID ? 0 :
            -(zone.Bias + (state == TIME_ZONE_ID_DAYLIGHT ? zone.DaylightBias : zone.StandardBias));
        snprintf(next, sizeof next, "GMT%c%02ld%02ld", minutes < 0 ? '-' : '+', labs(minutes) / 60, labs(minutes) % 60);
        static WCHAR warned[128];
        static const char *previous;
        const char *why = state == TIME_ZONE_ID_INVALID ? "cannot read" :
            zone.DynamicDaylightTimeDisabled ? "daylight adjustment disabled for" : "unknown";
        if (!previous || strcmp(previous, why) || wcscmp(warned, zone.TimeZoneKeyName)) {
            char key[512] = "", line[768];
            WideCharToMultiByte(CP_UTF8, 0, zone.TimeZoneKeyName, -1, key, sizeof key, NULL, NULL);
            snprintf(line, sizeof line, "warning: %s Windows time zone '%s'. Using fixed %s without seasonal or historical changes",
                     why, key, next);
            sf_log(line);
            wcscpy(warned, zone.TimeZoneKeyName);
            previous = why;
        }
    }
    if (current && !strcmp(current, next)) return false;
    if (_putenv_s("TZFILE", next)) {
        sf_log("error: could not set the Windows time zone for Swift");
        return false;
    }
    strcpy(selected, next);
    return true;
}

void sf_prepare_time_zone(void) {
    HMODULE icu = GetModuleHandleW(L"_FoundationICU.dll");
    if (icu) {
        prepare_rules(icu);
        map_zone = (map_zone_fn)GetProcAddress(icu, "swift_ucal_getTimeZoneIDForWindowsID");
    }
    if (!map_zone) sf_log("error: Swift's ICU runtime has no Windows time zone mapping API");
    sf_refresh_time_zone();
}

static LRESULT CALLBACK clock_message(HWND window, UINT message, WPARAM w, LPARAM l) {
    if (on_change && (message == WM_TIMECHANGE || message == WM_SETTINGCHANGE)) {
        on_change(SF_TIME_ZONE_CHANGED);
    }
    return DefWindowProcW(window, message, w, l);
}

void sf_time_zone_changes(void (*callback)(int32_t)) {
    // Broadcasts do not reach HWND_MESSAGE. One invisible top-level window
    // follows the clock for the life of the process, across Flutter restarts.
    static HWND window;
    on_change = callback;
    if (window || !callback) return;
    WNDCLASSW wc = {0};
    wc.hInstance = GetModuleHandleW(NULL);
    wc.lpfnWndProc = clock_message;
    wc.lpszClassName = L"SwiftHostTimeZone";
    if (RegisterClassW(&wc)) {
        window = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, wc.lpszClassName, NULL,
                                WS_POPUP, 0, 0, 0, 0, NULL, NULL, wc.hInstance, NULL);
    }
    if (!window) sf_log("error: cannot watch Windows time zone changes until the app resumes");
}
#else
void sf_time_zone_changes(void (*callback)(int32_t)) {}
#endif
