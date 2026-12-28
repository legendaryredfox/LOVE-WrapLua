/* love.math.noise: the Perlin noise of LOVE-WrapLua/math/noise.lua, over its permutation table, so both give the same values.
 *
 * native.noise(permutation) returns the function noise(x [, y [, z [, w]]]) -> 0..1. The table holds entries 0 to 511, the second
 * half a copy of the first. */
#include <math.h>
#include "lua.h"
#include "lauxlib.h"

static unsigned char perm[512];

static inline float fade(float t) { return t * t * t * (t * (t * 6 - 15) + 10); }
static inline float lerp(float t, float a, float b) { return a + t * (b - a); }
/* splits v in its place on the lattice, 0 to 255, and the fraction */
static inline int cell(float *v) {
    float f = floorf(*v);
    *v -= f;
    f -= floorf(f / 256) * 256;
    return f >= 0 && f < 256 ? (int)f : 0;   /* not for a NaN or an infinity */
}
static inline float grad3(int h, float x, float y, float z) {
    h &= 15;
    float u = h < 8 ? x : y, v = h < 4 ? y : h == 12 || h == 14 ? x : z;
    return (h & 1 ? -u : u) + (h & 2 ? -v : v);
}
static float noise3(float x, float y, float z) {
    int X = cell(&x), Y = cell(&y), Z = cell(&z);
    float u = fade(x), v = fade(y);
    int A = perm[X] + Y, B = perm[X + 1] + Y;
    int AA = perm[A] + Z, AB = perm[A + 1] + Z, BA = perm[B] + Z, BB = perm[B + 1] + Z;
    float near = lerp(v, lerp(u, grad3(perm[AA], x, y, z), grad3(perm[BA], x - 1, y, z)),
        lerp(u, grad3(perm[AB], x, y - 1, z), grad3(perm[BB], x - 1, y - 1, z)));
    if (z == 0) return near;
    float far = lerp(v, lerp(u, grad3(perm[AA + 1], x, y, z - 1), grad3(perm[BA + 1], x - 1, y, z - 1)),
        lerp(u, grad3(perm[AB + 1], x, y - 1, z - 1), grad3(perm[BB + 1], x - 1, y - 1, z - 1)));
    return lerp(fade(z), near, far);
}
/* the 32 gradients of four dimensions: one component is 0, the bits below say which of the other three are negative */
static inline float grad4(int h, float x, float y, float z, float w) {
    float a, b, c;
    h &= 31;
    switch (h >> 3) {
        case 0: a = y; b = z; c = w; break;
        case 1: a = x; b = z; c = w; break;
        case 2: a = x; b = y; c = w; break;
        default: a = x; b = y; c = z;
    }
    return (h & 4 ? -a : a) + (h & 2 ? -b : b) + (h & 1 ? -c : c);
}
static float noise4(float x, float y, float z, float w) {
    int X = cell(&x), Y = cell(&y), Z = cell(&z), W = cell(&w);
    float v[16];
    for (int i = 0; i < 16; i++) {
        int dx = i & 1, dy = i >> 1 & 1, dz = i >> 2 & 1, dw = i >> 3;
        int h = perm[(perm[(perm[(perm[(X + dx) & 255] + Y + dy) & 255] + Z + dz) & 255] + W + dw) & 255];
        v[i] = grad4(h, x - dx, y - dy, z - dz, w - dw);
    }
    float t[4] = { fade(x), fade(y), fade(z), fade(w) };
    for (int axis = 3, n = 8; axis >= 0; axis--, n >>= 1) for (int i = 0; i < n; i++) v[i] = lerp(t[axis], v[i], v[i + n]);
    return v[0];
}

static int noise(lua_State *L) {
    float x = luaL_checknumber(L, 1), y = luaL_optnumber(L, 2, 0), z = luaL_optnumber(L, 3, 0);
    float n = lua_isnoneornil(L, 4) ? noise3(x, y, z) : noise4(x, y, z, luaL_checknumber(L, 4));
    lua_pushnumber(L, (n + 1) * 0.5f);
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
