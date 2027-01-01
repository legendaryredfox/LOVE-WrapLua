/* Numbers to text for the single precision build. newlib's printf works in double and big integer arithmetic, all of it in
 * software on the Allegrex. A float is m * 2^e with m below 2^24, so the usual cases fit in 64-bit integers and stay exact:
 * the text is the one printf gives, ties to even included. */
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "numstr.h"

static const uint64_t pow10u[] = { 1, 10, 100, 1000, 10000, 100000, 1000000, 10000000, 100000000, 1000000000, 10000000000ull };

static char *put_uint(char *s, uint32_t v) {
    char d[10]; int n = 0;
    do { d[n++] = (char)('0' + v % 10); v /= 10; } while (v);
    while (n) *s++ = d[--n];
    return s;
}
/* |v| * 10^d rounded to an integer; v finite, d 0 to 10. Returns 0 when it does not fit in 32 bits. */
static int scaled(uint32_t bits, int d, uint32_t *out) {
    int e = (int)(bits >> 23 & 255);
    uint64_t m = bits & 0x7FFFFF;
    if (e) m |= 0x800000; else e = 1;
    m *= pow10u[d];
    e -= 150;
    if (e >= 0) {
        if (e > 31 || m >> (32 - e)) return 0;
        *out = (uint32_t)m << e;
        return 1;
    }
    int s = -e;
    if (s > 62) { *out = 0; return 1; }   /* m is below 2^58 */
    uint64_t q = m >> s, rest = m & ((1ull << s) - 1), half = 1ull << (s - 1);
    if (rest > half || (rest == half && (q & 1))) q++;
    if (q >> 32) return 0;
    *out = (uint32_t)q;
    return 1;
}
/* q / 10^d with d decimals */
static char *put_fixed(char *s, uint32_t q, int d) {
    if (d > 9) { *s++ = '0'; *s++ = '.'; }   /* q is below 10^10, so the whole part is 0 */
    else { uint32_t p = (uint32_t)pow10u[d]; s = put_uint(s, q / p); q %= p; if (d) *s++ = '.'; }
    for (int i = d - 1; i >= 0; i--) { s[i] = (char)('0' + q % 10); q /= 10; }
    return s + d;
}

void psp_num2str(char *s, float v) {
    uint32_t bits, q; memcpy(&bits, &v, 4);
    if (v != v) { strcpy(s, "nan"); return; }
    float a = v < 0 ? -v : v;
    if (!(a < 1e7f) || (a < 1e-4f && a != 0)) { sprintf(s, "%.7g", v); return; }
    if (bits >> 31) *s++ = '-';
    q = (uint32_t)a;
    if ((float)q == a) { *put_uint(s, q) = 0; return; }
    int d = 6;   /* decimals that leave 7 significant digits */
    if (a >= 1) while (d > 0 && q >= 10) { q /= 10; d--; }
    else for (float t = a; t < 1 && d < 10; t *= 10) d++;
    scaled(bits, d, &q);
    if (q > 10000000) scaled(bits, --d, &q);   /* t was rounded down */
    else if (q < 1000000) scaled(bits, ++d, &q);
    s = put_fixed(s, q, d);
    if (d) { while (s[-1] == '0') s--; if (s[-1] == '.') s--; }
    *s = 0;
}

int psp_fixed2str(char *s, const char *form, float v) {
    uint32_t bits, q; memcpy(&bits, &v, 4);
    int d = form[2] - '0';
    if (form[1] != '.' || d < 0 || d > 9 || form[3] != 'f' || (bits >> 23 & 255) == 255 || !scaled(bits, d, &q)) return 0;
    if (bits >> 31) *s++ = '-';
    *put_fixed(s, q, d) = 0;
    return 1;
}
