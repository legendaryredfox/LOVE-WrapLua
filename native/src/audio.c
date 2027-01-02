/* Audio for the native PSP backend: a software mixer on its own thread, feeding one sceAudio channel.
 *
 * A source plays an MP3 file or string, decoded on the Media Engine (mp3.c, docs/adr/002-psp-native-audio-format.md), the samples of a
 * SoundData, or what the game queues. MP3 data is decoded whole when it is small ("static") and streamed when it is large or asked to be.
 * Each source plays as its own voice: pitch by linear resampling, volume, place and filter (place.c, mix.c), looping, pause, seek. Up to
 * MAX_VOICES play at once.
 *
 * Thread model: Lua calls change plain 32-bit fields of a source (atomic on the PSP) and the voice list under
 * a short interrupt-suspend section. The mixer thread owns playback positions and the decoders, and is the only
 * place a source is freed: __gc parks it on a graveyard list that the mixer empties between blocks.
 */
#include <pspkernel.h>
#include <pspaudio.h>
#include <pspthreadman.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include "mp3.h"
#include "mix.h"
#include "place.h"
#include "sound.h"
#include "fpu.h"
#include "lua.h"
#include "lauxlib.h"

#define OUT_RATE    44100
#define BLOCK       1024          /* frames per output block: 23 ms */
#define RAMP        64            /* frames a volume keeps while it moves to a new one, over one block */
#define MAX_VOICES  24
#define STATIC_MAX  (3 * 1024 * 1024)   /* bytes of decoded PCM above which an MP3 file streams */
#define SBUF_FRAMES 2048
#define MAX_QUEUE   64

enum { ST_STOPPED = 0, ST_PLAYING = 1, ST_PAUSED = 2 };

typedef struct Pcm {
    int refs;
    int16_t *data;
    long frames;
    int rate, channels;
} Pcm;

/* MP3 data that sources share, for the ones that have no file */
typedef struct Bytes { int refs; long size; unsigned char data[]; } Bytes;

typedef struct { int16_t *data; long frames, room; } Chunk;
typedef struct {
    int size;                      /* chunks it has */
    volatile int head, count;      /* the one that plays, and how many wait with it; the mixer takes them off */
    int tail;                      /* where the next one goes */
    Chunk chunk[];
} Queue;

typedef struct Src {
    Pcm *pcm;                      /* static: whole decoded file */
    int is_stream;
    Mp3 m;
    int m_open;
    Bytes *bytes;                  /* what a stream reads instead of the file at path */
    char path[256];
    Queue *queue;
    int rate, channels;
    long total_frames;

    volatile int state;
    volatile float pitch;
    volatile int loop;
    volatile long seek_to;         /* frame to jump to, or -1 */
    volatile int dead;
    Place place;                   /* written by Lua, then `changed` goes up */
    volatile int changed;

    /* owned by the mixer */
    int seen, seen_listener;       /* the `changed` counts the next ones were worked out for */
    int step;                      /* source frames per output frame, 16.16 */
    int left, right, to_left, to_right;   /* what the voice is multiplied by now, and at the end of the block */
    int filtered, fresh;           /* fresh: nothing of it was heard yet, so its volume is there at once */
    Shelves *shelves;
    uint64_t pos;                  /* 16.16 frame index into the whole source, for static and streamed alike; into the first chunk of a queue */

    int16_t *sbuf;                 /* stream window, SBUF_FRAMES stereo frames; only streams have one */
    long sbase;                    /* absolute frame index of sbuf[0] */
    int sfill;                     /* valid frames in sbuf */
    int eof;
} Src;

static Src *voices[MAX_VOICES];
static int nvoices = 0;
static Src *graveyard[64];
static int ngrave = 0;
static Listener listener;
static volatile float master = 1;
static volatile int listener_changed = 1;
static volatile int started = 0;
static SceUID mixer_thread = -1;

/* ------------------------------------------------------------------ sources */
/* Decodes all of an MP3 file; NULL when it is too large (the caller then streams it) or cannot be played. */
static Pcm *read_static(const char *path, Bytes *bytes, int *too_big) {
    Mp3 m;
    Pcm *p = NULL;
    *too_big = 0;
    if (!mp3_open(&m, path, bytes ? bytes->data : NULL, bytes ? bytes->size : 0)) return NULL;
    if (m.length * 2 * m.channels > STATIC_MAX) { *too_big = 1; mp3_close(&m); return NULL; }
    if ((p = calloc(1, sizeof *p)) && (p->data = malloc((size_t)m.length * 2 * m.channels))) {
        const int16_t *blk;
        long n;
        while ((n = mp3_next(&m, &blk)) > 0) {
            int16_t *to = p->data + p->frames * m.channels;
            if (m.channels == 2) memcpy(to, blk, (size_t)n * 4);
            else for (long i = 0; i < n; i++) to[i] = blk[i * 2];
            p->frames += n;
        }
        p->refs = 1; p->rate = m.rate; p->channels = m.channels;
    }
    if (p && !p->frames) { snprintf(mp3_why, sizeof mp3_why, p->data ? "no sound in the file" : "out of memory"); free(p->data); free(p); p = NULL; }
    mp3_close(&m);
    return p;
}

static int stream_open(Src *s) {
    s->sbuf = malloc(SBUF_FRAMES * 4);
    if (!s->sbuf) { snprintf(mp3_why, sizeof mp3_why, "out of memory"); return 0; }
    if (!mp3_open(&s->m, s->path, s->bytes ? s->bytes->data : NULL, s->bytes ? s->bytes->size : 0)) return 0;
    s->m_open = 1;
    s->rate = s->m.rate; s->channels = s->m.channels;
    s->total_frames = s->m.length;
    return 1;
}

static void src_free(Src *s) {
    if (s->pcm && --s->pcm->refs == 0) { free(s->pcm->data); free(s->pcm); }
    if (s->m_open) mp3_close(&s->m);
    if (s->bytes && --s->bytes->refs == 0) free(s->bytes);
    if (s->queue) for (int i = 0; i < s->queue->size; i++) free(s->queue->chunk[i].data);
    free(s->queue); free(s->shelves); free(s->sbuf);
    free(s);
}

/* ------------------------------------------------------------------ mixer */
static void rewind_src(Src *s) {
    s->pos = 0;
    if (s->is_stream) {
        if (s->m_open) mp3_seek(&s->m, 0);
        s->sbase = 0; s->sfill = 0; s->eof = 0;
    }
}

/* Streams: make frames [idx, idx + 1] available in sbuf; returns 0 at the end of the file. */
static int stream_ensure(Src *s, long idx) {
    for (;;) {
        if (idx + 1 < s->sbase + s->sfill) return 1;
        if (s->eof) return idx < s->sbase + s->sfill;
        /* keep the last frame so interpolation can look back, then decode forward */
        if (s->sfill > 0) {
            s->sbuf[0] = s->sbuf[(s->sfill - 1) * 2]; s->sbuf[1] = s->sbuf[(s->sfill - 1) * 2 + 1];
            s->sbase += s->sfill - 1;
            s->sfill = 1;
        }
        const int16_t *blk;
        long fr = mp3_next(&s->m, &blk);
        if (fr <= 0) { s->eof = 1; continue; }
        memcpy(s->sbuf + s->sfill * 2, blk, (size_t)fr * 4);
        s->sfill += (int)fr;
    }
}

/* One output frame between two source frames of `ch` channels, for the places mix_run does not reach. */
static void mix_one(const Src *s, const int16_t *a, const int16_t *b, int ch, int32_t *acc) {
    int frac = (int)(s->pos & 0xFFFF), o = ch - 1;
    int l = a[0] + (((b[0] - a[0]) * frac) >> 16), r = a[o] + (((b[o] - a[o]) * frac) >> 16);
    acc[0] += (l * s->left) >> MIX_BITS; acc[1] += (r * s->right) >> MIX_BITS;
}

/* What was queued, chunk after chunk; a chunk that was played is free for the next one. */
static void mix_queue(Src *s, int32_t *acc, int n) {
    Queue *q = s->queue;
    int ch = s->channels;
    for (int i = 0; i < n;) {
        if (!q->count) { s->pos = 0; s->state = ST_STOPPED; return; }
        const Chunk *c = &q->chunk[q->head];
        long idx = (long)(s->pos >> 16);
        if (idx >= c->frames) {
            s->pos -= (uint64_t)c->frames << 16;
            int f = sceKernelCpuSuspendIntr();
            q->head = (q->head + 1) % q->size; q->count--;
            sceKernelCpuResumeIntr(f);
            continue;
        }
        long cnt = mix_run(c->data, ch, idx, (uint32_t)(s->pos & 0xFFFF), (uint32_t)s->step, c->frames - 1 - idx, s->left, s->right, acc + i * 2, n - i);
        if (cnt <= 0) {
            const int16_t *a = c->data + idx * ch, *b = idx + 1 < c->frames ? a + ch : q->count > 1 ? q->chunk[(q->head + 1) % q->size].data : a;
            mix_one(s, a, b, ch, acc + i * 2);
            cnt = 1;
        }
        s->pos += (uint64_t)cnt * (uint32_t)s->step; i += (int)cnt;
    }
}

/* Adds up to n output frames of one source to acc. */
static void mix_voice(Src *s, int32_t *acc, int n) {
    if (s->queue) { mix_queue(s, acc, n); return; }
    int ch = s->is_stream ? 2 : s->pcm->channels;
    for (int i = 0; i < n;) {
        const int16_t *d; long idx = (long)(s->pos >> 16), limit;
        if (s->is_stream) { d = s->sbuf; idx -= s->sbase; limit = s->sfill; }
        else { d = s->pcm->data; limit = s->pcm->frames; }
        if (idx >= 0 && idx < limit) {   /* the stretch that needs no decoding and no end-of-source care, in one tight loop */
            long cnt = mix_run(d, ch, idx, (uint32_t)(s->pos & 0xFFFF), (uint32_t)s->step, limit - 1 - idx, s->left, s->right, acc + i * 2, n - i);
            if (cnt > 0) { s->pos += (uint64_t)cnt * (uint32_t)s->step; i += (int)cnt; continue; }
        }
        if (s->is_stream) {
            long at = (long)(s->pos >> 16);
            if (!stream_ensure(s, at)) goto ended;
            idx = at - s->sbase; limit = s->sfill;
        } else if (idx >= limit) goto ended;
        mix_one(s, d + idx * ch, idx + 1 < limit ? d + (idx + 1) * ch : d + idx * ch, ch, acc + i * 2);
        s->pos += (uint32_t)s->step; i++;
        continue;
    ended:;
        int empty = s->pos == 0;                      /* nothing could be read: looping would never end */
        rewind_src(s);
        if (!s->loop || empty) { s->state = ST_STOPPED; return; }
    }
}

static int fixed(float gain) { return (int)(gain * MIX_ONE + (gain < 0 ? -0.5f : 0.5f)); }

/* Works out how the source is heard, when it or the listener changed. */
static void look(Src *s) {
    int changed = s->changed, lchanged = listener_changed;
    if (changed == s->seen && lchanged == s->seen_listener) return;
    s->seen = changed; s->seen_listener = lchanged;
    Heard h;
    place_heard(&listener, &s->place, s->channels, &h);
    float vol = master, step = (float)s->rate / OUT_RATE * s->pitch * h.pitch;
    float left = h.left * vol, right = h.right * vol;
    s->to_left = fixed(left > 7.9f ? 7.9f : left); s->to_right = fixed(right > 7.9f ? 7.9f : right);
    s->step = step >= 64 ? 64 << 16 : step * 65536 < 1 ? 1 : (int)(step * 65536);
    s->filtered = h.low != 1 || h.high != 1;
    if (s->filtered) {
        if (!s->shelves) s->shelves = calloc(1, sizeof(Shelves));
        if (s->shelves) shelves_set(s->shelves, OUT_RATE, h.low, h.high); else s->filtered = 0;
    } else if (s->shelves) { memset(s->shelves, 0, sizeof(Shelves)); }
}

/* One block of a voice: where Lua sent it, how it is heard now, then its frames. */
static void play_voice(Src *s, int32_t *acc) {
    static int32_t dry[BLOCK * 2];
    if (s->seek_to >= 0) {
        long t = s->seek_to; s->seek_to = -1;
        if (!s->queue) {
            if (t >= s->total_frames) {
                rewind_src(s);
                if (!s->loop) { s->state = ST_STOPPED; return; }
                t = 0;
            }
            if (s->is_stream) { mp3_seek(&s->m, t); s->sbase = t; s->sfill = 0; s->eof = 0; }
        }
        s->pos = (uint64_t)t << 16;
    }
    look(s);
    if (s->fresh) {
        s->left = s->to_left; s->right = s->to_right; s->fresh = 0;
        if (s->shelves) { memset(s->shelves->hz, 0, sizeof s->shelves->hz); memset(s->shelves->lz, 0, sizeof s->shelves->lz); }
    }
    int32_t *to = acc;
    if (s->filtered) { memset(dry, 0, sizeof dry); to = dry; }
    if (s->left == s->to_left && s->right == s->to_right) mix_voice(s, to, BLOCK);
    else {
        int l = s->left, r = s->right;
        for (int i = RAMP; i <= BLOCK && s->state == ST_PLAYING; i += RAMP) {
            s->left = l + (s->to_left - l) * i / BLOCK; s->right = r + (s->to_right - r) * i / BLOCK;
            mix_voice(s, to + (i - RAMP) * 2, RAMP);
        }
        s->left = s->to_left; s->right = s->to_right;
    }
    if (s->filtered) shelves_run(s->shelves, dry, acc, BLOCK);
}

static void drain_graveyard(void) {
    for (;;) {
        Src *s = NULL;
        int f = sceKernelCpuSuspendIntr();
        if (ngrave > 0) s = graveyard[--ngrave];
        sceKernelCpuResumeIntr(f);
        if (!s) return;
        src_free(s);
    }
}

/* What the mixer plays, kept for native.audio_tap: tests compare it with what LÖVE plays. */
static int16_t *volatile tap;
static volatile int tap_frames, tapped;

static int16_t outbuf[2][BLOCK * 2] __attribute__((aligned(64)));

volatile int mixer_fpu_traps = -1;   /* -1 until the mixer thread has started, see native.fpu_traps */

static int mixer_main(SceSize args, void *argp) {
    fpu_traps_off();
    mixer_fpu_traps = fpu_traps();
    int ch = sceAudioChReserve(PSP_AUDIO_NEXT_CHANNEL, BLOCK, PSP_AUDIO_FORMAT_STEREO);
    int cur = 0;
    static int32_t acc[BLOCK * 2];
    while (started) {
        drain_graveyard();
        Src *snap[MAX_VOICES]; int n;
        int f = sceKernelCpuSuspendIntr();
        n = nvoices;
        for (int i = 0; i < n; i++) snap[i] = voices[i];
        sceKernelCpuResumeIntr(f);
        memset(acc, 0, sizeof acc);
        for (int i = 0; i < n; i++) if (snap[i]->state == ST_PLAYING && !snap[i]->dead) play_voice(snap[i], acc);
        int16_t *o = outbuf[cur];
        for (int i = 0; i < BLOCK * 2; i++) { int v = acc[i]; o[i] = (int16_t)(v > 32767 ? 32767 : v < -32768 ? -32768 : v); }
        if (tap && tapped < tap_frames) {
            int n = tap_frames - tapped < BLOCK ? tap_frames - tapped : BLOCK;
            memcpy(tap + tapped * 2, o, (size_t)n * 4);
            tapped += n;
        }
        /* finished voices leave the list */
        f = sceKernelCpuSuspendIntr();
        for (int i = 0; i < nvoices; ) {
            if (voices[i]->state != ST_PLAYING) { voices[i] = voices[--nvoices]; } else i++;
        }
        sceKernelCpuResumeIntr(f);
        if (ch >= 0) sceAudioOutputBlocking(ch, PSP_AUDIO_VOLUME_MAX, o);
        else sceKernelDelayThread(23000);
        cur ^= 1;
    }
    if (ch >= 0) sceAudioChRelease(ch);
    return 0;
}

static void ensure_mixer(void) {
    if (started) return;
    started = 1;
    mixer_thread = sceKernelCreateThread("audio", mixer_main, 0x12, 0x4000, 0, NULL);
    if (mixer_thread >= 0) sceKernelStartThread(mixer_thread, 0, NULL);
    else started = 0;
}

/* ------------------------------------------------------------------ Lua API */
#define SRC "psp.source"
static Src *check_src(lua_State *L, int i) {
    Src **p = luaL_checkudata(L, i, SRC);
    if (!*p) luaL_error(L, "source was released");
    return *p;
}

/* A new source on top of the stack, freed with it if what follows raises an error. */
static Src *push_src(lua_State *L) {
    Src **p = lua_newuserdata(L, sizeof(Src *));
    *p = NULL;
    luaL_getmetatable(L, SRC); lua_setmetatable(L, -2);
    Src *s = calloc(1, sizeof(Src));
    if (!s) { luaL_error(L, "Not enough memory."); return NULL; }
    s->pitch = 1; s->seek_to = -1; s->changed = 1; s->fresh = 1;
    place_default(&s->place);
    return *p = s;
}
static int refuse(lua_State *L, const char *what) { lua_pushnil(L); lua_pushfstring(L, "%s: %s", what, mp3_why); return 2; }

/* audio_new(path [, stream]) or audio_new(nil, stream, bytes) -> source, or nil and the reason */
static int l_audio_new(lua_State *L) {
    const char *path = luaL_optstring(L, 1, NULL);
    int want_stream = lua_toboolean(L, 2), too_big = 0;
    size_t size = 0;
    const char *bytes = path ? NULL : luaL_checklstring(L, 3, &size);
    Src *s = push_src(L);
    if (path) snprintf(s->path, sizeof s->path, "%s", path);
    else {
        if (!(s->bytes = malloc(sizeof(Bytes) + size))) return luaL_error(L, "Not enough memory.");
        s->bytes->refs = 1; s->bytes->size = (long)size;
        memcpy(s->bytes->data, bytes, size);
    }
    if (!want_stream) {
        s->pcm = read_static(s->path, s->bytes, &too_big);
        if (s->pcm) { s->rate = s->pcm->rate; s->channels = s->pcm->channels; s->total_frames = s->pcm->frames; return 1; }
        if (!too_big) return refuse(L, "could not decode the MP3 data");
    }
    s->is_stream = 1;
    return stream_open(s) ? 1 : refuse(L, "could not open the MP3 data");
}

/* audio_sound(SoundData) -> a static source with a copy of the samples */
static int l_audio_sound(lua_State *L) {
    const Sound *d = sound_arg(L, 1);
    Src *s = push_src(L);
    int count = d->samples * d->channels;
    Pcm *p = s->pcm = calloc(1, sizeof(Pcm));
    if (p) { p->refs = 1; p->data = malloc((size_t)count * 2 + 2); }
    if (!p || !p->data) return luaL_error(L, "Not enough memory.");
    sound_copy16(d, 0, count, p->data);
    s->total_frames = p->frames = d->samples;
    s->rate = p->rate = d->rate; s->channels = p->channels = d->channels;
    return 1;
}

/* audio_queueable(rate, channels, chunks) -> a source that plays what audio_queue gives it */
static Queue *new_queue(lua_State *L, int size) {
    Queue *q = calloc(1, sizeof(Queue) + (size_t)size * sizeof(Chunk));
    if (!q) luaL_error(L, "Not enough memory.");
    q->size = size;
    return q;
}
static int l_audio_queueable(lua_State *L) {
    int rate = luaL_checkinteger(L, 1), channels = luaL_checkinteger(L, 2), size = luaL_checkinteger(L, 3);
    Src *s = push_src(L);
    s->queue = new_queue(L, size < 1 ? 1 : size > MAX_QUEUE ? MAX_QUEUE : size);
    s->rate = rate; s->channels = channels;
    return 1;
}
/* audio_queue(source, SoundData, first, samples) -> false when every chunk waits */
static int l_audio_queue(lua_State *L) {
    Src *s = check_src(L, 1);
    const Sound *d = sound_arg(L, 2);
    int first = luaL_checkinteger(L, 3), n = luaL_checkinteger(L, 4);
    Queue *q = s->queue;
    if (!q || q->count >= q->size) { lua_pushboolean(L, 0); return 1; }
    Chunk *c = &q->chunk[q->tail];
    if (c->room < n) {
        free(c->data);
        c->data = malloc((size_t)n * 2 * s->channels);
        c->room = c->data ? n : 0;
        if (!c->data) return luaL_error(L, "Not enough memory.");
    }
    sound_copy16(d, first * s->channels, n * s->channels, c->data);
    c->frames = n;
    q->tail = (q->tail + 1) % q->size;
    int f = sceKernelCpuSuspendIntr();
    q->count++;
    sceKernelCpuResumeIntr(f);
    lua_pushboolean(L, 1);
    return 1;
}
/* audio_queued(source) -> free chunks, samples that wait */
static int l_audio_queued(lua_State *L) {
    const Queue *q = check_src(L, 1)->queue;
    long sum = 0;
    if (!q) return 0;
    int f = sceKernelCpuSuspendIntr();
    int count = q->count;
    for (int i = 0; i < count; i++) sum += q->chunk[(q->head + i) % q->size].frames;
    sceKernelCpuResumeIntr(f);
    lua_pushinteger(L, q->size - count); lua_pushinteger(L, sum);
    return 2;
}

static int l_audio_gc(lua_State *L) {
    Src **p = lua_touserdata(L, 1);
    Src *s = *p;
    if (!s) return 0;
    *p = NULL;
    s->dead = 1;
    if (!started) { src_free(s); return 0; }
    while (ngrave == 64) sceKernelDelayThread(1000);   /* the mixer empties it in every block */
    int f = sceKernelCpuSuspendIntr();
    for (int i = 0; i < nvoices; i++) if (voices[i] == s) { voices[i] = voices[--nvoices]; break; }
    graveyard[ngrave++] = s;
    sceKernelCpuResumeIntr(f);
    return 0;
}

static int l_audio_play(lua_State *L) {
    Src *s = check_src(L, 1);
    ensure_mixer();
    if (s->state == ST_PLAYING || (s->queue && !s->queue->count)) { lua_pushboolean(L, 1); return 1; }
    int f = sceKernelCpuSuspendIntr();
    int listed = 0;
    for (int i = 0; i < nvoices; i++) if (voices[i] == s) listed = 1;
    if (!listed && nvoices < MAX_VOICES) voices[nvoices++] = s; else if (!listed) { sceKernelCpuResumeIntr(f); lua_pushboolean(L, 0); return 1; }
    if (s->state == ST_STOPPED) s->fresh = 1;
    s->state = ST_PLAYING;
    sceKernelCpuResumeIntr(f);
    lua_pushboolean(L, 1);
    return 1;
}
static int l_audio_pause(lua_State *L) { Src *s = check_src(L, 1); if (s->state == ST_PLAYING) s->state = ST_PAUSED; return 0; }
static int l_audio_stop(lua_State *L) {
    Src *s = check_src(L, 1);
    int f = sceKernelCpuSuspendIntr();
    s->state = ST_STOPPED;
    s->seek_to = s->queue ? -1 : 0;      /* the mixer rewinds when it next sees the source, or on the next play */
    s->pos = 0;
    if (s->queue) { s->queue->head = s->queue->tail = 0; s->queue->count = 0; }
    sceKernelCpuResumeIntr(f);
    return 0;
}
static int l_audio_pitch(lua_State *L) { Src *s = check_src(L, 1); s->pitch = (float)luaL_checknumber(L, 2); s->changed++; return 0; }
static int l_audio_loop(lua_State *L) { Src *s = check_src(L, 1); s->loop = lua_toboolean(L, 2); return 0; }
static int l_audio_playing(lua_State *L) { lua_pushboolean(L, check_src(L, 1)->state == ST_PLAYING); return 1; }
static int l_audio_paused(lua_State *L) { lua_pushboolean(L, check_src(L, 1)->state == ST_PAUSED); return 1; }

/* audio_place(source, what, ...): the numbers of one setting of a Source, in the order LÖVE's setter takes them */
static const char *const PLACE_NAMES[] = { "Volume", "VolumeLimits", "Position", "Velocity", "Direction", "Relative", "Cone", "AttenuationDistances", "Rolloff", "AirAbsorption", "Filter", NULL };
static float num(lua_State *L, int i) { return lua_isboolean(L, i) ? (float)lua_toboolean(L, i) : (float)luaL_checknumber(L, i); }
static float part(float v) { return v < 0 ? 0 : v > 1 ? 1 : v; }
static int l_audio_place(lua_State *L) {
    Src *s = check_src(L, 1);
    Place *p = &s->place;
    int what = luaL_checkoption(L, 2, NULL, PLACE_NAMES);
    float a = num(L, 3), b = num(L, lua_isnoneornil(L, 4) ? 3 : 4), c = num(L, lua_isnoneornil(L, 5) ? 3 : 5);
    float *v = what == 2 ? p->pos : what == 3 ? p->vel : p->dir;
    switch (what) {
    case 0: p->volume = a < 0 ? 0 : a; break;
    case 1: p->low = a; p->high = b; break;
    case 2: case 3: case 4: v[0] = a; v[1] = b; v[2] = c; break;
    case 5: p->relative = a != 0; break;
    case 6: p->inner = (float)(int)(a * 57.29577951f); p->outer = (float)(int)(b * 57.29577951f); p->outer_volume = part(c); p->outer_high = part(num(L, 6)); break;
    case 7: p->ref = a; p->max = b; break;
    case 8: p->rolloff = a; break;
    case 9: p->air = a; break;
    case 10: p->filter_volume = part(a); p->filter_low = part(b); p->filter_high = part(c); break;
    }
    s->changed++;
    return 0;
}
/* audio_listener(what, ...): the same for love.audio */
static int l_audio_listener(lua_State *L) {
    static const char *const names[] = { "Position", "Velocity", "Orientation", "DistanceModel", "DopplerScale", NULL };
    static const char *const models[] = { "none", "inverse", "inverseclamped", "linear", "linearclamped", "exponent", "exponentclamped", NULL };
    int what = luaL_checkoption(L, 1, NULL, names);
    if (what == 3) listener.model = luaL_checkoption(L, 2, NULL, models);
    else if (what == 4) listener.doppler = num(L, 2);
    else {
        float *v = what == 0 ? listener.pos : what == 1 ? listener.vel : listener.forward;
        for (int i = 0; i < 3; i++) v[i] = num(L, i + 2);
        if (what == 2) for (int i = 0; i < 3; i++) listener.up[i] = num(L, i + 5);
    }
    listener_changed++;
    return 0;
}

static int l_audio_tell(lua_State *L) {
    Src *s = check_src(L, 1);
    long at = s->seek_to >= 0 ? s->seek_to : (long)(s->pos >> 16);
    lua_pushnumber(L, (lua_Number)at / s->rate); lua_pushinteger(L, at);
    return 2;
}
/* audio_seek(source, sample) */
static int l_audio_seek(lua_State *L) {
    Src *s = check_src(L, 1);
    long at = (long)luaL_checknumber(L, 2);
    if (s->state == ST_PLAYING && !s->queue && at >= s->total_frames && !s->loop) return l_audio_stop(L);
    s->seek_to = at;
    return 0;
}
/* audio_info(source) -> rate, channels, streamed or not, samples */
static int l_audio_info(lua_State *L) {
    Src *s = check_src(L, 1);
    lua_pushinteger(L, s->rate); lua_pushinteger(L, s->channels); lua_pushboolean(L, s->is_stream); lua_pushinteger(L, s->total_frames);
    return 4;
}
/* A static source shares its decoded data; a streamed one opens the file again; a queueable one has nothing queued. */
static int l_audio_clone(lua_State *L) {
    Src *o = check_src(L, 1), *s = push_src(L);
    memcpy(s->path, o->path, sizeof s->path);
    s->rate = o->rate; s->channels = o->channels; s->total_frames = o->total_frames;
    s->pitch = o->pitch; s->loop = o->loop; s->place = o->place;
    if (o->bytes) { s->bytes = o->bytes; s->bytes->refs++; }
    if (o->queue) s->queue = new_queue(L, o->queue->size);
    else if (o->is_stream) {
        s->is_stream = 1;
        if (!stream_open(s)) return refuse(L, "could not open the MP3 data");
    } else { s->pcm = o->pcm; s->pcm->refs++; }
    return 1;
}
static int l_audio_master(lua_State *L) {
    if (lua_isnone(L, 1)) { lua_pushnumber(L, master); return 1; }
    float v = (float)luaL_checknumber(L, 1);
    master = v < 0 ? 0 : v;
    listener_changed++;
    return 0;
}
static int l_audio_count(lua_State *L) { lua_pushinteger(L, nvoices); return 1; }

/* audio_tap(frames) starts to keep what is played; audio_tap() -> the 16-bit stereo samples, or nil while some are missing */
static int l_audio_tap(lua_State *L) {
    if (lua_isnone(L, 1)) {
        if (!tap || tapped < tap_frames) return 0;
        lua_pushlstring(L, (const char *)tap, (size_t)tap_frames * 4);
        free((void *)tap); tap = NULL;
        return 1;
    }
    int frames = luaL_checkinteger(L, 1);
    int16_t *room = malloc((size_t)frames * 4);
    if (!room) return luaL_error(L, "Not enough memory.");
    ensure_mixer();
    int f = sceKernelCpuSuspendIntr();
    int16_t *old = tap;
    tap = room; tap_frames = frames; tapped = 0;
    sceKernelCpuResumeIntr(f);
    free(old);
    return 0;
}

static const luaL_Reg audio_funcs[] = {
    {"audio_new", l_audio_new}, {"audio_sound", l_audio_sound}, {"audio_queueable", l_audio_queueable}, {"audio_queue", l_audio_queue},
    {"audio_queued", l_audio_queued}, {"audio_play", l_audio_play}, {"audio_pause", l_audio_pause}, {"audio_stop", l_audio_stop},
    {"audio_pitch", l_audio_pitch}, {"audio_loop", l_audio_loop}, {"audio_place", l_audio_place}, {"audio_listener", l_audio_listener},
    {"audio_is_playing", l_audio_playing}, {"audio_is_paused", l_audio_paused}, {"audio_tell", l_audio_tell},
    {"audio_seek", l_audio_seek}, {"audio_info", l_audio_info},
    {"audio_clone", l_audio_clone}, {"audio_master", l_audio_master}, {"audio_count", l_audio_count}, {"audio_tap", l_audio_tap},
    {NULL, NULL}
};

/* Adds the audio functions to the table on top of the stack (the `native` module). */
void audio_register(lua_State *L) {
    listener_default(&listener); master = 1; listener_changed++;
    luaL_newmetatable(L, SRC);
    lua_pushcfunction(L, l_audio_gc); lua_setfield(L, -2, "__gc");
    lua_pop(L, 1);
    for (const luaL_Reg *r = audio_funcs; r->name; r++) { lua_pushcfunction(L, r->func); lua_setfield(L, -2, r->name); }
}
