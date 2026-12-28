/* love.data.compress and decompress.
 *
 * native.deflate(bytes [, level [, format]]) and native.inflate(bytes [, format]), where format is "zlib" (the default), "gzip",
 * "deflate" (no header) or "lz4". Both return the bytes, or nil when they cannot be made. "lz4" is what LÖVE writes: the size of the
 * data in 4 bytes, lowest first, then one LZ4 block. */
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <zlib.h>
#include "lua.h"
#include "lauxlib.h"

typedef enum { ZLIB, GZIP, DEFLATE, LZ4 } Format;
static const char *const formats[] = { "zlib", "gzip", "deflate", "lz4", NULL };
static const int window_bits[] = { MAX_WBITS, MAX_WBITS + 16, -MAX_WBITS };

/* ---- LZ4 block: runs of literals, each followed by a copy of 4 or more bytes from up to 65535 bytes back */
#define MIN_MATCH 4
#define LAST_LITERALS 5     /* a block ends in at least so many literals */
#define MATCH_LIMIT 12      /* and no copy starts in the last 12 bytes */
#define HASH_BITS 12

static uint32_t read32(const uint8_t *p) { uint32_t v; memcpy(&v, p, 4); return v; }
static uint8_t *put_length(uint8_t *out, size_t n) {   /* what is over 15 in a token */
    for (n -= 15; n >= 255; n -= 255) *out++ = 255;
    *out++ = (uint8_t)n;
    return out;
}
static uint8_t *put_run(uint8_t *out, const uint8_t *literals, size_t n, size_t match) {
    uint8_t *token = out++;
    *token = (uint8_t)((n < 15 ? n : 15) << 4 | (match < 15 ? match : 15));
    if (n >= 15) out = put_length(out, n);
    memcpy(out, literals, n);
    return out + n;
}
static size_t lz4_bound(size_t n) { return n + n / 255 + 16; }
/* returns the size of the block, or 0 without memory for its table */
static size_t lz4_pack(const uint8_t *in, size_t n, uint8_t *out) {
    const uint8_t *at = in, *from = in, *end = in + n;
    uint8_t *start = out;
    uint32_t *seen = calloc((size_t)1 << HASH_BITS, sizeof *seen);   /* the last place + 1 of each hash */
    if (!seen) return 0;
    while (n > MATCH_LIMIT && at < end - MATCH_LIMIT) {
        uint32_t h = read32(at) * 2654435761u >> (32 - HASH_BITS), place = seen[h];
        const uint8_t *old = in + place - 1;
        seen[h] = (uint32_t)(at - in) + 1;
        if (!place || at - old > 65535 || read32(old) != read32(at)) { at++; continue; }
        size_t length = MIN_MATCH, far = at - old;
        while (at + length < end - LAST_LITERALS && old[length] == at[length]) length++;
        out = put_run(out, from, at - from, length - MIN_MATCH);
        *out++ = far & 255; *out++ = far >> 8;
        if (length - MIN_MATCH >= 15) out = put_length(out, length - MIN_MATCH);
        at += length;
        from = at;
    }
    out = put_run(out, from, end - from, 0);
    free(seen);
    return out - start;
}
static int get_length(const uint8_t **in, const uint8_t *end, size_t *n) {
    uint8_t more = 255;
    if (*n < 15) return 1;
    while (more == 255) {
        if (*in >= end) return 0;
        more = *(*in)++;
        *n += more;
    }
    return 1;
}
/* 1 when the block gives exactly `size` bytes */
static int lz4_unpack(const uint8_t *in, size_t n, uint8_t *out, size_t size) {
    const uint8_t *end = in + n;
    uint8_t *at = out, *limit = out + size;
    while (in < end) {
        uint8_t token = *in++;
        size_t run = token >> 4, length = token & 15;
        if (!get_length(&in, end, &run) || run > (size_t)(end - in) || run > (size_t)(limit - at)) return 0;
        memcpy(at, in, run);
        at += run; in += run;
        if (in == end) return at == limit;
        if (end - in < 2) return 0;
        size_t far = in[0] | in[1] << 8;
        in += 2;
        if (!get_length(&in, end, &length)) return 0;
        length += MIN_MATCH;
        if (!far || far > (size_t)(at - out) || length > (size_t)(limit - at)) return 0;
        for (const uint8_t *old = at - far; length--;) *at++ = *old++;   /* the copy may run into itself */
    }
    return 0;
}

/* ---- native.deflate, native.inflate */
static int nothing(lua_State *L, void *memory) { free(memory); lua_pushnil(L); return 1; }

static int l_deflate(lua_State *L) {
    size_t n, size = 0;
    const char *s = luaL_checklstring(L, 1, &n);
    int level = luaL_optinteger(L, 2, -1);
    Format format = luaL_checkoption(L, 3, "zlib", formats);
    if (level < 0 || level > 9) level = Z_DEFAULT_COMPRESSION;
    size_t cap = format == LZ4 ? lz4_bound(n) + 4 : compressBound(n) + 18;   /* gzip's header and end take 18 */
    uint8_t *out = malloc(cap);
    if (!out) return luaL_error(L, "not enough memory");
    if (format == LZ4) {
        for (int i = 0; i < 4; i++) out[i] = (uint8_t)(n >> (8 * i));
        size_t block = lz4_pack((const uint8_t *)s, n, out + 4);
        if (!block) return nothing(L, out);
        size = block + 4;
    } else {
        z_stream z;
        memset(&z, 0, sizeof z);
        if (deflateInit2(&z, level, Z_DEFLATED, window_bits[format], 8, Z_DEFAULT_STRATEGY) != Z_OK) return nothing(L, out);
        z.next_in = (Bytef *)s; z.avail_in = n;
        z.next_out = out; z.avail_out = cap;
        int r = deflate(&z, Z_FINISH);
        size = z.total_out;
        deflateEnd(&z);
        if (r != Z_STREAM_END) return nothing(L, out);
    }
    lua_pushlstring(L, (char *)out, size);
    free(out);
    return 1;
}
static int l_inflate(lua_State *L) {
    size_t n, size = 0;
    const char *s = luaL_checklstring(L, 1, &n);
    Format format = luaL_checkoption(L, 2, "zlib", formats);
    uint8_t *out;
    if (format == LZ4) {
        if (n < 5) return nothing(L, NULL);
        for (int i = 0; i < 4; i++) size |= (size_t)(uint8_t)s[i] << (8 * i);
        if (size / 255 > n) return nothing(L, NULL);   /* no block grows more than that */
        out = malloc(size + 1);
        if (!out) return luaL_error(L, "not enough memory");
        if (!lz4_unpack((const uint8_t *)s + 4, n - 4, out, size)) return nothing(L, out);
    } else {
        z_stream z;
        memset(&z, 0, sizeof z);
        if (inflateInit2(&z, format == DEFLATE ? -MAX_WBITS : MAX_WBITS + 32) != Z_OK) return nothing(L, NULL);   /* +32: zlib or gzip */
        size_t cap = n * 4 + 1024;
        out = malloc(cap);
        if (!out) { inflateEnd(&z); return luaL_error(L, "not enough memory"); }
        z.next_in = (Bytef *)s; z.avail_in = n;
        int r;
        do {
            if (size == cap) {
                uint8_t *grown = realloc(out, cap * 2);
                if (!grown) { free(out); inflateEnd(&z); return luaL_error(L, "not enough memory"); }
                out = grown; cap *= 2;
            }
            z.next_out = out + size; z.avail_out = cap - size;
            r = inflate(&z, Z_NO_FLUSH);
            size = cap - z.avail_out;
        } while (r == Z_OK);
        inflateEnd(&z);
        if (r != Z_STREAM_END) return nothing(L, out);
    }
    lua_pushlstring(L, (char *)out, size);
    free(out);
    return 1;
}

static const luaL_Reg funcs[] = { {"deflate", l_deflate}, {"inflate", l_inflate}, {NULL, NULL} };
/* with the module table on top of the stack */
void zip_register(lua_State *L) { luaL_register(L, NULL, funcs); }
