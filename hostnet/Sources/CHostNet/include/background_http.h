#ifndef SF_BACKGROUND_HTTP_H
#define SF_BACKGROUND_HTTP_H

#include <stddef.h>
#include <stdint.h>

// Returns malloc-owned UTF-8 JSON; the caller frees it. Null means the
// Android plugin could not run the operation.
uint8_t *sf_background_http_exchange(const uint8_t *request, size_t length, size_t *response_length);

#endif
