#include <math.h>
#include "mix.h"

long mix_run(const int16_t *d, int ch, long i0, uint32_t frac0, uint32_t step, long avail, int left, int right, int32_t *acc, long n) {
    if (avail <= 0 || n <= 0 || step == 0) return 0;
    if (avail > 30000) avail = 30000;                 /* keeps avail << 16 inside 32 bits; the caller comes back for the rest */
    uint32_t lim = (uint32_t)avail << 16;
    if (lim <= frac0) return 0;
    uint32_t cnt = (lim - frac0 - 1) / step + 1;      /* frames k with ((frac0 + k * step) >> 16) < avail */
    if ((long)cnt > n) cnt = (uint32_t)n;

    if (ch == 2) {
        if (step == 65536 && frac0 == 0) {
            const int16_t *p = d + i0 * 2;
            for (uint32_t k = 0; k < cnt; k++) {
                acc[k * 2] += (p[k * 2] * left) >> MIX_BITS;
                acc[k * 2 + 1] += (p[k * 2 + 1] * right) >> MIX_BITS;
            }
        } else {
            uint32_t loc = frac0;
            for (uint32_t k = 0; k < cnt; k++, loc += step) {
                const int16_t *p = d + (i0 + (long)(loc >> 16)) * 2;
                int f = (int)(loc & 0xFFFF);
                int l = p[0] + (((p[2] - p[0]) * f) >> 16), r = p[1] + (((p[3] - p[1]) * f) >> 16);
                acc[k * 2] += (l * left) >> MIX_BITS;
                acc[k * 2 + 1] += (r * right) >> MIX_BITS;
            }
        }
    } else {
        uint32_t loc = frac0;
        for (uint32_t k = 0; k < cnt; k++, loc += step) {
            const int16_t *p = d + i0 + (long)(loc >> 16);
            int f = (int)(loc & 0xFFFF);
            int v = p[0] + (((p[1] - p[0]) * f) >> 16);
            acc[k * 2] += (v * left) >> MIX_BITS;
            acc[k * 2 + 1] += (v * right) >> MIX_BITS;
        }
    }
    return (long)cnt;
}

static void shelf(float *k, float at, float gain, int high) {
    float w = 6.283185307f * at, c = cosf(w), a = sinf(w) * 0.5f * 1.414213562f;
    float s = 2 * sqrtf(gain) * a, sign = high ? 1.0f : -1.0f;
    float up = gain + 1, down = (gain - 1) * sign;
    float a0 = up - down * c + s;
    k[0] = gain * (up + down * c + s) / a0;
    k[1] = -2 * sign * gain * ((gain - 1) + sign * up * c) / a0;
    k[2] = gain * (up + down * c - s) / a0;
    k[3] = 2 * sign * ((gain - 1) - sign * up * c) / a0;
    k[4] = (up - down * c - s) / a0;
}
static float least(float g) { return g < 0.001f ? 0.001f : g; }

void shelves_set(Shelves *s, float rate, float low, float high) {
    shelf(s->h, 5000 / rate, least(high), 1);
    shelf(s->l, 250 / rate, least(low), 0);
}

void shelves_run(Shelves *s, const int32_t *in, int32_t *acc, int n) {
    for (int ear = 0; ear < 2; ear++) {
        const float *h = s->h, *l = s->l;
        float h1 = s->hz[ear][0], h2 = s->hz[ear][1], l1 = s->lz[ear][0], l2 = s->lz[ear][1];
        for (int i = ear; i < n * 2; i += 2) {
            float x = (float)in[i], y = h[0] * x + h1;
            h1 = h[1] * x - h[3] * y + h2;
            h2 = h[2] * x - h[4] * y;
            float z = l[0] * y + l1;
            l1 = l[1] * y - l[3] * z + l2;
            l2 = l[2] * y - l[4] * z;
            acc[i] += (int32_t)z;
        }
        /* a tail too small to hear is cut: the numbers below the normal ones stop the console's FPU */
        s->hz[ear][0] = fabsf(h1) < 1e-6f ? 0 : h1; s->hz[ear][1] = fabsf(h2) < 1e-6f ? 0 : h2;
        s->lz[ear][0] = fabsf(l1) < 1e-6f ? 0 : l1; s->lz[ear][1] = fabsf(l2) < 1e-6f ? 0 : l2;
    }
}
