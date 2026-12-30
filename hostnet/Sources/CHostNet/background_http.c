#include "background_http.h"

#if defined(__ANDROID__)
#include <jni.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdlib.h>

bool sf_session_socket_register(JNIEnv *env);

static _Atomic(JavaVM *) vm;
static jclass transfers;
static jmethodID exchange;

JNIEXPORT jboolean JNICALL Java_dev_swift_1host_BackgroundTransfers_register(JNIEnv *env, jclass type) {
    if (atomic_load(&vm)) return JNI_TRUE;
    if (!sf_session_socket_register(env)) goto fail;
    JavaVM *java = NULL;
    if ((*env)->GetJavaVM(env, &java) != JNI_OK) goto fail;
    jmethodID method = (*env)->GetStaticMethodID(env, type, "exchange", "([B)[B");
    if (!method) goto fail;
    jclass global = (*env)->NewGlobalRef(env, type);
    if (!global) goto fail;
    transfers = global;
    exchange = method;
    atomic_store(&vm, java);
    return JNI_TRUE;
fail:
    if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
    return JNI_FALSE;
}

uint8_t *sf_background_http_exchange(const uint8_t *request, size_t length, size_t *response_length) {
    JavaVM *java = atomic_load(&vm);
    if (!java || !request || length == 0 || length > 1024 * 1024 || !response_length) return NULL;
    JNIEnv *env = NULL;
    bool attach = (*java)->GetEnv(java, (void **)&env, JNI_VERSION_1_6) != JNI_OK;
    if (attach && (*java)->AttachCurrentThread(java, &env, NULL) != JNI_OK) return NULL;
    uint8_t *result = NULL;
    jbyteArray input = (*env)->NewByteArray(env, (jsize)length);
    jbyteArray output = NULL;
    if (input) {
        (*env)->SetByteArrayRegion(env, input, 0, (jsize)length, (const jbyte *)request);
        if (!(*env)->ExceptionCheck(env)) {
            output = (*env)->CallStaticObjectMethod(env, transfers, exchange, input);
        }
    }
    if (output && !(*env)->ExceptionCheck(env)) {
        jsize size = (*env)->GetArrayLength(env, output);
        if (size > 0 && size <= 16 * 1024 * 1024) {
            result = malloc((size_t)size);
            if (result) {
                (*env)->GetByteArrayRegion(env, output, 0, size, (jbyte *)result);
                *response_length = (size_t)size;
            }
        }
    }
    if ((*env)->ExceptionCheck(env)) {
        // Java logs its own error types without request or response data.
        (*env)->ExceptionClear(env);
        free(result);
        result = NULL;
    }
    if (output) (*env)->DeleteLocalRef(env, output);
    if (input) (*env)->DeleteLocalRef(env, input);
    if (attach) (*java)->DetachCurrentThread(java);
    return result;
}
#else
uint8_t *sf_background_http_exchange(const uint8_t *request, size_t length, size_t *response_length) {
    return NULL;
}
#endif
