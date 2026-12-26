#include "host.h"

#if defined(__ANDROID__)
#include <jni.h>

// The plugin starts watching before Dart attaches. Only the latest zone matters.
static bool pending;
static void (*on_change)(void);

static void JNICALL changed(JNIEnv *env, jclass class) {
    if (on_change) on_change();
    else pending = true;
}

bool sf_time_zone_register(void *java) {
    JNIEnv *env = java;
    jclass class = (*env)->FindClass(env, "dev/swift_host/SystemTimeZone");
    if (!class) return false;
    JNINativeMethod native = {"changed", "()V", (void *)changed};
    bool registered = (*env)->RegisterNatives(env, class, &native, 1) == JNI_OK;
    (*env)->DeleteLocalRef(env, class);
    return registered;
}

void sf_time_zone_changes(void (*callback)(void)) {
    on_change = callback;
    if (pending && callback) {
        pending = false;
        callback();
    }
}
#else
void sf_time_zone_changes(void (*callback)(void)) {}
#endif
