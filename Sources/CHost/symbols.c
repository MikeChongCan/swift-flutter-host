#include "host.h"
#include "SymbolTable.h"
#include <string.h>

static int find_name(const char *name, int low, int high) {
    while (low < high) {
        int mid = (low + high) / 2;
        int order = strcmp(name, symbolNames + symbols[mid][0]);
        if (order == 0) return mid;
        if (order < 0) high = mid;
        else low = mid + 1;
    }
    return -1;
}

// Select one of 27 scale/weight combinations. Each field has its own
// dictionary of shared lines. Only the seven requested indices are read.
static unsigned line_index(int field, int row, int variant) {
    unsigned width = lineWidths[field];
    unsigned bit = (row * 27 + variant) * width;
    const uint8_t *p = rows[field] + bit / 8;
    unsigned word = p[0] | (p[1] << 8) | (p[2] << 16);
    return (word >> (bit % 8)) & ((1u << width) - 1);
}

static int predict(unsigned line, int size) {
    static const int bias[] = {0, 256, 512, -256};
    return ((int)(line & 8191) * size + bias[line >> 13] + 256) / 512;
}

static int correction(int size, unsigned digits) {
    for (unsigned i = 0; i < sizeof(styleSizes); i++, digits /= 3) {
        if (size == styleSizes[i]) return (int)(digits % 3) - 1;
    }
    return 0;
}

int32_t sf_symbol_metrics(const char *name, int32_t variant, bool rtl, double size, double *result) {
    if (variant < 0 || variant >= 27 || !(size > 0)) return -1;
    int index = rtl ? find_name(name, normalCount, totalCount) : -1;
    bool mirror = index >= 0;
    if (!mirror) index = find_name(name, 0, normalCount);
    if (index < 0) return -1;
    if (!result) return mirror;

    double sample = size < 8 ? 8 : size > 60 ? 60 : size;
    int lower = (int)sample;
    for (int i = 0; i < 7; i++) {
        unsigned key = line_index(i, symbols[index][1 + i], variant);
        uint32_t entry = i < 3 ? corrected[i][key] : edges[i - 3][key];
        unsigned line = i < 3 ? entry >> 16 : entry;
        int a = predict(line, lower);
        if (i < 3) a += correction(lower, entry & 65535);
        double value = a;
        if (sample != lower) {
            int b = predict(line, lower + 1);
            if (i < 3) b += correction(lower + 1, entry & 65535);
            value += (b - a) * (sample - lower);
        }
        result[i] = value * (size / sample) / 3;
    }
    // Rounding the two edges of a hairline independently can collapse it.
    // Keep at least one reference pixel inside the box on each axis.
    double pixel = (size / sample) / 3;
    for (int axis = 0; axis < 2; axis++) {
        double span = result[axis];
        double *nearEdge = result + 3 + axis, *farEdge = result + 5 + axis;
        if (*nearEdge > span - pixel) *nearEdge = span - pixel;
        if (*farEdge > span) *farEdge = span;
        if (*farEdge < *nearEdge + pixel) *farEdge = *nearEdge + pixel;
    }
    return mirror;
}
