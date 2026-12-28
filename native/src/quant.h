#ifndef QUANT_H
#define QUANT_H
#include <stddef.h>
#include <stdint.h>
/* Makes n RGBA pixels use 256 colours at most, each the average of those it stands for. Pixels that have no more are left as they are.
   Returns 0, with nothing changed, when there is no memory. No platform headers: tests/native_c/quant_test.c compiles it on the host. */
int quantize(uint32_t *px, size_t n);
#endif
