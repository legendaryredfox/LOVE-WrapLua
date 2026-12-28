/* love.sound of the engine: the samples of a SoundData, and a Decoder for MP3 data (the WAV one is Lua, in LOVE-WrapLua/sound.lua).
 *
 * sound_block(samples, rate, bits, channels [, bytes]) -> the _b of a SoundData; sound_get(sd, i [, channel]); sound_set(sd, i
 * [, channel], v); sound_string(sd).
 * decoder_open(path or nil, bytes or nil) -> decoder, rate, channels, samples, or nil and the reason; decoder_read(decoder, samples) ->
 * a block, or nil at the end; without a number, all that is left; decoder_seek(decoder, sample). */
#define LUA_CORE
#include <stdlib.h>
#include <string.h>
#include "lua.h"
#include "lauxlib.h"
#include "luafield.h"
#include "mp3.h"
#include "sound.h"

#define BLOCK_META "native.sound"
#define DECODER "native.decoder"

static TString *K_b;
static const Table *block_meta;

const Sound *sound_arg(lua_State *L, int arg) {
    const TValue *o = arg_at(L, arg);
    if (ttistable(o)) {
        const TValue *b = field(hvalue(o), K_b);
        if (ttisuserdata(b) && uvalue(b)->metatable == block_meta) return (const Sound *)(rawuvalue(b) + 1);
    }
    luaL_typerror(L, arg, "SoundData");
    return NULL;
}

void sound_copy16(const Sound *s, int first, int count, int16_t *to) {
    if (s->bits == 16) memcpy(to, (const int16_t *)s->data + first, (size_t)count * 2);
    else for (int i = 0; i < count; i++) to[i] = (int16_t)((s->data[first + i] - 128) * 256);
}

static Sound *push_block(lua_State *L, int samples, int rate, int bits, int channels) {
    Sound *s = lua_newuserdata(L, sizeof(Sound) + (size_t)samples * channels * (bits / 8));
    s->samples = samples; s->rate = rate; s->bits = bits; s->channels = channels;
    luaL_getmetatable(L, BLOCK_META); lua_setmetatable(L, -2);
    return s;
}

static int l_block(lua_State *L) {
    int samples = luaL_checkinteger(L, 1), rate = luaL_checkinteger(L, 2), bits = luaL_checkinteger(L, 3), channels = luaL_checkinteger(L, 4);
    size_t have = 0;
    const char *bytes = luaL_optlstring(L, 5, NULL, &have);
    if ((double)samples * channels * (bits / 8) > 0x4000000) return luaL_error(L, "Not enough memory.");
    Sound *s = push_block(L, samples, rate, bits, channels);
    size_t size = (size_t)samples * channels * (bits / 8);
    if (have > size) have = size;
    if (bytes) memcpy(s->data, bytes, have);
    memset(s->data + have, bits == 8 ? 128 : 0, size - have);
    return 1;
}

/* the index of the value a call means: (sd, i) counts every channel, (sd, i, channel) the samples */
static int place(lua_State *L, const Sound *s, int with_channel, const char *verb) {
    if (!lua_isnumber(L, 2)) luaL_error(L, "bad argument #1 to SoundData:%sSample (expected number)", verb);
    float at = (float)lua_tonumber(L, 2);
    int n = s->samples * s->channels, i = !(at >= 0) ? -1 : at >= 2147483000.0f ? n : (int)at;
    if (with_channel) {
        int c = luaL_checkinteger(L, 3);
        if (c < 1 || c > s->channels) luaL_error(L, "Attempt to %s sample from out-of-range channel!", verb);
        if (i >= s->samples) i = n;
        else if (i >= 0) i = i * s->channels + c - 1;
    }
    if (i < 0 || i >= n) luaL_error(L, "Attempt to %s out-of-range sample!", verb);
    return i;
}
static int l_get(lua_State *L) {
    const Sound *s = sound_arg(L, 1);
    int i = place(L, s, !lua_isnoneornil(L, 3), "get");
    if (s->bits == 16) lua_pushnumber(L, (lua_Number)((const int16_t *)s->data)[i] / 32767);
    else lua_pushnumber(L, (lua_Number)(s->data[i] - 128) / 127);
    return 1;
}
static int l_set(lua_State *L) {
    Sound *s = (Sound *)sound_arg(L, 1);
    int with_channel = !lua_isnoneornil(L, 4), i = place(L, s, with_channel, "set");
    float v = (float)luaL_checknumber(L, with_channel ? 4 : 3);
    /* a value past 1 wraps around, as in LÖVE */
    if (s->bits == 16) ((int16_t *)s->data)[i] = (int16_t)(int)(v * 32767.0f);
    else s->data[i] = (uint8_t)(int)(v * 127.0f + 128.0f);
    return 0;
}
static int l_string(lua_State *L) {
    const Sound *s = sound_arg(L, 1);
    lua_pushlstring(L, (const char *)s->data, (size_t)s->samples * s->channels * (s->bits / 8));
    return 1;
}

/* ------------------------------------------------------------------ Decoder */
typedef struct { Mp3 m; const int16_t *left; long nleft; } Decoder;   /* left: decoded frames nothing has read yet */

static int l_open(lua_State *L) {
    const char *path = luaL_optstring(L, 1, NULL);
    size_t size = 0;
    const char *bytes = luaL_optlstring(L, 2, NULL, &size);
    if (!path && !bytes) return luaL_argerror(L, 1, "a path or the data expected");
    Decoder *d = lua_newuserdata(L, sizeof *d);
    memset(d, 0, sizeof *d);
    luaL_getmetatable(L, DECODER); lua_setmetatable(L, -2);
    if (bytes) {                                      /* the decoder's environment keeps the string */
        lua_newtable(L); lua_pushvalue(L, 2); lua_rawseti(L, -2, 1); lua_setfenv(L, -2);
    }
    if (!mp3_open(&d->m, path, (const unsigned char *)bytes, (long)size)) { lua_pushnil(L); lua_pushstring(L, mp3_why); return 2; }
    lua_pushinteger(L, d->m.rate); lua_pushinteger(L, d->m.channels); lua_pushinteger(L, d->m.length);
    return 4;
}
static int l_close(lua_State *L) { mp3_close(&((Decoder *)luaL_checkudata(L, 1, DECODER))->m); return 0; }

static long pull(Decoder *d, int16_t *to, long want) {
    long got = 0;
    int ch = d->m.channels;
    while (got < want) {
        if (!d->nleft && !(d->nleft = mp3_next(&d->m, &d->left))) break;
        long n = d->nleft < want - got ? d->nleft : want - got;
        if (ch == 2) memcpy(to + got * 2, d->left, (size_t)n * 4);
        else for (long i = 0; i < n; i++) to[got + i] = d->left[i * 2];
        d->left += n * 2; d->nleft -= n; got += n;
    }
    return got;
}
static int l_read(lua_State *L) {
    Decoder *d = luaL_checkudata(L, 1, DECODER);
    long rest = d->m.length - d->m.want + d->nleft, want = luaL_optinteger(L, 2, rest);
    if (!d->m.ctx_ready || rest <= 0 || want <= 0) return 0;
    if (want > rest) want = rest;
    Sound *s = push_block(L, (int)want, d->m.rate, 16, d->m.channels);
    long got = pull(d, (int16_t *)s->data, want);
    s->samples = (int)got;                            /* a file cut short has less than it says */
    return got > 0;
}
static int l_seek(lua_State *L) {
    Decoder *d = luaL_checkudata(L, 1, DECODER);
    long at = luaL_checkinteger(L, 2);
    d->nleft = 0;
    if (d->m.ctx_ready) mp3_seek(&d->m, at < 0 ? 0 : at > d->m.length ? d->m.length : at);
    return 0;
}

void sound_register(lua_State *L) {
    luaL_newmetatable(L, BLOCK_META);
    block_meta = hvalue(L->top - 1);
    lua_pop(L, 1);
    lua_pushliteral(L, "_b");
    K_b = rawtsvalue(L->top - 1);
    luaL_ref(L, LUA_REGISTRYINDEX);
    luaL_newmetatable(L, DECODER);
    lua_pushcfunction(L, l_close); lua_setfield(L, -2, "__gc");
    lua_pop(L, 1);
    static const luaL_Reg funcs[] = { { "sound_block", l_block }, { "sound_get", l_get }, { "sound_set", l_set }, { "sound_string", l_string },
        { "decoder_open", l_open }, { "decoder_read", l_read }, { "decoder_seek", l_seek }, { NULL, NULL } };
    for (const luaL_Reg *r = funcs; r->name; r++) { lua_pushcfunction(L, r->func); lua_setfield(L, -2, r->name); }
}
