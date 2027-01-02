/* native/src/profile.c on the desktop: a timer signal stands in for the thread of the console, and stops the interpreter anywhere. */
#include <signal.h>
#include <stdio.h>
#include <sys/time.h>
#include <time.h>
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "../../native/src/profile.h"

void profile_register(lua_State *L);
void profile_tick(void);

static void set(int us) {
    struct itimerval every = { { 0, us }, { 0, us } };
    setitimer(ITIMER_REAL, &every, NULL);
}
static void on_signal(int n) { (void)n; profile_tick(); }
int clock_start(void) {
    struct sigaction act = { .sa_handler = on_signal, .sa_flags = SA_RESTART };
    sigaction(SIGALRM, &act, NULL);
    set(1000);
    return 1;
}
void clock_stop(void) { set(0); }

static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }
static void spin(double s) { for (double end = now() + s; now() < end;) {} }
static int l_spin(lua_State *L) { spin(luaL_checknumber(L, 1)); return 0; }
static int l_wait(lua_State *L) { double s = luaL_checknumber(L, 1); WAITING(PROFILE_SCREEN, spin(s)); return 0; }
static int l_now(lua_State *L) { lua_pushnumber(L, now()); return 1; }

int main(int argc, char **argv) {
    lua_State *L = luaL_newstate();
    luaL_openlibs(L);
    lua_newtable(L);
    profile_register(L);
    lua_pushcfunction(L, l_spin); lua_setfield(L, -2, "spin");
    lua_pushcfunction(L, l_wait); lua_setfield(L, -2, "wait");
    lua_pushcfunction(L, l_now); lua_setfield(L, -2, "now");
    lua_setglobal(L, "native");
    if (argc < 2 || luaL_dofile(L, argv[1])) { printf("error: %s\n", lua_tostring(L, -1)); return 1; }
    lua_close(L);
    return 0;
}
