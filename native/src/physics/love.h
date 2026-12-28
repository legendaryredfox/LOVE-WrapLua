/* The part of LÖVE core (src/common) that LÖVE 11.5 physics code asks for, on the engine Lua. The physics sources in
 * third_party/love-physics-11.5 find these names through common/ *.h. */
#ifndef PHYSICS_LOVE_H
#define PHYSICS_LOVE_H

#include <cstdio>
#include <cstring>
#include <exception>
#include <string>
#include <vector>

extern "C" {
#include "lua.h"
#include "lauxlib.h"
}

#define LOVE_EXPORT
#define LOVE_M_PI 3.14159265358979323846
#define LOVE_M_TORAD ((float) (LOVE_M_PI / 180.0))
#define LOVE_M_TODEG ((float) (180.0 / LOVE_M_PI))
#define LOVE_TORAD(x) ((float) ((x) * LOVE_M_TORAD))
#define LOVE_TODEG(x) ((float) ((x) * LOVE_M_TODEG))

typedef unsigned char uint8;
typedef unsigned short uint16;
typedef unsigned int uint32;
typedef signed int int32;

namespace love
{

class Exception : public std::exception
{
public:
	Exception(const char *fmt, ...) __attribute__((format(printf, 2, 3)));
	const char *what() const noexcept override { return message; }

private:
	char message[160];
};

/* Types form a tree four levels deep at most, so a walk to the root answers isa. */
class Type
{
public:
	Type(const char *name, Type *parent) : name(name), parent(parent) {}
	Type(const Type &) = delete;

	const char *getName() const { return name; }
	bool isa(const Type &other) const
	{
		for (const Type *t = this; t != nullptr; t = t->parent)
			if (t == &other) return true;
		return false;
	}
	bool isa(const char *other) const
	{
		for (const Type *t = this; t != nullptr; t = t->parent)
			if (strcmp(t->name, other) == 0) return true;
		return false;
	}

	int metatable = LUA_NOREF;   /* registry reference, set by luax_register_type */

private:
	const char *const name;
	Type *const parent;
};

/* Only the Lua thread touches physics objects, so the count is a plain int. */
class Object
{
public:
	static love::Type type;

	Object() {}
	Object(const Object &) {}
	virtual ~Object() = 0;

	int getReferenceCount() const { return count; }
	void retain() { count++; }
	void release() { if (--count == 0) delete this; }

private:
	int count = 1;
};

enum class Acquire { RETAIN, NORETAIN };

template <typename T>
class StrongRef
{
public:
	StrongRef() {}
	StrongRef(T *obj, Acquire acquire = Acquire::RETAIN) : object(obj)
	{
		if (object && acquire == Acquire::RETAIN) object->retain();
	}
	StrongRef(const StrongRef &other) : object(other.object) { if (object) object->retain(); }
	StrongRef(StrongRef &&other) : object(other.object) { other.object = nullptr; }
	~StrongRef() { if (object) object->release(); }

	StrongRef &operator=(const StrongRef &other) { set(other.object); return *this; }
	T *operator->() const { return object; }
	explicit operator bool() const { return object != nullptr; }
	operator T *() const { return object; }
	T *get() const { return object; }
	void set(T *obj, Acquire acquire = Acquire::RETAIN)
	{
		if (obj && acquire == Acquire::RETAIN) obj->retain();
		if (object) object->release();
		object = obj;
	}

private:
	T *object = nullptr;
};

/* Physics is the only module here. */
class Module : public Object
{
public:
	static love::Type type;
	enum ModuleType { M_PHYSICS, M_MAX_ENUM };

	virtual ModuleType getModuleType() const = 0;
	virtual const char *getName() const = 0;

	template <typename T>
	static T *getInstance(ModuleType) { return (T *) instance; }
	static Module *instance;
};

/* A Lua value held from C++. */
class Reference
{
public:
	Reference() {}
	Reference(lua_State *L) { ref(L); }
	virtual ~Reference() { unref(); }

	void ref(lua_State *L);    /* takes the value on top of the stack */
	void unref();
	void push(lua_State *L);

private:
	int idx = LUA_NOREF;
};

/* Constants of up to a dozen names: a linear search beats a hash table that has to be built at boot. */
template <typename T, unsigned int SIZE>
class StringMap
{
public:
	struct Entry
	{
		const char *key;
		T value;
	};

	StringMap(const Entry *entries, unsigned int bytes) : entries(entries), count(bytes / sizeof(Entry)) {}

	bool find(const char *key, T &value) const
	{
		for (unsigned int i = 0; i < count; i++)
			if (strcmp(entries[i].key, key) == 0) { value = entries[i].value; return true; }
		return false;
	}
	bool find(T value, const char *&key) const
	{
		for (unsigned int i = 0; i < count; i++)
			if (entries[i].value == value) { key = entries[i].key; return true; }
		return false;
	}
	std::vector<std::string> getNames() const
	{
		std::vector<std::string> names;
		for (unsigned int i = 0; i < count; i++) names.emplace_back(entries[i].key);
		return names;
	}

private:
	const Entry *entries;
	unsigned int count;
};

/* What a physics object is in Lua. The mark tells it from userdata of other libraries. */
struct Proxy
{
	static const unsigned int MARK = 0x4c4f5645;
	unsigned int mark;
	love::Type *type;
	Object *object;
};

struct WrappedModule
{
	Module *module;
	const char *name;
	love::Type *type;
	const luaL_Reg *functions;
	const lua_CFunction *types;
};

enum APIType { API_FUNCTION, API_METHOD, API_FIELD, API_CONSTANT };
enum DeprecationType { DEPRECATED_NO_REPLACEMENT, DEPRECATED_REPLACED, DEPRECATED_RENAMED };

Reference *luax_refif(lua_State *L, int type);
bool luax_checkboolean(lua_State *L, int idx);
int luax_assert_argc(lua_State *L, int min);
int luax_assert_argc(lua_State *L, int min, int max);
int luax_register_module(lua_State *L, const WrappedModule &m);   /* returns the module table */
int luax_register_type(lua_State *L, love::Type *type, ...);
void luax_pushtype(lua_State *L, love::Type &type, love::Object *object);
int luax_typerror(lua_State *L, int narg, const char *name);
int luax_enumerror(lua_State *L, const char *what, const std::vector<std::string> &values, const char *value);

/* The functions keep working under their old names; LÖVE only prints a note about them. */
static inline void luax_markdeprecated(lua_State *, const char *, APIType, DeprecationType, const char *) {}

static inline bool luax_toboolean(lua_State *L, int idx) { return lua_toboolean(L, idx) != 0; }
static inline void luax_pushboolean(lua_State *L, bool b) { lua_pushboolean(L, b); }
static inline bool luax_optboolean(lua_State *L, int idx, bool b) { return lua_isboolean(L, idx) ? luax_toboolean(L, idx) : b; }
static inline size_t luax_objlen(lua_State *L, int idx) { return lua_objlen(L, idx); }

template <typename T>
void luax_pushtype(lua_State *L, T *object) { luax_pushtype(L, T::type, object); }
template <typename T>
void luax_pushtype(lua_State *L, StrongRef<T> &object) { luax_pushtype(L, T::type, object.get()); }

/* The object at idx, or null when the value is no physics object. */
static inline Proxy *luax_proxy(lua_State *L, int idx)
{
	Proxy *p = lua_type(L, idx) == LUA_TUSERDATA ? (Proxy *) lua_touserdata(L, idx) : nullptr;
	return p != nullptr && lua_objlen(L, idx) == sizeof(Proxy) && p->mark == Proxy::MARK ? p : nullptr;
}

template <typename T>
T *luax_checktype(lua_State *L, int idx)
{
	Proxy *p = luax_proxy(L, idx);
	if (p == nullptr || !p->type->isa(T::type)) luax_typerror(L, idx, T::type.getName());
	if (p->object == nullptr) luaL_error(L, "Cannot use object after it has been released.");
	return (T *) p->object;
}

/* A Lua error is a longjmp, so it is raised after the catch block has let go of the exception. */
template <typename F>
int luax_catchexcept(lua_State *L, const F &func)
{
	bool failed = false;
	try { func(); }
	catch (const std::exception &e) { failed = true; lua_pushstring(L, e.what()); }
	return failed ? luaL_error(L, "%s", lua_tostring(L, -1)) : 0;
}

template <typename F, typename G>
int luax_catchexcept(lua_State *L, const F &func, const G &finally)
{
	bool failed = false;
	try { func(); }
	catch (const std::exception &e) { failed = true; lua_pushstring(L, e.what()); }
	finally(failed);
	return failed ? luaL_error(L, "%s", lua_tostring(L, -1)) : 0;
}

} // love

#endif
