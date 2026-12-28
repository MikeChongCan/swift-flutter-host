#ifdef __ANDROID__
#include "CNetworkSupport.h"
#include "../CSwiftUIAndroid/jni_support.h"
#include <stdlib.h>
#include <stdatomic.h>

extern JavaVM *sui_java_vm;
static jclass networks;
static jmethodID watch, stop;
static _Atomic(cns_event) callback;

// SSLEngine calls its trust manager synchronously from the handshake step.
// Fail closed from any other thread or after the step (including renegotiation).
static _Thread_local cns_verify verifier;
static _Thread_local void *verification_context;

int cns_handshake_with_verify(cns_tls *tls, void *context, cns_verify verify) {
    verifier = verify;
    verification_context = context;
    int result = cns_tls_handshake(tls);
    verifier = NULL;
    verification_context = NULL;
    return result;
}

static jboolean verify(JNIEnv *env, jclass cls, jbyteArray bytes) {
    if (!verifier || !bytes) return JNI_FALSE;
    jsize size = (*env)->GetArrayLength(env, bytes);
    jbyte *data = (*env)->GetByteArrayElements(env, bytes, NULL);
    if (!data) return JNI_FALSE;
    bool result = verifier(verification_context, (const uint8_t *)data, size);
    (*env)->ReleaseByteArrayElements(env, bytes, data, JNI_ABORT);
    return result;
}

static void event(JNIEnv *env, jclass cls, jlong id, jint kind, jstring name, jint value) {
    cns_event send = atomic_load(&callback);
    if (!send) return;
    char *text = sui_jni_utf8(env, name);
    send(id, kind, text, value);
    free(text);
}

bool cns_register(void *java) {
    JNIEnv *env = java;
    if (networks) return true;
    if ((*env)->GetJavaVM(env, &sui_java_vm) != JNI_OK) return false;
    sui_tls_load(env);
    if ((*env)->ExceptionCheck(env)) return false;
    jclass cls = (*env)->FindClass(env, "dev/swift_host/Networks");
    if (!cls) return false;
    static const JNINativeMethod methods[] = {
        {"event", "(JILjava/lang/String;I)V", (void *)event},
        {"verify", "([B)Z", (void *)verify}
    };
    if ((*env)->RegisterNatives(env, cls, methods, 2) != JNI_OK) return false;
    watch = (*env)->GetStaticMethodID(env, cls, "watch", "(JLjava/lang/String;Ljava/lang/String;)V");
    if (watch) stop = (*env)->GetStaticMethodID(env, cls, "stop", "(J)V");
    if (stop) networks = (*env)->NewGlobalRef(env, cls);
    (*env)->DeleteLocalRef(env, cls);
    return networks != NULL;
}

bool cns_watch(int64_t id, const char *type, const char *name, cns_event send) {
    JNIEnv *env = networks ? sui_jni_env() : NULL;
    if (!env) return false;
    atomic_store(&callback, send);
    jstring service = sui_jni_string(env, type);
    jstring instance = sui_jni_string(env, name);
    if (!(*env)->ExceptionCheck(env))
        (*env)->CallStaticVoidMethod(env, networks, watch, (jlong)id, service, instance);
    if (service) (*env)->DeleteLocalRef(env, service);
    if (instance) (*env)->DeleteLocalRef(env, instance);
    if (!(*env)->ExceptionCheck(env)) return true;
    (*env)->ExceptionClear(env);
    return false;
}

void cns_stop(int64_t id) {
    JNIEnv *env = networks ? sui_jni_env() : NULL;
    if (!env) return;
    (*env)->CallStaticVoidMethod(env, networks, stop, (jlong)id);
    if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
}

static bool local_v4(const uint8_t *ip) {
    return ip[0] == 10 || (ip[0] == 172 && (ip[1] & 240) == 16) ||
           (ip[0] == 192 && ip[1] == 168) || (ip[0] == 169 && ip[1] == 254) ||
           (ip[0] >= 224 && ip[0] < 240) || ip[0] == 255;
}

bool cns_local_address(const void *bytes, size_t size) {
    const struct sockaddr *address = bytes;
    if (size < sizeof(*address)) return false;
    if (address->sa_family == AF_INET && size >= sizeof(struct sockaddr_in))
        return local_v4((const uint8_t *)&((const struct sockaddr_in *)bytes)->sin_addr);
    if (address->sa_family != AF_INET6 || size < sizeof(struct sockaddr_in6)) return false;
    const struct in6_addr *ip = &((const struct sockaddr_in6 *)bytes)->sin6_addr;
    if (IN6_IS_ADDR_V4MAPPED(ip)) return local_v4(ip->s6_addr + 12);
    return IN6_IS_ADDR_LINKLOCAL(ip) || IN6_IS_ADDR_MULTICAST(ip) || (ip->s6_addr[0] & 254) == 252;
}
#endif
