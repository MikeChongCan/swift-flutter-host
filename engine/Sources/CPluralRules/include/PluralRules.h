#ifndef SF_PLURAL_RULES_H
#define SF_PLURAL_RULES_H
#include <stdint.h>

int32_t sf_plural_category(const char *locale, const char *decimal, uint16_t *result, int32_t capacity);

#endif
