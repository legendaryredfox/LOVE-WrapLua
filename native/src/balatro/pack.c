/* native.balatro.str_pack(table [, nested]): Balatro's STR_PACK (engine/string_packer.lua), byte for byte. The Lua version appends every
 * entry to the whole text so far, so a 55 KB save copies megabytes; this one fills one buffer. */
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include "lua.h"
#include "lauxlib.h"

#define DEPTH 100
static char *buf;   /* freed after each call; kept when an error unwinds, for the next call to use */
static size_t len, cap;

static void put(lua_State *L, const char *s, size_t n) {
    if (len + n > cap) {
        size_t want = cap ? cap * 2 : 16384;
        while (want < len + n) want *= 2;
        char *grown = realloc(buf, want);
        if (!grown) luaL_error(L, "not enough memory");
        buf = grown; cap = want;
    }
    memcpy(buf + len, s, n); len += n;
}
#define PUTS(s) put(L, s, sizeof(s) - 1)

static void quoted(lua_State *L, int i) {   /* string.format("%q") */
    size_t n; const char *s = lua_tolstring(L, i, &n), *end = s + n;
    PUTS("\"");
    while (s < end) {
        const char *run = s;
        while (s < end && *s != '"' && *s != '\\' && *s != '\n' && *s != '\r' && *s != 0) s++;
        put(L, run, s - run);
        if (s == end) break;
        if (*s == '\r') PUTS("\\r");
        else if (*s == 0) PUTS("\\000");
        else { PUTS("\\"); put(L, s, 1); }
        s++;
    }
    PUTS("\"");
}

static void number(lua_State *L, int i) {
    lua_Number v = lua_tonumber(L, i);
    if (v > -1e7f && v < 1e7f && v == (lua_Number)(int)v && (v != 0 || !signbit(v))) {   /* sprintf works in software doubles on the PSP */
        char digits[12], *p = digits + sizeof digits;
        int whole = (int)v;
        unsigned u = whole < 0 ? -whole : whole;
        do *--p = '0' + u % 10; while (u /= 10);
        if (whole < 0) *--p = '-';
        put(L, p, digits + sizeof digits - p);
        return;
    }
    size_t n; lua_pushvalue(L, i);   /* a copy: converting a key in place would confuse lua_next */
    const char *s = lua_tolstring(L, -1, &n);
    put(L, s, n); lua_pop(L, 1);
}

static int is_object(lua_State *L, int i) {   /* v.is and v:is(Object) */
    lua_getfield(L, i, "is");
    if (!lua_toboolean(L, -1)) { lua_pop(L, 1); return 0; }
    lua_pushvalue(L, i); lua_getglobal(L, "Object");
    lua_call(L, 2, 1);
    int r = lua_toboolean(L, -1); lua_pop(L, 1);
    return r;
}

static void pack(lua_State *L, int depth) {   /* the table on top of the stack */
    if (depth >= DEPTH) luaL_error(L, "table nested too deep to pack");
    luaL_checkstack(L, 8, "table nested too deep to pack");
    int t = lua_gettop(L);
    PUTS("{");
    lua_pushnil(L);
    while (lua_next(L, t)) {
        int k = t + 1, v = t + 2;
        PUTS("[");
        switch (lua_type(L, k)) {
        case LUA_TSTRING: quoted(L, k); break;
        case LUA_TNUMBER: number(L, k); break;
        case LUA_TTABLE: luaL_error(L, "Data table cannot have an table as a key reference");
        default: luaL_error(L, "attempt to concatenate local 'i' (a %s value)", luaL_typename(L, k));
        }
        PUTS("]=");
        switch (lua_type(L, v)) {
        case LUA_TTABLE: if (is_object(L, v)) PUTS("\"MANUAL_REPLACE\""); else pack(L, depth + 1); break;
        case LUA_TSTRING: quoted(L, v); break;
        case LUA_TBOOLEAN: if (lua_toboolean(L, v)) PUTS("true"); else PUTS("false"); break;
        case LUA_TNUMBER: number(L, v); break;
        default: luaL_error(L, "attempt to concatenate local 'v' (a %s value)", luaL_typename(L, v));
        }
        PUTS(",");
        lua_pop(L, 1);
    }
    PUTS("}");
}

static int l_str_pack(lua_State *L) {
    luaL_checktype(L, 1, LUA_TTABLE);
    int nested = lua_toboolean(L, 2);
    lua_settop(L, 1);
    len = 0;
    if (!nested) PUTS("return ");
    pack(L, 0);
    lua_pushlstring(L, buf, len);
    free(buf); buf = NULL; cap = 0;
    return 1;
}

int pk_open(lua_State *L) {
    lua_pushcfunction(L, l_str_pack); lua_setfield(L, -2, "str_pack");
    return 0;
}
