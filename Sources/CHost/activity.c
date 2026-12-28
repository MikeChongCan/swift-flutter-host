#include "host.h"

#ifdef __ANDROID__
#include <jni.h>
static JavaVM *vm;
static jclass activity;
static jmethodID start;
static sf_activity_fn answer;

static void JNICALL result(JNIEnv *env, jclass type, jint id, jbyteArray data) {
    jbyte *bytes = data ? (*env)->GetByteArrayElements(env, data, NULL) : NULL;
    answer(id, (const uint8_t *)bytes, bytes ? (*env)->GetArrayLength(env, data) : 0);
    if (bytes) (*env)->ReleaseByteArrayElements(env, data, bytes, JNI_ABORT);
}

bool sf_activity_register(void *java) {
    JNIEnv *env = java;
    jclass type = (*env)->FindClass(env, "dev/swift_host/Activities");
    if (!type) return false;
    start = (*env)->GetStaticMethodID(env, type, "start", "(I[B)Z");
    JNINativeMethod native = {"result", "(I[B)V", (void *)result};
    if (!start || (*env)->RegisterNatives(env, type, &native, 1) != JNI_OK) return false;
    if (!activity) activity = (*env)->NewGlobalRef(env, type);
    (*env)->DeleteLocalRef(env, type);
    return activity && (*env)->GetJavaVM(env, &vm) == JNI_OK;
}

bool sf_activity(int32_t id, const uint8_t *data, int32_t size, sf_activity_fn done) {
    JNIEnv *env = NULL;
    if (!vm || (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return false;
    if (!answer) answer = done;
    jbyteArray bytes = (*env)->NewByteArray(env, size);
    if (bytes) (*env)->SetByteArrayRegion(env, bytes, 0, size, (const jbyte *)data);
    bool ok = bytes && !(*env)->ExceptionCheck(env) && (*env)->CallStaticBooleanMethod(env, activity, start, id, bytes);
    if (bytes) (*env)->DeleteLocalRef(env, bytes);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
        return false;
    }
    return ok;
}
#else
bool sf_activity(int32_t id, const uint8_t *data, int32_t size, sf_activity_fn done) { return false; }
#endif
