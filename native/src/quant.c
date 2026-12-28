/* Colours for the mipmaps of an image with a palette. Averaging its pixels gives more colours than a palette holds, and 4 bytes per pixel
 * would make the mipmaps larger than the image. The colours are put in one box, and the box whose colours differ the most is cut in two
 * at their average until there are 256. */
#include <stdlib.h>
#include <string.h>
#include "quant.h"

#define SLOTS 8192                 /* a power of 2 */
#define MOST  6000                 /* colours; when there are more, those that differ in the lowest bits count as one */
#define BOXES 256

typedef struct { uint32_t key, count, sum[4], next; int box; } Color;
typedef struct { uint32_t first; float spread, middle; int channel; } Box;   /* spread: how far its colours are from their average */

static float part(const Color *c, int i) { return (float)c->sum[i] / (float)c->count; }

static void measure(const Color *colors, Box *b) {
    float base[4], n = 0, sum[4] = { 0 }, square[4] = { 0 };
    for (int i = 0; i < 4; i++) base[i] = part(&colors[b->first], i);
    for (uint32_t at = b->first; at; at = colors[at].next) {
        const Color *c = &colors[at];
        float w = (float)c->count;
        n += w;
        for (int i = 0; i < 4; i++) { float d = part(c, i) - base[i]; sum[i] += d * w; square[i] += d * d * w; }
    }
    b->spread = 0;
    for (int i = 0; i < 4; i++) {
        float spread = square[i] - sum[i] * sum[i] / n;
        if (spread > b->spread) { b->spread = spread; b->channel = i; b->middle = base[i] + sum[i] / n; }
    }
}
/* cuts box b, the second half goes to `other`; 0 when all its colours are on one side */
static int cut(Color *colors, Box *b, Box *other) {
    uint32_t low = 0, high = 0;
    for (uint32_t at = b->first, next; at; at = next) {
        next = colors[at].next;
        uint32_t *to = part(&colors[at], b->channel) <= b->middle ? &low : &high;
        colors[at].next = *to;
        *to = at;
    }
    b->first = low ? low : high;
    if (!low || !high) { b->spread = 0; return 0; }
    other->first = high;
    measure(colors, b); measure(colors, other);
    return 1;
}
static uint32_t find(const Color *colors, const uint16_t *slots, uint32_t key, unsigned *slot) {
    unsigned at = key * 2654435761u >> 19;
    while (slots[at] && colors[slots[at]].key != key) at = (at + 1) & (SLOTS - 1);
    *slot = at;
    return slots[at];
}

int quantize(uint32_t *px, size_t n) {
    Color *colors = malloc((MOST + 1) * sizeof(Color));      /* from 1: 0 ends a list */
    uint16_t *slots = malloc(SLOTS * sizeof(uint16_t));
    if (!colors || !slots) { free(colors); free(slots); return 0; }
    uint32_t mask = 0xFFFFFFFF, used;
    unsigned slot;
    for (;;) {
        size_t i;
        used = 0;
        memset(slots, 0, SLOTS * sizeof(uint16_t));
        for (i = 0; i < n; i++) {
            uint32_t c = px[i] >> 24 ? px[i] : 0, at = find(colors, slots, c & mask, &slot);
            if (!at) {
                if (used == MOST) break;
                slots[slot] = (uint16_t)(at = ++used);
                memset(&colors[at], 0, sizeof(Color));
                colors[at].key = c & mask;
            }
            colors[at].count++;
            for (int k = 0; k < 4; k++) colors[at].sum[k] += c >> k * 8 & 255;
        }
        if (i == n) break;
        mask &= mask << 1 & 0xFEFEFEFE;
    }
    if (used > BOXES || mask != 0xFFFFFFFF) {
        Box boxes[BOXES];
        int count = 1;
        for (uint32_t i = 1; i <= used; i++) colors[i].next = i < used ? i + 1 : 0;
        boxes[0].first = 1;
        measure(colors, &boxes[0]);
        while (count < BOXES) {
            int widest = 0;
            for (int i = 1; i < count; i++) if (boxes[i].spread > boxes[widest].spread) widest = i;
            if (boxes[widest].spread <= 0) break;
            count += cut(colors, &boxes[widest], &boxes[count]);
        }
        uint32_t out[BOXES];
        for (int b = 0; b < count; b++) {
            float sum[4] = { 0 }, all = 0;
            for (uint32_t at = boxes[b].first; at; at = colors[at].next) {
                colors[at].box = b; all += (float)colors[at].count;
                for (int k = 0; k < 4; k++) sum[k] += (float)colors[at].sum[k];
            }
            out[b] = 0;
            for (int k = 0; k < 4; k++) { unsigned v = (unsigned)(sum[k] / all + 0.5f); out[b] |= (v > 255 ? 255 : v) << k * 8; }
        }
        for (size_t i = 0; i < n; i++) px[i] = out[colors[find(colors, slots, (px[i] >> 24 ? px[i] : 0) & mask, &slot)].box];
    }
    free(colors); free(slots);
    return 1;
}
