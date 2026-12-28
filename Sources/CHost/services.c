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
static jmethodID open_method, file_method, read_method, write_method, backup_method, screen_method;
static uint8_t *text_bytes;

bool sf_services_register(void *java) {
    JNIEnv *env = java;
    // The class loader of the plugin, because Java has called this.
    jclass class = (*env)->FindClass(env, "dev/swift_host/SystemServices");
    if (!class) return false;
    open_method = (*env)->GetStaticMethodID(env, class, "open", "([B)Z");
    file_method = open_method ? (*env)->GetStaticMethodID(env, class, "openFile", "([B)Z") : NULL;
    read_method = file_method ? (*env)->GetStaticMethodID(env, class, "readText", "()[B") : NULL;
    write_method = read_method ? (*env)->GetStaticMethodID(env, class, "writeText", "([B)Z") : NULL;
    if (!write_method) return false;
    backup_method = (*env)->GetStaticMethodID(env, class, "backup", "([BI)I");
    // An older plugin has no backup agent. Keep its unrelated services working.
    if (!backup_method && (*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
    screen_method = (*env)->GetStaticMethodID(env, class, "screenChanged", "()Z");
    if (!screen_method && (*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
    if (!services) services = (*env)->NewGlobalRef(env, class);
    (*env)->DeleteLocalRef(env, class);
    return services && (*env)->GetJavaVM(env, &vm) == JNI_OK;
}

static JNIEnv *environment(void) {
    JNIEnv *env = NULL;
    return vm && (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) == JNI_OK ? env : NULL;
}

// Foundation can be called from threads the VM has never seen.
int32_t sf_backup_mark(const uint8_t *path, int32_t length, int32_t operation) {
    if (!vm || !backup_method || !path || length <= 0) return -1;
    JNIEnv *env = environment();
    bool attach = !env;
    if (attach && (*vm)->AttachCurrentThread(vm, &env, NULL) != JNI_OK) return -1;
    int32_t result = -1;
    jbyteArray bytes = (*env)->NewByteArray(env, length);
    if (bytes) {
        (*env)->SetByteArrayRegion(env, bytes, 0, length, (const jbyte *)path);
        if (!(*env)->ExceptionCheck(env))
            result = (*env)->CallStaticIntMethod(env, services, backup_method, bytes, (jint)operation);
        (*env)->DeleteLocalRef(env, bytes);
    }
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
        result = -1;
    }
    if (attach) (*vm)->DetachCurrentThread(vm);
    return result;
}

static bool failed(JNIEnv *env) {
    if (!(*env)->ExceptionCheck(env)) return false;
    (*env)->ExceptionDescribe(env);
    (*env)->ExceptionClear(env);
    return true;
}

bool sf_screen_changed(void) {
    JNIEnv *env = environment();
    if (!env || !screen_method) return false;
    jboolean queued = (*env)->CallStaticBooleanMethod(env, services, screen_method);
    return !failed(env) && queued;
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
int32_t sf_open_file(const uint8_t *path, int32_t length) { return call(file_method, path, length); }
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
#include <shlwapi.h>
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

static bool execute(const WCHAR *file, const WCHAR *verb) {
    // Windows may hand it to an extension of the shell that needs COM.
    HRESULT com = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
    // To the end in this call, because the thread ends after it.
    SHELLEXECUTEINFOW info = { .cbSize = sizeof info, .fMask = SEE_MASK_NOASYNC | SEE_MASK_FLAG_NO_UI, .lpVerb = verb, .lpFile = file, .nShow = SW_SHOWNORMAL };
    bool done = ShellExecuteExW(&info);
    if (SUCCEEDED(com)) CoUninitialize();
    return done;
}

int32_t sf_open_link(const uint8_t *url, int32_t length) {
    HGLOBAL memory = wide(url, length);
    const WCHAR *link = memory ? GlobalLock(memory) : NULL;
    if (!link) return SF_SERVICE_FAILED;
    bool done = has_app(link) && execute(link, L"open");
    GlobalUnlock(memory);
    GlobalFree(memory);
    return done ? SF_SERVICE_DONE : SF_SERVICE_FAILED;
}

/// Whether opening it runs it: a program by its content, or a kind that Windows counts as dangerous. Its list has no kinds that came with a
/// program, such as .py and .jar. Their command passes on arguments for the file ("%*"), which makes no sense for a document.
static bool is_program(const WCHAR *file) {
    const WCHAR *ending = PathFindExtensionW(file);
    WCHAR command[2048];
    DWORD count = ARRAYSIZE(command), kind;
    if (GetBinaryTypeW(file, &kind) || AssocIsDangerous(ending)) return true;
    // An app of the store has no command to look at, and Python also comes from there.
    static const WCHAR *const python[] = { L".py", L".pyw", L".pyc", L".pyz", L".pyzw" };
    for (size_t i = 0; i < ARRAYSIZE(python); i++) if (!_wcsicmp(ending, python[i])) return true;
    HRESULT found = AssocQueryStringW(ASSOCF_NOTRUNCATE, ASSOCSTR_COMMAND, ending, NULL, command, &count);
    // Too long for a look: not opened. None: an app of the store, or nothing.
    return found == E_POINTER || (found == S_OK && wcsstr(command, L"%*"));
}

int32_t sf_open_file(const uint8_t *path, int32_t length) {
    HGLOBAL memory = wide(path, length);
    const WCHAR *given = memory ? GlobalLock(memory) : NULL;
    if (!given) return SF_SERVICE_FAILED;
    // The name as Windows opens it: "a.exe. " is a.exe.
    DWORD size = GetFullPathNameW(given, 0, NULL, NULL);
    WCHAR *file = size ? malloc(size * sizeof(WCHAR)) : NULL;
    bool done = false;
    if (file && GetFullPathNameW(given, size, file, NULL) < size) {
        DWORD kind = GetFileAttributesW(file);
        bool is_file = kind != INVALID_FILE_ATTRIBUTES && !(kind & FILE_ATTRIBUTE_DIRECTORY);
        // Behind a colon after the drive is another stream of the file, with an ending of its own.
        bool is_plain = !wcschr(PathFindFileNameW(file), L':');
        // Without a verb: what a double click does.
        done = is_file && is_plain && !is_program(file) && execute(file, NULL);
    }
    free(file);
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
int32_t sf_open_file(const uint8_t *path, int32_t length) { return SF_SERVICE_MISSING; }
int32_t sf_write_clipboard(const uint8_t *text, int32_t length) { return SF_SERVICE_MISSING; }
int32_t sf_read_clipboard(const uint8_t **text, int32_t *length) { return SF_SERVICE_MISSING; }
#endif
