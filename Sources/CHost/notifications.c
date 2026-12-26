#include "host.h"

// Local notifications (host.h).

#if defined(__ANDROID__)
#include <jni.h>

// The plugin's class dev.swift_host.Notifications.
static JavaVM *vm;
static jclass notifications;
static jmethodID call_method;
/// Set before the first operation. Java sends nothing before that.
static void (*on_event)(int32_t event);

static void JNICALL event(JNIEnv *env, jclass class, jint number) {
    if (on_event) on_event(number);
}

bool sf_notifications_register(void *java) {
    JNIEnv *env = java;
    jclass class = (*env)->FindClass(env, "dev/swift_host/Notifications");
    if (!class) return false;
    call_method = (*env)->GetStaticMethodID(env, class, "call", "(I[B)[B");
    if (!call_method) return false;
    JNINativeMethod native = {"event", "(I)V", (void *)event};
    if ((*env)->RegisterNatives(env, class, &native, 1) != JNI_OK) return false;
    if (!notifications) notifications = (*env)->NewGlobalRef(env, class);
    (*env)->DeleteLocalRef(env, class);
    return notifications && (*env)->GetJavaVM(env, &vm) == JNI_OK;
}

void sf_notify_events(void (*event)(int32_t event)) { on_event = event; }

static bool failed(JNIEnv *env) {
    if (!(*env)->ExceptionCheck(env)) return false;
    (*env)->ExceptionDescribe(env);
    (*env)->ExceptionClear(env);
    return true;
}

static int32_t call(JNIEnv *env, int32_t operation, const uint8_t *text, int32_t length, sf_text_fn answer, void *context) {
    jbyteArray bytes = NULL;
    if (text) {
        bytes = (*env)->NewByteArray(env, length);
        if (!bytes) return failed(env), SF_SERVICE_FAILED;
        (*env)->SetByteArrayRegion(env, bytes, 0, length, (const jbyte *)text);
    }
    jbyteArray result = (*env)->CallStaticObjectMethod(env, notifications, call_method, operation, bytes);
    if (bytes) (*env)->DeleteLocalRef(env, bytes);
    if (failed(env) || !result) return SF_SERVICE_FAILED;
    jbyte *units = answer ? (*env)->GetByteArrayElements(env, result, NULL) : NULL;
    if (units) {
        answer(context, (const uint8_t *)units, (*env)->GetArrayLength(env, result));
        (*env)->ReleaseByteArrayElements(env, result, units, JNI_ABORT);
    }
    (*env)->DeleteLocalRef(env, result);
    return answer && !units ? SF_SERVICE_FAILED : SF_SERVICE_DONE;
}

int32_t sf_notify(int32_t operation, const uint8_t *text, int32_t length, sf_text_fn answer, void *context) {
    JNIEnv *env = NULL;
    if (!vm) return SF_SERVICE_MISSING;
    // A thread of Swift is new to Java.
    bool is_known = (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) == JNI_OK;
    if (!is_known && (*vm)->AttachCurrentThread(vm, &env, NULL) != JNI_OK) return SF_SERVICE_FAILED;
    int32_t done = call(env, operation, text, length, answer, context);
    if (!is_known) (*vm)->DetachCurrentThread(vm);
    return done;
}

#else
int32_t sf_notify(int32_t operation, const uint8_t *text, int32_t length, sf_text_fn answer, void *context) { return SF_SERVICE_MISSING; }
void sf_notify_events(void (*event)(int32_t event)) {}
#endif
