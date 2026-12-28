/* The particles of a ParticleSystem: emitted, moved and drawn without entering Lua per particle.
 *
 * The object (LOVE-WrapLua/core/particles.lua) keeps the settings in its fields, which are read in place when they are needed; the
 * storage is the userdata in its _particles field. native.particles_new() returns one. The rest take the object:
 * particles_emit(ps, n), particles_update(ps, dt), particles_draw(ps, x, y, r, sx, sy, ox, oy, kx, ky), particles_count(ps),
 * particles_clear(ps). They must do what the shared Lua versions do; tests/native_psp/particle_cases.lua runs on both. The random
 * numbers are the engine's own, so a system does not disturb the sequence of love.math.random. */
#define LUA_CORE
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <pspmath.h>
#include "lua.h"
#include "lauxlib.h"
#include "luafield.h"
#include "sprite.h"

#define MAX_STOPS 8
#define PI 3.14159265f

enum {
    K_particles, K_image, K_buffer, K_insert, K_active, K_rate, K_counter, K_lifetime, K_life, K_x, K_y, K_fromX, K_fromY,
    K_area, K_areaX, K_areaY, K_areaAngle, K_outward, K_lifeMin, K_lifeMax, K_direction, K_spread, K_speedMin, K_speedMax,
    K_ax1, K_ay1, K_ax2, K_ay2, K_radialMin, K_radialMax, K_tangentialMin, K_tangentialMax, K_dampingMin, K_dampingMax,
    K_sizes, K_sizeCount, K_sizeVariation, K_colors, K_colorCount, K_quads, K_rotationMin, K_rotationMax, K_spinStart, K_spinEnd,
    K_spinVariation, K_relative, K_ox, K_oy, K_COUNT
};
static const char *const key_names[K_COUNT] = {
    "_particles", "_image", "_buffer", "_insert", "_active", "_rate", "_counter", "_lifetime", "_life", "_x", "_y", "_fromX", "_fromY",
    "_area", "_areaX", "_areaY", "_areaAngle", "_outward", "_lifeMin", "_lifeMax", "_direction", "_spread", "_speedMin", "_speedMax",
    "_ax1", "_ay1", "_ax2", "_ay2", "_radialMin", "_radialMax", "_tangentialMin", "_tangentialMax", "_dampingMin", "_dampingMax",
    "_sizes", "_sizeCount", "_sizeVariation", "_colors", "_colorCount", "_quads", "_rotationMin", "_rotationMax", "_spinStart", "_spinEnd",
    "_spinVariation", "_relative", "_ox", "_oy"
};
static TString *K[K_COUNT];
static const Table *store_meta;

typedef struct {
    float x, y, vx, vy, life, lifetime, turn, spin1, spin2, size_from, size_span;
    float cx, cy, ax, ay, radial, tangential, damping;
    int forced;   /* the second line of fields counts */
} Particle;
typedef struct { Particle *p; int n, cap; } Store;

static uint32_t seed = 0x2545F491;
static float rnd(void) {   /* xorshift, [0, 1) */
    seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5;
    return (float)(seed >> 8) * (1.0f / 16777216.0f);
}
static inline float between(float a, float b) { return a == b ? a : a + rnd() * (b - a); }
static float normal(float deviation) { float r = sqrtf(-2 * logf(1 - rnd())); return r * vfpu_cosf(2 * PI * rnd()) * deviation; }

static int l_new(lua_State *L) {
    Store *s = lua_newuserdata(L, sizeof(Store));
    memset(s, 0, sizeof *s);
    luaL_getmetatable(L, "native.particles");
    lua_setmetatable(L, -2);
    return 1;
}
static int store_gc(lua_State *L) {
    Store *s = luaL_checkudata(L, 1, "native.particles");
    free(s->p);
    memset(s, 0, sizeof *s);
    return 0;
}
static Store *store_arg(lua_State *L, const Table **object) {
    const TValue *self = arg_at(L, 1);
    if (ttistable(self)) {
        const TValue *v = field(hvalue(self), K[K_particles]);
        *object = hvalue(self);
        if (ttisuserdata(v) && uvalue(v)->metatable == store_meta) return (Store *)(rawuvalue(v) + 1);
    }
    luaL_argerror(L, 1, "ParticleSystem expected");
    return NULL;
}
static inline float number_of(const Table *t, int key) { const TValue *v = field(t, K[key]); return ttisnumber(v) ? (float)nvalue(v) : 0; }
static inline int flag_of(const Table *t, int key) { const TValue *v = field(t, K[key]); return !l_isfalse(v); }
static void keep_number(const Table *t, int key, float x) { TValue *v = (TValue *)field(t, K[key]); if (ttisnumber(v)) setnvalue(v, x); }
static const char *text_of(const Table *t, int key) { const TValue *v = field(t, K[key]); return ttisstring(v) ? svalue(v) : ""; }

/* ---- emission */
typedef enum { NONE, UNIFORM, NORMAL, ELLIPSE, BORDER_ELLIPSE, BORDER_RECTANGLE } Area;
typedef enum { TOP, BOTTOM, RANDOM } Insert;
typedef struct {   /* the settings an emission reads */
    int buffer, outward, forced, turns, grown;   /* grown: particles put at the end so far */
    Insert insert;
    Area area;
    float x, y, from_x, from_y, area_x, area_y, area_c, area_s, life1, life2, direction, spread, speed1, speed2;
    float ax1, ay1, ax2, ay2, radial1, radial2, tangential1, tangential2, damping1, damping2, variation, turn1, turn2, spin1, spin2, spin_variation;
} Emission;

static void emission(const Table *t, Emission *e) {
    static const char *const areas[] = { "none", "uniform", "normal", "ellipse", "borderellipse", "borderrectangle" };
    const char *insert = text_of(t, K_insert), *area = text_of(t, K_area);
    e->buffer = (int)number_of(t, K_buffer);
    e->insert = *insert == 'b' ? BOTTOM : *insert == 'r' ? RANDOM : TOP;
    e->area = NONE;
    for (int i = 1; i <= BORDER_RECTANGLE; i++) if (!strcmp(area, areas[i])) e->area = i;
    if (e->area) {
        float angle = number_of(t, K_areaAngle);
        e->area_x = number_of(t, K_areaX); e->area_y = number_of(t, K_areaY);
        e->area_c = angle == 0 ? 1 : vfpu_cosf(angle); e->area_s = angle == 0 ? 0 : vfpu_sinf(angle);
        e->outward = flag_of(t, K_outward);
    }
    e->x = number_of(t, K_x); e->y = number_of(t, K_y); e->from_x = number_of(t, K_fromX); e->from_y = number_of(t, K_fromY);
    e->life1 = number_of(t, K_lifeMin); e->life2 = number_of(t, K_lifeMax);
    e->direction = number_of(t, K_direction); e->spread = number_of(t, K_spread);
    e->speed1 = number_of(t, K_speedMin); e->speed2 = number_of(t, K_speedMax);
    e->ax1 = number_of(t, K_ax1); e->ay1 = number_of(t, K_ay1); e->ax2 = number_of(t, K_ax2); e->ay2 = number_of(t, K_ay2);
    e->radial1 = number_of(t, K_radialMin); e->radial2 = number_of(t, K_radialMax);
    e->tangential1 = number_of(t, K_tangentialMin); e->tangential2 = number_of(t, K_tangentialMax);
    e->damping1 = number_of(t, K_dampingMin); e->damping2 = number_of(t, K_dampingMax);
    e->forced = e->ax1 != 0 || e->ay1 != 0 || e->ax2 != 0 || e->ay2 != 0 || e->radial1 != 0 || e->radial2 != 0 || e->tangential1 != 0
        || e->tangential2 != 0 || e->damping1 != 0 || e->damping2 != 0;
    e->variation = number_of(t, K_sizeVariation);
    e->turn1 = number_of(t, K_rotationMin); e->turn2 = number_of(t, K_rotationMax);
    e->spin1 = number_of(t, K_spinStart); e->spin2 = number_of(t, K_spinEnd); e->spin_variation = number_of(t, K_spinVariation);
    e->grown = 0;
}
/* where a particle starts, from the centre of the area and before the area is turned */
static void area_point(const Emission *e, float *dx, float *dy) {
    float x = e->area_x, y = e->area_y;
    switch (e->area) {
    case UNIFORM: *dx = between(-x, x); *dy = between(-y, y); break;
    case NORMAL: *dx = normal(x); *dy = normal(y); break;
    case ELLIPSE: {
        float a = between(-1, 1), b = between(-1, 1);
        *dx = x * a * sqrtf(1 - 0.5f * b * b); *dy = y * b * sqrtf(1 - 0.5f * a * a);
        break;
    }
    case BORDER_ELLIPSE: {
        float a = between(0, 2 * PI);
        *dx = vfpu_cosf(a) * x; *dy = vfpu_sinf(a) * y;
        break;
    }
    case BORDER_RECTANGLE: {
        float at = between(-2 * (x + y), 2 * (x + y)), side = 2 * y;
        if (at < -side) { *dx = at + side + x; *dy = -y; }
        else if (at < 0) { *dx = -x; *dy = at + y; }
        else if (at < side) { *dx = x; *dy = at - y; }
        else { *dx = at - side - x; *dy = y; }
        break;
    }
    default: *dx = *dy = 0;
    }
}
/* room for n more particles */
static void reserve(lua_State *L, Store *s, int n) {
    if (s->n + n <= s->cap) return;
    int cap = s->cap ? s->cap : 32;
    while (cap < s->n + n) cap *= 2;
    Particle *grown = realloc(s->p, (size_t)cap * sizeof(Particle));
    if (!grown) { luaL_error(L, "not enough memory for %d particles", cap); return; }
    s->p = grown; s->cap = cap;
}
/* one more particle, `part` of the way from the last position to the current one; there is room for it */
static void add(Store *s, Emission *e, float part) {
    Particle p;
    p.cx = e->from_x + (e->x - e->from_x) * part; p.cy = e->from_y + (e->y - e->from_y) * part;
    p.x = p.cx; p.y = p.cy;
    p.life = p.lifetime = between(e->life1, e->life2);
    float direction = e->spread != 0 ? e->direction + (rnd() - 0.5f) * e->spread : e->direction;
    if (e->area) {
        float dx, dy;
        area_point(e, &dx, &dy);
        float ox = e->area_c * dx - e->area_s * dy, oy = e->area_s * dx + e->area_c * dy;
        p.x += ox; p.y += oy;
        if (e->outward) direction += atan2f(oy, ox);
    }
    float speed = between(e->speed1, e->speed2);
    p.vx = speed == 0 ? 0 : vfpu_cosf(direction) * speed; p.vy = speed == 0 ? 0 : vfpu_sinf(direction) * speed;
    p.forced = e->forced;
    if (e->forced) {
        p.ax = between(e->ax1, e->ax2); p.ay = between(e->ay1, e->ay2);
        p.radial = between(e->radial1, e->radial2); p.tangential = between(e->tangential1, e->tangential2);
        p.damping = between(e->damping1, e->damping2);
    }
    p.size_from = 0; p.size_span = 1;
    if (e->variation != 0) { p.size_from = rnd() * e->variation; p.size_span = 1 - rnd() * e->variation - p.size_from; }
    p.turn = between(e->turn1, e->turn2);
    p.spin1 = e->spin1; p.spin2 = e->spin2;
    if (e->spin_variation != 0) {
        float a = e->spin2 / 2 * e->spin_variation, b = e->spin1 / 2 * e->spin_variation;
        p.spin1 = between(e->spin1 - a, e->spin1 + a); p.spin2 = between(e->spin2 - b, e->spin2 + b);
    }
    int at = s->n;
    if (e->insert == RANDOM) {
        at = (int)(rnd() * (s->n + 1));
        memmove(&s->p[at + 1], &s->p[at], (size_t)(s->n - at) * sizeof(Particle));
    }
    s->p[at] = p;
    s->n++; e->grown++;
}
static void reverse(Particle *p, int n) {
    for (int i = 0, k = n - 1; i < k; i++, k--) { Particle t = p[i]; p[i] = p[k]; p[k] = t; }
}
/* particles that go under the others were put at the end: the last one comes first, the older ones follow in their order */
static void settle(Store *s, const Emission *e) {
    if (e->insert != BOTTOM || !e->grown) return;
    reverse(s->p, s->n);
    reverse(s->p + e->grown, s->n - e->grown);
}

static int l_emit(lua_State *L) {
    const Table *t;
    Store *s = store_arg(L, &t);
    int n = (int)floorf((float)luaL_checknumber(L, 2));
    if (!flag_of(t, K_active)) return 0;
    Emission e;
    emission(t, &e);
    int room = e.buffer - s->n;
    if (n < 0 || n > room) n = room;   /* a negative count fills the buffer, as in LÖVE */
    if (n <= 0) return 0;
    reserve(L, s, n);
    while (n--) add(s, &e, 1);
    settle(s, &e);
    return 0;
}
static int l_count(lua_State *L) { const Table *t; lua_pushinteger(L, store_arg(L, &t)->n); return 1; }
static int l_clear(lua_State *L) { const Table *t; store_arg(L, &t)->n = 0; return 0; }

/* ---- update */
static void move(Store *s, float dt) {
    Particle *to = s->p;
    for (Particle *p = s->p, *end = s->p + s->n; p < end; p++) {
        float life = p->life - dt;
        if (life <= 0) continue;
        if (to != p) *to = *p;
        to->life = life;
        if (to->forced) {
            float dx = to->x - to->cx, dy = to->y - to->cy, length = dx * dx + dy * dy, slow = 1 / (1 + to->damping * dt);
            if (length > 0) { length = 1 / sqrtf(length); dx *= length; dy *= length; }
            to->vx = (to->vx + (dx * to->radial - dy * to->tangential + to->ax) * dt) * slow;
            to->vy = (to->vy + (dy * to->radial + dx * to->tangential + to->ay) * dt) * slow;
        }
        to->x += to->vx * dt; to->y += to->vy * dt;
        if (to->spin1 != 0 || to->spin2 != 0) {
            float t = 1 - life / to->lifetime;
            to->turn += (to->spin1 * (1 - t) + to->spin2 * t) * dt;
        }
        to++;
    }
    s->n = to - s->p;
}
static int l_update(lua_State *L) {
    const Table *t;
    Store *s = store_arg(L, &t);
    float dt = luaL_checknumber(L, 2);
    if (dt == 0) return 0;
    move(s, dt);
    if (flag_of(t, K_active)) {
        float rate = number_of(t, K_rate), life = number_of(t, K_life) - dt, lifetime = number_of(t, K_lifetime);
        if (rate > 0) {
            float each = 1 / rate, counter = number_of(t, K_counter) + dt, total = counter - each;
            if (counter > each) {
                Emission e;
                emission(t, &e);
                int room = e.buffer - s->n, due = total * rate < room ? (int)(total * rate) + 2 : room;
                if (room > 0) reserve(L, s, due < room ? due : room);
                while (counter > each) {
                    if (s->n < e.buffer && s->n < s->cap) add(s, &e, 1 - (counter - each) / total);
                    else if (s->n >= e.buffer) { counter = fmodf(counter, each); break; }
                    counter -= each;
                }
                settle(s, &e);
            }
            keep_number(t, K_counter, counter);
        }
        if (lifetime != -1 && life < 0) {   /* as ParticleSystem:stop */
            setbvalue((TValue *)field(t, K[K_active]), 0);
            keep_number(t, K_counter, 0);
            life = lifetime;
        }
        keep_number(t, K_life, life);
    }
    keep_number(t, K_fromX, number_of(t, K_x)); keep_number(t, K_fromY, number_of(t, K_y));
    return 0;
}

/* ---- drawing */
/* a curve: `n` stops of `width` numbers in the array of a field; 0 stops when it is not set */
static int curve(const Table *t, int key, int count, int width, float *v) {
    const TValue *stops = field(t, K[key]);
    int n = (int)number_of(t, count);
    if (!ttistable(stops) || n < 1 || n > MAX_STOPS || hvalue(stops)->sizearray < n * width) return 0;
    for (int i = 0; i < n * width; i++) { const TValue *x = &hvalue(stops)->array[i]; v[i] = ttisnumber(x) ? (float)nvalue(x) : 0; }
    return n;
}
static void sample(const float *v, int n, int width, float t, float *out) {
    float pos = t * (n - 1);
    int i = (int)pos;
    if (i >= n - 1) { memcpy(out, v + (n - 1) * width, (size_t)width * sizeof(float)); return; }
    for (int k = 0; k < width; k++) {
        float a = v[i * width + k];
        out[k] = a + (v[(i + 1) * width + k] - a) * (pos - i);
    }
}
static int l_draw(lua_State *L) {
    const Table *t;
    Store *s = store_arg(L, &t);
    const TValue *image = field(t, K[K_image]), *quads = field(t, K[K_quads]);
    struct Tex *tex = ttistable(image) ? eng_tex_of(hvalue(image)) : NULL;
    float at[6], sizes[MAX_STOPS], colors[MAX_STOPS * 4], rect[4] = { 0, 0, 0, 0 }, ox = number_of(t, K_ox), oy = number_of(t, K_oy);
    if (!tex) return 0;
    eng_place(L, 2, at);
    eng_tex_size(tex, &rect[2], &rect[3]);
    int ns = curve(t, K_sizes, K_sizeCount, 1, sizes), nc = curve(t, K_colors, K_colorCount, 4, colors), relative = flag_of(t, K_relative);
    int nq = ttistable(quads) ? luaH_getn(hvalue(quads)) : 0, shown = -1;
    unsigned color = eng_color(1, 1, 1, 1);
    for (int i = 0; i < s->n; i++) {
        const Particle *p = &s->p[i];
        float life = p->life < p->lifetime ? 1 - p->life / p->lifetime : 0, size = 1, angle = p->turn, c = 1, d = 0;
        if (ns) sample(sizes, ns, 1, life > 0 ? p->size_from + life * p->size_span : 0, &size);
        if (nc) { float k[4]; sample(colors, nc, 4, life, k); color = eng_color(k[0], k[1], k[2], k[3]); }
        if (nq) {
            int q = (int)(life * nq);
            if (q >= nq) q = nq - 1;
            if (q != shown) {
                const TValue *quad = luaH_getnum(hvalue(quads), q + 1);
                if (!ttistable(quad)) return luaL_error(L, "a ParticleSystem with something else than a Quad in its quads");
                eng_quad_rect(L, hvalue(quad), 1, rect);
                shown = q;
            }
        }
        if (relative) angle += atan2f(p->vy, p->vx);
        if (angle != 0) { c = vfpu_cosf(angle); d = vfpu_sinf(angle); }
        c *= size; d *= size;
        float x = p->x - (c * ox - d * oy), y = p->y - (d * ox + c * oy);
        float m[6] = { at[0] * c + at[2] * d, at[1] * c + at[3] * d, at[2] * c - at[0] * d, at[3] * c - at[1] * d,
            at[0] * x + at[2] * y + at[4], at[1] * x + at[3] * y + at[5] };
        eng_draw_region(tex, rect, m, color);
    }
    eng_count_sprites(s->n);
    return 0;
}

static const luaL_Reg funcs[] = {
    {"particles_new", l_new}, {"particles_emit", l_emit}, {"particles_update", l_update}, {"particles_draw", l_draw},
    {"particles_count", l_count}, {"particles_clear", l_clear}, {NULL, NULL}
};
/* with the module table on top of the stack */
void particles_register(lua_State *L) {
    luaL_newmetatable(L, "native.particles");
    store_meta = hvalue(L->top - 1);
    lua_pushcfunction(L, store_gc);
    lua_setfield(L, -2, "__gc");
    lua_pop(L, 1);
    lua_createtable(L, K_COUNT, 0);
    for (int i = 0; i < K_COUNT; i++) {
        lua_pushstring(L, key_names[i]);
        K[i] = rawtsvalue(L->top - 1);
        lua_rawseti(L, -2, i + 1);
    }
    lua_setfield(L, LUA_REGISTRYINDEX, "native.particles.keys");
    luaL_register(L, NULL, funcs);
}
