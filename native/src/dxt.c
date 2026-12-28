/* The blocks of DXT1, DXT3 and DXT5 images. The GE wants the parts of a block in another order than a DDS file has them:
 *
 *   file:  alpha (8 bytes, not in DXT1), the two colours, 2 bits per pixel
 *   GE:    2 bits per pixel, the two colours, alpha; a DXT5 alpha with the 3 bits per pixel first and then the two values */
#include <string.h>
#include "dxt.h"

static void to_ge(uint8_t *to, const uint8_t *from, int kind) {
    if (kind != 1) {
        if (kind == 3) memcpy(to + 8, from, 8);
        else { memcpy(to + 8, from + 2, 6); memcpy(to + 14, from, 2); }
        from += 8;
    }
    memcpy(to, from + 4, 4);
    memcpy(to + 4, from, 4);
}
static uint32_t bits(const uint8_t *b, int at, int n) {
    uint32_t v = 0;
    for (int i = 0; i < n; i++) v |= (uint32_t)(b[(at + i) >> 3] >> ((at + i) & 7) & 1) << i;
    return v;
}
static void put(uint8_t *b, int at, int n, uint32_t v) {
    for (int i = 0; i < n; i++) if (v >> i & 1) b[(at + i) >> 3] |= 1 << ((at + i) & 7);
}
/* a copy of a block in the GE's order whose pixel (x, y) is the one at (xs[x], ys[y]) */
static void pick(uint8_t *to, const uint8_t *from, int kind, const int *xs, const int *ys) {
    int alpha = kind == 1 ? 0 : kind == 3 ? 4 : 3;
    memset(to, 0, 4);
    memcpy(to + 4, from + 4, 4);
    if (kind == 3) memset(to + 8, 0, 8);
    if (kind == 5) { memset(to + 8, 0, 6); memcpy(to + 14, from + 14, 2); }
    for (int y = 0; y < 4; y++) for (int x = 0; x < 4; x++) {
        int n = y * 4 + x, s = ys[y] * 4 + xs[x];
        put(to, n * 2, 2, bits(from, s * 2, 2));
        if (alpha) put(to + 8, n * alpha, alpha, bits(from + 8, s * alpha, alpha));
    }
}
void dxt_copy(uint8_t *to, int pw, int ph, int kind, const uint8_t *from, int row, int w, int h) {
    int size = DXT_BLOCK(kind), across = (w + 3) / 4, down = (h + 3) / 4, right = (w - 1) & 3, bottom = (h - 1) & 3;
    for (int by = 0; by <= down && by < ph / 4; by++) for (int bx = 0; bx <= across && bx < pw / 4; bx++) {
        int sx = bx < across ? bx : across - 1, sy = by < down ? by : down - 1;
        uint8_t *out = to + (size_t)(by * (pw / 4) + bx) * size, block[16];
        to_ge(block, from + (size_t)(sy * row + sx) * size, kind);
        if (bx < across - 1 && by < down - 1) { memcpy(out, block, size); continue; }
        int xs[4], ys[4];
        for (int i = 0; i < 4; i++) {
            xs[i] = bx == across ? right : bx == across - 1 && i > right ? right : i;
            ys[i] = by == down ? bottom : by == down - 1 && i > bottom ? bottom : i;
        }
        pick(out, block, kind, xs, ys);
    }
}
