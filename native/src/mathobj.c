/* The methods of love.math's Transform and RandomGenerator that games call every frame, and the placement arguments of draws.
 *
 * The objects are the tables of LOVE-WrapLua/math/transform.lua and random.lua, which keep the other methods. A Transform has its
 * matrix in _m, an array of 9 numbers in columns: (1, 2) and (4, 5) turn and scale, (7, 8) move. A RandomGenerator has its state
 * in s1, s2 and s3.
 *
 * native.transform_methods: translate, rotate, scale, apply, setTransformation, transformPoint, inverseTransformPoint.
 * native.apply_transform(t), native.replace_transform(t): love.graphics.applyTransform and replaceTransform.
 * native.place(...): the placement arguments of a draw, or a Transform, on top of the current transform.
 * native.rng_random(generator [, a [, b]]): the Wichmann-Hill generator random.lua uses on single precision numbers, with the same
 * values. A build with double precision numbers has no rng_random.
 * eng_place and eng_local read what love.graphics.draw and its like take after the drawable: x, y, r, sx, sy, ox, oy, kx, ky, or a
 * Transform. */
#define LUA_CORE
#include <math.h>
#include <pspmath.h>
#include "lua.h"
#include "lauxlib.h"
#include "luafield.h"
#include "sprite.h"
#include "shapes.h"

enum { K_m, K_s1, K_s2, K_s3, K_COUNT };
static const char *const key_names[K_COUNT] = { "_m", "s1", "s2", "s3" };
static TString *K[K_COUNT];

/* where the six numbers of a 2x3 matrix are in _m */
static const unsigned char AT[6] = { 0, 1, 3, 4, 6, 7 };

/* the array of the Transform at arg, and its matrix in m */
static TValue *matrix_arg(lua_State *L, int arg, float *m) {
    const TValue *self = arg_at(L, arg);
    if (ttistable(self)) {
        const TValue *own = field(hvalue(self), K[K_m]);
        if (ttistable(own) && hvalue(own)->sizearray >= 9) {
            TValue *a = hvalue(own)->array;
            int i = 0;
            for (; i < 6 && ttisnumber(&a[AT[i]]); i++) m[i] = (float)nvalue(&a[AT[i]]);
            if (i == 6) return a;
        }
    }
    luaL_argerror(L, arg, "Transform expected");
    return NULL;
}
/* writes m back and returns the object, which is the first argument */
static int keep(lua_State *L, TValue *a, const float *m) {
    for (int i = 0; i < 6; i++) setnvalue(&a[AT[i]], m[i]);
    lua_settop(L, 1);
    return 1;
}
static void turn(float angle, float *c, float *s) {
    if (angle == 0) { *c = 1; *s = 0; } else { *c = vfpu_cosf(angle); *s = vfpu_sinf(angle); }
}

static int l_translate(lua_State *L) {
    float m[6], x = luaL_checknumber(L, 2), y = luaL_checknumber(L, 3);
    TValue *a = matrix_arg(L, 1, m);
    m[4] += m[0] * x + m[2] * y; m[5] += m[1] * x + m[3] * y;
    return keep(L, a, m);
}
static int l_rotate(lua_State *L) {
    float m[6], c, s;
    turn(luaL_checknumber(L, 2), &c, &s);
    TValue *a = matrix_arg(L, 1, m);
    float m0 = m[0], m1 = m[1], m2 = m[2], m3 = m[3];
    m[0] = m0 * c + m2 * s; m[1] = m1 * c + m3 * s; m[2] = m2 * c - m0 * s; m[3] = m3 * c - m1 * s;
    return keep(L, a, m);
}
static int l_scale(lua_State *L) {
    float m[6], sx = luaL_checknumber(L, 2), sy = luaL_optnumber(L, 3, sx);
    TValue *a = matrix_arg(L, 1, m);
    m[0] *= sx; m[1] *= sx; m[2] *= sy; m[3] *= sy;
    return keep(L, a, m);
}
static void times(const float *a, const float *b, float *m) {
    m[0] = a[0] * b[0] + a[2] * b[1]; m[1] = a[1] * b[0] + a[3] * b[1];
    m[2] = a[0] * b[2] + a[2] * b[3]; m[3] = a[1] * b[2] + a[3] * b[3];
    m[4] = a[0] * b[4] + a[2] * b[5] + a[4]; m[5] = a[1] * b[4] + a[3] * b[5] + a[5];
}
static int l_apply(lua_State *L) {
    float a[6], b[6], m[6];
    TValue *own = matrix_arg(L, 1, a);
    matrix_arg(L, 2, b);
    times(a, b, m);
    return keep(L, own, m);
}
static inline float num(lua_State *L, int i, float other) {
    const TValue *v = arg_at(L, i);
    return ttisnumber(v) ? (float)nvalue(v) : ttisnil(v) ? other : (float)luaL_checknumber(L, i);
}
/* the matrix of the arguments x, y, r, sx, sy, ox, oy, kx, ky from i on */
static void placement(lua_State *L, int i, float *m) {
    int given = L->top - L->base - i + 1;
    float x = num(L, i, 0), y = num(L, i + 1, 0), c = 1, s = 0;
    m[0] = m[3] = 1; m[1] = m[2] = 0; m[4] = x; m[5] = y;
    if (given <= 2) return;
    turn(num(L, i + 2, 0), &c, &s);
    float sx = num(L, i + 3, 1), sy = num(L, i + 4, sx);
    m[0] = c * sx; m[1] = s * sx; m[2] = -s * sy; m[3] = c * sy;
    if (given <= 5) return;
    if (given > 7) {
        float kx = num(L, i + 7, 0), ky = num(L, i + 8, 0), a = m[0], b = m[1];
        m[0] += ky * m[2]; m[1] += ky * m[3]; m[2] += kx * a; m[3] += kx * b;
    }
    float ox = num(L, i + 5, 0), oy = num(L, i + 6, 0);
    m[4] = x - ox * m[0] - oy * m[2]; m[5] = y - ox * m[1] - oy * m[3];
}
void eng_local(lua_State *L, int arg, float *m) {
    if (ttistable(arg_at(L, arg))) matrix_arg(L, arg, m); else placement(L, arg, m);
}
void eng_place(lua_State *L, int arg, float *m) {
    float own[6];
    eng_local(L, arg, own);
    times(eng_matrix(), own, m);
}
static int l_set(lua_State *L) {
    float m[6];
    TValue *a = matrix_arg(L, 1, m);
    placement(L, 2, m);
    return keep(L, a, m);
}
static int l_point(lua_State *L) {
    float m[6], x = luaL_checknumber(L, 2), y = luaL_checknumber(L, 3);
    matrix_arg(L, 1, m);
    lua_pushnumber(L, m[0] * x + m[2] * y + m[4]); lua_pushnumber(L, m[1] * x + m[3] * y + m[5]);
    return 2;
}
static int l_inverse_point(lua_State *L) {
    float m[6], x = luaL_checknumber(L, 2), y = luaL_checknumber(L, 3);
    matrix_arg(L, 1, m);
    float det = m[0] * m[3] - m[1] * m[2];
    if (det != 0) {
        float dx = x - m[4], dy = y - m[5];
        x = (m[3] * dx - m[2] * dy) / det; y = (m[0] * dy - m[1] * dx) / det;
    }
    lua_pushnumber(L, x); lua_pushnumber(L, y);
    return 2;
}
static int l_apply_transform(lua_State *L) { float m[6]; matrix_arg(L, 1, m); eng_transform(m, 0); return 0; }
/* place(x, y, r, sx, sy, ox, oy, kx, ky) or place(transform): what a draw with these arguments does to the current transform */
static int l_place(lua_State *L) { float m[6]; eng_local(L, 1, m); eng_transform(m, 0); return 0; }
static int l_replace_transform(lua_State *L) { float m[6]; matrix_arg(L, 1, m); eng_transform(m, 1); return 0; }

#ifdef PSP_LUA_FLOAT
static int l_random(lua_State *L) {
    static const int factor[3] = { 171, 172, 170 }, modulus[3] = { 30269, 30307, 30323 };   /* as in random.lua */
    const TValue *self = arg_at(L, 1);
    luaL_argcheck(L, ttistable(self), 1, "RandomGenerator expected");
    float u = 0;
    TValue *word[3];
    int next[3];
    for (int i = 0; i < 3; i++) {
        word[i] = (TValue *)field(hvalue(self), K[K_s1 + i]);
        luaL_argcheck(L, ttisnumber(word[i]) && nvalue(word[i]) >= 0 && nvalue(word[i]) < modulus[i], 1, "RandomGenerator expected");
        next[i] = (int)nvalue(word[i]) * factor[i] % modulus[i];
        u += (float)next[i] / modulus[i];
    }
    int top = lua_gettop(L), given = top < 2 || lua_isnil(L, 2) ? 0 : top < 3 || lua_isnil(L, 3) ? 1 : 2;
    float low = given == 2 ? (float)luaL_checknumber(L, 2) : 1, high = given ? (float)luaL_checknumber(L, given + 1) : 0;
    for (int i = 0; i < 3; i++) setnvalue(word[i], next[i]);
    u -= floorf(u);
    lua_pushnumber(L, given ? floorf(u * (high - low + 1)) + low : u);
    return 1;
}
#endif

static const luaL_Reg methods[] = {
    {"translate", l_translate}, {"rotate", l_rotate}, {"scale", l_scale}, {"apply", l_apply}, {"setTransformation", l_set},
    {"transformPoint", l_point}, {"inverseTransformPoint", l_inverse_point}, {NULL, NULL}
};
static const luaL_Reg funcs[] = {
#ifdef PSP_LUA_FLOAT
    {"rng_random", l_random},
#endif
    {"apply_transform", l_apply_transform}, {"replace_transform", l_replace_transform}, {"place", l_place}, {NULL, NULL}
};
/* with the module table on top of the stack */
void mathobj_register(lua_State *L) {
    lua_createtable(L, K_COUNT, 0);
    for (int i = 0; i < K_COUNT; i++) {
        lua_pushstring(L, key_names[i]);
        K[i] = rawtsvalue(L->top - 1);
        lua_rawseti(L, -2, i + 1);
    }
    lua_setfield(L, LUA_REGISTRYINDEX, "native.mathobj.keys");
    lua_newtable(L);
    luaL_register(L, NULL, methods);
    lua_setfield(L, -2, "transform_methods");
    luaL_register(L, NULL, funcs);
}
