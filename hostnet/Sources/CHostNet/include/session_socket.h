#ifndef SF_SESSION_SOCKET_H
#define SF_SESSION_SOCKET_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct sf_session_socket sf_session_socket;
sf_session_socket *sf_session_socket_new(void);
void sf_session_socket_free(sf_session_socket *socket);
int sf_session_socket_connect(sf_session_socket *socket, const char *host, int port, int timeout_ms);
int sf_session_socket_secure(sf_session_socket *socket, const char *host, int port, int timeout_ms);
// Read returns zero at EOF. Read, write and control calls report negative URL error codes.
int sf_session_socket_read(sf_session_socket *socket, uint8_t *bytes, int length, int timeout_ms);
int sf_session_socket_write(sf_session_socket *socket, const uint8_t *bytes, int length, int timeout_ms);
int sf_session_socket_half_close(sf_session_socket *socket, bool writing);
void sf_session_socket_cancel(sf_session_socket *socket);
bool sf_session_socket_cleartext(const char *host);
void sf_session_socket_sha1(const uint8_t *bytes, size_t length, uint8_t digest[20]);

#endif
