/* The program of the native PSP engine. Boots Lua 5.1 and runs boot.lua next to the EBOOT. */
#include <pspkernel.h>
#include <pspdebug.h>
#include <pspdisplay.h>
#include <pspgu.h>
#include <pspgum.h>
#include <pspctrl.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "fpu.h"
#include "luaalloc.h"
#include "build_id.h"

PSP_MODULE_INFO("LOVE", 0, 1, 0);
PSP_MAIN_THREAD_ATTR(THREAD_ATTR_USER | THREAD_ATTR_VFPU);
PSP_HEAP_SIZE_KB(-1024);
/* A negative heap size only means "all that is free minus this threshold", 512 KB unless set. The system needs more: with about
   1 MB of user memory free, Memory Stick writes misbehave on a real console. */
PSP_HEAP_THRESHOLD_SIZE_KB(3072);
#include <pspgu.h>

int luaopen_bit(lua_State *L);

static FILE *logf_ = NULL;
/* crash forensics: append + close on every step so the line survives a hard power-off */
static void step(const char *m) {
    FILE *f = fopen("native_log.txt", "a");
    if (!f) return;
    fprintf(f, "step %s [free %dKB, largest %dKB]\n", m, (int)(sceKernelTotalFreeMemSize() / 1024), (int)(sceKernelMaxFreeMemSize() / 1024));
    fclose(f);
}
void engine_gu_init(void);
void engine_close(void);
int luaopen_native(lua_State *L);

/* Quitting from HOME: the game is told (love.event.pump asks native.exit_wanted) and its love.quit can save. It leaves by itself, or at
   the end of that frame, when the GE is idle and no file is half written. A game that does not ask for events leaves at the end of a
   frame after half a second. The callback thread only steps in when no frame ends within a second (a long load), or within five from a
   game that knows. */
static volatile int exit_wanted = 0;
static volatile int exit_seen = 0;   /* the game knows and is finishing its writes */
int host_exit_wanted(void) { if (exit_wanted == 1) exit_seen = 1; return exit_wanted == 1; }
static unsigned long long exit_t0;
static int exit_due = 0;
/* whether the frame that ends now is the last one */
int host_exit_due(void) {
    if (exit_wanted == 1 && (exit_seen || sceKernelGetSystemTimeWide() - exit_t0 > 500000)) exit_seen = exit_due = 1;
    return exit_due;
}
void host_frame_end(void) {
    if (exit_wanted != 1 || !exit_due) return;
    exit_wanted = 2;
    FILE *f = fopen("native_log.txt", "a");
    if (f) { fprintf(f, "exit at the end of a frame, %d ms after HOME\n", (int)((sceKernelGetSystemTimeWide() - exit_t0) / 1000)); fclose(f); }
    fflush(NULL);
    sceKernelExitGame();
    sceKernelSleepThread();
}
static int exit_cb(int a1, int a2, void *c) {
    exit_t0 = sceKernelGetSystemTimeWide();
    exit_wanted = 1;
    sceKernelDelayThread(1000000);
    for (int i = 0; i < 40 && exit_wanted == 1 && exit_seen; i++) sceKernelDelayThread(100000);
    if (exit_wanted == 1) { exit_wanted = 2; sceKernelExitGame(); }   /* no log here: the main thread may hold the C library's locks */
    return 0;
}
static int cb_thread(SceSize args, void *argp) {
    int cb = sceKernelCreateCallback("exit", exit_cb, NULL);
    sceKernelRegisterExitCallback(cb);
    sceKernelSleepThreadCB();
    return 0;
}
static void setup_callbacks(void) {
    int t = sceKernelCreateThread("cb", cb_thread, 0x11, 0xFA0, 0, NULL);
    if (t >= 0) sceKernelStartThread(t, 0, NULL);
}

static int panic(lua_State *L) {
    fprintf(stderr, "PANIC: unprotected error in call to Lua API (%s)\n", lua_tostring(L, -1));
    return 0;
}
/* One life of the game, from boot.lua to its end. 1: there is another one, because the game asked for it with love.event.quit("restart"),
   or to show an error. */
static int run(int lives) {
    static char error[4096];   /* what the last life ended with */
    lua_State *L = lua_newstate(lua_pool_alloc, NULL);
    if (L) lua_atpanic(L, panic);
    step("newstate");
    luaL_openlibs(L);
    luaopen_bit(L); lua_pop(L, 1);
    luaopen_native(L); lua_pop(L, 1);
    lua_pushinteger(L, lives); lua_setglobal(L, "PSP_LIVES");   /* how many the game had before this one */
    if (error[0]) { lua_pushstring(L, error); lua_setglobal(L, "PSP_ERROR"); error[0] = 0; }
    step("libs open; running boot.lua");

    int failed = luaL_dofile(L, "boot.lua") != 0, again = 0;
    if (failed) {
        const char *err = lua_tostring(L, -1);
        { FILE *f = fopen("native_log.txt", "a"); if (f) { fprintf(f, "boot.lua error: %s\n", err ? err : "?"); fclose(f); } }
        /* keep the screen alive so the failure is visible/screenshot-able */
        for (int i = 0; i < 600; i++) {
            sceDisplayWaitVblankStart();
        }
    } else {
        const char *ended = lua_gettop(L) >= 1 && lua_type(L, 1) == LUA_TSTRING ? lua_tostring(L, 1) : "";
        again = !strcmp(ended, "restart") || !strcmp(ended, "error");
        if (!strcmp(ended, "error")) snprintf(error, sizeof error, "%s", lua_isstring(L, 2) ? lua_tostring(L, 2) : "?");
    }
    lua_close(L);   /* its finalizers free the textures, the sounds and the files */
    if (again) { engine_close(); step("restart"); }
    return again;
}
int main(int argc, char *argv[]) {
    fpu_traps_off();
    setup_callbacks();
    /* run relative to the EBOOT directory so game files resolve */
    if (argc > 0 && argv[0]) {
        char dir[256]; strncpy(dir, argv[0], sizeof dir - 1); dir[sizeof dir - 1] = 0;
        char *s = strrchr(dir, '/'); if (s) { s[1] = 0; chdir(dir); }
    }
    logf_ = fopen("native_log.txt", "w");
    if (logf_) { fprintf(logf_, "build %s, FPU traps %d\nboot argv0=%s\n", BUILD_ID, fpu_traps(), argc > 0 ? argv[0] : "?"); fflush(logf_); }
    if (logf_) { fclose(logf_); logf_ = NULL; }
    step("gu_init begin");
    engine_gu_init();
    step("gu_init done");
    for (int lives = 0; run(lives); lives++) {}
    if (logf_) fclose(logf_);
    sceKernelExitGame();
    return 0;
}
