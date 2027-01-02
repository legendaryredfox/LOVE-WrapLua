/* Where the time of a game goes, for PSPNative/profile.lua.
 *
 * A thread looks at the game once a millisecond. What the game waits for and the garbage collector are counted there. For the rest the
 * interpreter calls sample() before its next instruction, which is right after a function of the engine that was running: its time
 * belongs to the line that called it.
 *
 * Only the game's own code is named. The time in the wrapper's Lua is the time of the line of the game that called it. */
#include <stdlib.h>
#include <string.h>
#include "lua.h"
#include "lauxlib.h"
#include "ldebug.h"
#include "lobject.h"
#include "lstate.h"
#include "profile.h"

extern void (*luaV_sampler)(lua_State *L);
void luaV_sample(void);
extern volatile int luaC_running;

volatile int profile_wait;

typedef struct {
    unsigned hash, size;         /* of the name of the file */
    int line, is_line;           /* where the function begins, or the line itself */
    unsigned self, total, seen;  /* seen: the last sample that counted in total */
    char file[48], name[32];
} Place;
#define PLACES 2048              /* a power of two */
static Place *places;
static int used;
static volatile unsigned pending;
static unsigned stamp, waits[PROFILE_WAITS], collector, other, all;

static int of_game(const char *source) {
    return source[0] != '@' || !strncmp(source, "@game/", 6) || !strncmp(source, "@save/", 6);
}
static lua_Debug about(lua_State *L, CallInfo *ci, const char *what) {
    lua_Debug ar;
    memset(&ar, 0, sizeof ar);
    ar.i_ci = (int)(ci - L->base_ci);
    lua_getinfo(L, what, &ar);
    return ar;
}
static Place *place(lua_State *L, CallInfo *ci, const TString *source, int line, int is_line) {
    unsigned hash = source->tsv.hash, size = (unsigned)source->tsv.len;
    for (unsigned i = (hash + (unsigned)line * 2654435761u + is_line) & (PLACES - 1);; i = (i + 1) & (PLACES - 1)) {
        Place *p = &places[i];
        if (p->size && !(p->hash == hash && p->size == size && p->line == line && p->is_line == is_line)) continue;
        if (!p->size) {
            if (used > PLACES * 3 / 4) return NULL;
            used++;
            p->hash = hash; p->size = size; p->line = line; p->is_line = is_line;
            lua_Debug ar = about(L, ci, "S");
            const char *file = ar.short_src;
            if (!strncmp(file, "game/", 5)) file += 5;
            strncpy(p->file, file, sizeof p->file - 1);
        }
        if (!is_line && line && !p->name[0]) {   /* a tail call has no name, the next call may have one */
            lua_Debug ar = about(L, ci, "n");
            if (ar.name) strncpy(p->name, ar.name, sizeof p->name - 1);
        }
        return p;
    }
}
static void sample(lua_State *L) {
    unsigned weight = pending;
    pending = 0;
    if (!places || !weight) return;
    int inner = 1;
    stamp++;
    for (CallInfo *ci = L->ci; ci > L->base_ci; ci--) {
        if (!isLua(ci)) continue;
        const Proto *f = ci_func(ci)->l.p;
        if (!of_game(getstr(f->source))) continue;
        Place *p = place(L, ci, f->source, f->linedefined, 0);
        if (p && p->seen != stamp) { p->seen = stamp; p->total += weight; }
        if (!inner) continue;
        inner = 0;
        if (p) p->self += weight;
        /* the instruction that took the time is the one before */
        const Instruction *next = L->savedpc;
        if (ci == L->ci && next - 1 > f->code) L->savedpc = next - 1;
        lua_Debug ar = about(L, ci, "l");
        L->savedpc = next;
        p = place(L, ci, f->source, ar.currentline, 1);
        if (p) p->self += weight;
    }
    if (inner) other += weight;
}
void profile_tick(void) {
    all++;
    if (profile_wait) waits[profile_wait - 1]++;
    else if (luaC_running) collector++;
    else { pending++; luaV_sample(); }
}

#ifndef PROFILE_NO_THREAD
#include <pspkernel.h>
#include "fpu.h"
static volatile int running;
static int thread = -1;
static int watch(SceSize size, void *arg) {
    (void)size; (void)arg;
    fpu_traps_off();
    while (running) { sceKernelDelayThread(1000); profile_tick(); }
    return 0;
}
static void clock_stop(void) {
    if (thread < 0) return;
    running = 0;
    sceKernelWaitThreadEnd(thread, NULL);
    sceKernelDeleteThread(thread);
    thread = -1;
}
static int clock_start(void) {
    running = 1;
    thread = sceKernelCreateThread("profile", watch, 0x13, 0x1000, PSP_THREAD_ATTR_USER, NULL);
    if (thread >= 0) sceKernelStartThread(thread, 0, NULL);
    return thread >= 0;
}
#else
void clock_stop(void);
int clock_start(void);
#endif

static void stop(void) {
    clock_stop();
    luaV_sampler = NULL;
    free(places);
    places = NULL;
}
/* profile_start(): from zero, also when one is running */
static int l_start(lua_State *L) {
    stop();
    places = calloc(PLACES, sizeof *places);
    used = 0; pending = stamp = collector = other = all = 0;
    memset(waits, 0, sizeof waits);
    luaV_sampler = sample;
    lua_pushboolean(L, places && clock_start());
    return 1;
}
static int l_stop(lua_State *L) { (void)L; stop(); return 0; }
static void count(lua_State *L, const char *name, unsigned n) { lua_pushinteger(L, (lua_Integer)n); lua_setfield(L, -2, name); }
/* profile_read(): { all, screen, gpu, sleep, collector, other, functions = { { file, line, name, self, total } }, lines = { { file, line, self } } },
   in looks at the game */
static int l_read(lua_State *L) {
    if (!places) return 0;
    lua_newtable(L);
    count(L, "all", all);
    count(L, "screen", waits[PROFILE_SCREEN - 1]); count(L, "gpu", waits[PROFILE_GPU - 1]); count(L, "sleep", waits[PROFILE_SLEEP - 1]);
    count(L, "collector", collector); count(L, "other", other);
    lua_newtable(L); lua_newtable(L);
    int n[2] = { 0, 0 };
    for (int i = 0; i < PLACES; i++) {
        const Place *p = &places[i];
        if (!p->size) continue;
        lua_newtable(L);
        lua_pushstring(L, p->file); lua_setfield(L, -2, "file");
        count(L, "line", (unsigned)p->line); count(L, "self", p->self);
        if (!p->is_line) {
            count(L, "total", p->total);
            if (p->name[0]) { lua_pushstring(L, p->name); lua_setfield(L, -2, "name"); }
        }
        lua_rawseti(L, p->is_line ? -2 : -3, ++n[p->is_line]);
    }
    lua_setfield(L, -3, "lines");
    lua_setfield(L, -2, "functions");
    return 1;
}
void profile_register(lua_State *L) {
    stop();
    profile_wait = 0;
    lua_pushcfunction(L, l_start); lua_setfield(L, -2, "profile_start");
    lua_pushcfunction(L, l_stop); lua_setfield(L, -2, "profile_stop");
    lua_pushcfunction(L, l_read); lua_setfield(L, -2, "profile_read");
}
