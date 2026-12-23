/* FPU traps. A PSP thread starts with the overflow, divide-by-zero and invalid-operation traps on, and a trap stops the
 * console: x/0, NaN compares and float-to-int casts out of range, all ordinary in Lua code, switch it off. PPSSPP never
 * traps. The control register belongs to the thread, so each thread that runs float code calls fpu_traps_off() first. */
#ifndef FPU_H
#define FPU_H
#include <pspsdk.h>

static inline void fpu_traps_off(void) {
#ifndef KEEP_FPU_TRAPS   /* make FPU_TRAPS=1: the other half of a comparison on the console */
    pspSdkDisableFPUExceptions();
#endif
}

/* Bits 7 to 11 of FCR31: inexact 1, underflow 2, overflow 4, divide by zero 8, invalid operation 16. */
static inline int fpu_traps(void) {
    unsigned v;
    __asm__ volatile("cfc1 %0, $31" : "=r"(v));
    return (v >> 7) & 31;
}
#endif
