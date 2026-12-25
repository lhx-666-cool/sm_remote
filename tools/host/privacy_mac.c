// Keep the color transform out of the framebuffer captured by Sunshine.
#include <CoreGraphics/CoreGraphics.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

typedef struct {
    uint32_t count;
    CGGammaValue *values;
} ramp_t;

int main(void) {
    signal(SIGPIPE, SIG_IGN);
    CGDirectDisplayID ids[32];
    uint32_t n;
    if (CGGetActiveDisplayList(0, NULL, &n) || !n || n > 32 ||
        CGGetActiveDisplayList(32, ids, &n)) return 1;
    ramp_t ramps[32] = {0};
    for (uint32_t i = 0; i < n; ++i) {
        uint32_t size = CGDisplayGammaTableCapacity(ids[i]);
        if (size < 2) return 1;
        CGGammaValue *values = calloc(3 * size, sizeof(CGGammaValue));
        if (!values || CGGetDisplayTransferByTable(ids[i], size, values, values + size,
            values + 2 * size, &ramps[i].count) || ramps[i].count != size) return 1;
        ramps[i].values = values;
    }
    int status = 0;
    for (uint32_t i = 0; i < n; ++i) {
        CGGammaValue *zero = calloc(ramps[i].count, sizeof(CGGammaValue));
        if (!zero || CGSetDisplayTransferByTable(ids[i], ramps[i].count, zero, zero, zero))
            status = 1;
        free(zero);
        if (status) break;
    }
    if (!status) {
        puts("OK");
        fflush(stdout);
        char byte;
        read(STDIN_FILENO, &byte, 1);
    }
    for (uint32_t i = 0; i < n; ++i) {
        uint32_t size = ramps[i].count;
        CGGammaValue *saved = ramps[i].values;
        if (CGSetDisplayTransferByTable(ids[i], size, saved, saved + size, saved + 2 * size))
            status = 1;
        free(saved);
    }
    return status;
}
