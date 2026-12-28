/* love.math.noise: the noise of LOVE-WrapLua/math/noise.lua (LÖVE's, after Stefan Gustavson's noise1234), over its permutation table.
 *
 * native.noise(permutation) returns the function noise(x [, y [, z [, w]]]). The table holds entries 0 to 511, the second half a copy
 * of the first. */
#include <math.h>
#include "lua.h"
#include "lauxlib.h"

static unsigned char perm[512];

static inline float fade(float t) { return t * t * t * (t * (t * 6 - 15) + 10); }
static inline float lerp(float t, float a, float b) { return a + t * (b - a); }
static inline float floor_of(float v) {
    if (!(v > -1e9f && v < 1e9f)) return floorf(v);   /* an int does not hold it */
    int i = (int)v;
    return (float)(i - (v < i));
}
/* a whole number's place in the table, 0 to 255 */
static inline int place(float f) {
    if (f > -1e9f && f < 1e9f) return (int)f & 255;
    f -= floorf(f / 256) * 256;
    return f >= 0 && f < 256 ? (int)f : 0;   /* not for a NaN or an infinity */
}
/* splits v in its place and the fraction */
static inline int cell(float *v) { float f = floor_of(*v); *v -= f; return place(f); }

static inline float corner1(int h, float x) {
    float t = 1 - x * x, g = 1 + (h & 7);
    t *= t;
    return t * t * (h & 8 ? -g : g) * x;
}
static float noise1(float x) {
    int i = cell(&x);
    return 0.395f * (corner1(perm[i], x) + corner1(perm[i + 1], x - 1));
}
static inline float corner2(int h, float x, float y) {
    float t = 0.5f - x * x - y * y;
    if (t < 0) return 0;
    t *= t;
    float u = h & 4 ? y : x, v = 2 * (h & 4 ? x : y);
    return t * t * ((h & 1 ? -u : u) + (h & 2 ? -v : v));
}
static float noise2(float x, float y) {
    const float F2 = 0.366025403f, G2 = 0.211324865f;
    float s = (x + y) * F2, i = floor_of(x + s), j = floor_of(y + s), t = (i + j) * G2;
    x -= i - t; y -= j - t;
    int di = x > y, dj = !di, I = place(i), J = place(j);
    return 45.23f * (corner2(perm[I + perm[J]], x, y) + corner2(perm[I + di + perm[J + dj]], x - di + G2, y - dj + G2)
        + corner2(perm[I + 1 + perm[J + 1]], x - 1 + 2 * G2, y - 1 + 2 * G2));
}
static inline float grad3(int h, float x, float y, float z) {
    h &= 15;
    float u = h < 8 ? x : y, v = h < 4 ? y : h == 12 || h == 14 ? x : z;
    return (h & 1 ? -u : u) + (h & 2 ? -v : v);
}
static float noise3(float x, float y, float z) {
    int X = cell(&x), Y = cell(&y), Z = cell(&z), z0 = perm[Z], z1 = perm[Z + 1];
    int a = X + perm[Y + z0], b = X + perm[Y + z1], c = X + perm[Y + 1 + z0], d = X + perm[Y + 1 + z1];
    float s = fade(x), t = fade(y), r = fade(z);
    float n0 = lerp(t, lerp(r, grad3(perm[a], x, y, z), grad3(perm[b], x, y, z - 1)), lerp(r, grad3(perm[c], x, y - 1, z), grad3(perm[d], x, y - 1, z - 1)));
    float n1 = lerp(t, lerp(r, grad3(perm[a + 1], x - 1, y, z), grad3(perm[b + 1], x - 1, y, z - 1)),
        lerp(r, grad3(perm[c + 1], x - 1, y - 1, z), grad3(perm[d + 1], x - 1, y - 1, z - 1)));
    return 0.936f * lerp(s, n0, n1);
}
static inline float grad4(int h, float x, float y, float z, float w) {
    h &= 31;
    float u = h < 24 ? x : y, v = h < 16 ? y : z, q = h < 8 ? z : w;
    return (h & 1 ? -u : u) + (h & 2 ? -v : v) + (h & 4 ? -q : q);
}
static float noise4(float x, float y, float z, float w) {
    int X = cell(&x), Y = cell(&y), Z = cell(&z), W = cell(&w);
    float v[16];
    for (int i = 0; i < 16; i++) {
        int dx = i & 1, dy = i >> 1 & 1, dz = i >> 2 & 1, dw = i >> 3;
        v[i] = grad4(perm[X + dx + perm[Y + dy + perm[Z + dz + perm[W + dw]]]], x - dx, y - dy, z - dz, w - dw);
    }
    float t[4] = { fade(x), fade(y), fade(z), fade(w) };
    for (int axis = 3, n = 8; axis >= 0; axis--, n >>= 1) for (int i = 0; i < n; i++) v[i] = lerp(t[axis], v[i], v[i + n]);
    return 0.87f * v[0];
}

static int noise(lua_State *L) {
    int given = 1;
    while (given < 4 && !lua_isnoneornil(L, given + 1)) given++;
    float x = luaL_checknumber(L, 1), y = given > 1 ? luaL_checknumber(L, 2) : 0, z = given > 2 ? luaL_checknumber(L, 3) : 0;
    float n = given < 2 ? noise1(x) : given == 2 ? noise2(x, y) : given == 3 ? noise3(x, y, z) : noise4(x, y, z, luaL_checknumber(L, 4));
    lua_pushnumber(L, n * 0.5f + 0.5f);
    return 1;
}
static int l_noise(lua_State *L) {
    luaL_checktype(L, 1, LUA_TTABLE);
    for (int i = 0; i < 512; i++) {
        lua_rawgeti(L, 1, i);
        perm[i] = (unsigned char)luaL_checkinteger(L, -1);
        lua_pop(L, 1);
    }
    lua_pushcfunction(L, noise);
    return 1;
}
void noise_register(lua_State *L) {
    lua_pushcfunction(L, l_noise);
    lua_setfield(L, -2, "noise");
}
