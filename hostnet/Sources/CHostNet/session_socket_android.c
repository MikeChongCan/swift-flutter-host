#include "session_socket.h"

#ifdef __ANDROID__
#include <jni.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

static _Atomic(JavaVM *) vm;
static jclass peer_class;
static jmethodID init, connect_peer, secure_peer, read_peer, write_peer, half_close, cancel, cleartext;

struct sf_session_socket { jobject peer; };

bool sf_session_socket_register(JNIEnv *env) {
    if (atomic_load(&vm)) return true;
    JavaVM *java = NULL;
    if ((*env)->GetJavaVM(env, &java) != JNI_OK) return false;
    jclass type = (*env)->FindClass(env, "dev/swift_host/SessionSocket");
    if (!type) return false;
#define METHOD(target, name, signature) \
    target = (*env)->GetMethodID(env, type, name, signature); \
    if (!target) goto fail
    METHOD(init, "<init>", "()V");
    METHOD(connect_peer, "connect", "([BII)I");
    METHOD(secure_peer, "secure", "([BII)I");
    METHOD(read_peer, "read", "([BI)I");
    METHOD(write_peer, "write", "([BI)I");
    METHOD(half_close, "halfClose", "(Z)I");
    METHOD(cancel, "cancel", "()V");
#undef METHOD
    cleartext = (*env)->GetStaticMethodID(env, type, "permitsCleartext", "([B)Z");
    if (!cleartext) goto fail;
    peer_class = (*env)->NewGlobalRef(env, type);
    if (!peer_class) goto fail;
    (*env)->DeleteLocalRef(env, type);
    atomic_store(&vm, java);
    return true;
fail:
    (*env)->DeleteLocalRef(env, type);
    return false;
}

typedef struct { JNIEnv *env; JavaVM *java; bool attached; } scope;

static scope enter(void) {
    scope s = { .java = atomic_load(&vm) };
    if (!s.java) return s;
    if ((*s.java)->GetEnv(s.java, (void **)&s.env, JNI_VERSION_1_6) != JNI_OK) {
        if ((*s.java)->AttachCurrentThread(s.java, &s.env, NULL) != JNI_OK) s.env = NULL;
        else s.attached = true;
    }
    return s;
}

static bool ok(scope s) {
    if (!(*s.env)->ExceptionCheck(s.env)) return true;
    (*s.env)->ExceptionClear(s.env);
    return false;
}

static void leave(scope s) {
    if (s.attached) (*s.java)->DetachCurrentThread(s.java);
}

sf_session_socket *sf_session_socket_new(void) {
    scope s = enter();
    if (!s.env) return NULL;
    sf_session_socket *socket = calloc(1, sizeof(*socket));
    if (socket) {
        jobject local = (*s.env)->NewObject(s.env, peer_class, init);
        if (local) {
            socket->peer = (*s.env)->NewGlobalRef(s.env, local);
            (*s.env)->DeleteLocalRef(s.env, local);
        }
        if (!ok(s) || !socket->peer) { free(socket); socket = NULL; }
    }
    leave(s);
    return socket;
}

void sf_session_socket_free(sf_session_socket *socket) {
    if (!socket) return;
    sf_session_socket_cancel(socket);
    scope s = enter();
    if (s.env) (*s.env)->DeleteGlobalRef(s.env, socket->peer);
    leave(s);
    free(socket);
}

static jbyteArray bytes(scope s, const void *source, int length) {
    jbyteArray data = (*s.env)->NewByteArray(s.env, length);
    if (data && source) (*s.env)->SetByteArrayRegion(s.env, data, 0, length, source);
    return data;
}

static int start(sf_session_socket *socket, jmethodID method, const char *host, int port, int timeout) {
    scope s = enter();
    if (!s.env) return -1002;
    jbyteArray name = bytes(s, host, (int)strlen(host));
    int result = name && ok(s) ? (*s.env)->CallIntMethod(s.env, socket->peer, method, name, port, timeout) : -1004;
    if (!ok(s)) result = -1004;
    if (name) (*s.env)->DeleteLocalRef(s.env, name);
    leave(s);
    return result;
}

int sf_session_socket_connect(sf_session_socket *socket, const char *host, int port, int timeout) {
    return start(socket, connect_peer, host, port, timeout);
}

int sf_session_socket_secure(sf_session_socket *socket, const char *host, int port, int timeout) {
    return start(socket, secure_peer, host, port, timeout);
}

int sf_session_socket_read(sf_session_socket *socket, uint8_t *target, int length, int timeout) {
    scope s = enter();
    if (!s.env) return -1002;
    jbyteArray data = bytes(s, NULL, length);
    int count = data && ok(s) ? (*s.env)->CallIntMethod(s.env, socket->peer, read_peer, data, timeout) : -1005;
    if (count > 0) (*s.env)->GetByteArrayRegion(s.env, data, 0, count, (jbyte *)target);
    if (!ok(s)) count = -1005;
    if (data) (*s.env)->DeleteLocalRef(s.env, data);
    leave(s);
    return count;
}

int sf_session_socket_write(sf_session_socket *socket, const uint8_t *source, int length, int timeout) {
    scope s = enter();
    if (!s.env) return -1002;
    jbyteArray data = bytes(s, source, length);
    int count = data && ok(s) ? (*s.env)->CallIntMethod(s.env, socket->peer, write_peer, data, timeout) : -1005;
    if (!ok(s)) count = -1005;
    if (data) (*s.env)->DeleteLocalRef(s.env, data);
    leave(s);
    return count;
}

int sf_session_socket_half_close(sf_session_socket *socket, bool writing) {
    scope s = enter();
    if (!s.env) return -1002;
    int result = (*s.env)->CallIntMethod(s.env, socket->peer, half_close, (jboolean)writing);
    if (!ok(s)) result = -1005;
    leave(s);
    return result;
}

void sf_session_socket_cancel(sf_session_socket *socket) {
    scope s = enter();
    if (!s.env) return;
    (*s.env)->CallVoidMethod(s.env, socket->peer, cancel);
    ok(s);
    leave(s);
}

bool sf_session_socket_cleartext(const char *host) {
    scope s = enter();
    if (!s.env) return false;
    jbyteArray name = bytes(s, host, (int)strlen(host));
    bool permitted = name && ok(s) && (*s.env)->CallStaticBooleanMethod(s.env, peer_class, cleartext, name);
    if (!ok(s)) permitted = false;
    if (name) (*s.env)->DeleteLocalRef(s.env, name);
    leave(s);
    return permitted;
}
#endif
