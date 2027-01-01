/* The Text object: text laid out once and drawn many times.
 *
 * Drawing a string walks it every time: characters, kerning pairs, line breaks, one call per colour. A Text keeps the result, a
 * list of glyphs with their pen positions, split in runs of one colour and one placement. Drawing it again is a loop over them.
 *
 * native.text_new(font) returns the storage; the Lua object keeps it in _text, and the font alive. With a second argument, a text,
 * it holds that and its width and lines are returned as well.
 * text_add(t, text, limit, align, line height, x, y, r, sx, sy, ox, oy) -> width, lines: text is a string, a number or a LÖVE
 *   coloured text; limit nil does not wrap; align is "center", "right", "justify", or anything else for left.
 * text_set(t, text) -> width, lines: that text alone, not wrapped. text_clear(t), text_font(t, font): the second also clears.
 * font_width_method(other) returns Font:getWidth: other(font, text) measures what is neither a string nor a number.
 * text_print(font, text, limit, align, line height, x, ...) draws any text without keeping anything.
 * font_printf(font, text, limit, align, line height, x, ...): text is a string or a number, align not "justify".
 * print_object(other) returns love.graphics.print: a string or a number in the font given to print_font goes straight to the
 *   glyphs; other(...) prints anything else, and everything while there is no such font.
 *
 * What print and printf draw again and again is kept as well, as are upright runs of a Text: see Stamps in text.h. */
#define LUA_CORE
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include "lua.h"
#include "lauxlib.h"
#include "luafield.h"
#include "sprite.h"
#include "text.h"

/* placed: m is not the identity. A run drawn upright twice in a row at one scale, sx and sy, gets stamps. */
typedef struct { float m[6], color[4]; int first, count, size; char placed, colored; float sx, sy; Stamps stamps; } Run;
typedef struct { struct Font *font; Run *runs; GlyphAt *glyphs; int nruns, cruns, nglyphs, cglyphs; unsigned version; } Text;

/* a text in one piece, with the colour each part of it has */
typedef struct { size_t end; float color[4]; int colored; } Span;
static char *flat; static size_t flat_cap;
static Span *spans; static int nspans, spans_cap;

static void *grow(lua_State *L, void *p, size_t size) {
    void *q = realloc(p, size);
    if (!q) luaL_error(L, "not enough memory for a text");
    return q;
}
static void span_add(lua_State *L, size_t end, const float *color, int colored) {
    if (nspans == spans_cap) { spans = grow(L, spans, (size_t)(spans_cap + 16) * sizeof(Span)); spans_cap += 16; }
    Span *s = &spans[nspans++];
    s->end = end; s->colored = colored;
    memcpy(s->color, color, sizeof s->color);
}
static const unsigned char *flatten(lua_State *L, int arg, size_t *len) {
    float color[4] = { 1, 1, 1, 1 };
    nspans = 0;
    if (!lua_istable(L, arg)) {
        const char *s = luaL_checklstring(L, arg, len);
        span_add(L, *len, color, 0);
        return (const unsigned char *)s;
    }
    int colored = 0; size_t n = 0;
    for (int i = 1, count = (int)lua_objlen(L, arg); i <= count; i++) {
        lua_rawgeti(L, arg, i);
        if (lua_istable(L, -1)) {
            for (int k = 0; k < 4; k++) {
                lua_rawgeti(L, -1, k + 1);
                color[k] = lua_isnil(L, -1) ? 1 : (float)luaL_checknumber(L, -1);
                lua_pop(L, 1);
            }
            colored = 1;
        } else if (lua_isstring(L, -1)) {
            size_t part; const char *s = lua_tolstring(L, -1, &part);
            if (n + part + 1 > flat_cap) { flat = grow(L, flat, n + part + 64); flat_cap = n + part + 64; }
            memcpy(flat + n, s, part);
            n += part;
            span_add(L, n, color, colored);
        }
        lua_pop(L, 1);
    }
    *len = n;
    if (!n) return (const unsigned char *)"";
    flat[n] = 0;
    return (const unsigned char *)flat;
}

/* ---- layout */
typedef struct { lua_State *L; Text *t; const float *m; int placed, span, blanks; Run *run; } Layout;   /* run NULL: the next glyph opens one */
static void put(Layout *o, int cp, float x, float y, size_t offset) {
    Text *t = o->t;
    while (o->span < nspans - 1 && offset >= spans[o->span].end) { o->span++; o->run = NULL; }
    if ((cp <= ' ' || cp == 0xA0) && !o->blanks) return;   /* nothing to draw */
    if (!o->run) {
        if (t->nruns == t->cruns) { int c = t->cruns ? t->cruns * 2 : 1; t->runs = grow(o->L, t->runs, (size_t)c * sizeof(Run)); t->cruns = c; }
        Run *r = o->run = &t->runs[t->nruns++];
        memcpy(r->m, o->m, sizeof r->m);
        memcpy(r->color, spans[o->span].color, sizeof r->color);
        r->colored = spans[o->span].colored; r->placed = o->placed;
        r->first = t->nglyphs; r->count = 0; r->size = -1;
        r->sx = r->sy = 0; memset(&r->stamps, 0, sizeof r->stamps);
    }
    GlyphAt *a = &t->glyphs[t->nglyphs++];
    a->g = NULL; a->cp = cp; a->x = x; a->y = y;
    o->run->count++;
}
/* where a line w wide starts, for 'c'entre, 'r'ight or left: on whole pixels, as in LÖVE */
static float indent(int side, float limit, float w) { return side == 'c' ? floorf((limit - w) / 2) : side == 'r' ? floorf(limit - w) : 0; }
static int side_of(const char *align) { return !strcmp(align, "center") ? 'c' : !strcmp(align, "right") ? 'r' : 'l'; }
/* adds the text at arg, followed by limit, alignment and line height, under m; returns its lines and gives its width */
static int layout(lua_State *L, Text *t, int arg, const float *m, int placed, float *width) {
    size_t len;
    const unsigned char *text = flatten(L, arg, &len), *s = text;
    int wrap = !lua_isnoneornil(L, arg + 1), lines = 0;
    float limit = wrap ? luaL_checknumber(L, arg + 1) : 0, best = 0, y, top, step;
    const char *align = luaL_optstring(L, arg + 2, "left");
    eng_font_lines(t->font, &top, &step);
    step = luaL_optnumber(L, arg + 3, step);
    if (len > (size_t)(t->cglyphs - t->nglyphs)) {
        size_t cap = t->nglyphs + len;
        t->glyphs = grow(L, t->glyphs, cap * sizeof(GlyphAt)); t->cglyphs = (int)cap;
    }
    Layout o = { L, t, m, placed, 0, eng_draws_blanks(t->font), NULL };
    if (wrap) {
        eng_wrap_room(L, len);
        for (; s; lines++) {
            float w, pen = 0; int prev = 0;
            y = top + lines * step;
            const unsigned char *at = s, *line = eng_wrap_line(t->font, &s, limit, &w);   /* at: the same place in the text, which may hold "\r" */
            if (w > best) best = w;
            float dx = indent(side_of(align), limit, w), gap = 0;
            if (!strcmp(align, "justify") && w < limit) {
                int blanks = 0;
                for (const unsigned char *c = line; *c; c++) blanks += *c == ' ';
                if (blanks) gap = (limit - w) / blanks;
            }
            while (*line) {
                const unsigned char *before = line;
                while (*at == '\r') at++;
                int cp = eng_utf8(&line);
                float x = eng_pen(t->font, &pen, &prev, cp);
                if (cp == ' ') {
                    if (o.blanks) put(&o, cp, x + dx, y, at - text);
                    if (gap) dx = floorf(pen + dx + gap) - pen;   /* a stretched blank ends on a whole pixel */
                } else put(&o, cp, x + dx, y, at - text);
                at += line - before;
            }
        }
    } else {
        float pen = 0; int prev = 0;
        y = top;
        for (lines = 1; *s; ) {
            size_t offset = s - text;
            int cp = eng_utf8(&s);
            if (cp == '\n') { if (pen > best) best = pen; pen = 0; prev = 0; y = top + lines++ * step; continue; }
            float x = eng_pen(t->font, &pen, &prev, cp);
            put(&o, cp, x, y, offset);
        }
        if (pen > best) best = pen;
    }
    *width = best;
    return lines;
}

static void empty(Text *t) {
    for (int i = 0; i < t->nruns; i++) free(t->runs[i].stamps.at);
    t->nruns = t->nglyphs = 0;
}
static void draw_runs(Text *t, const float *at) {
    unsigned plain = eng_color(1, 1, 1, 1);
    if (t->version != eng_font_version(t->font)) {
        t->version = eng_font_version(t->font);
        for (int i = 0; i < t->nruns; i++) {
            Run *r = &t->runs[i];
            free(r->stamps.at); memset(&r->stamps, 0, sizeof r->stamps);
            r->sx = r->sy = 0; r->size = -1;
        }
    }
    for (int i = 0; i < t->nruns; i++) {
        Run *r = &t->runs[i];
        const float *l = r->m, *m = at;
        float both[6];
        if (r->placed) {
            both[0] = at[0] * l[0] + at[2] * l[1]; both[1] = at[1] * l[0] + at[3] * l[1];
            both[2] = at[0] * l[2] + at[2] * l[3]; both[3] = at[1] * l[2] + at[3] * l[3];
            both[4] = at[0] * l[4] + at[2] * l[5] + at[4]; both[5] = at[1] * l[4] + at[3] * l[5] + at[5];
            m = both;
        }
        unsigned color = r->colored ? eng_color(r->color[0], r->color[1], r->color[2], r->color[3]) : plain;
        if (r->stamps.at && eng_stamps_draw(t->font, &r->stamps, m, color)) continue;
        if (m[1] == 0 && m[2] == 0) {
            int again = m[0] == r->sx && m[3] == r->sy;
            r->sx = m[0]; r->sy = m[3];
            if (again && eng_stamps_new(t->font, t->glyphs + r->first, r->count, &r->size, m, &r->stamps) && eng_stamps_draw(t->font, &r->stamps, m, color)) continue;
        }
        eng_draw_glyphs(t->font, t->glyphs + r->first, r->count, &r->size, m, color);
    }
}

/* ---- for Lua */
static const Table *text_meta;
static Text *text_arg(lua_State *L) { return luaL_checkudata(L, 1, "native.text"); }
/* draws the Text in v with the placement at arg; 0: v is not one */
int text_draw(lua_State *L, const TValue *v, int arg) {
    if (!ttisuserdata(v) || uvalue(v)->metatable != text_meta) return 0;
    Text *t = (Text *)(rawuvalue(v) + 1);
    float at[6];
    eng_place(L, arg, at);
    draw_runs(t, at);
    return 1;
}
static const float identity[6] = { 1, 0, 0, 1, 0, 0 };
static int push_size(lua_State *L, float w, int lines) { lua_pushnumber(L, w); lua_pushinteger(L, lines); return 2; }
static int l_text_new(lua_State *L) {
    lua_settop(L, 2);
    struct Font *f = eng_font(L, 1);
    Text *t = lua_newuserdata(L, sizeof(Text));
    memset(t, 0, sizeof *t);
    t->font = f;
    luaL_getmetatable(L, "native.text");
    lua_setmetatable(L, -2);
    if (lua_isnil(L, 2)) return 1;
    lua_insert(L, 1); lua_settop(L, 3); lua_remove(L, 2);   /* the storage, the text */
    float w; int lines = layout(L, t, 2, identity, 0, &w);
    lua_settop(L, 1);
    return 1 + push_size(L, w, lines);
}
static int text_gc(lua_State *L) {
    Text *t = text_arg(L);
    empty(t);
    free(t->runs); free(t->glyphs);
    t->runs = NULL; t->glyphs = NULL;
    t->nruns = t->cruns = t->nglyphs = t->cglyphs = 0;
    return 0;
}
static int l_text_clear(lua_State *L) { empty(text_arg(L)); return 0; }
static int l_text_font(lua_State *L) { text_arg(L)->font = eng_font(L, 2); return l_text_clear(L); }
static int l_text_set(lua_State *L) {
    Text *t = text_arg(L);
    float w;
    lua_settop(L, 2);
    empty(t);
    int lines = layout(L, t, 2, identity, 0, &w);
    return push_size(L, w, lines);
}
static int l_text_add(lua_State *L) {
    Text *t = text_arg(L);
    float m[6], w;
    eng_local(L, 6, m);
    int lines = layout(L, t, 2, m, memcmp(m, identity, sizeof m) != 0, &w);
    return push_size(L, w, lines);
}
static Text scratch;   /* laid out, drawn once and forgotten: its runs get no stamps */
static int l_text_print(lua_State *L) {
    float m[6], w;
    scratch.font = eng_font(L, 1);
    scratch.nruns = scratch.nglyphs = 0;
    eng_place(L, 6, m);
    layout(L, &scratch, 2, m, 0, &w);
    for (int i = 0; i < scratch.nruns; i++) eng_draw_glyphs(scratch.font, scratch.glyphs + scratch.runs[i].first, scratch.runs[i].count, &scratch.runs[i].size, m,
        eng_color(scratch.runs[i].color[0], scratch.runs[i].color[1], scratch.runs[i].color[2], scratch.runs[i].color[3]));
    return 0;
}

/* ---- print and printf. A game prints mostly what it printed in the last frame. A text seen for the second time is kept as stamps,
   found by the hash Lua already has for the string and compared; one that changes all the time costs a look at `seen`. */
#define KEPT 128          /* in pairs: a text has two places */
#define KEPT_TEXT 1024    /* the longest that is kept */
#define KEPT_BYTES 98304
typedef struct { const struct Font *font; unsigned hash; int len; float sx, sy, limit, step; int align; } Key;   /* align: 'l', 'c', 'r', or 0 for print */
typedef struct { Key key; Stamps stamps; char *text; unsigned frame; int bytes; } Kept;
static Kept kept[KEPT];
static int kept_bytes = 0;
static unsigned seen[256];
static void kept_free(Kept *k) {
    free(k->stamps.at); free(k->text);
    kept_bytes -= k->bytes;
    memset(k, 0, sizeof *k);
}
/* lays the string at index 2 out, with limit, align and line height after it, and keeps it in one of its two places */
static Kept *kept_new(lua_State *L, Kept *pair, const Key *key, const char *text, const float *m) {
    unsigned now = eng_frame();
    Kept *k = !pair[0].text ? &pair[0] : !pair[1].text || (int)(pair[1].frame - pair[0].frame) < 0 ? &pair[1] : &pair[0];
    if (k->text && now - k->frame < 2) return NULL;   /* still in use: taking its place would lay both out in every frame */
    int bytes = (int)(key->len * (1 + sizeof(Stamp)));
    if (kept_bytes + bytes > KEPT_BYTES) for (int i = 0; i < KEPT; i++) if (kept[i].text && now - kept[i].frame >= 2) kept_free(&kept[i]);
    if (kept_bytes + bytes > KEPT_BYTES) return NULL;
    if (k->text) kept_free(k);
    float w;
    scratch.font = (struct Font *)key->font;
    scratch.nruns = scratch.nglyphs = 0;
    layout(L, &scratch, 2, m, 0, &w);
    int size = -1, n = scratch.nruns ? scratch.runs[0].count : 0;
    k->text = malloc(key->len + 1);
    if (!k->text) return NULL;
    if (!eng_stamps_new(scratch.font, scratch.glyphs, n, &size, m, &k->stamps)) k->stamps.n = -1;   /* remembered, to not try in every frame */
    memcpy(k->text, text, key->len + 1);
    k->key = *key; k->bytes = bytes;
    kept_bytes += bytes;
    return k;
}
/* draws the string at index 2 as kept; 0: it is not */
static int kept_draw(lua_State *L, struct Font *f, float limit, float step, int align, const float *m) {
    if (m[1] != 0 || m[2] != 0) return 0;
    const TString *s = rawtsvalue(arg_at(L, 2));
    if (s->tsv.len > KEPT_TEXT || !s->tsv.len) return 0;
    Key key = { f, 0, (int)s->tsv.len, m[0], m[3], limit, step, align };
    union { float f; unsigned u; } sx = { m[0] }, sy = { m[3] }, wide = { limit };
    unsigned h = (s->tsv.hash ^ (unsigned)(uintptr_t)f >> 4) * 31 + sx.u + sy.u * 7 + wide.u * 3 + align;
    h ^= h >> 15;
    key.hash = h;
    Kept *pair = &kept[(h * 2) % KEPT], *k = NULL;
    for (int i = 0; i < 2 && !k; i++)
        if (pair[i].key.hash == h && pair[i].text && !memcmp(&pair[i].key, &key, sizeof key) && !memcmp(pair[i].text, getstr(s), key.len)) k = &pair[i];
    if (!k) {
        unsigned *before = &seen[(h >> 8) % 256];
        if (*before != h) { *before = h; return 0; }
        if (!(k = kept_new(L, pair, &key, getstr(s), m))) return 0;
    }
    k->frame = eng_frame();
    return k->stamps.n >= 0 && eng_stamps_draw(f, &k->stamps, m, eng_color(1, 1, 1, 1));
}
static struct Font *print_font = NULL; static int print_ref = LUA_NOREF;
static int l_print_font(lua_State *L) {
    struct Font *f = lua_isnoneornil(L, 1) ? NULL : eng_font(L, 1);
    luaL_unref(L, LUA_REGISTRYINDEX, print_ref); print_ref = LUA_NOREF;
    if (f) { lua_pushvalue(L, 1); print_ref = luaL_ref(L, LUA_REGISTRYINDEX); }
    print_font = f;
    return 0;
}
static int print_any(lua_State *L) {
    if (!print_font || !lua_isstring(L, 1)) {
        int n = lua_gettop(L);
        lua_pushvalue(L, lua_upvalueindex(1)); lua_insert(L, 1);
        lua_call(L, n, 0);
        return 0;
    }
    float m[6]; eng_place(L, 2, m);
    lua_settop(L, 1); lua_tostring(L, 1);
    lua_pushvalue(L, 1);   /* where kept_draw and layout look for it */
    if (kept_draw(L, print_font, 0, 0, 0, m)) return 0;
    eng_draw_text(print_font, (const unsigned char *)svalue(arg_at(L, 2)), m, 0, 0, eng_color(1, 1, 1, 1));
    return 0;
}
static int l_print_object(lua_State *L) {
    luaL_checktype(L, 1, LUA_TFUNCTION);
    lua_settop(L, 1);
    lua_pushcclosure(L, print_any, 1);
    return 1;
}
static int l_font_printf(lua_State *L) {
    struct Font *f = eng_font(L, 1);
    size_t len;
    const unsigned char *s = (const unsigned char *)luaL_checklstring(L, 2, &len);
    float limit = luaL_checknumber(L, 3), step = luaL_checknumber(L, 5), w, m[6];
    const char *align = luaL_optstring(L, 4, "left");
    int side = side_of(align);
    eng_place(L, 6, m);
    if (kept_draw(L, f, limit, step, side, m)) return 0;
    unsigned color = eng_color(1, 1, 1, 1);
    eng_wrap_room(L, len);
    for (int n = 0; s; n++) {
        const unsigned char *line = eng_wrap_line(f, &s, limit, &w);
        eng_draw_text(f, line, m, indent(side, limit, w), n * step, color);
    }
    return 0;
}

/* ---- Font:getWidth. Games measure the same few labels in every frame, so the last widths are kept: a string is found by the hash
   Lua already has for it, and compared. */
#define WIDTHS 128
#define WIDTH_TEXT 40
static struct { const struct Font *font; unsigned hash; float width; unsigned char len; char text[WIDTH_TEXT]; } widths[WIDTHS];
static const Table *font_meta;
static TString *key_f;
void text_forget(const struct Font *f) {
    for (int i = 0; i < WIDTHS; i++) if (widths[i].font == f) widths[i].font = NULL;
    for (int i = 0; i < KEPT; i++) if (kept[i].text && kept[i].key.font == f) kept_free(&kept[i]);
}
static int font_width_any(lua_State *L) {
    const TValue *self = arg_at(L, 1), *text = arg_at(L, 2);
    if (!ttisstring(text) && !ttisnumber(text)) {
        lua_settop(L, 2);
        lua_pushvalue(L, lua_upvalueindex(1)); lua_insert(L, 1);
        lua_call(L, 2, 1);
        return 1;
    }
    const TValue *u = ttistable(self) ? field(hvalue(self), key_f) : luaO_nilobject;
    if (!ttisuserdata(u) || uvalue(u)->metatable != font_meta) return luaL_argerror(L, 1, "Font expected");
    struct Font *f = (struct Font *)(rawuvalue(u) + 1);
    lua_tostring(L, 2);   /* a number becomes a string in place */
    const TString *s = rawtsvalue(arg_at(L, 2));
    size_t len = s->tsv.len;
    unsigned hash = s->tsv.hash, at = (hash ^ (unsigned)(uintptr_t)f >> 4) % WIDTHS;
    if (len > WIDTH_TEXT) { lua_pushnumber(L, eng_font_width(f, (const unsigned char *)getstr(s))); return 1; }
    if (widths[at].font != f || widths[at].hash != hash || widths[at].len != len || memcmp(widths[at].text, getstr(s), len)) {
        widths[at].width = eng_font_width(f, (const unsigned char *)getstr(s));
        widths[at].font = f; widths[at].hash = hash; widths[at].len = (unsigned char)len;
        memcpy(widths[at].text, getstr(s), len);
    }
    lua_pushnumber(L, widths[at].width);
    return 1;
}
static int l_font_width_method(lua_State *L) {
    luaL_checktype(L, 1, LUA_TFUNCTION);
    lua_settop(L, 1);
    lua_pushcclosure(L, font_width_any, 1);
    return 1;
}

static const luaL_Reg funcs[] = {
    {"font_width_method", l_font_width_method}, {"font_printf", l_font_printf}, {"print_object", l_print_object}, {"print_font", l_print_font},
    {"text_new", l_text_new}, {"text_set", l_text_set}, {"text_add", l_text_add}, {"text_clear", l_text_clear}, {"text_font", l_text_font}, {"text_print", l_text_print}, {NULL, NULL}
};
/* with the module table on top of the stack */
void text_register(lua_State *L) {
    print_font = NULL; print_ref = LUA_NOREF;
    luaL_newmetatable(L, "native.text");
    text_meta = hvalue(L->top - 1);
    lua_pushcfunction(L, text_gc);
    lua_setfield(L, -2, "__gc");
    lua_pop(L, 1);
    luaL_getmetatable(L, "balatro.font");
    font_meta = hvalue(L->top - 1);
    lua_pop(L, 1);
    lua_pushliteral(L, "_f");
    key_f = rawtsvalue(L->top - 1);
    luaL_ref(L, LUA_REGISTRYINDEX);   /* keeps the key */
    luaL_register(L, NULL, funcs);
}
