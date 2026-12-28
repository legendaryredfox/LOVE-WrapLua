/* Host test of native/src/quant.c: pictures with few colours stay as they are, others get 256 at most and stay close to what they were.
 * Prints "quant: ok" or what is wrong. */
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include "../../native/src/quant.h"

#define SIDE 256
static uint32_t px[SIDE * SIDE], was[SIDE * SIDE];

static int colors(void) {
    static uint32_t seen[SIDE * SIDE];
    int n = 0;
    for (int i = 0; i < SIDE * SIDE; i++) {
        int k = 0;
        while (k < n && seen[k] != px[i]) k++;
        if (k == n) seen[n++] = px[i];
        if (n > 300) break;
    }
    return n;
}
static uint32_t rgba(int r, int g, int b, int a) { return (uint32_t)a << 24 | b << 16 | g << 8 | r; }
static int check(const char *name, float most) {
    memcpy(was, px, sizeof px);
    if (!quantize(px, SIDE * SIDE)) { printf("%s: no memory\n", name); return 0; }
    double sum = 0;
    for (int i = 0; i < SIDE * SIDE; i++) for (int k = 0; k < 32; k += 8) { int d = (int)(px[i] >> k & 255) - (int)(was[i] >> k & 255); sum += d * d; }
    double mean = sum / (SIDE * SIDE * 4);
    int n = colors();
    if (n > 256 || mean > most) { printf("%s: %d colours, mean square error %.2f, at most %.2f\n", name, n, mean, most); return 0; }
    return 1;
}
int main(void) {
    int good = 1;
    srand(1);
    for (int i = 0; i < SIDE * SIDE; i++) px[i] = rgba(i % 16 * 17, i % 16, 0, 255);
    good &= check("16 colours", 0);
    for (int i = 0; i < SIDE * SIDE; i++) px[i] = rgba(i & 255, 7, 9, 255);
    good &= check("256 colours", 0);
    for (int i = 0; i < SIDE * SIDE; i++) px[i] = rgba(i % SIDE, i / SIDE, 128, 255);
    good &= check("a gradient of 65536 colours", 14);
    /* the average of 2 x 2 pixels of a picture with 16 colours, some of them transparent */
    uint32_t pal[16];
    for (int i = 0; i < 16; i++) pal[i] = i < 3 ? 0 : rgba(rand() & 255, rand() & 255, rand() & 255, 255);
    for (int i = 0; i < SIDE * SIDE; i++) {
        int s[4] = { 0 }, first = rand() & 15;
        for (int n = 0; n < 4; n++) { uint32_t c = pal[rand() % 5 ? first : rand() & 15]; for (int k = 0; k < 4; k++) s[k] += c >> k * 8 & 255; }
        px[i] = rgba(s[0] / 4, s[1] / 4, s[2] / 4, s[3] / 4);
    }
    good &= check("a smaller picture", 20);
    int clear = 0;
    for (int i = 0; i < SIDE * SIDE; i++) if (was[i] == 0 && px[i] >> 24 > 8) clear++;
    if (clear) { printf("%d transparent pixels are visible\n", clear); good = 0; }
    for (int i = 0; i < SIDE * SIDE; i++) px[i] = rgba(rand() & 255, rand() & 255, rand() & 255, rand() & 255);
    good &= check("noise", 700);
    if (good) printf("quant: ok\n");
    return !good;
}
