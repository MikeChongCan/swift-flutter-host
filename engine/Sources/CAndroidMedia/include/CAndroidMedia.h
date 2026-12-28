#pragma once
#include <stdint.h>
#include <stdbool.h>
#include <stdlib.h>
bool sf_android_media_register(void *env);
typedef void (*sf_camera_callback)(int64_t, int32_t, const uint8_t *, int32_t);
uint8_t *sf_android_media(const uint8_t *options, int32_t length, const uint8_t *data, int32_t size, int32_t *count, sf_camera_callback callback);
