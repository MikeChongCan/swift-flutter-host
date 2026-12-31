// HTTP requests, done in Rust on its own threads. Nothing here uses libdispatch.
#ifndef HOST_HTTP_H
#define HOST_HTTP_H
#include <stdbool.h>
#include <stddef.h>
#include "download_file.h"
#include <stdint.h>

typedef struct sf_http_client sf_http_client;
typedef struct sf_http_request sf_http_request;

typedef enum {
    SF_HTTP_OK = 0,
    SF_HTTP_CANCELLED,
    SF_HTTP_TIMED_OUT,
    SF_HTTP_BAD_URL,
    SF_HTTP_HOST_NOT_FOUND,
    SF_HTTP_CANNOT_CONNECT,
    SF_HTTP_NO_NETWORK,
    SF_HTTP_CONNECTION_LOST,
    SF_HTTP_TLS_FAILED,
    SF_HTTP_CERTIFICATE_UNTRUSTED,
    SF_HTTP_BAD_RESPONSE,
    SF_HTTP_CANNOT_DECODE,
    SF_HTTP_FILE_MISSING,
    SF_HTTP_FILE_UNREADABLE,
    SF_HTTP_UNKNOWN,
} sf_http_result;

// All texts are UTF-8. Everything is copied before sf_http_request_new returns.
typedef struct {
    const char *url;
    const char *method;
    const char *headers;  // "Name: value\n" for each header
    const uint8_t *body;  // may be null
    size_t body_length;
    const char *body_file;  // may be null; else the body is this file
    uint64_t idle_ms;       // longest time without any byte moving
    uint64_t total_ms;      // longest time for the whole request
    bool waits_for_network;
} sf_http_request_info;

// Called on a thread of the Rust runtime, never two at the same time for one request.
// After `response` and after each `data`, nothing more is read until sf_http_request_continue.
typedef struct {
    void (*response)(void *context, int32_t status, const char *version, const char *headers);
    void (*data)(void *context, const uint8_t *bytes, size_t length);
    void (*sent)(void *context, int64_t total, int64_t expected);
    void (*waiting)(void *context);  // no network yet; the request waits for it
    void (*ended)(void *context, sf_http_result result, const char *message);  // once, always the last call
} sf_http_events;

sf_http_client *sf_http_client_new(size_t connections_per_host);
void sf_http_client_free(sf_http_client *client);

sf_http_request *sf_http_request_new(sf_http_client *client, const sf_http_request_info *info, sf_http_events events, void *context);
void sf_http_request_start(sf_http_request *request);
void sf_http_request_continue(sf_http_request *request);
// `ended` tells when it has stopped. A request that was not started yet ends when it is started or freed.
void sf_http_request_cancel(sf_http_request *request);
// The last call with this request: no other one may run at the same time. It may come from inside an event and before `ended`; a request that
// still runs is cancelled. `ended` comes also if it was never started, then inside this call.
void sf_http_request_free(sf_http_request *request);
#endif
