#pragma once
#include <stddef.h>
#include <stdint.h>

// Synchronous, one connection. Callbacks borrow their buffers until return.
typedef struct {
    void *context;
    int (*certificate)(void *, const uint8_t *, size_t);
    int (*accept)(void *);
    int (*cancelled)(void *);
    int (*receive)(void *, const uint8_t *, size_t);
    void (*header)(void *, const uint8_t *, size_t);
} sf_pin_callbacks;
int sf_pin_request(sf_pin_callbacks callbacks, const char *url, const char *method,
                   const char *headers, const uint8_t *body, long length, long timeout_ms);
