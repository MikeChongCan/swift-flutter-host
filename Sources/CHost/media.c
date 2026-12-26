#ifdef _WIN32
#define COBJMACROS
#endif
#include "host.h"
#include <stdlib.h>
#include <string.h>

// The system's picker for photos and videos (host.h).

#if defined(__ANDROID__)
#include <jni.h>

// The plugin's class dev.swift_host.MediaPicker.
static JavaVM *vm;
static jclass picker;
static jmethodID pick_method, copy_method;
/// Set before the first pick, on the main thread; read after it on a thread of Java's.
static sf_picked_fn on_picked;

static jbyte *bytes_of(JNIEnv *env, jbyteArray array, jsize *length) {
    *length = array ? (*env)->GetArrayLength(env, array) : 0;
    return array ? (*env)->GetByteArrayElements(env, array, NULL) : NULL;
}

static void JNICALL picked(JNIEnv *env, jclass class, jint id, jbyteArray url, jbyteArray type, jbyteArray name) {
    jsize lengths[3];
    jbyteArray arrays[3] = {url, type, name};
    jbyte *bytes[3];
    for (int i = 0; i < 3; i++) bytes[i] = bytes_of(env, arrays[i], &lengths[i]);
    on_picked(id, (const uint8_t *)bytes[0], lengths[0], (const uint8_t *)bytes[1], lengths[1], (const uint8_t *)bytes[2], lengths[2]);
    for (int i = 0; i < 3; i++) if (bytes[i]) (*env)->ReleaseByteArrayElements(env, arrays[i], bytes[i], JNI_ABORT);
}

bool sf_media_register(void *java) {
    JNIEnv *env = java;
    jclass class = (*env)->FindClass(env, "dev/swift_host/MediaPicker");
    if (!class) return false;
    pick_method = (*env)->GetStaticMethodID(env, class, "pick", "(IZZ)Z");
    copy_method = pick_method ? (*env)->GetStaticMethodID(env, class, "copy", "([B[B)Z") : NULL;
    if (!copy_method) return false;
    JNINativeMethod native = {"picked", "(I[B[B[B)V", (void *)picked};
    if ((*env)->RegisterNatives(env, class, &native, 1) != JNI_OK) return false;
    if (!picker) picker = (*env)->NewGlobalRef(env, class);
    (*env)->DeleteLocalRef(env, class);
    return picker && (*env)->GetJavaVM(env, &vm) == JNI_OK;
}

static bool failed(JNIEnv *env) {
    if (!(*env)->ExceptionCheck(env)) return false;
    (*env)->ExceptionDescribe(env);
    (*env)->ExceptionClear(env);
    return true;
}

int32_t sf_pick_media(int32_t id, bool images, bool videos, sf_picked_fn done) {
    JNIEnv *env = NULL;
    if (!vm || (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return SF_SERVICE_MISSING;
    on_picked = done;
    jboolean shown = (*env)->CallStaticBooleanMethod(env, picker, pick_method, id, images, videos);
    return !failed(env) && shown ? SF_SERVICE_DONE : SF_SERVICE_FAILED;
}

int32_t sf_copy_media(const uint8_t *url, int32_t url_length, const uint8_t *path, int32_t path_length) {
    JNIEnv *env = NULL;
    if (!vm) return SF_SERVICE_MISSING;
    // A thread of Swift is new to Java.
    bool is_known = (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) == JNI_OK;
    if (!is_known && (*vm)->AttachCurrentThread(vm, &env, NULL) != JNI_OK) return SF_SERVICE_FAILED;
    jboolean done = false;
    jbyteArray from = (*env)->NewByteArray(env, url_length), to = from ? (*env)->NewByteArray(env, path_length) : NULL;
    if (to) {
        (*env)->SetByteArrayRegion(env, from, 0, url_length, (const jbyte *)url);
        (*env)->SetByteArrayRegion(env, to, 0, path_length, (const jbyte *)path);
        done = (*env)->CallStaticBooleanMethod(env, picker, copy_method, from, to);
    }
    if (failed(env)) done = false;
    if (to) (*env)->DeleteLocalRef(env, to);
    if (from) (*env)->DeleteLocalRef(env, from);
    if (!is_known) (*vm)->DetachCurrentThread(vm);
    return done ? SF_SERVICE_DONE : SF_SERVICE_FAILED;
}

#elif defined(_WIN32)
#include <windows.h>
#include <objbase.h>
#include <process.h>
#include <shobjidl.h>

#define IMAGES L"*.jpg;*.jpeg;*.png;*.gif;*.webp;*.bmp;*.tif;*.tiff;*.heic;*.heif;*.avif"
#define VIDEOS L"*.mp4;*.mov;*.m4v;*.avi;*.mkv;*.webm;*.wmv;*.3gp"

typedef struct {
    int32_t id;
    bool images, videos;
    HWND owner;
    sf_picked_fn done;
} pick;

/// The path that the user has chosen, NULL without one. From CoTaskMemAlloc.
static WCHAR *choose(const pick *pick) {
    IFileOpenDialog *dialog = NULL;
    IShellItem *item = NULL;
    WCHAR *path = NULL;
    FILEOPENDIALOGOPTIONS options = 0;
    if (FAILED(CoCreateInstance(&CLSID_FileOpenDialog, NULL, CLSCTX_INPROC_SERVER, &IID_IFileOpenDialog, (void **)&dialog))) return NULL;
    COMDLG_FILTERSPEC filter = {L"Photos and videos", IMAGES L";" VIDEOS};
    if (!pick->videos) filter = (COMDLG_FILTERSPEC){L"Photos", IMAGES};
    if (!pick->images) filter = (COMDLG_FILTERSPEC){L"Videos", VIDEOS};
    IFileOpenDialog_SetFileTypes(dialog, 1, &filter);
    IFileOpenDialog_GetOptions(dialog, &options);
    // Else the folder that was shown last becomes the folder of the process.
    IFileOpenDialog_SetOptions(dialog, options | FOS_FORCEFILESYSTEM | FOS_FILEMUSTEXIST | FOS_NOCHANGEDIR);
    if (SUCCEEDED(IFileOpenDialog_Show(dialog, pick->owner)) && SUCCEEDED(IFileOpenDialog_GetResult(dialog, &item))) {
        if (FAILED(IShellItem_GetDisplayName(item, SIGDN_FILESYSPATH, &path))) path = NULL;
        IShellItem_Release(item);
    }
    IFileOpenDialog_Release(dialog);
    return path;
}

static BOOL CALLBACK find_window(HWND window, LPARAM found) {
    if (!IsWindowVisible(window) || GetWindow(window, GW_OWNER)) return TRUE;
    *(HWND *)found = window;
    return FALSE;
}

/// The app's window: the active one, or while another app is in front, the first one of this thread.
static HWND app_window(void) {
    HWND window = GetActiveWindow();
    if (!window) EnumThreadWindows(GetCurrentThreadId(), find_window, (LPARAM)&window);
    return window;
}

static unsigned __stdcall run(void *context) {
    pick *pick = context;
    HRESULT com = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
    WCHAR *path = SUCCEEDED(com) ? choose(pick) : NULL;
    int size = path ? WideCharToMultiByte(CP_UTF8, 0, path, -1, NULL, 0, NULL, NULL) : 0;
    char *text = size ? malloc(size) : NULL;
    if (text) WideCharToMultiByte(CP_UTF8, 0, path, -1, text, size, NULL, NULL);
    pick->done(pick->id, (const uint8_t *)text, text ? size - 1 : 0, NULL, 0, NULL, 0);
    free(text);
    CoTaskMemFree(path);
    if (SUCCEEDED(com)) CoUninitialize();
    free(pick);
    return 0;
}

int32_t sf_pick_media(int32_t id, bool images, bool videos, sf_picked_fn done) {
    pick *context = malloc(sizeof *context);
    if (!context) return SF_SERVICE_FAILED;
    // The dialog handles messages until it is closed, so it has a thread of its own; the app's window takes no input meanwhile.
    *context = (pick){id, images, videos, app_window(), done};
    uintptr_t thread = _beginthreadex(NULL, 0, run, context, 0, NULL);
    if (!thread) {
        free(context);
        return SF_SERVICE_FAILED;
    }
    CloseHandle((HANDLE)thread);
    return SF_SERVICE_DONE;
}

int32_t sf_copy_media(const uint8_t *url, int32_t url_length, const uint8_t *path, int32_t path_length) { return SF_SERVICE_MISSING; }

#else
int32_t sf_pick_media(int32_t id, bool images, bool videos, sf_picked_fn done) { return SF_SERVICE_MISSING; }
int32_t sf_copy_media(const uint8_t *url, int32_t url_length, const uint8_t *path, int32_t path_length) { return SF_SERVICE_MISSING; }
#endif
