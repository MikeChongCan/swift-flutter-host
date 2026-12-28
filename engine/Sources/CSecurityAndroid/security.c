#include "CSecurityAndroid.h"

#ifdef __ANDROID__
#include <errno.h>
#include <jni.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <sys/random.h>

static _Atomic(JavaVM *) vm;
static jclass keychain;
static jmethodID call_method;

bool sf_keychain_register(void *java) {
    if (atomic_load(&vm)) return true;
    JNIEnv *env = java;
    jclass class = (*env)->FindClass(env, "dev/swift_host/Keychain");
    if (!class) return false;
    call_method = (*env)->GetStaticMethodID(env, class, "call", "(II[B)[B");
    if (call_method) keychain = (*env)->NewGlobalRef(env, class);
    (*env)->DeleteLocalRef(env, class);
    JavaVM *registered;
    if (!keychain || (*env)->GetJavaVM(env, &registered) != JNI_OK) return false;
    atomic_store(&vm, registered);
    return true;
}

static bool call(JNIEnv *env, int32_t operation, int32_t flags, const uint8_t *request, size_t count,
                 uint8_t **reply, size_t *reply_count) {
    if ((*env)->PushLocalFrame(env, 4) != JNI_OK) {
        (*env)->ExceptionClear(env);
        return false;
    }
    jbyteArray input = (*env)->NewByteArray(env, (jsize)count);
    if (input && count) (*env)->SetByteArrayRegion(env, input, 0, (jsize)count, (const jbyte *)request);
    jbyteArray result = input && !(*env)->ExceptionCheck(env)
        ? (*env)->CallStaticObjectMethod(env, keychain, call_method, (jint)operation, (jint)flags, input) : NULL;
    uint8_t *output = NULL;
    if (result && !(*env)->ExceptionCheck(env)) {
        jsize length = (*env)->GetArrayLength(env, result);
        if (length) output = malloc((size_t)length);
        if (output) (*env)->GetByteArrayRegion(env, result, 0, length, (jbyte *)output);
        *reply_count = (size_t)length;
    }
    if ((*env)->ExceptionCheck(env)) {
        // Exceptions must never print item attributes or values to the log.
        (*env)->ExceptionClear(env);
        free(output);
        output = NULL;
    }
    (*env)->PopLocalFrame(env, NULL);
    *reply = output;
    return output != NULL;
}

bool sf_security_call(int32_t operation, int32_t flags, const uint8_t *request, size_t count,
                      uint8_t **reply, size_t *reply_count) {
    JavaVM *java = atomic_load(&vm);
    if (!java || count > INT32_MAX) return false;
    JNIEnv *env = NULL;
    bool attached = (*java)->GetEnv(java, (void **)&env, JNI_VERSION_1_6) == JNI_OK;
    if (!attached && (*java)->AttachCurrentThread(java, &env, NULL) != JNI_OK) return false;
    bool ok = call(env, operation, flags, request, count, reply, reply_count);
    if (!attached) (*java)->DetachCurrentThread(java);
    return ok;
}

bool sf_security_random(uint8_t *bytes, size_t count) {
    while (count) {
        ssize_t read = getrandom(bytes, count, 0);
        if (read < 0 && errno == EINTR) continue;
        if (read <= 0) return false;
        bytes += read;
        count -= (size_t)read;
    }
    return true;
}
#endif
