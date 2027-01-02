/* Pixel shaders that change colours. LOVE-WrapLua/core/glsl.lua turns GLSL into the operations below; they run on the CPU for the 16 or 256
 * colours of a palette, not for every pixel, and the GE draws with the palette that comes out.
 *
 * native.shader_new(program) -> shader, shader_set([shader]), shader_send(shader, slot, size, count, columns, ...),
 * shader_image(shader, number, texture), shader_run(shader, r, g, b, a [, cr, cg, cb, ca]) -> r, g, b, a (for tests). */
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <malloc.h>
#include <pspkernel.h>
#include "lua.h"
#include "lauxlib.h"
#include "shader.h"

/* in the order of OPS in core/glsl.lua */
enum { ADD, SUB, MUL, DIV, MIN, MAX, POW, LT, LE, EQ, SEL, FLOOR, ABS, SIGN, SQRT, EXP, LOG, SIN, COS, TAN, ASIN, ACOS, ATAN, ATAN2, TEX, CH, OPS };
enum { RUN = 32, REGISTERS = 120, IMAGES = 8 };   /* RUN: colours at a time, so that all the registers fit in the data cache */
typedef struct { unsigned short op, to, a, b, c; } Op;
struct Shader {
    int scalars, uniforms, registers, once, each, images;
    unsigned short out[4];
    unsigned fixed;
    int mixed, cuts, stale;
    uint64_t serial, key;                    /* key: of the program and the numbers it was sent */
    const struct Tex *image[IMAGES];
    float *numbers;                          /* the scalars: 4 of the colour, the uniforms, constants, results of `once` */
    Op *ops;
};
const Shader *shader_now = NULL;
static float registers[REGISTERS][RUN] __attribute__((aligned(64)));
static float bytes[256];                     /* 0 to 1 */

static inline float choose(float c, float a, float b) { return c != 0 ? a : b; }
static inline float power(float a, float b) { return a > 0 ? powf(a, b) : 0; }
static void run(const Shader *s, const Op *op, int ops, int n) {
    for (const Op *end = op + ops; op < end; op++) {
        #define AT(i) ((i) < s->scalars ? s->numbers + (i) : registers[(i) - s->scalars])
        #define STEP(i) ((i) >= s->scalars)
        float *d = AT(op->to);
        const float *a = AT(op->a), *b = AT(op->b), *c = AT(op->c);
        const int sa = STEP(op->a), sb = STEP(op->b), sc = STEP(op->c);
        #define EACH(value) for (int i = 0; i < n; i++, a += sa, b += sb) d[i] = (value); break
        switch (op->op) {
            case ADD: EACH(*a + *b);
            case SUB: EACH(*a - *b);
            case MUL: EACH(*a * *b);
            case DIV: EACH(*b == 0 ? 0 : *a / *b);
            case MIN: EACH(*a < *b ? *a : *b);
            case MAX: EACH(*a > *b ? *a : *b);
            case POW: EACH(power(*a, *b));
            case LT: EACH(*a < *b ? 1.0f : 0.0f);
            case LE: EACH(*a <= *b ? 1.0f : 0.0f);
            case EQ: EACH(*a == *b ? 1.0f : 0.0f);
            case SEL: for (int i = 0; i < n; i++, a += sa, b += sb, c += sc) d[i] = choose(*a, *b, *c); break;
            case FLOOR: EACH(floorf(*a));
            case ABS: EACH(fabsf(*a));
            case SIGN: EACH(*a > 0 ? 1.0f : *a < 0 ? -1.0f : 0.0f);
            case SQRT: EACH(*a > 0 ? sqrtf(*a) : 0);
            case EXP: EACH(expf(*a));
            case LOG: EACH(*a > 0 ? logf(*a) : 0);
            case SIN: EACH(sinf(*a));
            case COS: EACH(cosf(*a));
            case TAN: EACH(tanf(*a));
            case ASIN: EACH(asinf(*a < -1 ? -1 : *a > 1 ? 1 : *a));
            case ACOS: EACH(acosf(*a < -1 ? -1 : *a > 1 ? 1 : *a));
            case ATAN: EACH(atanf(*a));
            case ATAN2: EACH(atan2f(*a, *b));
            case TEX: {                       /* a colour in the bits of the number; CH takes a channel out of it */
                const struct Tex *t = s->image[(int)*c];
                for (int i = 0; i < n; i++, a += sa, b += sb) { unsigned v = eng_tex_sample(t, *a, *b); memcpy(&d[i], &v, 4); }
                break;
            }
            case CH: {
                int shift = (int)*b * 8;
                for (int i = 0; i < n; i++, a += sa) { unsigned v; memcpy(&v, a, 4); d[i] = bytes[v >> shift & 255]; }
                break;
            }
        }
    }
}
static void begin(const Shader *s, unsigned color) {
    for (int i = 0; i < 4; i++) s->numbers[i] = bytes[color >> i * 8 & 255];
    run(s, s->ops, s->once, 1);
}
/* n, at most RUN, colours; `out` gets four numbers for each, that may be below 0 or over 1. After begin(). */
static void colors(const Shader *s, const uint32_t *in, int n, float *out) {
    for (int k = 0; k < 4; k++) for (int i = 0; i < n; i++) registers[k][i] = bytes[in[i] >> k * 8 & 255];
    run(s, s->ops + s->once, s->each, n);
    for (int k = 0; k < 4; k++) {
        const float *from = AT(s->out[k]);
        const int step = STEP(s->out[k]);
        for (int i = 0; i < n; i++, from += step) out[i * 4 + k] = *from;
    }
}
static unsigned byte(float v) { return v > 0 ? v < 1 ? (unsigned)(v * 255 + 0.5f) : 255 : 0; }
static uint32_t packed(const float *c) { return byte(c[3]) << 24 | byte(c[2]) << 16 | byte(c[1]) << 8 | byte(c[0]); }

int shader_cuts(void) { return shader_now && shader_now->cuts; }
int shader_mixed(void) { return shader_now->mixed; }
unsigned shader_fixed(void) { return shader_now->fixed; }

/* ---- the palettes that came out, kept from frame to frame */
#define KEPT 96
#define WHITE 0xFFFFFFFFu
typedef struct { const uint32_t *from; uint64_t key; unsigned color, round; int part; uint32_t *out; } Kept;   /* part: 0, or 1 to 7 of a sum */
static Kept kept[KEPT];
static int nkept = 0, last = 0;
static unsigned round_now = 1;               /* the GE may read what was handed out in this one */
void shader_ge_done(void) { round_now++; }
void shader_forget(const uint32_t *from) { for (int i = 0; i < nkept; i++) if (!from || kept[i].from == from) kept[i].from = NULL; }

static uint64_t key_of(const Shader *now) {
    Shader *s = (Shader *)now;
    if (s->stale) {
        uint64_t h = s->serial * 0x9E3779B97F4A7C15ull;
        uint32_t v;
        for (int i = 0; i < s->uniforms; i++) { memcpy(&v, &s->numbers[4 + i], 4); h = (h ^ v) * 0x100000001B3ull; h ^= h >> 29; }
        for (int i = 0; i < s->images; i++) { h = (h ^ eng_tex_serial(s->image[i])) * 0x100000001B3ull; h ^= h >> 29; }
        s->key = h; s->stale = 0;
    }
    return s->key;
}
static Kept *find(const uint32_t *from, uint64_t key, unsigned color, int part) {
    for (int i = 0; i < nkept; i++) {
        Kept *k = &kept[last];
        if (k->from == from && k->key == key && k->color == color && k->part == part) { k->round = round_now; return k; }
        if (++last >= nkept) last = 0;
    }
    return NULL;
}
/* Where a new palette goes: in place of the one not used for the longest time. NULL: there is no memory, or the GE may still read them all. */
static Kept *place(const uint32_t *from, uint64_t key, unsigned color, int part) {
    Kept *k = NULL;
    for (int i = 0; i < nkept; i++) if (kept[i].round != round_now && (!k || !kept[i].from || (k->from && kept[i].round < k->round))) k = &kept[i];
    if (nkept < KEPT && (!k || (k->from && nkept < 16))) {
        uint32_t *out = memalign(64, 256 * 4);
        if (out) { k = &kept[nkept++]; k->out = out; }
    }
    if (!k) return NULL;
    k->from = from; k->key = key; k->color = color; k->part = part; k->round = round_now;
    last = k - kept;
    return k;
}
const uint32_t *shader_palette(const uint32_t *from, int n, unsigned color) {
    const Shader *s = shader_now;
    uint64_t key = key_of(s);
    Kept *k = find(from, key, color, 0);
    if (k) return k->out;
    k = place(from, key, color, 0);
    uint32_t *out = k ? k->out : eng_list_memory((n > 16 ? 256 : 16) * 4);
    float c[RUN * 4];
    begin(s, color);
    for (int at = 0; at < n; at += RUN) {
        int m = n - at < RUN ? n - at : RUN;
        colors(s, from + at, m, c);
        for (int i = 0; i < m; i++) out[at + i] = packed(c + i * 4);
    }
    if (k) sceKernelDcacheWritebackRange(out, 256 * 4);
    return out;
}
unsigned shader_color(unsigned color) {
    static uint64_t key; static unsigned from, to;
    const Shader *s = shader_now;
    if (key_of(s) == key && from == color) return to;
    uint32_t white = WHITE; float c[4];
    begin(s, color);
    colors(s, &white, 1, c);
    key = s->key; from = color;
    return to = packed(c);
}

/* ---- as a sum, for textures of 4 bytes per pixel that change all the time: canvases */
static const uint32_t parts = 0;                /* its address stands for the colours these come from */
static int splits(const Shader *s, float table[4][256][4]) {
    uint32_t in[RUN]; float out[RUN * 4];
    for (int ch = 0; ch < 4; ch++) for (int at = 0; at < 256; at += RUN) {
        for (int i = 0; i < RUN; i++) in[i] = ch < 3 ? 0xFF000000u | (unsigned)(at + i) << ch * 8 : (unsigned)(at + i) << 24;
        colors(s, in, RUN, table[ch][at]);
    }
    /* does the sum hold where several channels are not 0? */
    unsigned seed = 1;
    for (int i = 0; i < RUN; i++) {
        seed = seed * 1103515245u + 12345u;
        in[i] = 0xFF000000u | (i < 8 ? (i & 1) * 0xFFu | (i >> 1 & 1) * 0xFF00u | (i >> 2 & 1) * 0xFF0000u : seed >> 8);
    }
    colors(s, in, RUN, out);
    for (int i = 0; i < RUN; i++) for (int k = 0; k < 4; k++) {
        float sum = -2 * table[0][0][k];
        for (int ch = 0; ch < 3; ch++) sum += table[ch][in[i] >> ch * 8 & 255][k];
        if (abs((int)byte(sum) - (int)byte(out[i * 4 + k])) > 2) return 0;
    }
    return 1;
}
int shader_split(unsigned color, const uint32_t *out[7]) {
    const Shader *s = shader_now;
    uint64_t key = key_of(s);
    static uint64_t bad;                     /* the last one that was no sum */
    static unsigned bad_color;
    if (bad == key && bad_color == color) return 0;
    Kept *k = find(&parts, key, color, 1);
    int all = k != NULL;
    if (k) out[0] = k->out;
    for (int i = 1; i < 7 && all; i++) {
        k = find(&parts, key, color, i + 1);
        if (!k) all = 0; else out[i] = k->out[0] == 1 ? NULL : k->out;   /* 1: nothing, see below */
    }
    if (all) return 1;
    float (*table)[256][4] = malloc(4 * sizeof *table);
    if (!table) return 0;
    begin(s, color);
    if (!splits(s, table)) { bad = key; bad_color = color; free(table); return 0; }
    const float *zero = table[0][0];
    unsigned full = byte(table[3][255][3]);
    int ok = 1;
    for (int i = 0; i < 7 && ok; i++) {
        k = place(&parts, key, color, i + 1);
        if (!k) { ok = 0; break; }
        int any = 0, ch = i ? (i - 1) % 3 : 3;
        for (int v = 0; v < 256; v++) {
            const float *c = table[ch][v];
            float part[4] = { 0 };
            if (i == 0) memcpy(part, c, sizeof part);
            else for (int j = 0; j < 3; j++) part[j] = i > 3 ? zero[j] - c[j] : c[j] - zero[j];
            uint32_t p = packed(part);
            if (i && p) { p |= full << 24; any = 1; }   /* a pixel that adds nothing keeps alpha 0, for a canvas that is drawn to */
            k->out[v] = p;
        }
        if (i && !any) k->out[0] = 1;
        sceKernelDcacheWritebackRange(k->out, 256 * 4);
        out[i] = i && !any ? NULL : k->out;
    }
    free(table);
    return ok;
}

/* ---- from Lua */
#define TYPE "native.shader"
static Shader *shader_at(lua_State *L, int i) { return luaL_checkudata(L, i, TYPE); }
static int length(lua_State *L, int at, const char *name) { lua_getfield(L, at, name); int n = (int)lua_objlen(L, -1); lua_pop(L, 1); return n; }
static int whole(lua_State *L, int at, const char *name) { lua_getfield(L, at, name); int n = lua_isboolean(L, -1) ? lua_toboolean(L, -1) : (int)lua_tointeger(L, -1); lua_pop(L, 1); return n; }
static void read_ops(lua_State *L, const char *name, Op *to, int n) {
    lua_getfield(L, 1, name);
    unsigned short *at = &to->op;
    for (int i = 0; i < n * 5; i++) { lua_rawgeti(L, -1, i + 1); at[i] = (unsigned short)lua_tointeger(L, -1); lua_pop(L, 1); }
    lua_pop(L, 1);
}
static int l_new(lua_State *L) {
    static uint64_t serial = 0;
    luaL_checktype(L, 1, LUA_TTABLE);
    int scalars = length(L, 1, "scalars"), once = length(L, 1, "once") / 5, each = length(L, 1, "each") / 5, regs = whole(L, 1, "registers"), images = whole(L, 1, "images");
    if (regs > REGISTERS || images > IMAGES) return luaL_error(L, "shader_new: too large");
    Shader *s = lua_newuserdata(L, sizeof *s + scalars * sizeof(float) + (once + each) * sizeof(Op));
    memset(s, 0, sizeof *s);
    s->numbers = (float *)(s + 1); s->ops = (Op *)(s->numbers + scalars);
    s->scalars = scalars; s->once = once; s->each = each; s->registers = regs; s->images = images;
    s->uniforms = whole(L, 1, "uniforms");
    s->serial = ++serial; s->stale = 1;
    s->cuts = whole(L, 1, "discards");
    read_ops(L, "once", s->ops, once); read_ops(L, "each", s->ops + once, each);
    lua_getfield(L, 1, "scalars");
    for (int i = 0; i < scalars; i++) { lua_rawgeti(L, -1, i + 1); s->numbers[i] = (float)lua_tonumber(L, -1); lua_pop(L, 1); }
    lua_getfield(L, 1, "out"); lua_getfield(L, 1, "follow");
    for (int i = 0; i < 4; i++) {
        lua_rawgeti(L, -2, i + 1); s->out[i] = (unsigned short)lua_tointeger(L, -1); lua_pop(L, 1);
        lua_rawgeti(L, -1, i + 1);
        const char *follow = luaL_checkstring(L, -1);
        if (*follow == 'f') s->fixed |= 0xFFu << i * 8; else if (*follow == 'm') s->mixed = 1;
        lua_pop(L, 1);
    }
    lua_pop(L, 3);
    for (int i = 0; i < 256; i++) bytes[i] = (float)i / 255.0f;
    luaL_getmetatable(L, TYPE); lua_setmetatable(L, -2);
    return 1;
}
/* An image of the shader that was not sent, or whose pixels cannot be read: things are drawn as they are. */
static int complete(const Shader *s) {
    for (int i = 0; i < s->images; i++) if (!s->image[i] || !eng_tex_can_sample(s->image[i])) return 0;
    return 1;
}
static void use(const Shader *s) {
    if (s && !complete(s)) s = NULL;
    if (s == shader_now) return;
    eng_shader_changes(s && s->cuts);
    shader_now = s;
}
static const Shader *wanted = NULL;          /* what shader_set was given; it is used once it is complete */
static int l_set(lua_State *L) {
    wanted = lua_isnoneornil(L, 1) ? NULL : shader_at(L, 1);
    use(wanted);
    return 0;
}
static int l_gc(lua_State *L) {
    const Shader *s = shader_at(L, 1);
    if (s == wanted) { wanted = NULL; use(NULL); }
    return 0;
}
/* shader_send(shader, slot, size, count, columns, ...): a value for each element: a number, a boolean, or a table of them. For a matrix a
   table of numbers, or of rows; "column" before the first says that they are columns. */
static int l_send(lua_State *L) {
    Shader *s = shader_at(L, 1);
    int slot = luaL_checkinteger(L, 2), size = luaL_checkinteger(L, 3), count = luaL_checkinteger(L, 4), columns = luaL_checkinteger(L, 5);
    int given = lua_gettop(L) - 5, by_column = 0;
    if (slot < 4 || size < 1 || size > 16 || slot + size * count > 4 + s->uniforms) return luaL_error(L, "shader_send: bad slot");
    if (columns && lua_type(L, 6) == LUA_TSTRING) { by_column = !strcmp(lua_tostring(L, 6), "column"); lua_remove(L, 6); given--; }
    for (int n = 0; n < count && n < given; n++) {
        float v[16];
        int arg = 6 + n;
        #define VALUE(at) (lua_isboolean(L, at) ? (float)lua_toboolean(L, at) : (float)luaL_checknumber(L, at))
        if (size == 1 && !lua_istable(L, arg)) v[0] = VALUE(arg);
        else {
            luaL_checktype(L, arg, LUA_TTABLE);
            lua_rawgeti(L, arg, 1);
            int nested = columns && lua_istable(L, -1);
            lua_pop(L, 1);
            for (int i = 0; i < size; i++) {
                if (nested) { lua_rawgeti(L, arg, i / columns + 1); luaL_checktype(L, -1, LUA_TTABLE); lua_rawgeti(L, -1, i % columns + 1); lua_remove(L, -2); }
                else lua_rawgeti(L, arg, i + 1);
                if (lua_isnil(L, -1)) return luaL_error(L, "bad argument #%d to 'send' (table with %d numbers expected)", n + 2, size);
                v[columns && !by_column ? i % columns * columns + i / columns : i] = VALUE(-1);
                lua_pop(L, 1);
            }
        }
        float *to = s->numbers + slot + n * size;
        if (!memcmp(to, v, size * sizeof(float))) continue;
        if (s == shader_now) eng_shader_changes(s->cuts);
        memcpy(to, v, size * sizeof(float));
        s->stale = 1;
    }
    return 0;
}
static int l_image(lua_State *L) {
    Shader *s = shader_at(L, 1);
    int i = luaL_checkinteger(L, 2);
    const struct Tex *t = lua_isnoneornil(L, 3) ? NULL : luaL_checkudata(L, 3, "balatro.tex");
    if (i < 0 || i >= s->images) return luaL_error(L, "shader_image: bad number");
    if (s->image[i] == t) return 0;
    if (s == shader_now) eng_shader_changes(s->cuts);
    s->image[i] = t; s->stale = 1;
    if (s == wanted) use(s);
    return 0;
}
static int l_run(lua_State *L) {
    const Shader *s = shader_at(L, 1);
    float in[8], out[4];
    for (int i = 0; i < 8; i++) in[i] = (float)luaL_optnumber(L, i + 2, 1);
    uint32_t color = packed(in);
    begin(s, packed(in + 4));
    colors(s, &color, 1, out);
    for (int i = 0; i < 4; i++) lua_pushnumber(L, out[i]);
    return 4;
}
static const luaL_Reg funcs[] = { {"shader_new", l_new}, {"shader_set", l_set}, {"shader_send", l_send}, {"shader_image", l_image}, {"shader_run", l_run}, {NULL, NULL} };
/* with the module table on top of the stack */
void shader_register(lua_State *L) {
    wanted = shader_now = NULL;
    luaL_newmetatable(L, TYPE); lua_pushcfunction(L, l_gc); lua_setfield(L, -2, "__gc"); lua_pop(L, 1);
    luaL_register(L, NULL, funcs);
}
