#include "host.h"
#include <stdlib.h>
#include <string.h>

// Services of the system that must answer at once, so they cannot go through Dart (host.h).

#if defined(__ANDROID__)
#include <android/api-level.h>
#include <jni.h>

// The plugin's class dev.swift_host.SystemServices. Everything here runs on the main thread.
static JavaVM *vm;
static jclass services;
static jmethodID open_method, read_method, write_method;
static uint8_t *text_bytes;

bool sf_services_register(void *java) {
    JNIEnv *env = java;
    // The class loader of the plugin, because Java has called this.
    jclass class = (*env)->FindClass(env, "dev/swift_host/SystemServices");
    if (!class) return false;
    open_method = (*env)->GetStaticMethodID(env, class, "open", "([B)Z");
    read_method = open_method ? (*env)->GetStaticMethodID(env, class, "readText", "()[B") : NULL;
    write_method = read_method ? (*env)->GetStaticMethodID(env, class, "writeText", "([B)Z") : NULL;
    if (!write_method) return false;
    if (!services) services = (*env)->NewGlobalRef(env, class);
    (*env)->DeleteLocalRef(env, class);
    return services && (*env)->GetJavaVM(env, &vm) == JNI_OK;
}

static JNIEnv *environment(void) {
    JNIEnv *env = NULL;
    return vm && (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) == JNI_OK ? env : NULL;
}

static bool failed(JNIEnv *env) {
    if (!(*env)->ExceptionCheck(env)) return false;
    (*env)->ExceptionDescribe(env);
    (*env)->ExceptionClear(env);
    return true;
}

/// Calls a method that takes UTF-8 bytes or null. (JNI's own strings are not UTF-8.)
static int32_t call(jmethodID method, const uint8_t *text, int32_t length) {
    JNIEnv *env = environment();
    if (!env) return SF_SERVICE_MISSING;
    jbyteArray bytes = NULL;
    if (text) {
        bytes = (*env)->NewByteArray(env, length);
        if (!bytes) return failed(env), SF_SERVICE_FAILED;
        (*env)->SetByteArrayRegion(env, bytes, 0, length, (const jbyte *)text);
    }
    jboolean done = (*env)->CallStaticBooleanMethod(env, services, method, bytes);
    if (bytes) (*env)->DeleteLocalRef(env, bytes);
    return !failed(env) && done ? SF_SERVICE_DONE : SF_SERVICE_FAILED;
}

bool sf_has_notification_haptics(void) { return android_get_device_api_level() >= 30; }

int32_t sf_open_link(const uint8_t *url, int32_t length) { return call(open_method, url, length); }
int32_t sf_write_clipboard(const uint8_t *text, int32_t length) { return call(write_method, text, length); }

int32_t sf_read_clipboard(const uint8_t **text, int32_t *length) {
    JNIEnv *env = environment();
    if (!env) return SF_SERVICE_MISSING;
    jbyteArray bytes = (*env)->CallStaticObjectMethod(env, services, read_method);
    if (failed(env) || !bytes) return SF_SERVICE_FAILED;
    jsize count = (*env)->GetArrayLength(env, bytes);
    free(text_bytes);
    text_bytes = malloc(count ? count : 1);
    if (!text_bytes) abort();
    (*env)->GetByteArrayRegion(env, bytes, 0, count, (jbyte *)text_bytes);
    (*env)->DeleteLocalRef(env, bytes);
    *text = text_bytes;
    *length = count;
    return SF_SERVICE_DONE;
}

#else
bool sf_has_notification_haptics(void) { return true; }
#endif

#if defined(_WIN32)
#include <windows.h>
#include <objbase.h>
#include <shellapi.h>
#include <wchar.h>

static uint8_t *text_bytes;

/// UTF-16 with a zero at the end, in memory of GlobalAlloc: the clipboard takes no other. NULL: out of memory.
static HGLOBAL wide(const uint8_t *text, int32_t length) {
    int count = length > 0 ? MultiByteToWideChar(CP_UTF8, 0, (const char *)text, length, NULL, 0) : 0;
    HGLOBAL memory = GlobalAlloc(GMEM_MOVEABLE, ((SIZE_T)count + 1) * sizeof(WCHAR));
    WCHAR *units = memory ? GlobalLock(memory) : NULL;
    if (!units) return NULL;
    if (count > 0) MultiByteToWideChar(CP_UTF8, 0, (const char *)text, length, units, count);
    units[count] = 0;
    GlobalUnlock(memory);
    return memory;
}

/// Windows asks the user to look for an app if there is none, and calls that a success. So look first, where apps register their schemes.
static bool has_app(const WCHAR *url) {
    WCHAR scheme[256];
    size_t count = wcscspn(url, L":");
    if (count == 0 || count >= 256) return false;
    wmemcpy(scheme, url, count);
    scheme[count] = 0;
    return RegGetValueW(HKEY_CLASSES_ROOT, scheme, L"URL Protocol", RRF_RT_ANY, NULL, NULL, NULL) == ERROR_SUCCESS;
}

int32_t sf_open_link(const uint8_t *url, int32_t length) {
    HGLOBAL memory = wide(url, length);
    const WCHAR *link = memory ? GlobalLock(memory) : NULL;
    if (!link) return SF_SERVICE_FAILED;
    bool done = false;
    if (has_app(link)) {
        // Windows may hand the link to an extension of the shell that needs COM.
        HRESULT com = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
        // To the end in this call, because the thread ends after it.
        SHELLEXECUTEINFOW info = { .cbSize = sizeof info, .fMask = SEE_MASK_NOASYNC | SEE_MASK_FLAG_NO_UI, .lpVerb = L"open", .lpFile = link, .nShow = SW_SHOWNORMAL };
        done = ShellExecuteExW(&info);
        if (SUCCEEDED(com)) CoUninitialize();
    }
    GlobalUnlock(memory);
    GlobalFree(memory);
    return done ? SF_SERVICE_DONE : SF_SERVICE_FAILED;
}

/// Another program may have it open for a moment.
static bool open_clipboard(void) {
    // Windows keeps what is written only if a window owns it. Not Flutter's: that one would hear of it inside a call from Dart.
    static HWND window;
    if (!window) window = CreateWindowExW(0, L"STATIC", NULL, 0, 0, 0, 0, 0, HWND_MESSAGE, NULL, NULL, NULL);
    for (int attempt = 0; attempt < 5; attempt++) {
        if (OpenClipboard(window)) return true;
        Sleep(5);
    }
    return false;
}

int32_t sf_write_clipboard(const uint8_t *text, int32_t length) {
    HGLOBAL memory = text ? wide(text, length) : NULL;
    if (text && !memory) return SF_SERVICE_FAILED;
    bool done = false;
    if (open_clipboard()) {
        done = EmptyClipboard() && (!memory || SetClipboardData(CF_UNICODETEXT, memory));
        CloseClipboard();
    }
    // The clipboard owns the memory that it has taken.
    if (!done && memory) GlobalFree(memory);
    return done ? SF_SERVICE_DONE : SF_SERVICE_FAILED;
}

int32_t sf_read_clipboard(const uint8_t **text, int32_t *length) {
    if (!IsClipboardFormatAvailable(CF_UNICODETEXT) || !open_clipboard()) return SF_SERVICE_FAILED;
    HGLOBAL memory = GetClipboardData(CF_UNICODETEXT);
    const WCHAR *units = memory ? GlobalLock(memory) : NULL;
    if (units) {
        // Other programs write this: the zero at the end may be missing.
        int count = (int)wcsnlen(units, GlobalSize(memory) / sizeof(WCHAR));
        int size = count ? WideCharToMultiByte(CP_UTF8, 0, units, count, NULL, 0, NULL, NULL) : 0;
        free(text_bytes);
        text_bytes = malloc(size ? size : 1);
        if (!text_bytes) abort();
        if (size) WideCharToMultiByte(CP_UTF8, 0, units, count, (char *)text_bytes, size, NULL, NULL);
        GlobalUnlock(memory);
        *text = text_bytes;
        *length = size;
    }
    CloseClipboard();
    return units ? SF_SERVICE_DONE : SF_SERVICE_FAILED;
}

#elif !defined(__ANDROID__)
int32_t sf_open_link(const uint8_t *url, int32_t length) { return SF_SERVICE_MISSING; }
int32_t sf_write_clipboard(const uint8_t *text, int32_t length) { return SF_SERVICE_MISSING; }
int32_t sf_read_clipboard(const uint8_t **text, int32_t *length) { return SF_SERVICE_MISSING; }
#endif
