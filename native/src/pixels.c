/* The pixels of an ImageData, 4 bytes each (RGBA8888).
 *
 * The Lua object is a table with its size in w and h. Its pixels are a userdata in _px once something wrote to them; until then a file
 * image has only its texture, in _tex, and a blank one neither. Lua's collector counts the bytes of a userdata, so images
 * thrown away are collected like any other garbage.
 *
 * All of these take the object: pixels_get(d, x, y) -> r, g, b, a; pixels_set(d, x, y, r, g, b, a), or a table of them;
 * pixels_map(d, fn [, x, y, w, h]); pixels_paste(d, source, dx, dy [, sx, sy, sw, sh]); pixels_string(d) -> the bytes;
 * pixels_load(d, bytes); pixels_canvas(d, canvas texture, x, y), which copies the part of the canvas that starts there; pixels_texture(d) -> a texture with a copy of them, or nil;
 * tex_write(texture, d, x, y, own) -> the texture with d written over it from (x, y) on, a new one unless own says that an earlier call made it. Colours are 0 to 1. */
#define LUA_CORE
#include <stdint.h>
#include <string.h>
#include "lua.h"
#include "lauxlib.h"
#include "luafield.h"
#include "sprite.h"

enum { K_px, K_tex, K_w, K_h, K_COUNT };
static const char *const key_names[K_COUNT] = { "_px", "_tex", "w", "h" };
static TString *K[K_COUNT];
static const Table *px_meta, *tex_meta;

typedef struct { int w, h; uint32_t px[]; } Pixels;
typedef struct { int w, h; Pixels *own; const struct Tex *tex; } Data;   /* own NULL: not written yet */

static Data data_arg(lua_State *L, int arg) {
    luaL_checktype(L, arg, LUA_TTABLE);
    const Table *t = hvalue(L->base + arg - 1);
    const TValue *px = field(t, K[K_px]), *tex = field(t, K[K_tex]), *w = field(t, K[K_w]), *h = field(t, K[K_h]);
    Data d = { 0, 0, NULL, NULL };
    if (ttisuserdata(px) && uvalue(px)->metatable == px_meta) {
        d.own = (Pixels *)(rawuvalue(px) + 1);
        d.w = d.own->w; d.h = d.own->h;
        return d;
    }
    if (!ttisnumber(w) || !ttisnumber(h) || !(nvalue(w) >= 0 && nvalue(w) <= 16384 && nvalue(h) >= 0 && nvalue(h) <= 16384)) luaL_argerror(L, arg, "ImageData expected");
    d.w = (int)nvalue(w); d.h = (int)nvalue(h);
    if (ttisuserdata(tex) && uvalue(tex)->metatable == tex_meta) d.tex = (const struct Tex *)(rawuvalue(tex) + 1);
    return d;
}
static uint32_t pixel(const Data *d, int x, int y) { return d->own ? d->own->px[y * d->w + x] : d->tex ? eng_tex_at(d->tex, x, y) : 0; }
/* the pixels of the object at arg, in memory of its own from now on */
static Pixels *own(lua_State *L, int arg) {
    Data d = data_arg(L, arg);
    if (d.own) return d.own;
    size_t n = (size_t)d.w * d.h;
    Pixels *p = lua_newuserdata(L, sizeof(Pixels) + n * 4);
    p->w = d.w; p->h = d.h;
    if (d.tex) for (int y = 0; y < d.h; y++) for (int x = 0; x < d.w; x++) p->px[y * d.w + x] = eng_tex_at(d.tex, x, y);
    else memset(p->px, 0, n * 4);
    luaL_getmetatable(L, "native.pixels");
    lua_setmetatable(L, -2);
    lua_setfield(L, arg, "_px");
    lua_pushnil(L);
    lua_setfield(L, arg, "_tex");
    return p;
}

static void place(lua_State *L, const Data *d, int *x, int *y) {
    const TValue *a = arg_at(L, 2), *b = arg_at(L, 3);
    if (ttisnumber(a) && ttisnumber(b) && nvalue(a) >= 0 && nvalue(a) < d->w && nvalue(b) >= 0 && nvalue(b) < d->h) { *x = (int)nvalue(a); *y = (int)nvalue(b); return; }
    lua_settop(L, 3);
    lua_getglobal(L, "tostring"); lua_pushvalue(L, 2); lua_call(L, 1, 1);
    lua_getglobal(L, "tostring"); lua_pushvalue(L, 3); lua_call(L, 1, 1);
    luaL_error(L, "Attempt to get out-of-range pixel (%s, %s)", lua_tostring(L, -2), lua_tostring(L, -1));
}
static int push_color(lua_State *L, uint32_t c) {
    for (int i = 0; i < 4; i++, c >>= 8) lua_pushnumber(L, (lua_Number)(c & 255) / 255);
    return 4;
}
static uint32_t byte_at(lua_State *L, int i) {
    float v = (float)lua_tonumber(L, i) * 255 + 0.5f;
    return !(v > 0) ? 0 : v >= 255 ? 255 : (uint32_t)v;
}
/* the four values at i; a missing alpha is 1 */
static uint32_t color_at(lua_State *L, int i) {
    return byte_at(L, i) | byte_at(L, i + 1) << 8 | byte_at(L, i + 2) << 16 | (lua_isnoneornil(L, i + 3) ? 255 : byte_at(L, i + 3)) << 24;
}

static int l_get(lua_State *L) {
    Data d = data_arg(L, 1);
    int x, y;
    place(L, &d, &x, &y);
    return push_color(L, pixel(&d, x, y));
}
static int l_set(lua_State *L) {
    Data d = data_arg(L, 1);
    int x, y, i = 4;
    place(L, &d, &x, &y);
    if (lua_istable(L, 4)) {
        lua_settop(L, 4);
        for (int k = 1; k <= 4; k++) lua_rawgeti(L, 4, k);
        i = 5;
    }
    Pixels *p = d.own ? d.own : own(L, 1);
    p->px[y * p->w + x] = color_at(L, i);
    return 0;
}
static int l_map(lua_State *L) {
    Data d = data_arg(L, 1);
    luaL_checktype(L, 2, LUA_TFUNCTION);
    int x0 = luaL_optinteger(L, 3, 0), y0 = luaL_optinteger(L, 4, 0), w = luaL_optinteger(L, 5, d.w - x0), h = luaL_optinteger(L, 6, d.h - y0);
    if (x0 < 0 || y0 < 0 || w < 0 || h < 0 || x0 > d.w - w || y0 > d.h - h) return luaL_error(L, "Invalid rectangle dimensions.");
    Pixels *p = own(L, 1);
    lua_settop(L, 2);
    lua_getfield(L, 1, "_px");   /* keeps the pixels alive whatever the function does to the object */
    for (int y = y0; y < y0 + h; y++) for (int x = x0; x < x0 + w; x++) {
        uint32_t *at = &p->px[y * p->w + x];
        lua_pushvalue(L, 2);
        lua_pushinteger(L, x); lua_pushinteger(L, y);
        push_color(L, *at);
        lua_call(L, 6, 4);
        *at = color_at(L, 4);
        lua_settop(L, 3);
    }
    return 0;
}
static int l_paste(lua_State *L) {
    Data s = data_arg(L, 2);
    int dx = luaL_checkinteger(L, 3), dy = luaL_checkinteger(L, 4), sx = luaL_optinteger(L, 5, 0), sy = luaL_optinteger(L, 6, 0);
    int w = luaL_optinteger(L, 7, s.w - sx), h = luaL_optinteger(L, 8, s.h - sy);
    Pixels *d = own(L, 1);
    s = data_arg(L, 2);   /* the same object may be both */
    int x0 = 0, y0 = 0;
    if (-sx > x0) x0 = -sx;
    if (-dx > x0) x0 = -dx;
    if (-sy > y0) y0 = -sy;
    if (-dy > y0) y0 = -dy;
    if (w > s.w - sx) w = s.w - sx;
    if (w > d->w - dx) w = d->w - dx;
    if (h > s.h - sy) h = s.h - sy;
    if (h > d->h - dy) h = d->h - dy;
    if (w <= x0 || h <= y0) return 0;
    int up = s.own == d && dy > sy;   /* rows that overlap: from the last one */
    for (int i = y0; i < h; i++) {
        int y = up ? h - 1 - (i - y0) : i;
        uint32_t *to = &d->px[(dy + y) * d->w + dx];
        if (s.own) memmove(to + x0, &s.own->px[(sy + y) * s.w + sx + x0], (size_t)(w - x0) * 4);
        else for (int x = x0; x < w; x++) to[x] = pixel(&s, sx + x, sy + y);
    }
    return 0;
}
static int l_string(lua_State *L) {
    Data d = data_arg(L, 1);
    if (d.own) { lua_pushlstring(L, (const char *)d.own->px, (size_t)d.w * d.h * 4); return 1; }
    luaL_Buffer b;
    luaL_buffinit(L, &b);
    for (int y = 0; y < d.h; y++) for (int x = 0; x < d.w; x++) { uint32_t c = pixel(&d, x, y); luaL_addlstring(&b, (const char *)&c, 4); }
    luaL_pushresult(&b);
    return 1;
}
static int l_load(lua_State *L) {
    size_t len;
    const char *bytes = luaL_checklstring(L, 2, &len);
    Pixels *p = own(L, 1);
    if (len != (size_t)p->w * p->h * 4) return luaL_argerror(L, 2, "4 bytes per pixel expected");
    memcpy(p->px, bytes, len);
    return 0;
}
static int l_canvas(lua_State *L) {
    const struct Tex *t = luaL_checkudata(L, 2, "balatro.tex");
    int x = luaL_checkinteger(L, 3), y = luaL_checkinteger(L, 4);
    Pixels *p = own(L, 1);
    eng_canvas_read(t, x, y, p->w, p->h, p->px);
    return 0;
}
static int l_texture(lua_State *L) {
    Pixels *p = own(L, 1);
    return p->w > 0 && p->h > 0 ? eng_tex_new(L, (unsigned char *)p->px, p->w, p->h) : 0;
}

static int l_tex_write(lua_State *L) {
    struct Tex *t = luaL_checkudata(L, 1, "balatro.tex");
    int x = luaL_checkinteger(L, 3), y = luaL_checkinteger(L, 4), made = lua_toboolean(L, 5);
    const Pixels *p = own(L, 2);
    if (!made) {
        if (!eng_tex_unpack(L, 1)) return 0;
        t = lua_touserdata(L, -1);
    } else lua_pushvalue(L, 1);
    eng_tex_write(t, x, y, p->w, p->h, p->px);
    return 1;
}

static const luaL_Reg funcs[] = {
    {"pixels_get", l_get}, {"pixels_set", l_set}, {"pixels_map", l_map}, {"pixels_paste", l_paste}, {"pixels_string", l_string}, {"pixels_load", l_load},
    {"pixels_texture", l_texture}, {"pixels_canvas", l_canvas}, {"tex_write", l_tex_write}, {NULL, NULL}
};
/* with the module table on top of the stack, after "balatro.tex" exists */
void pixels_register(lua_State *L) {
    luaL_newmetatable(L, "native.pixels");
    px_meta = hvalue(L->top - 1);
    luaL_getmetatable(L, "balatro.tex");
    tex_meta = hvalue(L->top - 1);
    lua_createtable(L, K_COUNT, 0);
    for (int i = 0; i < K_COUNT; i++) {
        lua_pushstring(L, key_names[i]);
        K[i] = rawtsvalue(L->top - 1);
        lua_rawseti(L, -2, i + 1);
    }
    lua_setfield(L, LUA_REGISTRYINDEX, "native.pixels.keys");
    lua_pop(L, 2);
    luaL_register(L, NULL, funcs);
}
