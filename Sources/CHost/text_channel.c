#include "host.h"

#ifdef __ANDROID__
#include <jni.h>
#include <stdlib.h>
#include <string.h>

// The plugin's class dev.swift_host.TextChannel registers itself from the main thread. Everything here runs there.
static JavaVM *vm;
static jclass channel_class;
static jmethodID send_method;
static uint8_t *reply_bytes;
static jsize reply_capacity;

JNIEXPORT void JNICALL Java_dev_swift_1host_TextChannel_register(JNIEnv *env, jclass class) {
    (*env)->GetJavaVM(env, &vm);
    if (channel_class) (*env)->DeleteGlobalRef(env, channel_class);
    channel_class = (*env)->NewGlobalRef(env, class);
    send_method = (*env)->GetStaticMethodID(env, class, "send", "(Ljava/nio/ByteBuffer;)[B");
}

void sf_detach(int32_t session);

JNIEXPORT void JNICALL Java_dev_swift_1host_TextChannel_detach(JNIEnv *env, jclass class, jint session) { sf_detach(session); }

int32_t sf_text_channel_send(const uint8_t *message, int32_t length, const uint8_t **reply) {
    JNIEnv *env = NULL;
    if (!vm || (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return -1;
    jobject buffer = (*env)->NewDirectByteBuffer(env, (void *)message, length);
    jbyteArray result = (*env)->CallStaticObjectMethod(env, channel_class, send_method, buffer);
    (*env)->DeleteLocalRef(env, buffer);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionDescribe(env);
        (*env)->ExceptionClear(env);
        return -1;
    }
    if (!result) return -1;
    jsize count = (*env)->GetArrayLength(env, result);
    if (count > reply_capacity) {
        free(reply_bytes);
        reply_bytes = malloc(count);
        reply_capacity = count;
    }
    (*env)->GetByteArrayRegion(env, result, 0, count, (jbyte *)reply_bytes);
    (*env)->DeleteLocalRef(env, result);
    *reply = reply_bytes;
    return count;
}
#else
int32_t sf_text_channel_send(const uint8_t *message, int32_t length, const uint8_t **reply) { return -1; }
#endif
