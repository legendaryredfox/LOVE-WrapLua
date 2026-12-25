#ifndef LUAALLOC_H
#define LUAALLOC_H
#include <stddef.h>
void *lua_pool_alloc(void *ud, void *ptr, size_t osize, size_t nsize);   /* a lua_Alloc */
#endif
