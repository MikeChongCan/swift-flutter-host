#include "session_socket.h"

#if defined(__linux__) && !defined(__ANDROID__)
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <netdb.h>
#include <openssl/err.h>
#include <openssl/ssl.h>
#include <openssl/x509v3.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

struct sf_session_socket {
    pthread_mutex_t lock;
    atomic_bool cancelled;
    int fd;
    SSL_CTX *tls;
    SSL *ssl;
};

sf_session_socket *sf_session_socket_new(void) {
    sf_session_socket *peer = calloc(1, sizeof(*peer));
    if (!peer) return NULL;
    peer->fd = -1;
    atomic_init(&peer->cancelled, false);
    if (pthread_mutex_init(&peer->lock, NULL) != 0) { free(peer); return NULL; }
    return peer;
}

void sf_session_socket_cancel(sf_session_socket *peer) {
    atomic_store(&peer->cancelled, true);
    pthread_mutex_lock(&peer->lock);
    if (peer->fd >= 0) shutdown(peer->fd, SHUT_RDWR);
    pthread_mutex_unlock(&peer->lock);
}

void sf_session_socket_free(sf_session_socket *peer) {
    if (!peer) return;
    SSL_free(peer->ssl);
    SSL_CTX_free(peer->tls);
    if (peer->fd >= 0) close(peer->fd);
    pthread_mutex_destroy(&peer->lock);
    free(peer);
}

static int64_t milliseconds(void) {
    struct timespec time;
    clock_gettime(CLOCK_MONOTONIC, &time);
    return (int64_t)time.tv_sec * 1000 + time.tv_nsec / 1000000;
}

static int64_t deadline(int timeout) { return timeout > 0 ? milliseconds() + timeout : -1; }

static int wait_ready(sf_session_socket *peer, short flags, int64_t end) {
    struct pollfd descriptor = { .fd = peer->fd, .events = flags };
    for (;;) {
        if (atomic_load(&peer->cancelled)) return -999;
        int64_t left = end < 0 ? -1 : end - milliseconds();
        if (end >= 0 && left <= 0) return -1001;
        int ready = poll(&descriptor, 1, left > INT_MAX ? INT_MAX : (int)left);
        if (atomic_load(&peer->cancelled)) return -999;
        if (ready > 0) return 0;
        if (ready == 0) return -1001;
        if (errno != EINTR) return -1005;
    }
}

int sf_session_socket_connect(sf_session_socket *peer, const char *host, int port, int timeout) {
    int64_t end = deadline(timeout);
    char service[8];
    snprintf(service, sizeof(service), "%d", port);
    struct addrinfo hints = { .ai_socktype = SOCK_STREAM, .ai_protocol = IPPROTO_TCP };
    struct addrinfo *answers = NULL;
    if (getaddrinfo(host, service, &hints, &answers) != 0) return -1003;
    int result = -1004;
    for (struct addrinfo *next = answers; next; next = next->ai_next) {
        if (atomic_load(&peer->cancelled)) { result = -999; break; }
        if (end >= 0 && milliseconds() >= end) { result = -1001; break; }
        int fd = socket(next->ai_family, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, IPPROTO_TCP);
        if (fd < 0) continue;
        pthread_mutex_lock(&peer->lock);
        peer->fd = fd;
        int status = connect(fd, next->ai_addr, next->ai_addrlen);
        int error = errno;
        pthread_mutex_unlock(&peer->lock);
        if (status == 0) { result = 0; break; }
        if (error == EINPROGRESS) {
            status = wait_ready(peer, POLLOUT, end);
            if (status == -999 || status == -1001) { result = status; break; }
            socklen_t length = sizeof(error);
            if (status == 0 && getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &length) == 0 && error == 0) {
                result = 0;
                break;
            }
        }
        pthread_mutex_lock(&peer->lock);
        close(fd);
        peer->fd = -1;
        pthread_mutex_unlock(&peer->lock);
    }
    freeaddrinfo(answers);
    return atomic_load(&peer->cancelled) ? -999 : result;
}

// OpenSSL's socket BIO can write during a read. Keep SIGPIPE local to the operation.
static bool block_sigpipe(sigset_t *previous) {
    sigset_t pipe;
    sigemptyset(&pipe);
    sigaddset(&pipe, SIGPIPE);
    return pthread_sigmask(SIG_BLOCK, &pipe, previous) == 0;
}

static void restore_sigpipe(bool masked, const sigset_t *previous) {
    if (!masked) return;
    if (!sigismember(previous, SIGPIPE)) {
        sigset_t pipe;
        struct timespec now = {0};
        sigemptyset(&pipe);
        sigaddset(&pipe, SIGPIPE);
        while (sigtimedwait(&pipe, NULL, &now) < 0 && errno == EINTR) {}
    }
    pthread_sigmask(SIG_SETMASK, previous, NULL);
}

static int tls_io(sf_session_socket *peer, uint8_t *destination, const uint8_t *source, int length, int64_t end) {
    bool handshake = !source && !destination;
    for (;;) {
        if (atomic_load(&peer->cancelled)) return -999;
        pthread_mutex_lock(&peer->lock);
        sigset_t previous;
        bool masked = block_sigpipe(&previous);
        ERR_clear_error();
        int count = handshake ? SSL_connect(peer->ssl) : source ? SSL_write(peer->ssl, source, length)
                                                               : SSL_read(peer->ssl, destination, length);
        int error = count > 0 ? SSL_ERROR_NONE : SSL_get_error(peer->ssl, count);
        long verify = handshake ? SSL_get_verify_result(peer->ssl) : X509_V_OK;
        restore_sigpipe(masked, &previous);
        pthread_mutex_unlock(&peer->lock);
        if (count > 0) return handshake ? 0 : count;
        if (error == SSL_ERROR_ZERO_RETURN && !source && !handshake) return 0;
        if (error != SSL_ERROR_WANT_READ && error != SSL_ERROR_WANT_WRITE) {
            return handshake ? (verify == X509_V_OK ? -1200 : -1202) : -1005;
        }
        int status = wait_ready(peer, error == SSL_ERROR_WANT_READ ? POLLIN : POLLOUT, end);
        if (status < 0) return status;
    }
}

int sf_session_socket_secure(sf_session_socket *peer, const char *host, int port, int timeout) {
    peer->tls = SSL_CTX_new(TLS_client_method());
    if (!peer->tls || !SSL_CTX_set_min_proto_version(peer->tls, TLS1_2_VERSION)
        || !SSL_CTX_set_default_verify_paths(peer->tls)) return -1200;
    SSL_CTX_set_verify(peer->tls, SSL_VERIFY_PEER, NULL);
    peer->ssl = SSL_new(peer->tls);
    if (!peer->ssl || !SSL_set_fd(peer->ssl, peer->fd)) return -1200;
    unsigned char ip[16];
    if (inet_pton(AF_INET, host, ip) == 1 || inet_pton(AF_INET6, host, ip) == 1) {
        if (!X509_VERIFY_PARAM_set1_ip_asc(SSL_get0_param(peer->ssl), host)) return -1200;
    } else {
        if (!SSL_set_tlsext_host_name(peer->ssl, host) || !X509_VERIFY_PARAM_set1_host(SSL_get0_param(peer->ssl), host, 0)) return -1200;
    }
    return tls_io(peer, NULL, NULL, 0, deadline(timeout));
}

static int raw_io(sf_session_socket *peer, uint8_t *destination, const uint8_t *source, int length, int64_t end) {
    for (;;) {
        if (atomic_load(&peer->cancelled)) return -999;
        ssize_t count = source ? send(peer->fd, source, (size_t)length, MSG_NOSIGNAL)
                               : recv(peer->fd, destination, (size_t)length, 0);
        if (count >= 0) return atomic_load(&peer->cancelled) ? -999 : (int)count;
        if (errno == EINTR) continue;
        if (errno != EAGAIN && errno != EWOULDBLOCK) return -1005;
        int status = wait_ready(peer, source ? POLLOUT : POLLIN, end);
        if (status < 0) return status;
    }
}

int sf_session_socket_read(sf_session_socket *peer, uint8_t *bytes, int length, int timeout) {
    return peer->ssl ? tls_io(peer, bytes, NULL, length, deadline(timeout))
                     : raw_io(peer, bytes, NULL, length, deadline(timeout));
}

int sf_session_socket_write(sf_session_socket *peer, const uint8_t *bytes, int length, int timeout) {
    return peer->ssl ? tls_io(peer, NULL, bytes, length, deadline(timeout))
                     : raw_io(peer, NULL, bytes, length, deadline(timeout));
}

int sf_session_socket_half_close(sf_session_socket *peer, bool writing) {
    if (atomic_load(&peer->cancelled)) return -999;
    if (writing && peer->ssl) {
        pthread_mutex_lock(&peer->lock);
        sigset_t previous;
        bool masked = block_sigpipe(&previous);
        SSL_shutdown(peer->ssl);
        restore_sigpipe(masked, &previous);
        pthread_mutex_unlock(&peer->lock);
    }
    return shutdown(peer->fd, writing ? SHUT_WR : SHUT_RD) == 0 ? 0 : -1005;
}

bool sf_session_socket_cleartext(const char *host) { return true; }
#endif

#if defined(__ANDROID__) || defined(__linux__)
#if defined(__ANDROID__)
extern unsigned char *SHA1(const unsigned char *, size_t, unsigned char *);
#else
#include <openssl/sha.h>
#endif

void sf_session_socket_sha1(const uint8_t *bytes, size_t length, uint8_t digest[20]) {
    SHA1(bytes, length, digest);
}
#endif
