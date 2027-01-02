/* love.graphics' scissor, blend mode and stencil, whole C functions with LÖVE's own arguments and messages.
 *
 * Setting what is already set does nothing, so sprites drawn before and after it still go to the GE together.
 * native.scissor([x, y, w, h]), get_scissor(), intersect_scissor(x, y, w, h), blend(mode [, alpha mode]), get_blend(),
 * stencil(fn, action, value, keep), set_stencil_test(compare, value), get_stencil_test(). */
#define LUA_CORE
#include <string.h>
#include <pspgu.h>
#include "lua.h"
#include "lauxlib.h"
#include "luafield.h"
#include "gstate.h"

/* ---- scissor */
static int box[4], boxed = 0;
static void set_box(const int *b) {
    if (boxed && !memcmp(box, b, sizeof box)) return;
    memcpy(box, b, sizeof box);
    boxed = 1;
    eng_scissor(box);
}
static void box_args(lua_State *L, int *b) {
    for (int i = 0; i < 4; i++) b[i] = (int)luaL_checknumber(L, i + 1);
    if (b[2] < 0 || b[3] < 0) luaL_error(L, "Can't set scissor with negative width and/or height.");
}
static int l_scissor(lua_State *L) {
    int n = lua_gettop(L), b[4];
    if (n == 0 || (n == 4 && lua_isnil(L, 1) && lua_isnil(L, 2) && lua_isnil(L, 3) && lua_isnil(L, 4))) {
        if (boxed) eng_scissor(NULL);
        boxed = 0;
        return 0;
    }
    box_args(L, b);
    set_box(b);
    return 0;
}
static int l_get_scissor(lua_State *L) {
    if (!boxed) return 0;
    for (int i = 0; i < 4; i++) lua_pushinteger(L, box[i]);
    return 4;
}
static int l_intersect_scissor(lua_State *L) {
    int b[4];
    box_args(L, b);
    if (boxed) for (int i = 0; i < 2; i++) {
        int end = b[i] + b[i + 2], other = box[i] + box[i + 2];
        if (other < end) end = other;
        if (box[i] > b[i]) b[i] = box[i];
        b[i + 2] = end > b[i] ? end - b[i] : 0;
    }
    set_box(b);
    return 0;
}

/* ---- blend mode */
enum { ALPHA, ADD, SUBTRACT, MULTIPLY, LIGHTEN, DARKEN, SCREEN, REPLACE, NONE, MODES };
static const char *const mode_names[MODES + 2] = { "alpha", "add", "subtract", "multiply", "lighten", "darken", "screen", "replace", "none", "alphamultiply", "premultiplied" };
static TString *names[MODES + 2];
static int mode = ALPHA, premultiplied = 0;

static int find(const TValue *v, int first, int last) {
    if (ttisstring(v)) for (int i = first; i < last; i++) if (rawtsvalue(v) == names[i]) return i;
    return -1;
}
static int l_blend(lua_State *L) {
    int m = find(arg_at(L, 1), ALPHA, MODES), p = 0;
    if (m < 0) return luaL_error(L, "Invalid blend mode '%s', expected one of: 'alpha', 'add', 'subtract', 'multiply', 'lighten', 'darken', 'screen', 'replace', 'none'", luaL_checkstring(L, 1));
    if (!lua_isnoneornil(L, 2)) {
        p = find(arg_at(L, 2), MODES, MODES + 2) - MODES;
        if (p < 0) return luaL_error(L, "Invalid blend alpha mode '%s', expected one of: 'alphamultiply', 'premultiplied'", luaL_checkstring(L, 2));
    }
    if (!p && (m == MULTIPLY || m == LIGHTEN || m == DARKEN)) return luaL_error(L, "The '%s' blend mode must be used with premultiplied alpha.", mode_names[m]);
    if (m == mode && p == premultiplied) return 0;
    mode = m; premultiplied = p;
    /* the source is multiplied by its alpha, or taken as it is; the framebuffer's alpha is the stencil and does not blend */
    EngBlend b = { GU_ADD, p || m == NONE ? GU_FIX : GU_SRC_ALPHA, GU_FIX, 0xFFFFFF, 0xFFFFFF, m == ADD || m == SUBTRACT || m == MULTIPLY || m == DARKEN,
        m == ALPHA || (!p && (m == ADD || m == SUBTRACT || m == SCREEN)) };
    switch (m) {
        case ALPHA: b.dst = GU_ONE_MINUS_SRC_ALPHA; break;
        case SUBTRACT: b.op = GU_REVERSE_SUBTRACT; break;
        case MULTIPLY: b.src = GU_DST_COLOR; b.dst_fix = 0; break;
        case LIGHTEN: b.op = GU_MAX; break;
        case DARKEN: b.op = GU_MIN; break;
        case SCREEN: b.dst = GU_ONE_MINUS_SRC_COLOR; break;
        case REPLACE: case NONE: b.dst_fix = 0; break;
    }
    eng_blend(&b);
    return 0;
}
static int l_get_blend(lua_State *L) {
    lua_pushstring(L, mode_names[mode]); lua_pushstring(L, mode_names[MODES + premultiplied]);
    return 2;
}

/* ---- stencil. The comparisons are written from the stencil's side: "greater" lets a pixel through where the stencil is greater than the
   value. The GE compares the value with the stencil, the other way round. */
static const char *const compare_names[] = { "equal", "notequal", "less", "lequal", "gequal", "greater", "always", "never", NULL };
static const int compare_funcs[] = { GU_EQUAL, GU_NOTEQUAL, GU_GREATER, GU_GEQUAL, GU_LEQUAL, GU_LESS, GU_ALWAYS, GU_NEVER };
static const char *const action_names[] = { "replace", "increment", "decrement", "incrementwrap", "decrementwrap", "invert", NULL };
static const int action_ops[] = { GU_REPLACE, GU_INCR, GU_DECR, GU_INCR, GU_DECR, GU_INVERT };   /* the GE does not wrap */
enum { ALWAYS = 6 };
static int compare = ALWAYS, compare_value = 0, drawing_stencil = 0;

static int name_of(const char *const *list, const char *s) {
    for (int i = 0; list[i]; i++) if (!strcmp(list[i], s)) return i;
    return -1;
}
static void test_apply(lua_State *L) {
    int v = compare_value < 0 ? 0 : compare_value > 255 ? 255 : compare_value;
    /* PPSSPP lets everything through for "at most 0", which is "equal to 0" */
    EngStencil s = { compare_funcs[compare] == GU_GEQUAL && v == 0 ? GU_EQUAL : compare_funcs[compare], v, GU_KEEP, 0 };
    eng_stencil(L, &s, -1);
}
static int l_set_stencil_test(lua_State *L) {
    int c = ALWAYS, v = 0;
    if (!lua_isnoneornil(L, 1)) {
        const char *s = luaL_checkstring(L, 1);
        c = name_of(compare_names, s);
        if (c < 0) return luaL_error(L, "Invalid compare mode '%s', expected one of: 'equal', 'notequal', 'less', 'lequal', 'gequal', 'greater', 'always', 'never'", s);
        v = (int)luaL_checkinteger(L, 2);
    }
    if (c == compare && v == compare_value) return 0;
    compare = c; compare_value = v;
    if (!drawing_stencil) test_apply(L);
    return 0;
}
static int l_get_stencil_test(lua_State *L) {
    lua_pushstring(L, compare_names[compare]); lua_pushinteger(L, compare_value);
    return 2;
}
/* love.graphics.stencil(fn, action, value, keep) */
static int l_stencil(lua_State *L) {
    luaL_checktype(L, 1, LUA_TFUNCTION);
    const char *s = luaL_optstring(L, 2, "replace");
    int action = name_of(action_names, s), value = luaL_optinteger(L, 3, 1), clear = -1;
    if (action < 0) return luaL_error(L, "Invalid stencil draw action '%s', expected one of: 'replace', 'increment', 'decrement', 'incrementwrap', 'decrementwrap', 'invert'", s);
    if (lua_type(L, 4) == LUA_TNUMBER) clear = (int)lua_tointeger(L, 4) & 0xFF;
    else {
        if (!lua_isnoneornil(L, 4)) luaL_checktype(L, 4, LUA_TBOOLEAN);
        if (!lua_toboolean(L, 4)) clear = 0;
    }
    if (eng_no_stencil()) return luaL_error(L, "Drawing to the stencil buffer with a Canvas active requires either stencil=true or a custom stencil-type Canvas to be used, in setCanvas.");
    EngStencil write = { GU_ALWAYS, value & 0xFF, action_ops[action], 1 };
    eng_stencil(L, &write, clear);
    drawing_stencil = 1;
    lua_settop(L, 1);
    int failed = lua_pcall(L, 0, 0, 0);
    drawing_stencil = 0;
    test_apply(L);
    return failed ? lua_error(L) : 0;
}

static const luaL_Reg funcs[] = {
    {"stencil", l_stencil}, {"set_stencil_test", l_set_stencil_test}, {"get_stencil_test", l_get_stencil_test},
    {"scissor", l_scissor}, {"get_scissor", l_get_scissor}, {"intersect_scissor", l_intersect_scissor}, {"blend", l_blend}, {"get_blend", l_get_blend}, {NULL, NULL}
};
/* with the module table on top of the stack */
void gstate_register(lua_State *L) {
    boxed = 0; mode = ALPHA; premultiplied = 0; compare = ALWAYS; compare_value = 0; drawing_stencil = 0;
    lua_createtable(L, MODES + 2, 0);
    for (int i = 0; i < MODES + 2; i++) {
        lua_pushstring(L, mode_names[i]);
        names[i] = rawtsvalue(L->top - 1);
        lua_rawseti(L, -2, i + 1);
    }
    lua_setfield(L, LUA_REGISTRYINDEX, "native.gstate.names");
    luaL_register(L, NULL, funcs);
}
