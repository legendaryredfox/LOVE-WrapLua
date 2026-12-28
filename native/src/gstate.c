/* love.graphics' scissor and blend mode, whole C functions with LÖVE's own arguments and messages.
 *
 * Setting what is already set does nothing, so sprites drawn before and after it still go to the GE together.
 * native.scissor([x, y, w, h]), get_scissor(), intersect_scissor(x, y, w, h), blend(mode [, alpha mode]), get_blend(). */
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

static const luaL_Reg funcs[] = {
    {"scissor", l_scissor}, {"get_scissor", l_get_scissor}, {"intersect_scissor", l_intersect_scissor}, {"blend", l_blend}, {"get_blend", l_get_blend}, {NULL, NULL}
};
/* with the module table on top of the stack */
void gstate_register(lua_State *L) {
    lua_createtable(L, MODES + 2, 0);
    for (int i = 0; i < MODES + 2; i++) {
        lua_pushstring(L, mode_names[i]);
        names[i] = rawtsvalue(L->top - 1);
        lua_rawseti(L, -2, i + 1);
    }
    lua_setfield(L, LUA_REGISTRYINDEX, "native.gstate.names");
    luaL_register(L, NULL, funcs);
}
