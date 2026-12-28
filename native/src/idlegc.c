/* Garbage collection in the time a frame spends waiting for the vertical sync.
 *
 * Lua collects in small steps paid by allocation, so the frames during a collection carry all of it. A frame that ends early waits
 * for the sync before it draws again: steps taken there cost the game nothing. Each one is worth the 1 KB of allocation that would
 * have paid for it, so the collector keeps the pace setpause and setstepmul ask for when there is no wait to use. */
#define LUA_CORE
#include <pspdisplay.h>
#include "lua.h"
#include "lobject.h"
#include "lstate.h"
#include "lgc.h"

/* collects while the vblank counter stays at vcount, if a collection is under way or half of the pause before the next is over */
void idle_collect(lua_State *L, unsigned vcount) {
    global_State *g = G(L);
    lu_mem left = g->GCthreshold > g->totalbytes ? g->GCthreshold - g->totalbytes : 0;
    if (g->GCthreshold == MAX_LUMEM) return;   /* collectgarbage("stop") */
    if (g->gcstate == GCSpause && g->GCthreshold > g->estimate && left > (g->GCthreshold - g->estimate) / 2) return;
    while (sceDisplayGetVcount() == vcount) {
        g->GCthreshold = g->totalbytes;
        luaC_step(L);
        if (g->gcstate == GCSpause) return;   /* done: the step has set the threshold */
        left += 1024;
        g->GCthreshold = g->totalbytes + left;
    }
}

/* A whole collection. A collector the game has stopped stays stopped. */
void collect_now(lua_State *L) {
    global_State *g = G(L);
    int stopped = g->GCthreshold == MAX_LUMEM;
    luaC_fullgc(L);
    if (stopped) g->GCthreshold = MAX_LUMEM;
}
