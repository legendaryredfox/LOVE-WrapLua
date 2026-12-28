#ifndef SOUND_H
#define SOUND_H
#include <stdint.h>
#include "lua.h"

/* The samples of a SoundData, a userdata in the _b field of the Lua object: 16 bits signed, or 8 bits with 128 for silence. */
typedef struct { int samples, rate, bits, channels; uint8_t data[] __attribute__((aligned(8))); } Sound;

/* The samples of the object at arg; raises when it is not a SoundData. */
const Sound *sound_arg(lua_State *L, int arg);
/* Copies `count` single values from `first` on as 16-bit ones. */
void sound_copy16(const Sound *s, int first, int count, int16_t *to);

#endif
