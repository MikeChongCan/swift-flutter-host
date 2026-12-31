#include "host.h"

#ifdef __ANDROID__
#include <jni.h>
#include <CSecurityAndroid.h>
#include <CAndroidMedia.h>
#include <stdlib.h>
#include <string.h>

// The plugin's class dev.swift_host.TextChannel registers itself from the main thread. Everything here runs there.
static JavaVM *vm;
static jclass channel_class, scene_class;
static jmethodID restore_method, save_method, ready_method;
static jmethodID send_method, flush_method, session_method;
static uint8_t *reply_bytes;
static jsize reply_capacity;

extern void sf_prepare_home(void);
// Apps without the Network product do not link its Android callbacks.
extern bool cns_register(void *env) __attribute__((weak));

JNIEXPORT void JNICALL Java_dev_swift_1host_TextChannel_register(JNIEnv *env, jclass class) {
    sf_startup_mark("swift_initialize_begin");
    sf_prepare_home();
    sf_startup_mark("swift_initialize_end");
    jmethodID method = (*env)->GetStaticMethodID(env, class, "send", "(JLjava/nio/ByteBuffer;Z)[B");
    jmethodID flush = method ? (*env)->GetStaticMethodID(env, class, "flush", "()V") : NULL;
    jmethodID session = flush ? (*env)->GetStaticMethodID(env, class, "session", "(J)V") : NULL;
    // Java has the exception: the plugin's class and this library do not fit.
    if (!session || (cns_register && !cns_register(env)) || !sf_android_media_register(env) || !sf_keychain_register(env) || !sf_services_register(env) || !sf_media_register(env) || !sf_activity_register(env) || !sf_notifications_register(env) || !sf_time_zone_register(env)) return;
    jclass scene = (*env)->FindClass(env, "dev/swift_host/SceneState");
    if (!scene) return;
    if (!scene_class) scene_class = (*env)->NewGlobalRef(env, scene);
    (*env)->DeleteLocalRef(env, scene);
    if (!scene_class) return;
    restore_method = (*env)->GetStaticMethodID(env, scene_class, "restore", "(I)[B");
    if (!restore_method) return;
    save_method = (*env)->GetStaticMethodID(env, scene_class, "update", "([B)V");
    if (!save_method) return;
    ready_method = (*env)->GetStaticMethodID(env, scene_class, "ready", "()V");
    if (!ready_method) return;
    if (!channel_class) channel_class = (*env)->NewGlobalRef(env, class);
    send_method = method;
    flush_method = flush;
    session_method = session;
    if (channel_class) (*env)->GetJavaVM(env, &vm);
}

bool sf_select_engine(int64_t engine) {
    JNIEnv *env = NULL;
    if (!vm || (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return false;
    (*env)->CallStaticVoidMethod(env, channel_class, session_method, (jlong)engine);
    if (!(*env)->ExceptionCheck(env)) return true;
    (*env)->ExceptionDescribe(env);
    (*env)->ExceptionClear(env);
    return false;
}

int32_t sf_restore_scene(int32_t scene, uint8_t *bytes, int32_t capacity, bool *restored) {
    JNIEnv *env = NULL;
    if (!vm || (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return -1;
    jbyteArray state = (*env)->CallStaticObjectMethod(env, scene_class, restore_method, (jint)scene);
    if ((*env)->ExceptionCheck(env)) { (*env)->ExceptionClear(env); return -1; }
    *restored = state != NULL;
    if (!state) return 0;
    jsize length = (*env)->GetArrayLength(env, state);
    if (length > 0 && length <= capacity) (*env)->GetByteArrayRegion(env, state, 0, length, (jbyte *)bytes);
    (*env)->DeleteLocalRef(env, state);
    if ((*env)->ExceptionCheck(env)) { (*env)->ExceptionClear(env); return -1; }
    return length <= capacity ? length : -1;
}

bool sf_scene_ready(void) {
    JNIEnv *env = NULL;
    if (!vm || (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return false;
    (*env)->CallStaticVoidMethod(env, scene_class, ready_method);
    if (!(*env)->ExceptionCheck(env)) return true;
    (*env)->ExceptionClear(env);
    return false;
}

bool sf_save_scene(const uint8_t *bytes, int32_t length) {
    JNIEnv *env = NULL;
    if (!vm || (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return false;
    jbyteArray state = (*env)->NewByteArray(env, length);
    if (!state) { (*env)->ExceptionClear(env); return false; }
    if (length > 0) (*env)->SetByteArrayRegion(env, state, 0, length, (const jbyte *)bytes);
    if (!(*env)->ExceptionCheck(env)) (*env)->CallStaticVoidMethod(env, scene_class, save_method, state);
    (*env)->DeleteLocalRef(env, state);
    if (!(*env)->ExceptionCheck(env)) return true;
    (*env)->ExceptionClear(env);
    return false;
}

JNIEXPORT void JNICALL Java_dev_swift_1host_TextChannel_engineEnded(JNIEnv *env, jclass class, jlong engine) { sf_engine_ended(engine); }

int32_t sf_text_channel_send(int64_t engine, const uint8_t *message, int32_t length, bool is_in_edit, const uint8_t **reply) {
    JNIEnv *env = NULL;
    if (!vm || (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return -1;
    jobject buffer = (*env)->NewDirectByteBuffer(env, (void *)message, length);
    jbyteArray result = buffer ? (*env)->CallStaticObjectMethod(env, channel_class, send_method, (jlong)engine, buffer, (jboolean)is_in_edit) : NULL;
    if (buffer) (*env)->DeleteLocalRef(env, buffer);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionDescribe(env);
        (*env)->ExceptionClear(env);
        return -1;
    }
    if (!result) return -1;
    jsize count = (*env)->GetArrayLength(env, result);
    if (count > reply_capacity) {
        uint8_t *bytes = realloc(reply_bytes, count);
        if (!bytes) abort();
        reply_bytes = bytes;
        reply_capacity = count;
    }
    if (count > 0) (*env)->GetByteArrayRegion(env, result, 0, count, (jbyte *)reply_bytes);
    (*env)->DeleteLocalRef(env, result);
    *reply = reply_bytes;
    return count;
}

void sf_text_channel_flush(void) {
    JNIEnv *env = NULL;
    if (!vm || (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return;
    (*env)->CallStaticVoidMethod(env, channel_class, flush_method);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionDescribe(env);
        (*env)->ExceptionClear(env);
    }
}
#else
bool sf_select_engine(int64_t engine) { return true; }
int32_t sf_text_channel_send(int64_t engine, const uint8_t *message, int32_t length, bool is_in_edit, const uint8_t **reply) { return -1; }
void sf_text_channel_flush(void) {}
#endif
