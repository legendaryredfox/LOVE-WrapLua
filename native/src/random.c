/* love.math's random numbers, as LÖVE 11.5 makes them: xorshift64* from a hashed seed, so a seed or a saved state gives a game the same
 * numbers here as on a PC. With single precision numbers random() is cut to 24 bits; whole numbers in a range are the same.
 *
 * native.rng holds the functions of love.math: newRandomGenerator, and those that work on love.math's own generator. */
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "lua.h"
#include "lauxlib.h"

#define TYPE "RandomGenerator"
typedef struct { uint64_t seed, state; double normal; int has_normal; } Rng;   /* normal: every other randomNormal is made with the one before */
static Rng global;

static uint64_t hash(uint64_t k) {   /* Thomas Wang's 64 bit hash */
    k = ~k + (k << 21); k ^= k >> 24;
    k += (k << 3) + (k << 8); k ^= k >> 14;
    k += (k << 2) + (k << 4); k ^= k >> 28;
    return k + (k << 31);
}
static void seed(Rng *r, uint64_t s) {
    r->seed = s;
    do s = hash(s); while (!s);
    r->state = s; r->has_normal = 0;
}
static uint64_t next(Rng *r) {
    uint64_t s = r->state;
    s ^= s >> 12; s ^= s << 25; s ^= s >> 27;
    r->state = s;
    return s * 2685821657736338717ULL;
}
static double fraction(uint64_t bits) { return (double)(bits >> 12) / 4503599627370496.0; }   /* 52 bits, 0 to 1, never 1 */

static uint64_t seed_part(lua_State *L, int i) {
    double v = luaL_checknumber(L, i);
    if (v != v || v == HUGE_VAL || v == -HUGE_VAL) luaL_argerror(L, i, "invalid random seed");
    return v < 0 ? (uint64_t)(int64_t)v : (uint64_t)v;
}
static uint64_t seed_arg(lua_State *L, int i) {
    if (lua_isnoneornil(L, i + 1)) return seed_part(L, i);
    uint64_t low = (uint32_t)seed_part(L, i);
    return low | (uint64_t)(uint32_t)seed_part(L, i + 1) << 32;
}

/* The functions of an object take it first, those of love.math nothing: `at` is where the other arguments start. */
static int do_random(lua_State *L, Rng *r, int at) {
    int given = !lua_isnoneornil(L, at + 1) ? 2 : !lua_isnoneornil(L, at) ? 1 : 0;
    for (int i = 0; i < given; i++) if (lua_type(L, at + i) != LUA_TNUMBER) return luaL_error(L, "bad argument #%d to 'random' (number expected)", given);
    uint64_t bits = next(r);
    if (!given) {
#ifdef PSP_LUA_FLOAT
        lua_pushnumber(L, (float)(uint32_t)(bits >> 40) / 16777216.0f);
#else
        lua_pushnumber(L, fraction(bits));
#endif
        return 1;
    }
    lua_Number low = given == 2 ? lua_tonumber(L, at) : 1, high = lua_tonumber(L, at + given - 1);
    if (low >= -1073741824 && high <= 1073741823 && high >= low) {
        int32_t first = (int32_t)low, last = (int32_t)high;
        if (first == low && last == high) {   /* floor(random * count) without a double */
            uint32_t count = (uint32_t)(last - first) + 1, top = bits >> 32, rest = (uint32_t)bits >> 12;
            lua_pushnumber(L, (lua_Number)(first + (int32_t)(((uint64_t)top * count + ((uint64_t)rest * count >> 20)) >> 32)));
            return 1;
        }
    }
    lua_pushnumber(L, (lua_Number)(floor(fraction(bits) * ((double)high - low + 1)) + low));
    return 1;
}
static int do_normal(lua_State *L, Rng *r, int at) {
    double deviation = luaL_optnumber(L, at, 1), mean = luaL_optnumber(L, at + 1, 0), v;
    if (r->has_normal) { v = r->normal; r->has_normal = 0; }
    else {
        double size = sqrt(-2 * log(1 - fraction(next(r)))), angle = 2 * 3.14159265358979323846 * (1 - fraction(next(r)));
        r->normal = size * cos(angle); r->has_normal = 1;
        v = size * sin(angle);
    }
    lua_pushnumber(L, (lua_Number)(v * deviation + mean));
    return 1;
}
static int do_set_seed(lua_State *L, Rng *r, int at) { seed(r, seed_arg(L, at)); return 0; }
static int do_get_seed(lua_State *L, Rng *r, int at) {
    (void)at;
    lua_pushnumber(L, (lua_Number)(uint32_t)r->seed); lua_pushnumber(L, (lua_Number)(uint32_t)(r->seed >> 32));
    return 2;
}
static int do_set_state(lua_State *L, Rng *r, int at) {
    const char *s = luaL_checkstring(L, at);
    char *end = NULL;
    uint64_t state = strncmp(s, "0x", 2) || !s[2] ? 0 : strtoull(s, &end, 16);
    if (!end || *end) return luaL_error(L, "Invalid random state: %s", s);
    r->state = state; r->has_normal = 0;
    return 0;
}
static int do_get_state(lua_State *L, Rng *r, int at) {
    (void)at;
    char s[20];
    snprintf(s, sizeof s, "0x%08lx%08lx", (unsigned long)(r->state >> 32), (unsigned long)(uint32_t)r->state);
    lua_pushstring(L, s);
    return 1;
}
#define BOTH(name) \
    static int method_##name(lua_State *L) { return do_##name(L, luaL_checkudata(L, 1, TYPE), 2); } \
    static int global_##name(lua_State *L) { return do_##name(L, &global, 1); }
BOTH(random) BOTH(normal) BOTH(set_seed) BOTH(get_seed) BOTH(set_state) BOTH(get_state)

static int l_new(lua_State *L) {
    uint64_t s = lua_gettop(L) ? seed_arg(L, 1) : 0x0139408DCBBF7A44ULL;
    Rng *r = lua_newuserdata(L, sizeof *r);
    seed(r, s);
    luaL_getmetatable(L, TYPE); lua_setmetatable(L, -2);
    return 1;
}
static int l_type(lua_State *L) { lua_pushliteral(L, TYPE); return 1; }
static int l_type_of(lua_State *L) {
    const char *s = luaL_checkstring(L, 2);
    lua_pushboolean(L, !strcmp(s, TYPE) || !strcmp(s, "Object"));
    return 1;
}
static int l_release(lua_State *L) { lua_pushboolean(L, 1); return 1; }
static int l_tostring(lua_State *L) { lua_pushfstring(L, TYPE ": %p", lua_topointer(L, 1)); return 1; }

static const luaL_Reg methods[] = {
    {"random", method_random}, {"randomNormal", method_normal}, {"setSeed", method_set_seed}, {"getSeed", method_get_seed},
    {"setState", method_set_state}, {"getState", method_get_state}, {"type", l_type}, {"typeOf", l_type_of}, {"release", l_release}, {NULL, NULL}
};
static const luaL_Reg globals[] = {
    {"newRandomGenerator", l_new}, {"random", global_random}, {"randomNormal", global_normal}, {"setRandomSeed", global_set_seed},
    {"getRandomSeed", global_get_seed}, {"setRandomState", global_set_state}, {"getRandomState", global_get_state}, {NULL, NULL}
};
/* with the module table on top of the stack */
void random_register(lua_State *L) {
    seed(&global, 0x0139408DCBBF7A44ULL);
    luaL_newmetatable(L, TYPE);
    luaL_register(L, NULL, methods);
    lua_pushvalue(L, -1); lua_setfield(L, -2, "__index");
    lua_pushcfunction(L, l_tostring); lua_setfield(L, -2, "__tostring");
    lua_pop(L, 1);
    lua_newtable(L); luaL_register(L, NULL, globals); lua_setfield(L, -2, "rng");
}
