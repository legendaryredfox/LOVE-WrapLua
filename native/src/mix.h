#ifndef MIX_H
#define MIX_H
#include <stdint.h>

#define MIX_BITS 12
#define MIX_ONE (1 << MIX_BITS)

/* Mixes one source into the stereo int32 accumulator `acc` for as long as the interpolation only reads samples inside
 * the buffer, and returns the output frames it wrote (0 when the next frame needs a sample past the end, which the
 * caller handles one frame at a time).
 *
 *   d, ch      16-bit samples, interleaved, ch is 1 or 2
 *   i0, frac0  the first source frame to read and its 16.16 fraction
 *   step       source frames per output frame, 16.16
 *   avail      source frames after i0 that can still be read next to a following frame (buffer frames - 1 - i0)
 *   left, right  what a sample is multiplied by for each ear, MIX_ONE is unity, 8 times that the most
 *   n          output frames wanted
 * No platform headers: tests/native_c/mix_test.c compiles this file on the host. */
long mix_run(const int16_t *d, int ch, long i0, uint32_t frac0, uint32_t step, long avail, int left, int right, int32_t *acc, long n);

/* The two shelves of a Source's filter, those of OpenAL Soft (the "Audio EQ Cookbook" ones): `high` is left of the tones around 5000 Hz
 * and its square of the highest, `low` the same around 250 Hz and of the lowest. */
typedef struct {
    float h[5], l[5];              /* b0 b1 b2 a1 a2 of each */
    float hz[2][2], lz[2][2];      /* what each ear carries from one sample to the next */
} Shelves;
void shelves_set(Shelves *s, float rate, float low, float high);   /* keeps what the ears carry */
/* Filters n stereo frames of `in` and adds them to acc. */
void shelves_run(Shelves *s, const int32_t *in, int32_t *acc, int n);

#endif
