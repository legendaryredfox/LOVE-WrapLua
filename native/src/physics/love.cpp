/* LÖVE core for the physics code: see love.h. */
#include "love.h"

#include <cstdarg>
#include <cstdlib>

extern "C" {
#include "lstate.h"
}

/* The stock handler prints the name of a stray exception and brings 40 KB of name decoder along for it. */
namespace __gnu_cxx { void __verbose_terminate_handler() { abort(); } }

namespace love
{

love::Type Object::type("Object", nullptr);
love::Type Module::type("Module", &Object::type);
Module *Module::instance = nullptr;

Object::~Object() {}

Exception::Exception(const char *fmt, ...)
{
	va_list args;
	va_start(args, fmt);
	vsnprintf(message, sizeof message, fmt, args);
	va_end(args);
}

/* The main state, for a reference that is dropped by the collector: a coroutine may be gone by then. */
static lua_State *mainL;

void Reference::ref(lua_State *L)
{
	unref();
	idx = luaL_ref(L, LUA_REGISTRYINDEX);
}

void Reference::unref()
{
	if (idx != LUA_NOREF) luaL_unref(mainL, LUA_REGISTRYINDEX, idx);
	idx = LUA_NOREF;
}

void Reference::push(lua_State *L)
{
	if (idx != LUA_NOREF) lua_rawgeti(L, LUA_REGISTRYINDEX, idx);
	else lua_pushnil(L);
}

Reference *luax_refif(lua_State *L, int type)
{
	if (lua_gettop(L) == 0) return nullptr;   /* world:setContactFilter() */
	if (lua_type(L, -1) == type) return new Reference(L);
	lua_pop(L, 1);
	return nullptr;
}

bool luax_checkboolean(lua_State *L, int idx)
{
	luaL_checktype(L, idx, LUA_TBOOLEAN);
	return luax_toboolean(L, idx);
}

int luax_assert_argc(lua_State *L, int min)
{
	int argc = lua_gettop(L);
	if (argc < min) return luaL_error(L, "Incorrect number of arguments. Got [%d], expected at least [%d]", argc, min);
	return 0;
}

int luax_assert_argc(lua_State *L, int min, int max)
{
	int argc = lua_gettop(L);
	if (argc < min || argc > max) return luaL_error(L, "Incorrect number of arguments. Got [%d], expected [%d-%d]", argc, min, max);
	return 0;
}

int luax_typerror(lua_State *L, int narg, const char *name)
{
	Proxy *p = luax_proxy(L, narg);
	const char *got = p != nullptr ? p->type->getName() : luaL_typename(L, narg);
	return luaL_argerror(L, narg, lua_pushfstring(L, "%s expected, got %s", name, got));
}

/* Thrown, not raised: the caller's list of names has to be freed on the way out, and guarded() makes the Lua error. */
int luax_enumerror(lua_State *, const char *what, const std::vector<std::string> &values, const char *value)
{
	std::string list;
	for (const std::string &v : values) list += (list.empty() ? "'" : ", '") + v + "'";
	throw Exception("Invalid %s '%s', expected one of: %s", what, value, list.c_str());
}

/* ── objects in Lua ────────────────────────────────────────────── */
static int objects = LUA_NOREF;   /* weak table: object address to its userdata */

/* A method called by hand can get any value as its self. */
static Proxy *self(lua_State *L)
{
	Proxy *p = luax_proxy(L, 1);
	if (p == nullptr) luax_typerror(L, 1, "Object");
	return p;
}

static int w_gc(lua_State *L)
{
	Proxy *p = self(L);
	Object *object = p->object;
	p->object = nullptr;
	if (object != nullptr) object->release();
	return 0;
}

static int w_release(lua_State *L)
{
	Proxy *p = self(L);
	Object *object = p->object;
	if (object != nullptr)
	{
		lua_rawgeti(L, LUA_REGISTRYINDEX, objects);
		lua_pushlightuserdata(L, object);
		lua_pushnil(L);
		lua_rawset(L, -3);
		p->object = nullptr;
		object->release();
	}
	luax_pushboolean(L, object != nullptr);
	return 1;
}

static int w_type(lua_State *L)
{
	lua_pushstring(L, self(L)->type->getName());
	return 1;
}

static int w_typeOf(lua_State *L)
{
	luax_pushboolean(L, self(L)->type->isa(luaL_checkstring(L, 2)));
	return 1;
}

static int w_tostring(lua_State *L)
{
	Proxy *p = self(L);
	lua_pushfstring(L, "%s: %p", p->type->getName(), p->object);
	return 1;
}

static int w_eq(lua_State *L)
{
	Proxy *a = luax_proxy(L, 1), *b = luax_proxy(L, 2);
	luax_pushboolean(L, a != nullptr && b != nullptr && a->object == b->object && a->object != nullptr);
	return 1;
}

static const luaL_Reg common[] = {
	{ "__gc", w_gc }, { "__eq", w_eq }, { "__tostring", w_tostring },
	{ "release", w_release }, { "type", w_type }, { "typeOf", w_typeOf }, { nullptr, nullptr }
};

void luax_pushtype(lua_State *L, love::Type &type, love::Object *object)
{
	if (object == nullptr) { lua_pushnil(L); return; }
	luaL_checkstack(L, 4, "physics object");
	lua_rawgeti(L, LUA_REGISTRYINDEX, objects);
	lua_pushlightuserdata(L, object);
	lua_rawget(L, -2);
	if (lua_type(L, -1) != LUA_TUSERDATA)
	{
		lua_pop(L, 1);
		Proxy *p = (Proxy *) lua_newuserdata(L, sizeof(Proxy));
		p->mark = Proxy::MARK;
		p->type = &type;
		p->object = object;
		object->retain();
		lua_rawgeti(L, LUA_REGISTRYINDEX, type.metatable);
		lua_setmetatable(L, -2);
		lua_pushlightuserdata(L, object);
		lua_pushvalue(L, -2);
		lua_rawset(L, -4);
	}
	lua_remove(L, -2);
}

/* Every function goes through here. Some of LÖVE's functions let a failed Box2D assertion out: LuaJIT makes a Lua error of an
 * exception that reaches it, this Lua would let it end the program. */
static int guarded(lua_State *L)
{
	lua_CFunction function = (lua_CFunction) lua_touserdata(L, lua_upvalueindex(1));
	bool failed = false;
	int results = 0;
	try { results = function(L); }
	catch (const std::exception &e) { failed = true; lua_settop(L, 0); lua_pushstring(L, e.what()); }
	return failed ? luaL_error(L, "%s", lua_tostring(L, -1)) : results;
}

static void set_functions(lua_State *L, const luaL_Reg *list)
{
	for (; list->name != nullptr; list++)
	{
		lua_pushlightuserdata(L, (void *) list->func);
		lua_pushcclosure(L, guarded, 1);
		lua_setfield(L, -2, list->name);
	}
}

int luax_register_type(lua_State *L, love::Type *type, ...)
{
	lua_newtable(L);
	lua_pushvalue(L, -1);
	lua_setfield(L, -2, "__index");
	luaL_register(L, nullptr, common);
	va_list lists;
	va_start(lists, type);
	while (const luaL_Reg *list = va_arg(lists, const luaL_Reg *)) set_functions(L, list);
	va_end(lists);
	type->metatable = luaL_ref(L, LUA_REGISTRYINDEX);
	return 0;
}

int luax_register_module(lua_State *L, const WrappedModule &m)
{
	Module::instance = m.module;
	lua_newtable(L);
	for (const lua_CFunction *open = m.types; *open != nullptr; open++) (*open)(L);
	set_functions(L, m.functions);
	return 1;
}

} // love

extern "C" int luaopen_love_physics(lua_State *L);

/* native.physics(): the love.physics table. Nothing of it takes memory in Lua until a game asks. */
extern "C" int physics_open(lua_State *L)
{
	love::mainL = G(L)->mainthread;
	lua_newtable(L);
	lua_newtable(L);
	lua_pushliteral(L, "v");
	lua_setfield(L, -2, "__mode");
	lua_setmetatable(L, -2);
	love::objects = luaL_ref(L, LUA_REGISTRYINDEX);
	return luaopen_love_physics(L);
}
