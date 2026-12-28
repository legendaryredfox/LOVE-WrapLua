/* Reading Lua's tables and arguments without the API: a field by its interned key, an argument in place. Include after lua.h with
 * LUA_CORE defined. Tied to the Lua 5.1.5 in third_party/. */
#ifndef LUAFIELD_H
#define LUAFIELD_H
#include "lobject.h"
#include "lstate.h"
#include "ltable.h"
#include "lstring.h"

static inline const TValue *field(const Table *t, const TString *key) {
    const Node *n = gnode(t, lmod(key->tsv.hash, sizenode(t)));
    do {
        if (rawtsvalue(gkey(n)) == key && ttisstring(gkey(n))) return gval(n);
        n = gnext(n);
    } while (n);
    return luaO_nilobject;
}
static inline const TValue *arg_at(lua_State *L, int i) { return L->base + i - 1 < L->top ? L->base + i - 1 : luaO_nilobject; }
#endif
