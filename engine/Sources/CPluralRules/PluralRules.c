#include "PluralRules.h"

// Foundation links this ICU on Android and Linux. Keep the decimal spelling
// through ICU so large integer counts do not lose their last digits.
typedef struct UPluralRules UPluralRules;
typedef struct UNumberFormatter UNumberFormatter;
typedef struct UFormattedNumber UFormattedNumber;

extern UPluralRules *swift_uplrules_open(const char *, int32_t *);
extern void swift_uplrules_close(UPluralRules *);
extern UNumberFormatter *swift_unumf_openForSkeletonAndLocale(const uint16_t *, int32_t, const char *, int32_t *);
extern void swift_unumf_close(UNumberFormatter *);
extern UFormattedNumber *swift_unumf_openResult(int32_t *);
extern void swift_unumf_closeResult(UFormattedNumber *);
extern void swift_unumf_formatDecimal(const UNumberFormatter *, const char *, int32_t, UFormattedNumber *, int32_t *);
extern int32_t swift_uplrules_selectFormatted(const UPluralRules *, const UFormattedNumber *, uint16_t *, int32_t, int32_t *);

int32_t sf_plural_category(const char *locale, const char *decimal, uint16_t *result, int32_t capacity) {
    static const uint16_t skeleton[] = {'p','r','e','c','i','s','i','o','n','-','u','n','l','i','m','i','t','e','d',0};
    int32_t status = 0, length = 0;
    UPluralRules *rules = swift_uplrules_open(locale, &status);
    UNumberFormatter *formatter = swift_unumf_openForSkeletonAndLocale(skeleton, -1, locale, &status);
    UFormattedNumber *formatted = swift_unumf_openResult(&status);
    if (status <= 0 && rules && formatter && formatted) {
        swift_unumf_formatDecimal(formatter, decimal, -1, formatted, &status);
        length = swift_uplrules_selectFormatted(rules, formatted, result, capacity, &status);
    }
    if (formatted) swift_unumf_closeResult(formatted);
    if (formatter) swift_unumf_close(formatter);
    if (rules) swift_uplrules_close(rules);
    return status <= 0 && length < capacity ? length : 0;
}
