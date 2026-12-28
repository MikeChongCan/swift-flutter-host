#include "host.h"

#if defined(__ANDROID__)
#include <jni.h>

// The plugin starts watching before Dart attaches. All accesses are on the main thread.
static int32_t pending;
static void (*on_change)(int32_t);

static void JNICALL changed(JNIEnv *env, jclass class, jint changes) {
    if (on_change) on_change(changes);
    else pending |= changes;
}

bool sf_time_zone_register(void *java) {
    JNIEnv *env = java;
    jclass class = (*env)->FindClass(env, "dev/swift_host/SystemTimeZone");
    if (!class) return false;
    JNINativeMethod native = {"changed", "(I)V", (void *)changed};
    bool registered = (*env)->RegisterNatives(env, class, &native, 1) == JNI_OK;
    (*env)->DeleteLocalRef(env, class);
    return registered;
}

void sf_time_zone_changes(void (*callback)(int32_t)) {
    on_change = callback;
    if (pending && callback) {
        int32_t changes = pending;
        pending = 0;
        callback(changes);
    }
}
#else
void sf_time_zone_changes(void (*callback)(int32_t)) {}
#endif
