/* love.graphics.draw for images, canvases and quads, and SpriteBatch, reading the Lua objects' fields directly.
 *
 * A sprite drawn through a Lua wrapper costs more in table reads and argument passing than in drawing. Here the whole call is one C
 * function: the fields come from the tables with a hash lookup on keys interned once (this file includes Lua's internal headers
 * and is tied to the Lua 5.1.5 in third_party/). A SpriteBatch keeps its sprites in C memory, already placed, so drawing one again
 * is a loop that never enters Lua.
 *
 * native.draw_object(Image, Canvas, Quad, other, Text) returns love.graphics.draw: Image, Canvas, Quad and Text are the metatables
 * of those objects, and other(object, ...) draws anything else, a Text without glyphs of its own included.
 * native.batch_new() returns the storage of a batch. The rest take the batch object, a table that holds it in _batch and the
 * texture's object in _image: batch_add(sb, [quad,] x, y, r, sx, sy, ox, oy) -> index, batch_set(sb, index, ...),
 * batch_clear(sb), batch_count(sb), batch_color(sb [, r, g, b, a]), batch_range(sb, first, count) with 0 for all, batch_draw(sb, x, y, r, sx, sy, ox, oy), batch_release(sb).
 * Over an array image, whose _layers are Image objects: batch_add_layer(sb, layer, [quad,] ...) -> index, batch_set_layer(sb, index, layer, [quad,] ...).
 * native.draw_calls() returns the sprites drawn since the last call, those of a batch or a ParticleSystem included. */
#define LUA_CORE
#include <stdlib.h>
#include <string.h>
#include "lua.h"
#include "lauxlib.h"
#include "luafield.h"
#include "sprite.h"

enum { K_tex, K_x, K_y, K_w, K_h, K_batch, K_image, K_text, K_layers, K_COUNT };
static const char *const key_names[K_COUNT] = { "_tex", "x", "y", "w", "h", "_batch", "_image", "_text", "_layers" };
static TString *K[K_COUNT];

static const Table *tex_meta, *batch_meta;
struct Tex *eng_tex_of(const Table *object) {
    const TValue *v = field(object, K[K_tex]);
    return ttisuserdata(v) && uvalue(v)->metatable == tex_meta ? (struct Tex *)(rawuvalue(v) + 1) : NULL;
}
void eng_quad_rect(lua_State *L, const Table *object, int arg, float *r) {
    for (int i = 0; i < 4; i++) {
        const TValue *v = field(object, K[K_x + i]);
        if (!ttisnumber(v)) luaL_argerror(L, arg, "a quad without a numeric viewport");
        r[i] = (float)nvalue(v);
    }
}

int text_draw(lua_State *L, const TValue *v, int arg);   /* text.c */
static int calls = 0;
void eng_count_sprites(int n) { calls += n; }
static int l_draw_calls(lua_State *L) { lua_pushinteger(L, calls); calls = 0; return 1; }

static int draw_any(lua_State *L) {
    const TValue *o = arg_at(L, 1);
    if (ttistable(o)) {
        const Table *object = hvalue(o), *mt = object->metatable;
        int canvas = mt == hvalue(&curr_func(L)->c.upvalue[1]);
        if (canvas || mt == hvalue(&curr_func(L)->c.upvalue[0])) {
            const TValue *q = arg_at(L, 2);
            int quad = ttistable(q) && hvalue(q)->metatable == hvalue(&curr_func(L)->c.upvalue[2]);
            struct Tex *t = eng_tex_of(object);
            float r[4] = { 0, 0, 0, 0 };
            if (!t) return canvas ? 0 : luaL_argerror(L, 1, "an image without a texture");   /* a canvas that got no memory draws nothing */
            if (quad) eng_quad_rect(L, hvalue(q), 2, r);
            else eng_tex_size(t, &r[2], &r[3]);
            float m[6];
            eng_place(L, quad ? 3 : 2, m);
            calls++;
            eng_draw_region(t, r, m, eng_color(1, 1, 1, 1));
            return 0;
        }
        if (mt && mt == hvalue(&curr_func(L)->c.upvalue[4]) && text_draw(L, field(object, K[K_text]), 2)) { calls++; return 0; }
    }
    int n = lua_gettop(L);
    lua_pushvalue(L, lua_upvalueindex(4));
    lua_insert(L, 1);
    lua_call(L, n, 0);
    return 0;
}
static int l_draw_object(lua_State *L) {
    for (int i = 1; i <= 3; i++) luaL_checktype(L, i, LUA_TTABLE);
    luaL_checktype(L, 4, LUA_TFUNCTION);
    luaL_checktype(L, 5, LUA_TTABLE);
    lua_settop(L, 5);
    lua_pushcclosure(L, draw_any, 5);
    return 1;
}

/* ---- SpriteBatch */
typedef struct { float rect[4], m[6], color[4]; int whole, colored, layer; } Sprite;   /* whole: the texture's full size when it is drawn; layer 0: a plain image */
typedef struct { Sprite *s; int n, cap; float color[4]; int colored, first, count; } Batch;   /* first 0: draw every sprite */

static int l_batch_new(lua_State *L) {
    Batch *b = lua_newuserdata(L, sizeof(Batch));
    memset(b, 0, sizeof *b);
    luaL_getmetatable(L, "native.batch");
    lua_setmetatable(L, -2);
    return 1;
}
static int batch_gc(lua_State *L) {
    Batch *b = luaL_checkudata(L, 1, "native.batch");
    free(b->s);
    memset(b, 0, sizeof *b);
    return 0;
}
static Batch *batch_arg(lua_State *L) {
    luaL_checktype(L, 1, LUA_TTABLE);
    const TValue *v = field(hvalue(L->base), K[K_batch]);
    if (!ttisuserdata(v) || uvalue(v)->metatable != batch_meta) luaL_argerror(L, 1, "SpriteBatch expected");
    return (Batch *)(rawuvalue(v) + 1);
}
static void sprite_from(lua_State *L, const Batch *b, int i, int layer, Sprite *s) {
    const TValue *q = arg_at(L, i);
    s->whole = !ttistable(q) || ttisnil(field(hvalue(q), K[K_x]));   /* a table without x is a Transform */
    if (!s->whole) eng_quad_rect(L, hvalue(q), i++, s->rect);
    eng_local(L, i, s->m);
    s->colored = b->colored;
    s->layer = layer;
    memcpy(s->color, b->color, sizeof s->color);
}
static int batch_append(lua_State *L, int arg, int layer) {
    Batch *b = batch_arg(L);
    Sprite s;
    sprite_from(L, b, arg, layer, &s);
    if (b->n == b->cap) {
        int cap = b->cap ? b->cap * 2 : 64;
        Sprite *grown = realloc(b->s, (size_t)cap * sizeof(Sprite));
        if (!grown) return luaL_error(L, "not enough memory for a SpriteBatch of %d sprites", cap);
        b->s = grown;
        b->cap = cap;
    }
    b->s[b->n++] = s;
    lua_pushinteger(L, b->n);
    return 1;
}
static int l_batch_add(lua_State *L) { return batch_append(L, 2, 0); }
static int l_batch_add_layer(lua_State *L) { return batch_append(L, 3, luaL_checkinteger(L, 2)); }
static int batch_replace(lua_State *L, int arg, int layer) {
    Batch *b = batch_arg(L);
    if (lua_type(L, 2) != LUA_TNUMBER) return 0;
    lua_Number id = lua_tonumber(L, 2);
    if (id < 1 || id > b->n) return 0;
    Sprite s;
    sprite_from(L, b, arg, layer, &s);
    b->s[(int)id - 1] = s;
    return 0;
}
static int l_batch_set(lua_State *L) { return batch_replace(L, 3, 0); }
static int l_batch_set_layer(lua_State *L) { return batch_replace(L, 4, luaL_checkinteger(L, 3)); }
static int l_batch_clear(lua_State *L) { batch_arg(L)->n = 0; return 0; }
static int l_batch_release(lua_State *L) {
    Batch *b = batch_arg(L);
    free(b->s);
    b->s = NULL;
    b->n = b->cap = 0;
    return 0;
}
static int l_batch_count(lua_State *L) { lua_pushinteger(L, batch_arg(L)->n); return 1; }
static int l_batch_color(lua_State *L) {
    Batch *b = batch_arg(L);
    b->colored = !lua_isnoneornil(L, 2);
    for (int i = 0; b->colored && i < 4; i++) b->color[i] = (float)(i == 3 ? luaL_optnumber(L, 5, 1) : luaL_checknumber(L, 2 + i));
    return 0;
}
static int l_batch_range(lua_State *L) {
    Batch *b = batch_arg(L);
    b->first = luaL_checkinteger(L, 2); b->count = luaL_checkinteger(L, 3);
    return 0;
}
static int l_batch_draw(lua_State *L) {
    Batch *b = batch_arg(L);
    const TValue *image = field(hvalue(L->base), K[K_image]);
    struct Tex *t = ttistable(image) ? eng_tex_of(hvalue(image)) : NULL;
    if (!t) return 0;
    float at[6], full[4] = { 0, 0, 0, 0 };
    eng_place(L, 2, at);
    eng_tex_size(t, &full[2], &full[3]);
    unsigned plain = eng_color(1, 1, 1, 1);
    int from = b->first > 0 ? b->first - 1 : 0, to = b->first > 0 && b->count < b->n - from ? from + b->count : b->n;
    const TValue *layers = field(hvalue(image), K[K_layers]);
    if (to > from) calls += to - from;
    for (int i = from; i < to; i++) {
        const Sprite *s = &b->s[i];
        const float *l = s->m;
        float m[6] = { at[0] * l[0] + at[2] * l[1], at[1] * l[0] + at[3] * l[1], at[0] * l[2] + at[2] * l[3], at[1] * l[2] + at[3] * l[3],
            at[0] * l[4] + at[2] * l[5] + at[4], at[1] * l[4] + at[3] * l[5] + at[5] };
        if (s->layer) {
            const TValue *layer = ttistable(layers) ? luaH_getnum(hvalue(layers), s->layer) : luaO_nilobject;
            t = ttistable(layer) ? eng_tex_of(hvalue(layer)) : NULL;
            if (!t) continue;
        }
        eng_draw_region(t, s->whole ? full : s->rect, m, s->colored ? eng_color(s->color[0], s->color[1], s->color[2], s->color[3]) : plain);
    }
    return 0;
}

static const luaL_Reg funcs[] = {
    {"draw_object", l_draw_object}, {"draw_calls", l_draw_calls}, {"batch_new", l_batch_new}, {"batch_add", l_batch_add}, {"batch_set", l_batch_set}, {"batch_add_layer", l_batch_add_layer}, {"batch_set_layer", l_batch_set_layer},
    {"batch_clear", l_batch_clear}, {"batch_release", l_batch_release}, {"batch_count", l_batch_count}, {"batch_color", l_batch_color}, {"batch_range", l_batch_range}, {"batch_draw", l_batch_draw}, {NULL, NULL}
};
/* with the module table on top of the stack, after "balatro.tex" exists */
void sprite_register(lua_State *L) {
    luaL_newmetatable(L, "native.batch");
    batch_meta = hvalue(L->top - 1);
    lua_pushcfunction(L, batch_gc);
    lua_setfield(L, -2, "__gc");
    luaL_getmetatable(L, "balatro.tex");
    tex_meta = hvalue(L->top - 1);
    lua_createtable(L, K_COUNT, 0);
    for (int i = 0; i < K_COUNT; i++) {
        lua_pushstring(L, key_names[i]);
        K[i] = rawtsvalue(L->top - 1);
        lua_rawseti(L, -2, i + 1);
    }
    lua_setfield(L, LUA_REGISTRYINDEX, "native.sprite.keys");
    lua_pop(L, 2);
    luaL_register(L, NULL, funcs);
}
