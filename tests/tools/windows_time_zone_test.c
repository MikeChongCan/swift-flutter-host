// Exercise Swift's own ICU and the real startup path. Only the Windows input is
// injected. No registry write, clock adjustment or broadcast to other programs.
#define _CRT_SECURE_NO_WARNINGS
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "host.h"

static const wchar_t *key = L"Alberta Standard Time";
static const wchar_t *territory = L"CA";
static LONG bias = 360;
static BOOL disabled;
static unsigned logs;
static char last_log[1024];

static DWORD WINAPI current_zone(DYNAMIC_TIME_ZONE_INFORMATION *zone) {
    memset(zone, 0, sizeof *zone);
    wcscpy(zone->TimeZoneKeyName, key);
    wcscpy(zone->StandardName, L"A localized name");
    zone->Bias = bias;
    zone->DaylightBias = -60;
    zone->DynamicDaylightTimeDisabled = (BOOLEAN)disabled;
    return TIME_ZONE_ID_STANDARD;
}

static GEOID WINAPI nation(GEOCLASS type) { return 1; }
static int WINAPI test_region(GEOID id, GEOTYPE type, LPWSTR result, int capacity, LANGID lang) {
    if (!territory || type != GEO_ISO2 || capacity < 3) return 0;
    wcscpy(result, territory);
    return 3;
}

void sf_log(const char *message) {
    ++logs;
    snprintf(last_log, sizeof last_log, "%s", message);
    fprintf(stderr, "%s\n", message);
}

#define GetDynamicTimeZoneInformation current_zone
#define GetUserGeoID nation
#define GetGeoInfoW test_region
#include "../../Sources/CHost/time_zone.c"
#include "../../Sources/CHost/pump.c"

#define CHECK(condition) do { if (!(condition)) { fprintf(stderr, "Failed line %d: %s\n", __LINE__, #condition); return 1; } } while (0)

static int chosen(const char *name) {
    const char *actual = getenv("TZFILE");
    if (actual && !strcmp(actual, name)) return 1;
    fprintf(stderr, "Expected %s, got %s\n", name, actual ? actual : "no zone");
    return 0;
}

static HWND clock_window;
static int32_t changes;
static void received(int32_t flags) { changes |= flags; }
static BOOL CALLBACK find_clock(HWND window, LPARAM param) {
    WCHAR name[128];
    if (GetClassNameW(window, name, 128) && !wcscmp(name, L"SwiftHostTimeZone")) clock_window = window;
    return TRUE;
}

extern int32_t test_default_zone(const char *name);
extern int32_t test_formatter_names(void);

int main(int argc, char **argv) {
    _putenv_s("TZ", "");
    _putenv_s("TZFILE", "");
    _putenv_s("ICU_TIMEZONE_FILES_DIR", "");
    HMODULE icu = LoadLibraryW(L"_FoundationICU.dll");
    CHECK(icu);
    CHECK(argc == 2 || argc == 3);
    if (argc == 3 && !strcmp(argv[2], "incomplete")) {
        key = L"Eastern Standard Time";
        sf_prepare();
        CHECK(!getenv("ICU_TIMEZONE_FILES_DIR"));
        CHECK(logs == 1 && strstr(last_log, "incomplete"));
        return 0;
    }
    if (argc == 3) _putenv_s(argv[2], "Asia/Tokyo");
    sf_prepare();
    typedef const char *(__cdecl *version_fn)(int32_t *);
    version_fn version = (version_fn)GetProcAddress(icu, "swift_ucal_getTZDataVersion");
    int32_t error = 0;
    CHECK(version && !strcmp(version(&error), argv[1]) && error <= 0);
    CHECK(!logs);
    if (argc == 3) {
        CHECK(!sf_refresh_time_zone());
        CHECK(getenv(argv[2]) && !strcmp(getenv(argv[2]), "Asia/Tokyo"));
        if (!strcmp(argv[2], "TZ")) CHECK(!getenv("TZFILE"));
        CHECK(test_default_zone("Asia/Tokyo"));
        return 0;
    }
    CHECK(chosen("America/Edmonton"));
    CHECK(test_default_zone("America/Edmonton"));
    sf_time_zone_changes(received);
    EnumThreadWindows(GetCurrentThreadId(), find_clock, 0);
    CHECK(clock_window && !IsWindowVisible(clock_window));
    key = L"Manitoba Standard Time";
    SendMessageW(clock_window, WM_TIMECHANGE, 0, 0);
    CHECK(changes == SF_TIME_ZONE_CHANGED);
    CHECK(sf_refresh_time_zone() && chosen("America/Winnipeg"));
    CHECK(test_default_zone("America/Winnipeg"));
    CHECK(!sf_refresh_time_zone());
    changes = 0;
    key = L"British Columbia Standard Time";
    SendMessageW(clock_window, WM_SETTINGCHANGE, 0, 0);
    CHECK(changes == SF_TIME_ZONE_CHANGED);
    CHECK(sf_refresh_time_zone() && chosen("America/Vancouver"));
    CHECK(test_default_zone("America/Vancouver"));
    key = L"Eastern Standard Time";
    CHECK(sf_refresh_time_zone() && chosen("America/Toronto"));
    territory = L"US";
    CHECK(sf_refresh_time_zone() && chosen("America/New_York"));
    territory = NULL;
    CHECK(!sf_refresh_time_zone() && chosen("America/New_York"));
    CHECK(!logs);
    key = L"Private test zone";
    bias = -345;
    CHECK(sf_refresh_time_zone() && chosen("GMT+0545"));
    CHECK(test_default_zone("GMT+0545"));
    CHECK(!sf_refresh_time_zone());
    CHECK(logs == 1 && strstr(last_log, "Private test zone") && strstr(last_log, "GMT+0545"));
    key = L"Eastern Standard Time";
    disabled = TRUE;
    bias = 300;
    CHECK(sf_refresh_time_zone() && chosen("GMT-0500"));
    CHECK(test_default_zone("GMT-0500"));
    CHECK(!sf_refresh_time_zone());
    CHECK(logs == 2 && strstr(last_log, "disabled") && strstr(last_log, "GMT-0500"));
    disabled = FALSE;
    CHECK(sf_refresh_time_zone() && chosen("America/New_York"));
    const char *fixed[] = {"GMT+1445", "GMT+1500", "GMT-1630", "GMT+1800"};
    for (unsigned i = 0; i < _countof(fixed); ++i) {
        _putenv_s("TZFILE", fixed[i]);
        CHECK(!sf_refresh_time_zone() && chosen(fixed[i]));
        CHECK(test_default_zone(fixed[i]));
    }
    _putenv_s("TZFILE", "Asia/Tokyo");
    CHECK(!sf_refresh_time_zone() && chosen("Asia/Tokyo"));
    CHECK(test_default_zone("Asia/Tokyo"));
    CHECK(logs == 2);
    CHECK(test_formatter_names());
    puts("Windows timezone checks passed");
    return 0;
}
