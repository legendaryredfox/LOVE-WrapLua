/* Time slices for love.thread: a thread is a coroutine, and one that computes for long is stopped after a few milliseconds and goes on
 * in the next frame, so the game keeps drawing as with LÖVE's real threads.
 *
 * native.thread_slice(coroutine) watches a coroutine; native.slice_start(seconds) gives the next resume its time. */
#include <string.h>
#include <pspkernel.h>
#include "lua.h"
#include "lauxlib.h"
#include "lobject.h"
#include "lstate.h"

#define CHECK_EVERY 1000   /* instructions between two looks at the clock */
static unsigned slice_end, slice_open;

/* The wrapper's own Lua is not stopped halfway: the main thread uses the same tables. Its files are neither game nor save files, and
 * thread code given as text has no '@'. */
static int in_wrapper(lua_State *L) {
    for (CallInfo *ci = L->ci; ci > L->base_ci; ci--) {
        if (!isLua(ci)) continue;
        const char *source = getstr(ci_func(ci)->l.p->source);
        if (source[0] == '@' && strncmp(source, "@game/", 6) && strncmp(source, "@save/", 6)) return 1;
    }
    return 0;
}
static void slice_hook(lua_State *L, lua_Debug *ar) {
    (void)ar;
    if (!slice_open || (int)(sceKernelGetSystemTimeLow() - slice_end) < 0) return;
    if (L->nCcalls > L->baseCcalls || in_wrapper(L)) return;   /* tried again at the next look */
    lua_yield(L, 0);
}
static int l_thread_slice(lua_State *L) {
    lua_State *co = lua_tothread(L, 1);
    luaL_argcheck(L, co, 1, "coroutine expected");
    lua_sethook(co, slice_hook, LUA_MASKCOUNT, CHECK_EVERY);
    return 0;
}
/* no argument: no limit */
static int l_slice_start(lua_State *L) {
    slice_open = !lua_isnoneornil(L, 1);
    if (slice_open) slice_end = sceKernelGetSystemTimeLow() + (unsigned)(luaL_checknumber(L, 1) * 1000000);
    return 0;
}
void slice_register(lua_State *L) {
    slice_open = 0;
    lua_pushcfunction(L, l_thread_slice); lua_setfield(L, -2, "thread_slice");
    lua_pushcfunction(L, l_slice_start); lua_setfield(L, -2, "slice_start");
}
