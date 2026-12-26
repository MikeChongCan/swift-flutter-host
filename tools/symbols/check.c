// Link with symbols.c. Pass the numeric output of Measure.swift on stdin,
// and "rtl" as the first argument for its --rtl run.
#include "host.h"
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <time.h>

static double now(void) {
    struct timespec t;
    timespec_get(&t, TIME_UTC);
    return t.tv_sec + 1e-9 * t.tv_nsec;
}

int main(int argc, char **argv) {
    bool rtl = argc > 1 && strcmp(argv[1], "rtl") == 0;
    double values[7], begin = now();
    int first = sf_symbol_metrics("star.fill", 12, false, 17, values);
    double elapsed = now() - begin;
    if (first != 0 || values[0] != 22) return 1;
    printf("first %.3f us\n", elapsed * 1e6);
    begin = now();
    for (int i = 0; i < 100000; i++) {
        sf_symbol_metrics(i % 2 ? "house" : "star.fill", i % 27, false, 8 + i % 53, values);
    }
    printf("warm %.3f ns/lookup\n", (now() - begin) * 10000);
    int n = 0, styles = 0, worst[7] = {0}, misses[7] = {0};
    char name[256], flag[32], previous[256] = "";
    int variant = 0;
    while (scanf("%255s %31s", name, flag) == 2) {
        if (strcmp(flag, "missing") == 0) {
            if (sf_symbol_metrics(name, 0, rtl, 17, NULL) != -1) return 2;
            continue;
        }
        if (strcmp(previous, name)) {
            if (variant && variant != 27) return 3;
            strcpy(previous, name);
            variant = 0;
        }
        for (int s = 8; s <= 60; s++) {
            int raw[7];
            for (int j = 0; j < 7; j++) if (scanf("%d", raw + j) != 1) return 4;
            raw[5] = raw[0] - raw[5];
            raw[6] = raw[1] - raw[6];
            if (sf_symbol_metrics(name, variant, rtl, s, values) != (int)rtl) return 5;
            bool exact = s == 11 || s == 12 || s == 13 || s == 15 || s == 16 ||
                         s == 17 || s == 20 || s == 22 || s == 28 || s == 34;
            if (exact) styles++;
            n++;
            for (int j = 0; j < 7; j++) {
                int diff = abs((int)round(values[j] * 3) - raw[j]);
                if (diff > worst[j]) worst[j] = diff;
                if (diff) misses[j]++;
                if (diff > 1 || (exact && j < 3 && diff != 0)) {
                    fprintf(stderr, "%s variant %d size %d field %d error %d\n", name, variant, s, j, diff);
                    return 6;
                }
            }
            if (values[3] >= values[5] || values[4] >= values[6]) {
                fprintf(stderr, "empty ink %s %d %d\n", name, variant, s);
                return 7;
            }
        }
        variant++;
    }
    if (variant != 27) return 8;
    printf("%d samples, %d exact style boxes and baselines\n", n, styles);
    for (int j = 0; j < 7; j++) printf("field %d max %d different %d\n", j, worst[j], misses[j]);
    return 0;
}
