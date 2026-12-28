#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

bool sf_keychain_register(void *java);

// The reply is allocated with malloc. The caller frees it after use.
bool sf_security_call(int32_t operation, int32_t flags, const uint8_t *request, size_t count,
                      uint8_t **reply, size_t *reply_count);
bool sf_security_random(uint8_t *bytes, size_t count);
