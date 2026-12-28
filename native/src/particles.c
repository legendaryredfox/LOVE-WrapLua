/* The particles of a ParticleSystem: emitted, moved and drawn without entering Lua per particle.
 *
 * The object (LOVE-WrapLua/core/particles.lua) keeps the settings in its fields, which are read once per call; the storage is the
 * userdata in its _particles field. native.particles_new() returns one. The rest take the object: particles_emit(ps, n),
 * particles_update(ps, dt), particles_draw(ps, x, y, r, sx, sy, ox, oy), particles_count(ps), particles_clear(ps). They must do
 * what the shared Lua versions do, including the order of the random numbers. */
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <pspmath.h>
#include "lua.h"
#include "lauxlib.h"
#include "sprite.h"

#define MAX_STOPS 8
typedef struct { float x, y, vx, vy, rot, spin, life, age, scale; } Particle;
typedef struct { Particle *p; int n, cap; } Store;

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
static Store *store_arg(lua_State *L) {
    luaL_checktype(L, 1, LUA_TTABLE);
    lua_getfield(L, 1, "_particles");
    Store *s = luaL_checkudata(L, -1, "native.particles");
    lua_pop(L, 1);   /* the object keeps it alive */
    return s;
}
/* a number field of the object; returns 0 and the default when it is not set */
static int setting(lua_State *L, const char *name, float missing, float *out) {
    lua_getfield(L, 1, name);
    int set = lua_isnumber(L, -1);
    *out = set ? (float)lua_tonumber(L, -1) : missing;
    lua_pop(L, 1);
    return set;
}
static float rnd(void) { return (float)(rand() % RAND_MAX) / (float)RAND_MAX; }   /* math.random() */

static void emit(lua_State *L, Store *s, int n) {
    float buffer, dir, spread, smin, smax, px, py, lmin, lmax, rmin, rmax, wmin, wmax, var;
    setting(L, "_buffer", 1000, &buffer);
    if (n > (int)buffer - s->n) n = (int)buffer - s->n;
    if (n <= 0) return;
    if (s->n + n > s->cap) {
        int cap = s->cap ? s->cap : 32;
        while (cap < s->n + n) cap *= 2;
        Particle *grown = realloc(s->p, (size_t)cap * sizeof(Particle));
        if (!grown) { luaL_error(L, "not enough memory for %d particles", cap); return; }
        s->p = grown; s->cap = cap;
    }
    setting(L, "_dir", 0, &dir); setting(L, "_spread", 0, &spread);
    setting(L, "_minspeed", 0, &smin); setting(L, "_maxspeed", 0, &smax);
    setting(L, "_px", 0, &px); setting(L, "_py", 0, &py);
    setting(L, "_minlife", 1, &lmin); setting(L, "_maxlife", 1, &lmax);
    int turned = setting(L, "_rotMin", 0, &rmin), spins = setting(L, "_spinMin", 0, &wmin), varied = setting(L, "_sizeVar", 0, &var);
    setting(L, "_rotMax", rmin, &rmax); setting(L, "_spinMax", wmin, &wmax);
    for (int i = 0; i < n; i++) {
        Particle *p = &s->p[s->n++];
        float angle = dir + rnd() * spread - spread / 2, speed = smin + rnd() * (smax - smin);
        p->x = px; p->y = py;
        p->vx = cosf(angle) * speed; p->vy = sinf(angle) * speed;
        p->life = lmin + rnd() * (lmax - lmin); p->age = 0;
        p->rot = turned ? rmin + rnd() * (rmax - rmin) : 0;
        p->spin = spins ? wmin + rnd() * (wmax - wmin) : 0;
        p->scale = varied ? 1 - var * rnd() : 1;
    }
}
static int l_emit(lua_State *L) { emit(L, store_arg(L), (int)luaL_checknumber(L, 2)); return 0; }
static int l_count(lua_State *L) { lua_pushinteger(L, store_arg(L)->n); return 1; }
static int l_clear(lua_State *L) { store_arg(L)->n = 0; return 0; }

static int l_update(lua_State *L) {
    Store *s = store_arg(L);
    float dt = luaL_checknumber(L, 2), timer, rate;
    lua_getfield(L, 1, "_emitting");
    int emitting = lua_toboolean(L, -1);
    lua_pop(L, 1);
    if (emitting) {
        setting(L, "_timer", 0, &timer); setting(L, "_rate", 0, &rate);
        timer += dt;
        int n = (int)floorf(timer * rate);
        if (n > 0) { emit(L, s, n); timer -= n / rate; }
        lua_pushnumber(L, timer);
        lua_setfield(L, 1, "_timer");
    }
    int kept = 0;
    for (int i = 0; i < s->n; i++) {
        Particle p = s->p[i];
        p.age += dt;
        if (p.age >= p.life) continue;
        p.x += p.vx * dt; p.y += p.vy * dt; p.rot += p.spin * dt;
        s->p[kept++] = p;
    }
    s->n = kept;
    return 0;
}

/* a curve: `n` stops of `width` numbers, from the table in a field of the object; 0 stops when it is not set */
static int curve(lua_State *L, const char *field, const char *count, int width, float *v) {
    float stops;
    setting(L, count, 0, &stops);
    int n = (int)stops;
    lua_getfield(L, 1, field);
    if (!lua_istable(L, -1) || n < 1 || n > MAX_STOPS) n = 0;
    for (int i = 0; i < n * width; i++) {
        lua_rawgeti(L, -1, i + 1);
        v[i] = (float)luaL_checknumber(L, -1);
        lua_pop(L, 1);
    }
    lua_pop(L, 1);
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
    Store *s = store_arg(L);
    float at[6];
    eng_place(L, 2, at);   /* before anything else is on the stack */
    lua_getfield(L, 1, "_image");
    if (!lua_istable(L, -1)) return luaL_error(L, "a ParticleSystem without an image");
    lua_getfield(L, -1, "_tex");
    if (lua_isnil(L, -1)) return 0;
    struct Tex *t = luaL_checkudata(L, -1, "balatro.tex");   /* stays on the stack during the draw */
    float sizes[MAX_STOPS], colors[MAX_STOPS * 4], unused, rect[4] = { 0, 0, 0, 0 };
    eng_tex_size(t, &rect[2], &rect[3]);
    int ns = curve(L, "_sizes", "_sizeCount", 1, sizes), nc = curve(L, "_colors", "_colorCount", 4, colors);
    int shaped = ns || nc || setting(L, "_sizeVar", 0, &unused) || setting(L, "_rotMin", 0, &unused) || setting(L, "_spinMin", 0, &unused);
    float ox = shaped ? rect[2] / 2 : 0, oy = shaped ? rect[3] / 2 : 0;
    unsigned color = eng_color(1, 1, 1, 1);
    for (int i = 0; i < s->n; i++) {
        const Particle *p = &s->p[i];
        float life = p->age / p->life, size = p->scale, c = 1, d = 0;
        if (ns) { float k; sample(sizes, ns, 1, life, &k); size *= k; }
        if (nc) { float k[4]; sample(colors, nc, 4, life, k); color = eng_color(k[0], k[1], k[2], k[3]); }
        if (shaped && p->rot != 0) { c = vfpu_cosf(p->rot); d = vfpu_sinf(p->rot); }
        c *= shaped ? size : 1; d *= size;
        float x = p->x - (c * ox - d * oy), y = p->y - (d * ox + c * oy);
        float m[6] = { at[0] * c + at[2] * d, at[1] * c + at[3] * d, at[2] * c - at[0] * d, at[3] * c - at[1] * d,
            at[0] * x + at[2] * y + at[4], at[1] * x + at[3] * y + at[5] };
        eng_draw_region(t, rect, m, color);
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
    lua_pushcfunction(L, store_gc);
    lua_setfield(L, -2, "__gc");
    lua_pop(L, 1);
    luaL_register(L, NULL, funcs);
}
