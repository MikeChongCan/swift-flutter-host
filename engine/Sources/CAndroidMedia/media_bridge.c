#include "CAndroidMedia.h"
#ifdef __ANDROID__
#include <jni.h>
#include <stdatomic.h>

static JavaVM *vm;
static jclass bridge;
static jmethodID call;
static _Atomic(sf_camera_callback) listener;

static void JNICALL event(JNIEnv *env, jclass cls, jlong id, jint kind, jbyteArray data) {
    sf_camera_callback callback = atomic_load(&listener);
    if (!callback) return;
    jbyte *bytes = data ? (*env)->GetByteArrayElements(env, data, NULL) : NULL;
    callback(id, kind, (const uint8_t *)bytes, bytes ? (*env)->GetArrayLength(env, data) : 0);
    if (bytes) (*env)->ReleaseByteArrayElements(env, data, bytes, JNI_ABORT);
}

bool sf_android_media_register(void *java) {
    JNIEnv *env = java;
    jclass cls = (*env)->FindClass(env, "dev/swift_host/MediaBridge");
    if (!cls) return false;
    call = (*env)->GetStaticMethodID(env, cls, "call", "([B[B)[B");
    JNINativeMethod native = {"event", "(JI[B)V", (void *)event};
    if (!call || (*env)->RegisterNatives(env, cls, &native, 1) != JNI_OK) return false;
    if (!bridge) bridge = (*env)->NewGlobalRef(env, cls);
    (*env)->DeleteLocalRef(env, cls);
    return bridge && (*env)->GetJavaVM(env, &vm) == JNI_OK;
}

static jbyteArray array(JNIEnv *env, const uint8_t *data, int32_t size) {
    jbyteArray result = (*env)->NewByteArray(env, size);
    if (result && size) (*env)->SetByteArrayRegion(env, result, 0, size, (const jbyte *)data);
    return result;
}

// Foundation and Vision may run on Swift worker threads. Never retain a thread's JNIEnv.
uint8_t *sf_android_media(const uint8_t *options, int32_t length, const uint8_t *data, int32_t size, int32_t *count, sf_camera_callback callback) {
    JNIEnv *env = NULL;
    if (!vm) return NULL;
    bool attached = (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) == JNI_OK;
    if (!attached && (*vm)->AttachCurrentThread(vm, &env, NULL) != JNI_OK) return NULL;
    atomic_store(&listener, callback);
    uint8_t *output = NULL;
    if ((*env)->PushLocalFrame(env, 4) == JNI_OK) {
        jbyteArray request = array(env, options, length);
        jbyteArray input = request ? array(env, data, size) : NULL;
        jbyteArray reply = input && !(*env)->ExceptionCheck(env) ? (*env)->CallStaticObjectMethod(env, bridge, call, request, input) : NULL;
        if (reply && !(*env)->ExceptionCheck(env)) {
            *count = (*env)->GetArrayLength(env, reply);
            output = malloc(*count ? *count : 1);
            if (output && *count) (*env)->GetByteArrayRegion(env, reply, 0, *count, (jbyte *)output);
        }
        (*env)->PopLocalFrame(env, NULL);
    }
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
        free(output);
        output = NULL;
    }
    if (!attached) (*vm)->DetachCurrentThread(vm);
    return output;
}
#endif
