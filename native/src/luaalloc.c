/* Memory for Lua. Most of what Lua allocates is small and short-lived (tables, strings, closures), and newlib's malloc takes a
 * lock and searches for every block. Here blocks up to SMALL bytes come from free lists, one per size, carved out of chunks;
 * Lua gives the size back when it frees, so a block needs no header. Chunks are never returned. Only the thread that runs Lua
 * may call this. */
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include "luaalloc.h"

#define SMALL 256
#define CHUNK (16 * 1024)
#define CLASS(n) (((n) + 7) >> 3)
typedef struct Free { struct Free *next; } Free;
static Free *lists[CLASS(SMALL) + 1];
static char *room; static size_t left;

static inline void give(void *p, size_t c) { Free *f = p; f->next = lists[c]; lists[c] = f; }
static void *carve(size_t c) {
    size_t n = c * 8;
    if (left < n) {
        char *fresh = malloc(CHUNK);
        if (!fresh) return malloc(n);   /* joins its free list later, like any other block */
        if (left) give(room, left / 8);
        room = fresh; left = CHUNK;
    }
    void *p = room;
    room += n; left -= n;
    return p;
}
static inline void *take(size_t c) {
    Free *f = lists[c];
    if (!f) return carve(c);
    lists[c] = f->next;
    return f;
}
void *lua_pool_alloc(void *ud, void *ptr, size_t osize, size_t nsize) {
    (void)ud;
    if (!ptr) {
        if (!nsize) return NULL;
        return nsize <= SMALL ? take(CLASS(nsize)) : malloc(nsize);
    }
    if (!nsize) {
        if (osize <= SMALL) give(ptr, CLASS(osize)); else free(ptr);
        return NULL;
    }
    if (osize > SMALL && nsize > SMALL) return realloc(ptr, nsize);
    if (osize <= SMALL && nsize <= SMALL && CLASS(osize) == CLASS(nsize)) return ptr;
    void *p = nsize <= SMALL ? take(CLASS(nsize)) : malloc(nsize);
    if (!p) return nsize < osize ? ptr : NULL;   /* Lua counts on shrinking to succeed */
    memcpy(p, ptr, osize < nsize ? osize : nsize);
    if (osize <= SMALL) give(ptr, CLASS(osize)); else free(ptr);
    return p;
}
