/* One file written in the background, and a table copy: what love.thread code needs so that a save does not stop the game.
 *
 * native.file_write(path, data): true when the job started, false while another one is not collected yet, nil when it cannot
 * start (no memory, no thread). native.file_poll(): nil while the job runs, then once its result (true or false).
 * native.file_wait(): returns when nothing is being written; the result stays for file_poll. */
#include <pspkernel.h>
#include <malloc.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "lua.h"
#include "lauxlib.h"
#include "fpu.h"

enum { IDLE, RUNNING, DONE };
static volatile int state = IDLE, result;
static char job_path[512];
static char *job_data;
static size_t job_len;
static int worker = -1, wake = -1;

/* Straight system calls: the C library's locks belong to the main thread. */
static int write_job(void) {
    int fd = sceIoOpen(job_path, PSP_O_WRONLY | PSP_O_CREAT | PSP_O_TRUNC, 0777);
    if (fd < 0) return 0;
    size_t done = 0;
    while (done < job_len) {
        int n = sceIoWrite(fd, job_data + done, job_len - done);
        if (n <= 0) break;
        done += n;
    }
    return sceIoClose(fd) >= 0 && done == job_len;
}

static int worker_main(SceSize args, void *argp) {
    (void)args; (void)argp;
    fpu_traps_off();
    for (;;) {
        sceKernelWaitSema(wake, 1, NULL);
        result = write_job();
        state = DONE;
    }
    return 0;
}

int file_job_running(void) { return state == RUNNING; }

static int l_file_write(lua_State *L) {
    size_t n; const char *path = luaL_checkstring(L, 1), *data = luaL_checklstring(L, 2, &n);
    if (state != IDLE) { lua_pushboolean(L, 0); return 1; }
    if (worker < 0) {
        if (wake < 0) wake = sceKernelCreateSema("filejob", 0, 0, 1, NULL);
        /* above the main thread: it only runs for moments between waits on the Memory Stick */
        if (wake >= 0) worker = sceKernelCreateThread("filejob", worker_main, 0x18, 0x2000, 0, NULL);
        if (worker < 0) return 0;
        if (sceKernelStartThread(worker, 0, NULL) < 0) { sceKernelDeleteThread(worker); worker = -1; return 0; }
    }
    job_path[0] = 0;
    if (!strchr(path, ':')) {   /* the working directory belongs to the C library, not to the thread */
        if (!getcwd(job_path, sizeof job_path - 1)) return 0;
        size_t l = strlen(job_path);
        if (l && job_path[l - 1] != '/') strcat(job_path, "/");
    }
    if (strlen(job_path) + strlen(path) >= sizeof job_path) return 0;
    strcat(job_path, path);
    job_data = memalign(64, n ? n : 1);
    if (!job_data) return 0;
    memcpy(job_data, data, n);
    job_len = n;
    state = RUNNING;
    sceKernelSignalSema(wake, 1);
    lua_pushboolean(L, 1);
    return 1;
}

static int l_file_poll(lua_State *L) {
    if (state != DONE) return 0;
    free(job_data); job_data = NULL;
    state = IDLE;
    lua_pushboolean(L, result);
    return 1;
}

static int l_file_wait(lua_State *L) {
    (void)L;
    while (state == RUNNING) sceKernelDelayThread(500);
    return 0;
}

/* native.table_copy(v): the copy a channel makes of a value: tables without a metatable are copied, keys too, everything else is
   passed on. Returns true and the copy, or false when the nesting is too deep for the C stack. */
#define DEPTH 100
static int copy_value(lua_State *L, int seen, int depth) {   /* replaces the value on top of the stack */
    if (lua_type(L, -1) != LUA_TTABLE) return 1;
    if (lua_getmetatable(L, -1)) { lua_pop(L, 1); return 1; }
    lua_pushvalue(L, -1); lua_rawget(L, seen);
    if (!lua_isnil(L, -1)) { lua_replace(L, -2); return 1; }
    lua_pop(L, 1);
    if (depth >= DEPTH || !lua_checkstack(L, 8)) return 0;
    lua_createtable(L, (int)lua_objlen(L, -1), 0);
    lua_pushvalue(L, -2); lua_pushvalue(L, -2); lua_rawset(L, seen);
    lua_pushnil(L);
    while (lua_next(L, -3)) {                 /* source, copy, key, value */
        lua_pushvalue(L, -2);
        if (!copy_value(L, seen, depth + 1)) return 0;
        lua_insert(L, -2);                    /* source, copy, key, key copy, value */
        if (!copy_value(L, seen, depth + 1)) return 0;
        lua_rawset(L, -4);
    }
    lua_replace(L, -2);
    return 1;
}
static int l_table_copy(lua_State *L) {
    luaL_checkany(L, 1); lua_settop(L, 1);
    lua_newtable(L);
    lua_pushvalue(L, 1);
    if (!copy_value(L, 2, 0)) { lua_pushboolean(L, 0); return 1; }
    lua_pushboolean(L, 1); lua_insert(L, -2);
    return 2;
}

void filejob_register(lua_State *L) {
    while (state == RUNNING) sceKernelDelayThread(500);
    free(job_data); job_data = NULL; state = IDLE;
    static const luaL_Reg f[] = { {"file_write", l_file_write}, {"file_poll", l_file_poll}, {"file_wait", l_file_wait}, {"table_copy", l_table_copy}, {NULL, NULL} };
    for (const luaL_Reg *r = f; r->name; r++) { lua_pushcfunction(L, r->func); lua_setfield(L, -2, r->name); }
}
