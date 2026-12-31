#include "host.h"

// Local notifications and scheduled background work (host.h).

#if defined(__ANDROID__)
#include <jni.h>

// Notifications load with the plugin. Scheduled work is an optional bridge.
static JavaVM *vm;
static jclass notifications, background;
static jmethodID call_method, task_method;
/// Set before the first operation. Java sends nothing before that.
static void (*on_event)(int32_t event);

static void JNICALL event(JNIEnv *env, jclass class, jint number) {
    if (on_event) on_event(number);
}

// This enters the nonisolated scheduler only. Main queue handlers wait for Dart's drain.
extern bool sf_background_event(int64_t token, const uint8_t *identifier, int32_t length, bool processing);

static jboolean JNICALL task(JNIEnv *env, jclass class, jlong token, jbyteArray identifier, jboolean processing) {
    if (!identifier) return sf_background_event(token, NULL, 0, false);
    jbyte *bytes = (*env)->GetByteArrayElements(env, identifier, NULL);
    if (!bytes) return JNI_FALSE;
    bool accepted = sf_background_event(token, (const uint8_t *)bytes, (*env)->GetArrayLength(env, identifier), processing);
    (*env)->ReleaseByteArrayElements(env, identifier, bytes, JNI_ABORT);
    return accepted;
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

JNIEXPORT jboolean JNICALL Java_dev_swift_1host_BackgroundTasks_register(JNIEnv *env, jclass class) {
    task_method = (*env)->GetStaticMethodID(env, class, "call", "(I[B)[B");
    if (!task_method) return false;
    JNINativeMethod deliver = {"event", "(J[BZ)Z", (void *)task};
    if ((*env)->RegisterNatives(env, class, &deliver, 1) != JNI_OK) return false;
    if (!background) background = (*env)->NewGlobalRef(env, class);
    return background != NULL;
}

void sf_notify_events(void (*event)(int32_t event)) { on_event = event; }

static bool failed(JNIEnv *env) {
    if (!(*env)->ExceptionCheck(env)) return false;
    (*env)->ExceptionDescribe(env);
    (*env)->ExceptionClear(env);
    return true;
}

static int32_t call(JNIEnv *env, jclass target, jmethodID method, int32_t operation,
                    const uint8_t *text, int32_t length, sf_text_fn answer, void *context) {
    jbyteArray bytes = NULL;
    if (text) {
        bytes = (*env)->NewByteArray(env, length);
        if (!bytes) return failed(env), SF_SERVICE_FAILED;
        (*env)->SetByteArrayRegion(env, bytes, 0, length, (const jbyte *)text);
    }
    jbyteArray result = (*env)->CallStaticObjectMethod(env, target, method, operation, bytes);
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

static int32_t request(jclass target, jmethodID method, int32_t operation, const uint8_t *text, int32_t length,
                       sf_text_fn answer, void *context) {
    JNIEnv *env = NULL;
    if (!vm || !target || !method) return SF_SERVICE_MISSING;
    // A thread of Swift is new to Java.
    bool is_known = (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) == JNI_OK;
    if (!is_known && (*vm)->AttachCurrentThread(vm, &env, NULL) != JNI_OK) return SF_SERVICE_FAILED;
    int32_t done = call(env, target, method, operation, text, length, answer, context);
    if (!is_known) (*vm)->DetachCurrentThread(vm);
    return done;
}

int32_t sf_notify(int32_t operation, const uint8_t *text, int32_t length, sf_text_fn answer, void *context) {
    return request(notifications, call_method, operation, text, length, answer, context);
}

int32_t sf_background_task(int32_t operation, const uint8_t *text, int32_t length, sf_text_fn answer, void *context) {
    return request(background, task_method, operation, text, length, answer, context);
}

#else
int32_t sf_notify(int32_t operation, const uint8_t *text, int32_t length, sf_text_fn answer, void *context) { return SF_SERVICE_MISSING; }
int32_t sf_background_task(int32_t operation, const uint8_t *text, int32_t length, sf_text_fn answer, void *context) { return SF_SERVICE_MISSING; }
void sf_notify_events(void (*event)(int32_t event)) {}
#endif
