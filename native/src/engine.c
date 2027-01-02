/* Balatro PSP native engine: GPU sprites (tiled textures), polygons, TTF text, input, fs, zlib. */
#include <pspkernel.h>
#include <pspdisplay.h>
#include <pspgu.h>
#include <pspctrl.h>
#include <psppower.h>
#include <pspsysmem.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <time.h>
#include <pspmath.h>
#include <malloc.h>
#include <dirent.h>
#include <sys/stat.h>
#include <unistd.h>
#include <zlib.h>
#include "lua.h"
#include "lauxlib.h"
#include "fpu.h"
#include "sprite.h"
#include "shapes.h"
#include "text.h"
#include "gstate.h"
#include "dxt.h"
#include "quant.h"
#include "shader.h"
#include "profile.h"

#define STB_IMAGE_IMPLEMENTATION
#define STBI_ONLY_PNG
#define STBI_ONLY_JPEG
#define STBI_ONLY_BMP
#define STBI_ONLY_TGA
#define STBI_NO_STDIO
#include "stb_image.h"
#define STB_TRUETYPE_IMPLEMENTATION
#include "stb_truetype.h"

#define SCR_W 480
#define SCR_H 272
#define TILE_MAX 512
#define GU_LIST_WORDS (1024 * 1024)

static void trace(const char *what);
void host_frame_end(void);   /* main.c */
int host_exit_wanted(void);
int host_exit_due(void);
static unsigned int __attribute__((aligned(64))) gu_list[GU_LIST_WORDS];

/* ---------------------------------------------------------------- textures */
/* fmt: 0 = RGBA8888, 1 = 8-bit indices + CLUT (256 entries), 2 = 4-bit indices + CLUT (16 entries). Pixel-art sheets
   almost always have <= 256 colours, so they are stored paletted (4x / 8x less RAM, and less texture bandwidth).
   3, 4, 5 = DXT1, DXT3, DXT5, from a compressed image: blocks the GE reads as they are (dxt.c). */
enum { FMT_DXT = 3 };
/* swz: stored swizzled, in blocks of 16 bytes x 8 rows. The GE's texture cache reads those far faster than plain rows, mostly
   when a big sheet is drawn smaller than it is. Images and glyph pages are; canvases are not (the GE draws into them). */
/* row: pixels from one row to the next in a canvas, where that is no power of 2; 0 elsewhere, then it is pw. */
/* colors: how many of the 256 the palette of a fmt 1 has, 0 for all. */
typedef struct { int x0, y0, w, h, pw, ph; uint32_t *px; int fmt; const uint32_t *clut; int swz, row, colors; } Tile;
/* start of row y in a swizzled texture of rb bytes per row (a multiple of 16); byte xb of the row is at SWZ_X(xb) from it */
#define SWZ_ROW(rb, y) ((size_t)((y) >> 3) * (rb) * 8 + (size_t)((y) & 7) * 16)
#define SWZ_X(xb) ((size_t)((xb) >> 4) * 128 + ((xb) & 15))
static size_t tile_row_bytes(const Tile *k) { return k->fmt == 0 ? (size_t)k->pw * 4 : k->fmt == 1 ? (size_t)k->pw : (size_t)k->pw / 2; }
/* sampler: SMOOTH_MIN and SMOOTH_MAG, and REPEAT_S and REPEAT_T where the GE can repeat the texture by itself. wrap: WRAP_* across and down. */
enum { SMOOTH_MIN = 1, SMOOTH_MAG = 2, SMOOTH = 3, REPEAT_S = 4, REPEAT_T = 8 };
enum { WRAP_CLAMP, WRAP_REPEAT, WRAP_MIRROR, WRAP_ZERO };
static struct { int calls, switches, images, canvases, fonts; } stats;   /* the first two count from the start of the frame */
/* surface: not NULL for a canvas. mip: the texture at half the size, which the environment of this one keeps alive. It is used
   when mip_scale is not 0: 1, or less for a picture that stays sharp for longer. level: it is the mipmap of another.
   unit: texels to a unit of the game, below 1 for a canvas made smaller than the game asked for; uw, uh: its size in those units. serial: no other texture has or had it. */
typedef struct Tex { int w, h, ntx, nty, sampler, wrap[2]; Tile *tiles; uint32_t *clut; size_t bytes; struct Surface *surface; struct Tex *mip; float mip_scale; int level; float unit, uw, uh; unsigned serial; } Tex;
static size_t tex_bytes_total = 0;
static int use_palette = 1;          /* native.palette(false) stores everything as RGBA8888 (A/B and fallback) */   /* live texture RAM (pixels + palettes), for telemetry */

static void flush_batch(void);
static const uint32_t *bound_px; static const uint32_t *bound_clut;
static int pow2ge(int n) { int p = 8; while (p < n) p <<= 1; return p; }

/* ---- VRAM pool for canvases: what is left after the two 480x272 RGBA screen buffers (0x000000-0x110000) */
#define VRAM_BASE 0x04000000u
#define VRAM_POOL_START 0x110000u
#define VRAM_POOL_END 0x200000u
#define VRAM_BLOCKS 128
typedef struct { unsigned off, size; int used; } VBlock;
static VBlock vblk[VRAM_BLOCKS]; static int nvblk = 0;
static unsigned vram_alloc(unsigned size) {
    if (!nvblk) { vblk[0].off = VRAM_POOL_START; vblk[0].size = VRAM_POOL_END - VRAM_POOL_START; vblk[0].used = 0; nvblk = 1; }
    size = (size + 2047) & ~2047u;
    for (int i = 0; i < nvblk; i++) if (!vblk[i].used && vblk[i].size >= size) {
        if (vblk[i].size > size && nvblk < VRAM_BLOCKS) {
            memmove(&vblk[i + 2], &vblk[i + 1], (nvblk - i - 1) * sizeof(VBlock)); nvblk++;
            vblk[i + 1].off = vblk[i].off + size; vblk[i + 1].size = vblk[i].size - size; vblk[i + 1].used = 0;
            vblk[i].size = size;
        }
        vblk[i].used = 1; return vblk[i].off;
    }
    return 0;
}
static void vram_free(unsigned off) {
    for (int i = 0; i < nvblk; i++) if (vblk[i].off == off && vblk[i].used) {
        vblk[i].used = 0;
        if (i + 1 < nvblk && !vblk[i + 1].used) { vblk[i].size += vblk[i + 1].size; memmove(&vblk[i + 1], &vblk[i + 2], (nvblk - i - 2) * sizeof(VBlock)); nvblk--; }
        if (i > 0 && !vblk[i - 1].used) { vblk[i - 1].size += vblk[i].size; memmove(&vblk[i], &vblk[i + 1], (nvblk - i - 1) * sizeof(VBlock)); nvblk--; }
        return;
    }
}
/* The pixels of a canvas. The GE draws into VRAM only, but it reads from RAM too: a canvas moves to RAM when another one needs its place,
   and back when it is drawn to. The GE does the copying, in the order of its list, so nothing waits for it. */
typedef struct Surface {
    unsigned vram;                 /* its offset there, or 0 */
    unsigned char *ram;            /* its pixels while it has no VRAM, or while they are behind */
    int row, rows;                 /* pixels to a row, a multiple of 64; one row and column more than it shows where smoothing reads them */
    int behind;                    /* it has VRAM to be drawn to, but its pixels are still in RAM */
    int drawn;                     /* since its edge was last repeated */
    unsigned used;                 /* when it was last drawn to, counted in targets */
    Tex *next;                     /* the canvases that have VRAM */
} Surface;
static Tex *in_vram = NULL;
static size_t surface_bytes(const Surface *c) { return (size_t)c->row * c->rows * 4; }
/* What a stencil keeps for a canvas. Its alpha is where the GE has a stencil, so the depth buffer holds it: all that is drawn has the
   depth eng_z, and the comparison is that of the test. top: the greatest value that was written, for "increment" and "decrement". */
static struct { unsigned off, size; const Tex *of; int top; } depth;
float eng_z = 0;
static Tex *cur_target = NULL;     /* canvas being drawn to (NULL = screen) */
static unsigned screen_draw_off = 0;   /* offset of the screen buffer currently drawn to (toggles on swap) */
static int suppress_draw = 0;      /* nothing is drawn: one of the two below */
static int no_target = 0;          /* a canvas that could not get VRAM: drop draws instead of corrupting the screen */
static int no_area = 0;            /* the scissor is empty */
static int with_stencil = 0;       /* cur_target was set with stencil=true */
static EngStencil stencil = { GU_ALWAYS, 0, GU_KEEP, 0 };
static EngBlend blend = { GU_ADD, GU_SRC_ALPHA, GU_ONE_MINUS_SRC_ALPHA, 0, 0, 0, 1 };

/* The window of the game, where it is not the screen: w x h units, `scale` pixels to a unit, from pixel (left, top) on over pw x ph pixels. */
static struct { int on, w, h, left, top, pw, ph; float scale; } win = { 0, SCR_W, SCR_H, 0, 0, SCR_W, SCR_H, 1 };
static int bars_drawn[2];          /* the screen around the window is black in this one of the two buffers */
/* From the units of the target to its pixels: scale, left, top. The matrix stack is the game's and knows nothing of it. */
static float base[3] = { 1, 0, 0 }; static int based = 0;
/* With 3 pixels to 8 units, as in a window of 1280x720, many edges fall on the middle of a pixel, where the last bit of a number decides
   which side it is on. Everything is moved by this part of a pixel then: the GE counts in sixteenths, and it is one and a half of them. */
#define NUDGE 0.09375f
static float nudge = 0;
static void base_apply(void) {
    base[0] = cur_target ? cur_target->unit : win.scale;
    nudge = base[0] < 1 ? NUDGE : 0;
    base[1] = (cur_target ? 0 : win.left) + nudge; base[2] = (cur_target ? 0 : win.top) + nudge;
    based = base[0] != 1 || base[1] != 0 || base[2] != 0;
}

static void gpu_wait(void);
static void gpu_go_on(void);
static int gpu_reads = 0;          /* the GE has been told to read a texture and may not be done */
/* RAM the GE may still read or write: it is free once the GE is done with the list */
#define LATER 32
static void *later[LATER]; static int nlater = 0;
static void free_later(void *p) {
    if (nlater == LATER) { gpu_wait(); gpu_go_on(); }
    later[nlater++] = p;
}
static void free_now(void) { while (nlater) free(later[--nlater]); shader_ge_done(); }

static void copy_drop(const uint32_t *px);
static void vram_leave(Tex *t) {
    Surface *c = t->surface;
    if (!c->vram) return;
    for (Tex **at = &in_vram; *at; at = &(*at)->surface->next) if (*at == t) { *at = c->next; break; }
    vram_free(c->vram);
    c->vram = 0;
}
static void tex_free(Tex *t) {
    if (!t || !t->tiles) return;
    if (t->surface) stats.canvases--; else if (!t->level) stats.images--;
    flush_batch();                       /* pending draws may still point at these pixels */
    if (gpu_reads && !(t->surface && !t->surface->ram)) { gpu_wait(); gpu_go_on(); }   /* the memory can be written to as soon as it is free */
    bound_px = NULL; bound_clut = NULL;
    if (t->surface) {
        if (cur_target == t) cur_target = NULL;
        if (depth.of == t) depth.of = NULL;
        vram_leave(t);
        free(t->surface->ram); free(t->surface); t->surface = NULL;
    } else for (int i = 0; i < t->ntx * t->nty; i++) { copy_drop(t->tiles[i].px); free(t->tiles[i].px); }
    free(t->tiles); t->tiles = NULL;
    if (t->clut) shader_forget(t->clut);
    free(t->clut); t->clut = NULL;
    tex_bytes_total -= t->bytes; t->bytes = 0;
}
static int tex_gc(lua_State *L) { tex_free((Tex *)luaL_checkudata(L, 1, "balatro.tex")); return 0; }

static void texel_copy(const Tile *k, int x, int y, int from_x, int from_y) {
    size_t rb = tile_row_bytes(k);
    unsigned char *to = (unsigned char *)k->px + SWZ_ROW(rb, y);
    const unsigned char *from = (const unsigned char *)k->px + SWZ_ROW(rb, from_y);
    if (k->fmt == 0) memcpy(to + SWZ_X(x * 4), from + SWZ_X(from_x * 4), 4);
    else if (k->fmt == 1) to[SWZ_X(x)] = from[SWZ_X(from_x)];
    else {
        int index = from[SWZ_X(from_x / 2)] >> (from_x & 1) * 4 & 15, shift = (x & 1) * 4;
        unsigned char *b = &to[SWZ_X(x / 2)];
        *b = (*b & ~(15 << shift)) | index << shift;
    }
}
/* Images are megabytes that Lua's collector counts as a few bytes each. It runs when they take twice what was left after the last time,
   and when there is no memory for one more. */
void collect_now(lua_State *L);   /* idlegc.c */
static size_t tex_bytes_kept = 0;
static void tex_collect(lua_State *L) { collect_now(L); tex_bytes_kept = tex_bytes_total; }
static void tex_room(lua_State *L) { if (tex_bytes_total > tex_bytes_kept * 2 + 2 * 1024 * 1024) tex_collect(L); }
static void *big_alloc(lua_State *L, size_t size) {
    void *p = malloc(size);
    if (!p) { tex_collect(L); p = malloc(size); }
    return p;
}

/* A tile is a power of 2 wide and high. A smoothed image reads half a texel beyond its last ones: those repeat its edge. */
static void repeat_edge(const Tile *k) {
    if (k->pw > k->w) for (int y = 0; y < k->h; y++) texel_copy(k, k->w, y, k->w - 1, y);
    if (k->ph > k->h) for (int x = 0; x < k->w + (k->pw > k->w); x++) texel_copy(k, x, k->h, x, k->h - 1);
}

/* Pushes an image with its tiles laid out but without pixels, or returns NULL and pushes nothing. */
static Tex *tex_new(lua_State *L, int w, int h, int fmt) {
    Tex *t = lua_newuserdata(L, sizeof(Tex));
    memset(t, 0, sizeof *t);
    luaL_getmetatable(L, "balatro.tex"); lua_setmetatable(L, -2);
    t->w = w; t->h = h; t->uw = w; t->uh = h; t->unit = 1;
    t->ntx = (w + TILE_MAX - 1) / TILE_MAX; t->nty = (h + TILE_MAX - 1) / TILE_MAX;
    t->tiles = calloc(t->ntx * t->nty, sizeof(Tile));
    if (!t->tiles) { lua_pop(L, 1); return NULL; }
    static unsigned serial = 0;
    t->serial = ++serial;
    stats.images++;
    for (int ty = 0; ty < t->nty; ty++) for (int tx = 0; tx < t->ntx; tx++) {
        Tile *k = &t->tiles[ty * t->ntx + tx];
        k->x0 = tx * TILE_MAX; k->y0 = ty * TILE_MAX;
        k->w = (w - k->x0 < TILE_MAX) ? w - k->x0 : TILE_MAX;
        k->h = (h - k->y0 < TILE_MAX) ? h - k->y0 : TILE_MAX;
        k->fmt = fmt; k->swz = fmt < FMT_DXT;
        k->pw = pow2ge(k->w); k->ph = pow2ge(k->h);
        int least = fmt == 0 ? 8 : fmt == 2 || fmt == FMT_DXT ? 32 : 16;   /* texture rows must be 16-byte aligned */
        if (k->pw < least) k->pw = least;
    }
    return t;
}
/* memory for the pixels of a tile, all 0; without it the texture is gone from the stack */
static int tile_alloc(lua_State *L, Tex *t, Tile *k, size_t bytes) {
    k->px = memalign(16, bytes);
    if (!k->px) { tex_free(t); lua_pop(L, 1); return 0; }
    memset(k->px, 0, bytes);
    t->bytes += bytes; tex_bytes_total += bytes;
    return 1;
}

/* Pushes a Tex built from w*h RGBA8888 pixels (img stays the caller's); returns 0 and pushes nothing on out of memory. */
static int tex_from_rgba(lua_State *L, unsigned char *img, int w, int h) {
    /* count distinct colours (alpha-0 pixels all count as one) to pick RGBA8888 / T8 / T4 */
    uint32_t pal[256]; int npal = 0, paletted = 1;
    {
        static uint32_t hk[1024]; static short hv[1024];
        memset(hv, -1, sizeof hv);
        size_t np = (size_t)w * h; uint32_t *px32 = (uint32_t *)img;
        for (size_t i = 0; i < np && paletted; i++) {
            uint32_t c = px32[i]; if ((c >> 24) == 0) c = 0;
            unsigned hsh = (c * 2654435761u) >> 22;
            for (;;) {
                if (hv[hsh] < 0) { if (npal == 256) { paletted = 0; break; } hk[hsh] = c; hv[hsh] = (short)npal; pal[npal++] = c; break; }
                if (hk[hsh] == c) break;
                hsh = (hsh + 1) & 1023;
            }
        }
    }
    int fmt = (!paletted || !use_palette) ? 0 : npal <= 16 ? 2 : 1;
    size_t clut = fmt == 2 ? 16 * 4 : 256 * 4;
    if (fmt == 1 && (size_t)w * h * 3 <= clut) fmt = 0;   /* the palette would take more than it saves */
    Tex *t = tex_new(L, w, h, fmt);
    if (!t) return 0;
    if (fmt) {
        t->clut = memalign(16, clut);
        if (!t->clut) { tex_free(t); lua_pop(L, 1); return 0; }
        memset(t->clut, 0, clut);
        memcpy(t->clut, pal, npal * 4);
        sceKernelDcacheWritebackRange(t->clut, clut);
        t->bytes += clut; tex_bytes_total += clut;
    }
    /* lookup colour -> index for the conversion pass */
    static uint32_t ck[1024]; static short cv[1024];
    if (fmt) {
        memset(cv, -1, sizeof cv);
        for (int i = 0; i < npal; i++) { unsigned hsh = (pal[i] * 2654435761u) >> 22; while (cv[hsh] >= 0) hsh = (hsh + 1) & 1023; ck[hsh] = pal[i]; cv[hsh] = (short)i; }
    }
    for (int n = 0; n < t->ntx * t->nty; n++) {
        Tile *k = &t->tiles[n];
        k->clut = t->clut; k->colors = npal;
        size_t rb = tile_row_bytes(k), bytes = rb * k->ph;
        if (!tile_alloc(L, t, k, bytes)) return 0;
        unsigned char *dst = (unsigned char *)k->px;
        if (fmt == 0) {
            for (int y = 0; y < k->h; y++) {
                unsigned char *row = dst + SWZ_ROW(rb, y);
                const unsigned char *src = img + ((size_t)(k->y0 + y) * w + k->x0) * 4;
                size_t left = (size_t)k->w * 4;
                for (size_t xb = 0; xb < left; xb += 16) memcpy(row + SWZ_X(xb), src + xb, left - xb < 16 ? left - xb : 16);
            }
        } else {
            for (int y = 0; y < k->h; y++) {
                const uint32_t *src = (uint32_t *)img + (size_t)(k->y0 + y) * w + k->x0;
                unsigned char *row = dst + SWZ_ROW(rb, y);
                for (int x = 0; x < k->w; x++) {
                    uint32_t c = src[x]; if ((c >> 24) == 0) c = 0;
                    unsigned hsh = (c * 2654435761u) >> 22;
                    while (ck[hsh] != c) hsh = (hsh + 1) & 1023;
                    int idx = cv[hsh];
                    if (fmt == 1) row[SWZ_X(x)] = (unsigned char)idx;
                    else { unsigned char *b = &row[SWZ_X(x / 2)]; *b |= (x & 1) ? (idx << 4) : idx; }
                }
            }
        }
        repeat_edge(k);
        sceKernelDcacheWritebackRange(k->px, bytes);
    }
    return 1;
}
static int tex_from_blocks(lua_State *L, int kind, int w, int h, const unsigned char *blocks) {
    Tex *t = tex_new(L, w, h, kind == 1 ? FMT_DXT : kind == 3 ? FMT_DXT + 1 : FMT_DXT + 2);
    if (!t) return 0;
    for (int n = 0; n < t->ntx * t->nty; n++) {
        Tile *k = &t->tiles[n];
        int row = (w + 3) / 4;
        size_t bytes = (size_t)k->pw * k->ph / 16 * DXT_BLOCK(kind);
        if (!tile_alloc(L, t, k, bytes)) return 0;
        dxt_copy((unsigned char *)k->px, k->pw, k->ph, kind, blocks + (size_t)(k->y0 / 4 * row + k->x0 / 4) * DXT_BLOCK(kind), row, k->w, k->h);
        sceKernelDcacheWritebackRange(k->px, bytes);
    }
    return 1;
}
static int image_from_rgba(lua_State *L, unsigned char *img, int w, int h) {
    tex_room(L);
    if (tex_from_rgba(L, img, w, h)) return 1;
    tex_collect(L);
    return tex_from_rgba(L, img, w, h);
}

/* ---- mipmaps: an image at half its size, at half of that, and so on down to 1 x 1, each a texture of its own. The one closest to the size on
   the screen is drawn. */
/* half the size, in place, as OpenGL makes it: the average of 2 x 2 pixels, and between two where a side is odd */
static void halve(uint32_t *px, int w, int h) {
    int lw = w > 1 ? w / 2 : 1, lh = h > 1 ? h / 2 : 1;
    uint32_t *to = px;
    if (!(w & 1) && !(h & 1)) {
        for (int y = 0; y < lh; y++) {
            const uint32_t *a = px + (size_t)y * 2 * w, *b = a + w;
            for (int x = 0; x < lw; x++, a += 2, b += 2) {
                uint32_t even = (a[0] & 0xFF00FF) + (a[1] & 0xFF00FF) + (b[0] & 0xFF00FF) + (b[1] & 0xFF00FF) + 0x20002;
                uint32_t odd = (a[0] >> 8 & 0xFF00FF) + (a[1] >> 8 & 0xFF00FF) + (b[0] >> 8 & 0xFF00FF) + (b[1] >> 8 & 0xFF00FF) + 0x20002;
                *to++ = (even >> 2 & 0xFF00FF) | (odd >> 2 & 0xFF00FF) << 8;
            }
        }
        return;
    }
    for (int y = 0; y < lh; y++) {
        int fy = (2 * y + 1) * h * 128 / lh - 128, y0 = fy >> 8, y1 = y0 + 1 < h ? y0 + 1 : y0;
        unsigned v = fy & 255;
        for (int x = 0; x < lw; x++) {
            int fx = (2 * x + 1) * w * 128 / lw - 128, x0 = fx >> 8, x1 = x0 + 1 < w ? x0 + 1 : x0;
            unsigned u = fx & 255;
            uint32_t a = px[(size_t)y0 * w + x0], b = px[(size_t)y0 * w + x1], c = px[(size_t)y1 * w + x0], d = px[(size_t)y1 * w + x1], out = 0;
            for (int s = 0; s < 32; s += 8) {
                unsigned top = (a >> s & 255) * (256 - u) + (b >> s & 255) * u, low = (c >> s & 255) * (256 - u) + (d >> s & 255) * u;
                out |= (top * (256 - v) + low * v + 32768) >> 16 << s;
            }
            *to++ = out;
        }
    }
}
static void wrap_flags(Tex *t) {
    t->sampler &= SMOOTH;
    if (t->tiles && t->ntx == 1 && t->wrap[0] == WRAP_REPEAT && t->w == t->tiles[0].pw) t->sampler |= REPEAT_S;
    if (t->tiles && t->nty == 1 && t->wrap[1] == WRAP_REPEAT && t->h == t->tiles[0].ph) t->sampler |= REPEAT_T;
}
/* The mipmaps wrap as their image does. What they show is made smaller, so its filter for that is the one of both their directions. */
static void mips_follow(const Tex *t) {
    for (Tex *m = t->mip; m; m = m->mip) {
        m->sampler = t->sampler & SMOOTH_MIN ? SMOOTH : 0;
        memcpy(m->wrap, t->wrap, sizeof m->wrap);
        wrap_flags(m);
    }
}
/* takes the table on top of the stack, its textures at half the size and so on from 1, as the mipmaps of the texture at index t_at */
static void mips_link(lua_State *L, int t_at) {
    Tex *t = lua_touserdata(L, t_at), *last = t;
    for (int i = 1; ; i++) {
        lua_rawgeti(L, -1, i);
        Tex *m = lua_touserdata(L, -1);
        lua_pop(L, 1);
        last->mip = m;
        if (!m) break;
        if (!m->level) { m->level = i; stats.images--; }
        last = m;
    }
    lua_setfenv(L, t_at);
    mips_follow(t);
}
/* Mipmaps for the texture on top of the stack from its pixels, which are lost. Without memory for them it stays without. Those of an image
   with a palette get one too: at 4 bytes per pixel they would take more than the image. */
static void mips_make(lua_State *L, uint32_t *px, int w, int h) {
    int at = lua_gettop(L), fmt = ((Tex *)lua_touserdata(L, at))->tiles[0].fmt, palette = fmt == 1 || fmt == 2;
    lua_newtable(L);
    for (int i = 1; w > 1 || h > 1; i++) {
        halve(px, w, h);
        w = w > 1 ? w / 2 : 1; h = h > 1 ? h / 2 : 1;
        if (palette) quantize(px, (size_t)w * h);
        if (!tex_from_rgba(L, (unsigned char *)px, w, h)) { lua_pop(L, 1); return; }
        lua_rawseti(L, -2, i);
    }
    mips_link(L, at);
}

/* The whole file at `path`, or a copy of the string at `arg` when there is no path. NULL with nil and a message on the stack. */
static unsigned char *file_bytes(lua_State *L, const char *path, int arg, size_t *len) {
    unsigned char *buf;
    if (!path) {
        const char *bytes = luaL_checklstring(L, arg, len);
        buf = big_alloc(L, *len + 1);
        if (buf) memcpy(buf, bytes, *len);
        else { lua_pushnil(L); lua_pushstring(L, "out of memory"); }
        return buf;
    }
    FILE *f = fopen(path, "rb");
    if (!f) { lua_pushnil(L); lua_pushfstring(L, "cannot open %s", path); return NULL; }
    fseek(f, 0, SEEK_END); *len = ftell(f); fseek(f, 0, SEEK_SET);
    buf = big_alloc(L, *len + 1);
    if (!buf || fread(buf, 1, *len, f) != *len) { free(buf); buf = NULL; lua_pushnil(L); lua_pushstring(L, "read error"); }
    fclose(f);
    return buf;
}
/* native.image_load(path or nil, bytes, mipmaps) -> texture, width, height, or nil and a message */
static int l_image_load(lua_State *L) { trace("imgload");
    size_t len;
    unsigned char *buf = file_bytes(L, luaL_optstring(L, 1, NULL), 2, &len);
    if (!buf) return 2;
    int w, h, n;
    unsigned char *img = stbi_load_from_memory(buf, (int)len, &w, &h, &n, 4);
    if (!img && !strcmp(stbi_failure_reason(), "outofmem")) { tex_collect(L); img = stbi_load_from_memory(buf, (int)len, &w, &h, &n, 4); }
    free(buf);
    if (!img) { lua_pushnil(L); lua_pushfstring(L, "decode failed: %s", stbi_failure_reason()); return 2; }
    if (!image_from_rgba(L, img, w, h)) { stbi_image_free(img); lua_pushnil(L); lua_pushstring(L, "out of memory"); return 2; }
    if (lua_toboolean(L, 3)) mips_make(L, (uint32_t *)img, w, h);
    stbi_image_free(img);
    lua_pushinteger(L, w); lua_pushinteger(L, h);
    return 3;
}
static int l_image_from_rgba(lua_State *L) {
    int w = (int)luaL_checknumber(L, 1), h = (int)luaL_checknumber(L, 2);
    size_t len; const char *str = luaL_checklstring(L, 3, &len);
    if (w < 1 || h < 1 || len != (size_t)w * h * 4) { lua_pushnil(L); lua_pushstring(L, "bad size"); return 2; }
    unsigned char *img = big_alloc(L, len);
    if (!img) { lua_pushnil(L); lua_pushstring(L, "out of memory"); return 2; }
    memcpy(img, str, len);
    int ok = image_from_rgba(L, img, w, h);
    free(img);
    if (!ok) { lua_pushnil(L); lua_pushstring(L, "out of memory"); return 2; }
    return 1;
}

static int tex_readable(const Tex *t, int x, int y) { return t->tiles && !t->surface && t->tiles[0].fmt < FMT_DXT && x >= 0 && y >= 0 && x < t->w && y < t->h; }
unsigned eng_tex_at(const Tex *t, int x, int y) {
    if (!tex_readable(t, x, y)) return 0;
    const Tile *k = &t->tiles[(y / TILE_MAX) * t->ntx + (x / TILE_MAX)];
    int lx = x - k->x0, ly = y - k->y0;
    uint32_t c;
    const unsigned char *row = (const unsigned char *)k->px + SWZ_ROW(tile_row_bytes(k), ly);
    if (k->fmt == 0) memcpy(&c, row + SWZ_X(lx * 4), 4);
    else if (k->fmt == 1) c = k->clut[row[SWZ_X(lx)]];
    else { unsigned char b = row[SWZ_X(lx / 2)]; c = k->clut[(lx & 1) ? (b >> 4) : (b & 15)]; }
    return c;
}
int eng_tex_new(lua_State *L, unsigned char *rgba, int w, int h) { return image_from_rgba(L, rgba, w, h); }
/* native.tex_blocks(kind, width, height, bytes, from) -> texture, or nil: a DXT1, DXT3 or DXT5 image (kind 1, 3, 5) whose blocks are in the string
   after `from` bytes */
static int l_tex_blocks(lua_State *L) {
    int kind = luaL_checkinteger(L, 1), w = luaL_checkinteger(L, 2), h = luaL_checkinteger(L, 3), from = luaL_checkinteger(L, 5);
    size_t len;
    const char *bytes = luaL_checklstring(L, 4, &len);
    if ((kind != 1 && kind != 3 && kind != 5) || w < 1 || h < 1 || from < 0 || from + (double)((w + 3) / 4) * ((h + 3) / 4) * DXT_BLOCK(kind) > len) return luaL_error(L, "tex_blocks: bad size");
    tex_room(L);
    if (tex_from_blocks(L, kind, w, h, (const unsigned char *)bytes + from)) return 1;
    tex_collect(L);
    return tex_from_blocks(L, kind, w, h, (const unsigned char *)bytes + from);
}
/* native.tex_mips(tex [, { textures }]): its mipmaps, from the one at half the size on, or made from its pixels */
static int l_tex_mips(lua_State *L) {
    Tex *t = luaL_checkudata(L, 1, "balatro.tex");
    lua_settop(L, 2);
    if (lua_istable(L, 2)) {
        for (int i = 1; lua_rawgeti(L, 2, i), !lua_isnil(L, -1); i++) { luaL_checkudata(L, -1, "balatro.tex"); lua_pop(L, 1); }
        lua_pop(L, 1);
        mips_link(L, 1);
        return 0;
    }
    lua_pop(L, 1);
    uint32_t *px = big_alloc(L, (size_t)t->w * t->h * 4);
    if (!px) return 0;
    for (int y = 0; y < t->h; y++) for (int x = 0; x < t->w; x++) px[y * t->w + x] = eng_tex_at(t, x, y);
    mips_make(L, px, t->w, t->h);
    free(px);
    return 0;
}
/* native.tex_mip_filter(tex, on, sharpness): the mipmaps are used; each 1 of sharpness keeps the image for one halving more */
static int l_tex_mip_filter(lua_State *L) {
    Tex *t = luaL_checkudata(L, 1, "balatro.tex");
    t->mip_scale = lua_toboolean(L, 2) ? powf(4, -(float)luaL_optnumber(L, 3, 0)) : 0;
    return 0;
}
static int l_tex_pixel(lua_State *L) {
    Tex *t = luaL_checkudata(L, 1, "balatro.tex");
    int x = (int)luaL_checknumber(L, 2), y = (int)luaL_checknumber(L, 3);
    if (!tex_readable(t, x, y)) return luaL_error(L, "tex_pixel: out of range or not CPU readable");
    unsigned c = eng_tex_at(t, x, y);
    lua_pushinteger(L, c & 255); lua_pushinteger(L, (c >> 8) & 255); lua_pushinteger(L, (c >> 16) & 255); lua_pushinteger(L, c >> 24);
    return 4;
}
static int l_tex_filter(lua_State *L) {
    Tex *t = luaL_checkudata(L, 1, "balatro.tex");
    t->sampler = (t->sampler & ~SMOOTH) | (lua_toboolean(L, 2) ? SMOOTH_MIN : 0) | (lua_toboolean(L, 3) ? SMOOTH_MAG : 0);
    mips_follow(t);
    return 0;
}
/* native.tex_wrap(tex, across, down): 0 clamp, 1 repeat, 2 mirroredrepeat, 3 clampzero */
static int l_tex_wrap(lua_State *L) {
    Tex *t = luaL_checkudata(L, 1, "balatro.tex");
    t->wrap[0] = luaL_checkinteger(L, 2); t->wrap[1] = luaL_checkinteger(L, 3);
    if (shader_now) flush_batch();
    for (int i = 0; t->tiles && i < t->ntx * t->nty; i++) copy_drop(t->tiles[i].px);
    wrap_flags(t);
    mips_follow(t);
    return 0;
}

static inline int whole(float v) { int i = (int)v; return i - (v < i); }   /* floor */

/* ------------------------------------------------------------------ drawing */
typedef struct { float u, v; unsigned int color; float x, y, z; } VertT;

static int bound_sampler = -1;
static int tex_mode_on = 0;

static unsigned pack_color(lua_State *L, int i) {
    float r = luaL_checknumber(L, i), g = luaL_checknumber(L, i + 1), b = luaL_checknumber(L, i + 2), a = luaL_optnumber(L, i + 3, 1);
    #define C8(v) ((unsigned)((v) < 0 ? 0 : (v) > 1 ? 255 : (v) * 255.0f + 0.5f))
    return (C8(a) << 24) | (C8(b) << 16) | (C8(g) << 8) | C8(r);
}
static void bind_tile(const Tile *k, int sampler) {
    if (!tex_mode_on) { sceGuEnable(GU_TEXTURE_2D); tex_mode_on = 1; }
    gpu_reads = 1;
    if (bound_px != k->px || ((k->fmt == 1 || k->fmt == 2) && bound_clut != k->clut)) {
        if (k->fmt >= FMT_DXT) sceGuTexMode(GU_PSM_DXT1 + k->fmt - FMT_DXT, 0, 0, 0);
        else if (k->fmt) {
            if (bound_clut != k->clut) { sceGuClutMode(GU_PSM_8888, 0, 0xFF, 0); sceGuClutLoad(k->fmt == 1 ? 32 : 2, k->clut); bound_clut = k->clut; }
            sceGuTexMode(k->fmt == 1 ? GU_PSM_T8 : GU_PSM_T4, 0, 0, k->swz);
        } else sceGuTexMode(GU_PSM_8888, 0, 0, k->swz);
        sceGuTexImage(0, k->pw, k->ph, k->row ? k->row : k->pw, k->px);
        sceGuTexFlush();
        bound_px = k->px;
    }
    if (bound_sampler != sampler) {
        sceGuTexFilter(sampler & SMOOTH_MIN ? GU_LINEAR : GU_NEAREST, sampler & SMOOTH_MAG ? GU_LINEAR : GU_NEAREST);
        sceGuTexWrap(sampler & REPEAT_S ? GU_REPEAT : GU_CLAMP, sampler & REPEAT_T ? GU_REPEAT : GU_CLAMP);
        bound_sampler = sampler;
    }
}
/* ---- draw batching: consecutive quads/polygons with the same texture (or untextured) go out as one
   GU_TRIANGLES draw. Vertices are written straight into display-list memory (sceGuGetMemory). Order is kept:
   any change of kind/texture/filter, scissor, blend, clear or frame end flushes first. */
#define BATCH_CHUNK 1536
static VertT *bt = NULL; static int nbt = 0, bt_cap = 0;    /* textured: draw start, count, free verts from start */
static VertC *bc = NULL; static int nbc = 0, bc_cap = 0;    /* untextured */
/* Upright glyphs go out as GU_SPRITES, two corners each: they sit on whole pixels, one texel to a pixel. */
typedef struct { uint32_t uv, color, xy, z; } VertG;   /* 16 bit pairs, u and x in the low half: the list is uncached, a word is one store */
#define GLYPH_CHUNK 1024
static VertG *bg = NULL; static int nbg = 0, bg_cap = 0;
static Tile bg_tile;
static Tile bt_tile; static int bt_sampler = -1;
static void poly_begin(void) { if (tex_mode_on) { sceGuDisable(GU_TEXTURE_2D); tex_mode_on = 0; } }
/* A flip is latched for the next vsync, so until then the buffer this frame draws into is still on the screen. */
static unsigned flip_vcount; static int flip_pending = 0;
static void wait_flip(void) {
    if (!flip_pending) return;
    if (sceDisplayGetVcount() == flip_vcount) WAITING(PROFILE_SCREEN, sceDisplayWaitVblankStart());
    flip_pending = 0;
}
static void target_touch(void);
static void shaded_batch(void);
static void flush_batch(void) {
    if (nbt || nbc || nbg) { if (cur_target) target_touch(); else wait_flip(); }
    if (shader_now) shaded_batch();
    if (nbt) {
        bind_tile(&bt_tile, bt_sampler);
        sceGuDrawArray(GU_TRIANGLES, GU_TEXTURE_32BITF | GU_COLOR_8888 | GU_VERTEX_32BITF | GU_TRANSFORM_2D, nbt, 0, bt);
        stats.calls++;
        bt += nbt; bt_cap -= nbt; nbt = 0;
    }
    if (nbc) {
        poly_begin();
        sceGuDrawArray(GU_TRIANGLES, GU_COLOR_8888 | GU_VERTEX_32BITF | GU_TRANSFORM_2D, nbc, 0, bc);
        stats.calls++;
        bc += nbc; bc_cap -= nbc; nbc = 0;
    }
    if (nbg) {
        bind_tile(&bg_tile, 0);
        sceGuDrawArray(GU_SPRITES, GU_TEXTURE_16BIT | GU_COLOR_8888 | GU_VERTEX_16BIT | GU_TRANSFORM_2D, nbg, 0, bg);
        stats.calls++;
        bg += nbg; bg_cap -= nbg; nbg = 0;
    }
}

/* ---- shaders (shader.c). What is drawn with one goes through here on its way to the GE: a texture gets the palette the shader makes of its
   own, a shape the colour. */
/* A texture of 4 bytes per pixel is drawn from a copy with 256 colours. */
typedef struct Copy { const uint32_t *of; Tile tile; struct Copy *next; uint32_t clut[256] __attribute__((aligned(16))); } Copy;
static Copy *copies = NULL;
static void copy_drop(const uint32_t *px) {
    for (Copy **at = &copies; *at; at = &(*at)->next) if ((*at)->of == px) {
        Copy *c = *at;
        *at = c->next;
        shader_forget(c->clut);
        if (c->tile.px) { size_t bytes = (size_t)c->tile.pw * c->tile.ph; tex_bytes_total -= bytes; free_later(c->tile.px); }
        free(c);
        return;
    }
}
static const Tile *copy_of(const Tile *k, int sampler) {
    for (Copy *c = copies; c; c = c->next) if (c->of == k->px) return c->tile.px ? &c->tile : NULL;
    size_t n = (size_t)k->pw * k->ph, rb = tile_row_bytes(k);
    int pw = k->pw < 16 ? 16 : k->pw;                /* a row takes at least 16 bytes */
    Copy *c = memalign(16, sizeof(Copy));
    if (!c) return NULL;
    memset(c, 0, sizeof(Copy));
    c->of = k->px; c->next = copies; copies = c;     /* without memory for its pixels it stays, so that this is not tried for each draw */
    uint32_t *px = malloc(n * 4);
    unsigned char *out = px ? memalign(16, (size_t)pw * k->ph) : NULL;
    if (out) for (int y = 0; y < k->ph; y++) for (int x = 0; x < k->pw; x += 4)
        memcpy(px + (size_t)y * k->pw + x, (const unsigned char *)k->px + SWZ_ROW(rb, y) + SWZ_X((size_t)x * 4), 16);
    if (!out || !quantize(px, n)) { free(px); free(out); return NULL; }
    uint32_t keys[1024]; short index[1024]; int used = 0;
    memset(index, -1, sizeof index);
    for (int y = 0; y < k->ph; y++) for (int x = 0; x < pw; x++) {
        uint32_t v = px[(size_t)y * k->pw + (x < k->pw ? x : sampler & REPEAT_S ? x - k->pw : k->pw - 1)];
        if (!(v >> 24)) v = 0;
        unsigned at = (v * 2654435761u) >> 22;
        while (index[at] >= 0 && keys[at] != v) at = (at + 1) & 1023;
        if (index[at] < 0) { keys[at] = v; index[at] = (short)used; c->clut[used++] = v; }
        out[SWZ_ROW(pw, y) + SWZ_X(x)] = (unsigned char)index[at];
    }
    free(px);
    n = (size_t)pw * k->ph;
    sceKernelDcacheWritebackRange(out, n);
    c->tile = *k; c->tile.pw = pw;
    c->tile.px = (uint32_t *)out; c->tile.fmt = 1; c->tile.clut = c->clut; c->tile.colors = used;
    tex_bytes_total += n;
    return &c->tile;
}
static void draw_textured(const Tile *k, int sampler, int kind, const void *v, int n) {
    bind_tile(k, sampler);
    if (kind == GU_SPRITES) sceGuDrawArray(GU_SPRITES, GU_TEXTURE_16BIT | GU_COLOR_8888 | GU_VERTEX_16BIT | GU_TRANSFORM_2D, n, 0, v);
    else sceGuDrawArray(GU_TRIANGLES, GU_TEXTURE_32BITF | GU_COLOR_8888 | GU_VERTEX_32BITF | GU_TRANSFORM_2D, n, 0, v);
    stats.calls++;
}
static void set_colors(VertT *v, int n, unsigned keep, unsigned with) { for (int i = 0; i < n; i++) v[i].color = (v[i].color & keep) | with; }
/* A canvas has no palette and its pixels are not known here. The GE can take one byte of each pixel for an index, so the canvas is drawn once
   as if it were black, with its alpha, and then once for each channel, adding or taking away what that changes. */
static int draw_split(const Tile *k, int sampler, VertT *v, int n, unsigned color, unsigned keep, unsigned with) {
    static const unsigned char shift[7] = { 24, 0, 8, 16, 0, 8, 16 };
    int over = blend.op == GU_ADD && (blend.dst == GU_ONE_MINUS_SRC_ALPHA || blend.dst == GU_FIX);
    int less = blend.op == GU_REVERSE_SUBTRACT;
    const uint32_t *part[7];
    if (!(over || less) || blend.src == GU_DST_COLOR || !shader_split(color, part)) return 0;
    set_colors(v, n, keep, with);
    for (int i = 0; i < 7; i++) {
        if (!part[i] || (i && stencil.writes)) continue;
        if (i) sceGuBlendFunc((i > 3) != less ? GU_REVERSE_SUBTRACT : GU_ADD, blend.src, GU_FIX, blend.src_fix, 0xFFFFFF);
        bind_tile(k, sampler);
        sceGuClutMode(GU_PSM_8888, shift[i], 0xFF, 0);
        sceGuClutLoad(32, part[i]);
        sceGuTexMode(GU_PSM_T32, 0, 0, k->swz);
        sceGuTexFlush();
        bound_px = NULL; bound_clut = NULL;
        sceGuDrawArray(GU_TRIANGLES, GU_TEXTURE_32BITF | GU_COLOR_8888 | GU_VERTEX_32BITF | GU_TRANSFORM_2D, n, 0, v);
        stats.calls++;
    }
    sceGuBlendFunc(blend.op, blend.src, blend.dst, blend.src_fix, blend.dst_fix);
    return 1;
}
static void shaded_batch(void) {
    int mixed = shader_mixed();
    unsigned keep = mixed ? 0 : 0xFFFFFFFF, with = mixed ? 0xFFFFFFFF : shader_fixed();
    if (nbt) {
        const Tile *k = bt_tile.fmt || bt_tile.row ? &bt_tile : copy_of(&bt_tile, bt_sampler);
        for (int at = 0, n; at < nbt; at += n) {
            unsigned color = mixed ? bt[at].color : 0xFFFFFFFF;
            n = nbt - at;
            if (mixed) for (n = 3; at + n < nbt && bt[at + n].color == color; n += 3) {}
            if (k && k->row && draw_split(k, bt_sampler, bt + at, n, color, keep, with)) continue;
            if (!k || k->row || k->fmt >= FMT_DXT) { draw_textured(&bt_tile, bt_sampler, GU_TRIANGLES, bt + at, n); continue; }
            Tile shaded = *k;
            shaded.clut = shader_palette(k->clut, k->fmt == 2 ? 16 : k->colors ? k->colors : 256, color);
            if (with) set_colors(bt + at, n, keep, with);
            draw_textured(&shaded, bt_sampler, GU_TRIANGLES, bt + at, n);
        }
        bt += nbt; bt_cap -= nbt; nbt = 0;
    }
    for (int i = 0; i < nbc; i++) bc[i].color = shader_color(bc[i].color);
    if (nbg) {
        for (int at = 0, n; at < nbg; at += n) {
            unsigned color = mixed ? bg[at].color : 0xFFFFFFFF;
            n = nbg - at;
            if (mixed) for (n = 2; at + n < nbg && bg[at + n].color == color; n += 2) {}
            Tile shaded = bg_tile;
            shaded.clut = shader_palette(bg_tile.clut, 256, color);
            if (with) for (int i = at; i < at + n; i++) bg[i].color = (bg[i].color & keep) | with;
            draw_textured(&shaded, 0, GU_SPRITES, bg + at, n);
        }
        bg += nbg; bg_cap -= nbg; nbg = 0;
    }
}
uint32_t *eng_list_memory(int bytes) { return (uint32_t *)(((uintptr_t)sceGuGetMemory(bytes + 16) + 15) & ~(uintptr_t)15); }
unsigned eng_tex_serial(const Tex *t) { return t ? t->serial : 0; }
int eng_tex_can_sample(const Tex *t) { return t->tiles && !t->surface && t->tiles[0].fmt < FMT_DXT; }
static int wrapped(int i, int size, int wrap) {
    if (wrap == WRAP_REPEAT) { i %= size; return i < 0 ? i + size : i; }
    if (wrap == WRAP_MIRROR) { i %= size * 2; if (i < 0) i += size * 2; return i < size ? i : size * 2 - 1 - i; }
    if (wrap == WRAP_ZERO && (i < 0 || i >= size)) return -1;
    return i < 0 ? 0 : i >= size ? size - 1 : i;
}
unsigned eng_tex_sample(const Tex *t, float u, float v) {
    float x = u * t->w, y = v * t->h;
    if (!(x > -30000 && x < 30000 && y > -30000 && y < 30000)) return 0;
    if (!(t->sampler & SMOOTH_MAG)) return eng_tex_at(t, wrapped(whole(x), t->w, t->wrap[0]), wrapped(whole(y), t->h, t->wrap[1]));
    int x0 = whole(x - 0.5f), y0 = whole(y - 0.5f);
    float fx = x - 0.5f - x0, fy = y - 0.5f - y0, sum[4] = { 0.5f, 0.5f, 0.5f, 0.5f };
    for (int i = 0; i < 4; i++) {
        unsigned c = eng_tex_at(t, wrapped(x0 + (i & 1), t->w, t->wrap[0]), wrapped(y0 + (i >> 1), t->h, t->wrap[1]));
        float w = (i & 1 ? fx : 1 - fx) * (i >> 1 ? fy : 1 - fy);
        for (int n = 0; n < 4; n++) sum[n] += w * (float)(c >> n * 8 & 255);
    }
    return (unsigned)sum[0] | (unsigned)sum[1] << 8 | (unsigned)sum[2] << 16 | (unsigned)sum[3] << 24;
}
static void batch_reset(void) { bt = NULL; nbt = bt_cap = 0; bc = NULL; nbc = bc_cap = 0; bg = NULL; nbg = bg_cap = 0; }
/* the two corners of one more glyph of tile k; the caller fills them and then does nbg += 2 */
static inline VertG *glyph_reserve(const Tile *k) {
    if (nbg && bg_tile.px == k->px && nbg + 2 <= bg_cap) return bg + nbg;
    flush_batch();
    if (bg_cap < 2) { bg = sceGuGetMemory(GLYPH_CHUNK * sizeof(VertG)); bg_cap = GLYPH_CHUNK; }
    bg_tile = *k;
    return bg;
}
/* returns space for n textured vertices of tile k; the caller fills them and then does nbt += n */
static VertT *tex_reserve(const Tile *k, int sampler, int n) {
    if (nbc || nbg) flush_batch();
    if (nbt && (bt_tile.px != k->px || bt_sampler != sampler)) flush_batch();
    if (nbt + n > bt_cap) {
        flush_batch();
        int cap = n > BATCH_CHUNK ? n : BATCH_CHUNK;
        bt = sceGuGetMemory(cap * sizeof(VertT)); bt_cap = cap;
    }
    bt_tile = *k; bt_sampler = sampler;
    return bt + nbt;
}
static VertC *col_reserve(int n) {
    if (nbt || nbg) flush_batch();
    if (nbc + n > bc_cap) {
        flush_batch();
        int cap = n > BATCH_CHUNK ? n : BATCH_CHUNK;
        bc = sceGuGetMemory(cap * sizeof(VertC)); bc_cap = cap;
    }
    return bc + nbc;
}
/* quad of tile region [ix0,ix1)x[iy0,iy1) in tile-pixel coords; local coords lx,ly offset from region origin. */
static void emit_quad(const Tile *k, int sampler, float ix0, float iy0, float ix1, float iy1,
                      float lx0, float ly0, float lx1, float ly1, const float *m, unsigned col) {
    VertT *v = tex_reserve(k, sampler, 6);
    /* GU_TRANSFORM_2D (through mode): UVs are in texels, not normalized */
    float xs[4] = {lx0, lx1, lx0, lx1}, ys[4] = {ly0, ly0, ly1, ly1};
    float us[4] = {ix0, ix1, ix0, ix1}, vs[4] = {iy0, iy0, iy1, iy1};
    VertT q[4];
    for (int i = 0; i < 4; i++) {
        q[i].u = us[i]; q[i].v = vs[i]; q[i].color = col;
        q[i].x = m[0] * xs[i] + m[2] * ys[i] + m[4];
        q[i].y = m[1] * xs[i] + m[3] * ys[i] + m[5];
        q[i].z = eng_z;
    }
    v[0] = q[0]; v[1] = q[1]; v[2] = q[2]; v[3] = q[1]; v[4] = q[3]; v[5] = q[2];
    nbt += 6;
}
static void getm(lua_State *L, int i, float *m) { for (int k = 0; k < 6; k++) m[k] = (float)luaL_checknumber(L, i + k); }

/* ---------------------------------------------------------- graphics state (matrix stack, colour) */
static float M[6] = {1, 0, 0, 1, 0, 0};
#define STACK_MAX 128   /* as in LÖVE */
static float stk[STACK_MAX][6]; static int sp = 0;
static float cur_r = 1, cur_g = 1, cur_b = 1, cur_a = 1;

static unsigned pack4(float r, float g, float b, float a) {
    #define C8X(v) ((unsigned)((v) < 0 ? 0 : (v) > 1 ? 255 : (v) * 255.0f + 0.5f))
    return (C8X(a) << 24) | (C8X(b) << 16) | (C8X(g) << 8) | C8X(r);
}
/* setColor(r,g,b[,a]) or setColor({r,g,b[,a]}) (one C call, no Lua-side table traffic) */
static int l_set_color(lua_State *L) {
    if (lua_istable(L, 1)) {
        lua_rawgeti(L, 1, 1); lua_rawgeti(L, 1, 2); lua_rawgeti(L, 1, 3); lua_rawgeti(L, 1, 4);
        cur_r = luaL_checknumber(L, -4); cur_g = luaL_checknumber(L, -3); cur_b = luaL_checknumber(L, -2);
        cur_a = lua_isnil(L, -1) ? 1.0f : (float)luaL_checknumber(L, -1);
        return 0;
    }
    cur_r = luaL_checknumber(L, 1); cur_g = luaL_checknumber(L, 2); cur_b = luaL_checknumber(L, 3); cur_a = luaL_optnumber(L, 4, 1);
    return 0;
}
static int l_get_color(lua_State *L) {
    lua_pushnumber(L, cur_r); lua_pushnumber(L, cur_g); lua_pushnumber(L, cur_b); lua_pushnumber(L, cur_a);
    return 4;
}
/* native.stack_methods(save, restore) returns love.graphics.push and pop. push("all") calls save(depth) and the pop that ends it
   restore(depth): the state outside this file is kept there. */
static unsigned char stk_all[STACK_MAX];
static int push_any(lua_State *L) {
    int all = 0;
    if (!lua_isnoneornil(L, 1)) {
        const char *kind = luaL_checkstring(L, 1);
        all = !strcmp(kind, "all");
        if (!all && strcmp(kind, "transform")) return luaL_error(L, "Invalid graphics stack type '%s', expected one of: 'all', 'transform'", kind);
    }
    if (sp == STACK_MAX) return luaL_error(L, "Maximum stack depth reached (more pushes than pops?)");
    if (all) { lua_pushvalue(L, lua_upvalueindex(1)); lua_pushinteger(L, sp + 1); lua_call(L, 1, 0); }
    stk_all[sp] = all;
    memcpy(stk[sp++], M, sizeof M);
    return 0;
}
static int pop_any(lua_State *L) {
    if (!sp) return luaL_error(L, "Minimum stack depth reached (more pops than pushes?)");
    memcpy(M, stk[--sp], sizeof M);
    if (stk_all[sp]) { lua_pushvalue(L, lua_upvalueindex(1)); lua_pushinteger(L, sp + 1); lua_call(L, 1, 0); }
    return 0;
}
static int l_stack_methods(lua_State *L) {
    luaL_checktype(L, 1, LUA_TFUNCTION); luaL_checktype(L, 2, LUA_TFUNCTION);
    lua_pushvalue(L, 1); lua_pushcclosure(L, push_any, 1);
    lua_pushvalue(L, 2); lua_pushcclosure(L, pop_any, 1);
    return 2;
}
static int l_stack_depth(lua_State *L) { lua_pushinteger(L, sp); return 1; }
static int l_origin(lua_State *L) { (void)L; M[0] = 1; M[1] = 0; M[2] = 0; M[3] = 1; M[4] = 0; M[5] = 0; return 0; }
static int l_reset_stack(lua_State *L) { sp = 0; return l_origin(L); }
static int l_translate(lua_State *L) {
    float tx = luaL_checknumber(L, 1), ty = luaL_checknumber(L, 2);
    M[4] += M[0] * tx + M[2] * ty; M[5] += M[1] * tx + M[3] * ty; return 0;
}
static int l_scale(lua_State *L) {
    float sx = luaL_checknumber(L, 1), sy = luaL_optnumber(L, 2, sx);
    M[0] *= sx; M[1] *= sx; M[2] *= sy; M[3] *= sy; return 0;
}
static int l_rotate(lua_State *L) {
    float r = luaL_checknumber(L, 1), c = vfpu_cosf(r), s = vfpu_sinf(r);
    float a = M[0], b = M[1], cc = M[2], d = M[3];
    M[0] = a * c + cc * s; M[1] = b * c + d * s; M[2] = -a * s + cc * c; M[3] = -b * s + d * c; return 0;
}
/* shear(kx, ky): M = M * [1 kx; ky 1], LOVE's love.graphics.shear. */
static int l_shear(lua_State *L) {
    float kx = luaL_optnumber(L, 1, 0), ky = luaL_optnumber(L, 2, 0);
    float a = M[0], b = M[1], c = M[2], d = M[3];
    M[0] = a + c * ky; M[1] = b + d * ky; M[2] = a * kx + c; M[3] = b * kx + d; return 0;
}
/* get_matrix() -> a, b, c, d, e, f: a point (x, y) maps to (a*x + c*y + e, b*x + d*y + f). */
static int l_get_matrix(lua_State *L) {
    for (int k = 0; k < 6; k++) lua_pushnumber(L, M[k]);
    return 6;
}
/* set_matrix(a, b, c, d, e, f): replaces the top matrix. */
static int l_set_matrix(lua_State *L) { getm(L, 1, M); return 0; }
/* mul_matrix(a, b, c, d, e, f): M = M * T. apply_transform and replace_transform in mathobj.c take a love.math Transform. */
void eng_transform(const float *t, int replace) {
    if (replace) { memcpy(M, t, sizeof M); return; }
    float a = M[0], b = M[1], c = M[2], d = M[3];
    float e = M[0] * t[4] + M[2] * t[5] + M[4], f = M[1] * t[4] + M[3] * t[5] + M[5];
    M[0] = a * t[0] + c * t[1]; M[1] = b * t[0] + d * t[1];
    M[2] = a * t[2] + c * t[3]; M[3] = b * t[2] + d * t[3];
    M[4] = e; M[5] = f;
}
static int l_mul_matrix(lua_State *L) { float t[6]; getm(L, 1, t); eng_transform(t, 0); return 0; }
static int l_transform_point(lua_State *L) {
    float x = luaL_checknumber(L, 1), y = luaL_checknumber(L, 2);
    lua_pushnumber(L, M[0] * x + M[2] * y + M[4]); lua_pushnumber(L, M[1] * x + M[3] * y + M[5]);
    return 2;
}
static int l_inverse_transform_point(lua_State *L) {
    float x = luaL_checknumber(L, 1), y = luaL_checknumber(L, 2), det = M[0] * M[3] - M[1] * M[2];
    if (det != 0) {
        float dx = x - M[4], dy = y - M[5];
        x = (M[3] * dx - M[2] * dy) / det; y = (M[0] * dy - M[1] * dx) / det;
    }
    lua_pushnumber(L, x); lua_pushnumber(L, y);
    return 2;
}
/* native.prep_draw(S, tx, ty, r, ox, oy, sc): push; scale(S); translate(tx,ty); rotate(r) if r~=0; translate(ox,oy); scale(sc).
   Balatro's prep_draw in one call. */
void eng_prep_draw(float S, float tx, float ty, float r, float ox, float oy, float sc) {
    if (sp < STACK_MAX) { stk_all[sp] = 0; memcpy(stk[sp++], M, sizeof M); }
    M[0] *= S; M[1] *= S; M[2] *= S; M[3] *= S;
    M[4] += M[0] * tx + M[2] * ty; M[5] += M[1] * tx + M[3] * ty;
    if (r != 0) {
        float c = vfpu_cosf(r), s = vfpu_sinf(r), a = M[0], b = M[1], cc = M[2], d = M[3];
        M[0] = a * c + cc * s; M[1] = b * c + d * s; M[2] = -a * s + cc * c; M[3] = -b * s + d * c;
    }
    M[4] += M[0] * ox + M[2] * oy; M[5] += M[1] * ox + M[3] * oy;
    M[0] *= sc; M[1] *= sc; M[2] *= sc; M[3] *= sc;
}
static int l_prep_draw(lua_State *L) {
    eng_prep_draw((float)lua_tonumber(L, 1), (float)lua_tonumber(L, 2), (float)lua_tonumber(L, 3), (float)lua_tonumber(L, 4),
                  (float)lua_tonumber(L, 5), (float)lua_tonumber(L, 6), (float)lua_tonumber(L, 7));
    return 0;
}
/* Node:translate_container's three calls: translate(a, b); rotate(r); translate(c, d). */
void eng_translate_container(float a, float b, float r, float c, float d) {
    M[4] += M[0] * a + M[2] * b; M[5] += M[1] * a + M[3] * b;
    float cr = vfpu_cosf(r), sr = vfpu_sinf(r);
    float m0 = M[0], m1 = M[1], m2 = M[2], m3 = M[3];
    M[0] = m0 * cr + m2 * sr; M[1] = m1 * cr + m3 * sr; M[2] = -m0 * sr + m2 * cr; M[3] = -m1 * sr + m3 * cr;
    M[4] += M[0] * c + M[2] * d; M[5] += M[1] * c + M[3] * d;
}
const float *eng_matrix(void) {
    static float m[6];
    if (!based) return M;
    for (int i = 0; i < 6; i++) m[i] = M[i] * base[0];
    m[4] += base[1]; m[5] += base[2];
    return m;
}
float eng_base_scale(void) { return base[0]; }
unsigned eng_color(float r, float g, float b, float a) { return pack4(cur_r * r, cur_g * g, cur_b * b, cur_a * a); }
void eng_tex_size(const Tex *t, float *w, float *h) { *w = t->uw; *h = t->uh; }

/* the part of the texture in rect (x, y, w, h), one quad per tile it touches */
/* ---- a region that leaves its texture. Along each axis it falls into spans: u0 to u1 in the texture, p0 to p1 in the region. */
typedef struct { float u0, u1, p0, p1; } Span;
#define SPANS 256
static int spans(int wrap, float from, float to, float size, Span *out) {
    int n = 0;
    if (wrap == WRAP_CLAMP || wrap == WRAP_ZERO) {
        int clamp = wrap == WRAP_CLAMP;
        float in0 = from > 0 ? from : 0, in1 = to < size ? to : size;
        if (clamp && from < 0) out[n++] = (Span){ 0.5f, 0.5f, 0, (to < 0 ? to : 0) - from };
        if (in1 > in0) out[n++] = (Span){ in0, in1, in0 - from, in1 - from };
        if (clamp && to > size) out[n++] = (Span){ size - 0.5f, size - 0.5f, (from > size ? from : size) - from, to - from };
        return n;
    }
    int cell = whole(from / size);
    for (float at = from; at < to && n < SPANS; cell++, n++) {
        float start = cell * size, end = start + size < to ? start + size : to;
        int flip = wrap == WRAP_MIRROR && (cell & 1);
        out[n] = (Span){ flip ? start + size - at : at - start, flip ? start + size - end : end - start, at - from, end - from };
        at = end;
    }
    return n;
}
/* the part of a span in the tile from t0 to t1, or 0 */
static int span_cut(const Span *s, float t0, float t1, Span *out) {
    if (s->u0 == s->u1) { *out = *s; return s->u0 >= t0 && s->u0 < t1; }
    int flip = s->u0 > s->u1;
    float low = flip ? s->u1 : s->u0, high = flip ? s->u0 : s->u1;
    if (low < t0) low = t0;
    if (high > t1) high = t1;
    if (high <= low) return 0;
    float p0 = flip ? s->p0 + s->u0 - high : s->p0 + low - s->u0;
    *out = (Span){ flip ? high : low, flip ? low : high, p0, p0 + high - low };
    return 1;
}
/* Texel on pixel there is nothing to smooth, and the GE is a little off when it tries. A small window has 2 or more pixels to a texel. */
static inline int sampler_for(const Tex *t, float sx, float sy, const float *m) {
    int sampler = t->sampler & SMOOTH;
    float one = base[0] > 1 ? base[0] : 1;
    return sampler && m[0] == one && m[1] == 0 && m[2] == 0 && m[3] == one && m[4] - nudge == (int)m[4] && m[5] - nudge == (int)m[5] && sx == (int)sx && sy == (int)sy ? 0 : sampler;
}
static void draw_outside(const Tex *t, float sx, float sy, float ex, float ey, const float *m, unsigned col) {
    static Span across[SPANS], down[SPANS];
    if (!(ex > sx && ey > sy)) return;
    float far = 512;   /* how far from the texture the GE may look by itself */
    int all = REPEAT_S | REPEAT_T, sampler = sampler_for(t, sx, sy, m);
    if ((t->sampler & all) == all && ex - sx <= far && ey - sy <= far) {
        float u = sx - whole(sx / t->w) * t->w, v = sy - whole(sy / t->h) * t->h;
        emit_quad(&t->tiles[0], sampler | all, u, v, u + ex - sx, v + ey - sy, 0, 0, ex - sx, ey - sy, m, col);
        return;
    }
    int nx = spans(t->wrap[0], sx, ex, t->w, across), ny = spans(t->wrap[1], sy, ey, t->h, down);
    for (int j = 0; j < ny; j++) for (int i = 0; i < nx; i++) for (int n = 0; n < t->ntx * t->nty; n++) {
        const Tile *k = &t->tiles[n];
        Span a, b;
        if (span_cut(&across[i], k->x0, k->x0 + k->w, &a) && span_cut(&down[j], k->y0, k->y0 + k->h, &b))
            emit_quad(k, sampler, a.u0 - k->x0, b.u0 - k->y0, a.u1 - k->x0, b.u1 - k->y0, a.p0, b.p0, a.p1, b.p1, m, col);
    }
}
static void draw_region(const Tex *t, const float *rect, const float *m, unsigned col) {
    float sx = rect[0], sy = rect[1], ex = sx + rect[2], ey = sy + rect[3];
    if (sx < 0 || sy < 0 || ex > t->w || ey > t->h) { draw_outside(t, sx, sy, ex, ey, m, col); return; }
    int sampler = sampler_for(t, sx, sy, m);
    for (int i = 0, n = t->ntx * t->nty; i < n; i++) {
        const Tile *k = &t->tiles[i];
        float tx0 = k->x0, ty0 = k->y0, tx1 = k->x0 + k->w, ty1 = k->y0 + k->h;
        float ix0 = sx > tx0 ? sx : tx0, iy0 = sy > ty0 ? sy : ty0, ix1 = ex < tx1 ? ex : tx1, iy1 = ey < ty1 ? ey : ty1;
        if (ix1 <= ix0 || iy1 <= iy0) continue;
        emit_quad(k, sampler, ix0 - tx0, iy0 - ty0, ix1 - tx0, iy1 - ty0, ix0 - sx, iy0 - sy, ix1 - sx, iy1 - sy, m, col);
    }
}

/* the level whose pixels are closest in size to those of the screen, along the side where they are the smallest there */
static const Tex *mip_for(const Tex *t, const float *m) {
    float det = m[0] * m[3] - m[1] * m[2];
    if (det == 0) return t;
    float across = m[3] * m[3] + m[1] * m[1], down = m[0] * m[0] + m[2] * m[2];
    float texels = (across > down ? across : down) / (det * det) * t->mip_scale;   /* to a pixel, squared */
    for (float limit = 2; texels > limit && t->mip && t->mip->tiles; limit *= 4) t = t->mip;
    return t;
}
void eng_draw_region(const Tex *t, const float *rect, const float *m, unsigned col) {
    if (suppress_draw || !t->tiles) return;
    if (t->unit != 1) {
        float k = t->unit, part[4] = { rect[0] * k, rect[1] * k, rect[2] * k, rect[3] * k }, n[6] = { m[0] / k, m[1] / k, m[2] / k, m[3] / k, m[4], m[5] };
        if (rect[0] + rect[2] == t->uw) part[2] = t->uw * k - part[0];
        if (rect[1] + rect[3] == t->uh) part[3] = t->uh * k - part[1];
        draw_region(t, part, n, col);
        return;
    }
    if (t->mip && t->mip_scale > 0) {
        const Tex *l = mip_for(t, m);
        if (l != t) {
            float kx = (float)l->w / t->w, ky = (float)l->h / t->h, right = rect[0] + rect[2], bottom = rect[1] + rect[3];
            float part[4] = { rect[0] * kx, rect[1] * ky, rect[2] * kx, rect[3] * ky }, n[6] = { m[0] / kx, m[1] / kx, m[2] / ky, m[3] / ky, m[4], m[5] };
            if (right == t->w) part[2] = l->w - part[0];
            if (bottom == t->h) part[3] = l->h - part[1];
            draw_region(l, part, n, col);
            return;
        }
    }
    draw_region(t, rect, m, col);
}

/* native.draw(tex, qx,qy,qw,qh, [x,y,r,sx,sy,ox,oy]) with current matrix+colour */
static int l_draw(lua_State *L) {
    if (suppress_draw) return 0;
    Tex *t = luaL_checkudata(L, 1, "balatro.tex");
    float rect[4], m[6];
    for (int i = 0; i < 4; i++) rect[i] = luaL_checknumber(L, 2 + i);
    eng_place(L, 6, m);
    eng_draw_region(t, rect, m, eng_color(1, 1, 1, 1));
    return 0;
}

/* ---- for shapes.c */
VertC *eng_shape(int most) { return suppress_draw ? NULL : col_reserve(most); }
void eng_shape_end(int used) { nbc += used; }
unsigned eng_pack(float r, float g, float b, float a) { return pack4(r, g, b, a); }

/* native.draw_mesh(tex|nil, flat, mode, map|nil, first, last): LOVE's Mesh. `flat` holds 8 numbers per vertex
   (x, y, u, v, r, g, b, a; u and v in 0..1, colour in 0..1), `mode` is 1 fan, 2 strip, 3 triangles. `map` is an
   optional 1-based vertex map; first..last (1-based) picks the entries drawn. The vertex colour is multiplied by the
   current colour. A texture drawn here must be a single tile (up to 512x512); a larger one is not drawn. */
static int cull = 0;
/* native.mesh_cull(side): 1 leaves out the triangles whose corners go clockwise on the screen, -1 the other ones, 0 none */
static int l_mesh_cull(lua_State *L) { cull = (int)luaL_checkinteger(L, 1); return 0; }
static int culled(const VertT *a, const VertT *b, const VertT *c) {
    float turn = (b->x - a->x) * (c->y - a->y) - (b->y - a->y) * (c->x - a->x);
    return turn * cull > 0;
}
static int l_draw_mesh(lua_State *L) {
    if (suppress_draw) return 0;
    Tex *t = lua_isnil(L, 1) ? NULL : luaL_checkudata(L, 1, "balatro.tex");
    luaL_checktype(L, 2, LUA_TTABLE);
    int mode = (int)luaL_checkinteger(L, 3);
    int has_map = lua_istable(L, 4);
    int nverts = (int)(lua_objlen(L, 2) / 8);
    int first = (int)luaL_optinteger(L, 5, 1), last = (int)luaL_optinteger(L, 6, has_map ? (int)lua_objlen(L, 4) : nverts);
    int n = last - first + 1;
    if (n < 3 || (t && (!t->tiles || t->ntx != 1 || t->nty != 1))) return 0;
    if (n > 65535) n = 65535;
    VertT *pv = malloc((size_t)n * sizeof(VertT));
    if (!pv) return 0;
    float cr = cur_r, cg = cur_g, cb = cur_b, ca = cur_a;
    float tw = t ? t->uw * t->unit : 1, th = t ? t->uh * t->unit : 1;
    const float *m = eng_matrix();
    int used = 0;
    for (int i = 0; i < n; i++) {
        int vi = first + i;
        if (has_map) { lua_rawgeti(L, 4, vi); vi = (int)lua_tointeger(L, -1); lua_pop(L, 1); }
        if (vi < 1 || vi > nverts) continue;
        int base = (vi - 1) * 8;
        float f[8];
        for (int k = 0; k < 8; k++) { lua_rawgeti(L, 2, base + k + 1); f[k] = (float)lua_tonumber(L, -1); lua_pop(L, 1); }
        VertT *q = &pv[used++];
        q->x = m[0] * f[0] + m[2] * f[1] + m[4]; q->y = m[1] * f[0] + m[3] * f[1] + m[5]; q->z = eng_z;
        q->u = f[2] * tw; q->v = f[3] * th;
        q->color = pack4(f[4] * cr, f[5] * cg, f[6] * cb, f[7] * ca);
    }
    int ntri = 0;
    if (used >= 3) ntri = (mode == 3) ? used / 3 : used - 2;
    if (ntri > 0) {
        VertT *v = t ? tex_reserve(&t->tiles[0], t->sampler, ntri * 3) : NULL;
        VertC *plain = t ? NULL : col_reserve(ntri * 3);
        int kept = 0;
        for (int i = 0; i < ntri; i++) {
            const VertT *a = &pv[mode == 3 ? 3 * i : mode == 2 ? i : 0], *b = &pv[mode == 3 ? 3 * i + 1 : i + 1], *c = &pv[mode == 3 ? 3 * i + 2 : i + 2];
            if (cull && (mode == 2 && (i & 1) ? culled(b, a, c) : culled(a, b, c))) continue;   /* every other triangle of a strip is the other way round */
            const VertT *corner[3] = { a, b, c };
            for (int k = 0; k < 3; k++, kept++) {
                if (t) v[kept] = *corner[k];
                else { VertC *p = &plain[kept]; p->x = corner[k]->x; p->y = corner[k]->y; p->z = eng_z; p->color = corner[k]->color; }
            }
        }
        if (t) nbt += kept; else nbc += kept;
    }
    free(pv);
    return 0;
}

static int frame_no = 0;
static void trace(const char *what) {
    if (frame_no < 0 || frame_no > -1) return; /* tracing disabled; set a frame window to enable */
    FILE *f = fopen("native_trace.txt", frame_no == 591 && what[0] == 'b' ? "w" : "a");
    if (!f) return;
    fprintf(f, "%d %s %llu\n", frame_no, what, (unsigned long long)sceKernelGetSystemTimeWide());
    fclose(f);
}
/* ---- for gstate.c: the scissor and the blend mode stay from frame to frame and from canvas to canvas, as in LÖVE */
static int scissor_on = 0, scissor_box[4];
static unsigned pixel_mask = 0;     /* the channels drawing leaves as they are */
/* the edge of a pixel that is closest to a place across (0) or down (1) the target */
static int pixel_at(float place, int down) {
    float v = place * base[0] + base[1 + down] + 0.5f;
    return whole(v < -8192 ? -8192 : v > 8192 ? 8192 : v);
}
static void scissor_apply(void) {
    int right = cur_target ? cur_target->w : win.left + win.pw, bottom = cur_target ? cur_target->h : win.top + win.ph;
    int left = cur_target ? 0 : win.left, top = cur_target ? 0 : win.top;
    if (scissor_on) {
        int b[4];
        memcpy(b, scissor_box, sizeof b);
        if (based) for (int i = 0; i < 2; i++) {   /* two boxes that meet still do */
            float at = b[i], end = at + b[i + 2];
            b[i] = pixel_at(at, i); b[i + 2] = pixel_at(end, i) - b[i];
        }
        if (b[0] > left) left = b[0];
        if (b[1] > top) top = b[1];
        if (b[0] < right - b[2]) right = b[0] + b[2];
        if (b[1] < bottom - b[3]) bottom = b[1] + b[3];
    }
    no_area = right <= left || bottom <= top;
    suppress_draw = no_target || no_area;
    if (!no_area) sceGuScissor(left, top, right - left, bottom - top);
}
/* The alpha of a canvas is the GE's stencil, which cannot take the alpha of a pixel: it becomes 255 where something is drawn, stays as it
   is where the blend mode does not change it, and a pixel that would change nothing is not drawn. */
static int shader_leaves = 0;       /* the shader leaves pixels out: they have alpha 0 */
static void alpha_apply(void) {
    int on_depth = cur_target && depth.of == cur_target && with_stencil && (stencil.writes || stencil.func != GU_ALWAYS);
    if (on_depth) {
        sceGuEnable(GU_DEPTH_TEST);
        sceGuDepthFunc(stencil.func);
        sceGuDepthMask(stencil.writes ? 0 : 1);   /* 1 keeps the depth buffer as it is */
    } else sceGuDisable(GU_DEPTH_TEST);
    eng_z = on_depth ? stencil.writes ? depth.top : stencil.value : 0;
    if (cur_target) {
        if ((blend.cuts && !stencil.writes) || shader_leaves) sceGuEnable(GU_ALPHA_TEST); else sceGuDisable(GU_ALPHA_TEST);
        sceGuStencilFunc(GU_ALWAYS, 0xFF, 0xFF);
        sceGuStencilOp(GU_KEEP, GU_KEEP, blend.keeps_alpha ? GU_KEEP : GU_REPLACE);
    } else {   /* the alpha of the screen is not shown: it is love.graphics' stencil buffer */
        if (shader_leaves) sceGuEnable(GU_ALPHA_TEST); else sceGuDisable(GU_ALPHA_TEST);
        sceGuStencilFunc(stencil.func, stencil.value, 0xFF);
        sceGuStencilOp(GU_KEEP, GU_KEEP, stencil.op);
    }
    sceGuPixelMask(!stencil.writes ? pixel_mask : cur_target ? 0xFFFFFFFF : 0xFFFFFF);
}
void eng_shader_changes(int cuts) {
    flush_batch();
    if (cuts != shader_leaves) { shader_leaves = cuts; alpha_apply(); }
}
static void blend_apply(void) { sceGuBlendFunc(blend.op, blend.src, blend.dst, blend.src_fix, blend.dst_fix); alpha_apply(); }
static void state_apply(void) { scissor_apply(); blend_apply(); }
void eng_scissor(const int *box) {
    flush_batch();
    scissor_on = box != NULL;
    if (box) memcpy(scissor_box, box, sizeof scissor_box);
    scissor_apply();
}
static int depth_need(lua_State *L);
static void depth_clear(int value);
void eng_stencil(lua_State *L, const EngStencil *s, int clear) {
    flush_batch();
    stencil = *s;
    if (!cur_target) {
        if (clear >= 0 && !no_area) {
            wait_flip();
            sceGuPixelMask(0xFFFFFF);
            sceGuClearStencil(clear);
            sceGuClear(GU_STENCIL_BUFFER_BIT);
        }
    } else if (depth_need(L)) {
        if (clear >= 0) { depth_clear(clear); depth.top = clear; }
        if (s->writes) switch (s->op) {
            case GU_INCR: if (depth.top < 255) depth.top++; break;
            case GU_DECR: if (depth.top > 0) depth.top--; break;
            case GU_INVERT: depth.top = 255; break;
            default: depth.top = s->value;
        }
    }
    alpha_apply();
}
int eng_no_stencil(void) { return cur_target != NULL && !with_stencil; }
void eng_blend(const EngBlend *b) { flush_batch(); blend = *b; blend_apply(); }

/* native.color_mask(r, g, b, a): the channels drawing changes */
static int l_color_mask(lua_State *L) {
    unsigned keep = 0;
    for (int i = 0; i < 4; i++) if (!lua_toboolean(L, i + 1)) keep |= 0xFFu << i * 8;
    flush_batch();
    pixel_mask = keep;
    alpha_apply();
    return 0;
}
static int l_begin(lua_State *L) {
    (void)L;
    trace("begin");
    sceGuStart(GU_DIRECT, gu_list);
    batch_reset();
    stats.calls = stats.switches = 0;
    cur_target = NULL; no_target = 0; with_stencil = 0;
    base_apply();
    bound_px = NULL; bound_clut = NULL; bound_sampler = -1; tex_mode_on = 0;
    sceGuDisable(GU_TEXTURE_2D);   /* the GPU keeps the enable bit across frames: make it match tex_mode_on */
    state_apply();
    return 0;
}
static void target_apply(void) {
    int w = SCR_W, h = SCR_H;
    if (cur_target) {
        const Surface *c = cur_target->surface;
        w = c->row; h = c->rows;
        sceGuDrawBufferList(GU_PSM_8888, (void *)(uintptr_t)c->vram, c->row);
    } else sceGuDrawBufferList(GU_PSM_8888, (void *)(uintptr_t)screen_draw_off, 512);
    sceGuSendCommandi(22, (h - 1) << 10 | (w - 1));   /* REGION2: nothing is drawn beyond it, whatever the scissor says */
}
/* sceGuClear always clears 480x272: a canvas gets a rectangle that does not blend instead. alpha_apply() comes after it. */
static void whole_quad(float w, float h, float z, unsigned color) {
    VertC *v = sceGuGetMemory(4 * sizeof(VertC));
    float xs[4] = {0, w, w, 0}, ys[4] = {0, 0, h, h};
    for (int i = 0; i < 4; i++) { v[i].x = xs[i]; v[i].y = ys[i]; v[i].z = z; v[i].color = color; }
    poly_begin(); sceGuDisable(GU_ALPHA_TEST);
    sceGuDrawArray(GU_TRIANGLE_FAN, GU_COLOR_8888 | GU_VERTEX_32BITF | GU_TRANSFORM_2D, 4, 0, v);
}
static void canvas_fill(float w, float h, unsigned color) {
    sceGuDisable(GU_BLEND); sceGuDisable(GU_DEPTH_TEST);
    sceGuStencilOp(GU_KEEP, GU_KEEP, GU_REPLACE);
    sceGuStencilFunc(GU_ALWAYS, color >> 24, 0xFF);        /* stencil/alpha := requested alpha */
    whole_quad(w, h, 0, color);
    sceGuEnable(GU_BLEND);
}

/* ---- canvases */
static unsigned char *surface_at(const Surface *c) { return c->vram && !c->behind ? (unsigned char *)(uintptr_t)(VRAM_BASE + c->vram) : c->ram; }
static void surface_tiles(Tex *t) {
    const Surface *c = t->surface;
    unsigned char *at = surface_at(c);
    for (int i = 0; i < t->ntx * t->nty; i++) t->tiles[i].px = (uint32_t *)(at + ((size_t)t->tiles[i].y0 * c->row + t->tiles[i].x0) * 4);
    bound_px = NULL;
}
static void surface_copy(const Surface *c, void *from, void *to) {
    sceGuCopyImage(GU_PSM_8888, 0, 0, c->row, c->rows, c->row, from, 0, 0, c->row, to);
    sceGuTexSync();
}
static void bytes_change(Tex *t, size_t bytes) { tex_bytes_total += bytes - t->bytes; t->bytes = bytes; }
/* RAM for a surface, which only the GE writes from now on: no line of it may stay in the CPU's cache */
static unsigned char *surface_ram(const Surface *c, int blank) {
    size_t size = surface_bytes(c);
    unsigned char *p = memalign(64, size);
    if (p && blank) memset(p, 0, size);
    if (p) sceKernelDcacheWritebackInvalidateRange(p, size);
    return p;
}
/* Its pixels go to RAM and its VRAM is free. 0: there is no memory. */
static int surface_out(Tex *t) {
    Surface *c = t->surface;
    if (!c->behind) {
        unsigned char *to = surface_ram(c, 0);
        if (!to) return 0;
        surface_copy(c, (void *)(uintptr_t)(VRAM_BASE + c->vram), to);
        c->ram = to;
        bytes_change(t, surface_bytes(c));
    }
    c->behind = 0;
    vram_leave(t);
    surface_tiles(t);
    return 1;
}
/* VRAM, from the canvases that were not drawn to for the longest time where there is no more. Only with nothing in the batch. */
static unsigned vram_make(lua_State *L, unsigned size) {
    int collected = 0;
    for (;;) {
        unsigned off = vram_alloc(size);
        if (off) return off;
        if (depth.off && (depth.of != cur_target || !with_stencil)) { vram_free(depth.off); depth.off = depth.size = 0; depth.of = NULL; continue; }
        Tex *oldest = NULL;
        for (Tex *t = in_vram; t; t = t->surface->next) if (t != cur_target && (!oldest || (int)(t->surface->used - oldest->surface->used) < 0)) oldest = t;
        if (!oldest) return 0;
        if (surface_out(oldest)) continue;
        if (nlater) { gpu_wait(); gpu_go_on(); continue; }   /* RAM of canvases that moved in */
        if (collected++) return 0;
        tex_collect(L);            /* which may have freed `oldest` */
    }
}
static void vram_enter(Tex *t, unsigned off) {
    t->surface->vram = off;
    t->surface->next = in_vram;
    in_vram = t;
}
/* Before anything is drawn to cur_target: its pixels are in VRAM. */
static void target_touch(void) {
    Surface *c = cur_target->surface;
    c->drawn = 1;
    if (!c->behind) return;
    surface_copy(c, c->ram, (void *)(uintptr_t)(VRAM_BASE + c->vram));
    free_later(c->ram);
    c->ram = NULL; c->behind = 0;
    bytes_change(cur_target, 0);
    surface_tiles(cur_target);
}
/* After the last drawing to cur_target: smoothing reads half a texel beyond the last ones, which repeats its edge as in LÖVE. */
static void target_leave(void) {
    Tex *t = cur_target;
    if (!t) return;
    Surface *c = t->surface;
    if (c->behind) surface_out(t);           /* nothing was drawn */
    if (c->drawn) {
        void *at = surface_at(c);
        int across = c->row > t->w, down = c->rows > t->h;
        if (across) sceGuCopyImage(GU_PSM_8888, t->w - 1, 0, 1, t->h, c->row, at, t->w, 0, c->row, at);
        if (across && down) sceGuTexSync();
        if (down) sceGuCopyImage(GU_PSM_8888, 0, t->h - 1, t->w + across, 1, c->row, at, 0, t->h, c->row, at);
        if (across || down) sceGuTexSync();
        c->drawn = 0;
    }
    cur_target = NULL;
}
/* Moves the target to the start of the VRAM and every other canvas out of it, so that what is left is in one piece. */
static int vram_pack(Tex *target) {
    while (in_vram) if (!surface_out(in_vram)) break;
    if (target->surface->vram) return 0;
    unsigned off = vram_alloc((unsigned)surface_bytes(target->surface));   /* it had as much before */
    vram_enter(target, off);
    target->surface->behind = 1;
    surface_tiles(target);
    target_apply();
    return 1;
}
/* A stencil is asked for on a canvas: makes the depth buffer its own. 0: it has none, and nothing is cut. */
static int depth_need(lua_State *L) {
    if (!with_stencil || (!stencil.writes && stencil.func == GU_ALWAYS)) return 0;
    const Surface *c = cur_target->surface;
    unsigned size = (unsigned)(c->row * c->rows * 2);
    if (depth.of == cur_target) return 1;
    if (depth.size < size) {
        if (depth.off) vram_free(depth.off);
        depth.size = 0;
        depth.off = vram_make(L, size);
        if (!depth.off && vram_pack(cur_target)) depth.off = vram_alloc(size);
        if (!depth.off) return 0;
        depth.size = size;
    }
    depth.of = cur_target; depth.top = 0;
    sceGuDepthBuffer((void *)(uintptr_t)depth.off, c->row);
    sceGuScissor(0, 0, c->row, c->rows);
    depth_clear(0);
    scissor_apply();
    return 1;
}
static void depth_clear(int value) {
    if (no_area) return;
    sceGuEnable(GU_DEPTH_TEST); sceGuDepthFunc(GU_ALWAYS); sceGuDepthMask(0);
    sceGuPixelMask(0xFFFFFFFF);
    whole_quad(cur_target->surface->row, cur_target->surface->rows, value, 0);
}
/* native.canvas_free(tex): its video memory can hold another canvas. Not for the canvas that is drawn to. */
static int l_canvas_free(lua_State *L) { tex_free(luaL_checkudata(L, 1, "balatro.tex")); return 0; }
/* native.canvas_new(w, h [, unit]) -> tex | nil and why: the GE draws into VRAM only, and it has to fit there. RGBA8888, usable as a texture.
   unit: pixels to a unit, for a canvas that has fewer of them than its size says. */
static int l_canvas_new(lua_State *L) {
    int uw = (int)luaL_checknumber(L, 1), uh = (int)luaL_checknumber(L, 2);
    float unit = (float)luaL_optnumber(L, 3, 1);
    int w = (int)ceilf(uw * unit), h = (int)ceilf(uh * unit);
    if (w < 1 || h < 1 || w > 1024 || h > 1024) { lua_pushnil(L); lua_pushstring(L, "canvas size must be 1..1024"); return 2; }
    int last_w = (w - 1) % TILE_MAX + 1, last_h = (h - 1) % TILE_MAX + 1;
    int row = (w + (last_w < pow2ge(last_w)) + 63) & ~63, rows = h + (last_h < pow2ge(last_h));
    if (row > 1024 || (unsigned)row * rows * 4 > VRAM_POOL_END - VRAM_POOL_START) { lua_pushnil(L); lua_pushstring(L, "larger than the video memory"); return 2; }
    tex_room(L);
    Tex *t = tex_new(L, w, h, 0);
    Surface *c = t ? calloc(1, sizeof(Surface)) : NULL;
    if (!c) { if (t) tex_free(t); lua_pushnil(L); lua_pushstring(L, "out of memory"); return 2; }
    stats.images--; stats.canvases++;
    t->unit = unit; t->uw = uw; t->uh = uh;
    t->surface = c;
    c->row = row; c->rows = rows;
    for (int i = 0; i < t->ntx * t->nty; i++) { t->tiles[i].swz = 0; t->tiles[i].row = row; }
    unsigned off = vram_alloc((unsigned)surface_bytes(c));
    if (!off) {
        c->ram = surface_ram(c, 1);
        if (!c->ram) { tex_collect(L); c->ram = surface_ram(c, 1); }
        if (!c->ram) { tex_free(t); lua_pushnil(L); lua_pushstring(L, "out of memory"); return 2; }
        bytes_change(t, surface_bytes(c));
        surface_tiles(t);
        return 1;
    }
    vram_enter(t, off);
    surface_tiles(t);
    flush_batch();                         /* the memory still holds the canvas that was there before */
    Tex *target = cur_target;
    cur_target = t; target_apply();
    sceGuScissor(0, 0, row, rows); sceGuPixelMask(0);
    canvas_fill(row, rows, 0);
    cur_target = target; target_apply();
    scissor_apply(); alpha_apply();
    return 1;
}
/* native.canvas_set(tex|nil [, stencil]): redirect drawing to a canvas, or back to the screen */
static int l_canvas_set(lua_State *L) {
    static unsigned targets = 0;
    flush_batch();
    Tex *t = lua_isnoneornil(L, 1) ? NULL : (Tex *)luaL_checkudata(L, 1, "balatro.tex");
    if (t && !t->surface) t = NULL;
    int full = 0;
    if (cur_target != t) {
        stats.switches++;
        target_leave();
        if (t) {
            Surface *c = t->surface;
            c->used = ++targets;
            if (!c->vram) {
                unsigned off = vram_make(L, (unsigned)surface_bytes(c));
                if (off) { vram_enter(t, off); c->behind = 1; } else { t = NULL; full = 1; }
            }
        }
        cur_target = t;
    }
    with_stencil = t && lua_toboolean(L, 2);
    target_apply();
    base_apply();
    scissor_apply();
    if (t) depth_need(L);
    alpha_apply();
    bound_px = NULL;                      /* the canvas just rendered must be re-flushed in the texture cache */
    return full ? luaL_error(L, "Not enough memory.") : 0;
}
/* where the CPU reads a canvas that the GE wrote: past its cache, and only once the GE is done */
static const volatile uint32_t *surface_read(const Surface *c) { return (const volatile uint32_t *)((uintptr_t)surface_at(c) | 0x40000000u); }
/* native.canvas_pixel(tex, x, y) -> r,g,b,a (0..255). Only valid after the
   frame's GE work finished, i.e. after end_frame (love.graphics.present). Debug / ImageData:getPixel. */
static int l_canvas_pixel(lua_State *L) {
    Tex *t = (Tex *)luaL_checkudata(L, 1, "balatro.tex");
    int x = (int)luaL_checknumber(L, 2), y = (int)luaL_checknumber(L, 3);
    if (!t->surface || x < 0 || y < 0 || x >= t->w || y >= t->h) return 0;
    uint32_t c = surface_read(t->surface)[y * t->surface->row + x];
    lua_pushinteger(L, c & 255); lua_pushinteger(L, c >> 8 & 255); lua_pushinteger(L, c >> 16 & 255); lua_pushinteger(L, c >> 24);
    return 4;
}
/* The GE draws in the background: end its list and wait before the CPU touches what it draws or reads, then go on with a new list. The GE keeps its
   state, but sceGuStart points it at the screen. */
static void gpu_wait(void) {
    flush_batch();
    sceGuFinish();
    WAITING(PROFILE_GPU, sceGuSync(0, 0));
    gpu_reads = 0;
    free_now();
}
static void gpu_go_on(void) {
    sceGuStart(GU_DIRECT, gu_list);
    target_apply();
    batch_reset();
}
int eng_canvas_read(const Tex *t, int x, int y, int w, int h, uint32_t *to) {
    if (!t->surface) return 0;
    gpu_wait();
    const volatile uint32_t *from = surface_read(t->surface);
    int stride = t->surface->row;
    if (t->unit != 1) for (int j = 0; j < h; j++) {
        const volatile uint32_t *row = from + (size_t)(int)((y + j + 0.5f) * t->unit) * stride;
        for (int i = 0; i < w; i++) *to++ = row[(int)((x + i + 0.5f) * t->unit)];
    } else for (int j = 0; j < h; j++) for (int i = 0; i < w; i++) *to++ = from[(y + j) * stride + x + i];
    gpu_go_on();
    return 1;
}
/* A copy of the image's texture at stack index `at` that can be written to, on the stack: 4 bytes per pixel, no palette. 0 and nothing without memory. */
int eng_tex_unpack(lua_State *L, int at) {
    const Tex *t = lua_touserdata(L, at);
    uint32_t *px = big_alloc(L, (size_t)t->w * t->h * 4);
    if (!px) return 0;
    for (int y = 0; y < t->h; y++) for (int x = 0; x < t->w; x++) px[y * t->w + x] = eng_tex_at(t, x, y);
    int palette = use_palette;
    use_palette = 0;
    int ok = image_from_rgba(L, (unsigned char *)px, t->w, t->h);
    use_palette = palette;
    free(px);
    if (!ok) return 0;
    Tex *copy = lua_touserdata(L, -1);
    copy->sampler = t->sampler;
    memcpy(copy->wrap, t->wrap, sizeof copy->wrap);
    copy->mip = t->mip; copy->mip_scale = t->mip_scale; copy->level = t->level;
    if (copy->level) stats.images--;
    lua_getfenv(L, at);   /* which holds the mipmaps */
    lua_setfenv(L, -2);
    return 1;
}
/* Writes w x h pixels into such a texture from (x, y) on. */
void eng_tex_write(Tex *t, int x, int y, int w, int h, const uint32_t *from) {
    gpu_wait();
    for (int i = 0; i < t->ntx * t->nty; i++) {
        const Tile *k = &t->tiles[i];
        int x0 = x > k->x0 ? x : k->x0, y0 = y > k->y0 ? y : k->y0;
        int x1 = x + w < k->x0 + k->w ? x + w : k->x0 + k->w, y1 = y + h < k->y0 + k->h ? y + h : k->y0 + k->h;
        if (x0 >= x1 || y0 >= y1 || k->fmt) continue;
        size_t rb = tile_row_bytes(k);
        for (int j = y0; j < y1; j++) {
            unsigned char *row = (unsigned char *)k->px + SWZ_ROW(rb, j - k->y0);
            const uint32_t *src = from + (size_t)(j - y) * w - x;
            for (int n = x0; n < x1; n++) memcpy(row + SWZ_X((n - k->x0) * 4), &src[n], 4);
        }
        repeat_edge(k);
        sceKernelDcacheWritebackRange(k->px, rb * k->ph);
    }
    bound_px = NULL;
    for (int i = 0; i < t->ntx * t->nty; i++) copy_drop(t->tiles[i].px);
    shader_forget(NULL);
    gpu_go_on();
}
static int l_suppress(lua_State *L) { flush_batch(); no_target = lua_toboolean(L, 1); suppress_draw = no_target || no_area; return 0; }

void idle_collect(lua_State *L, unsigned vcount);   /* idlegc.c */
static int l_clear(lua_State *L) { trace("clear");
    flush_batch();
    if (no_area) return 0;
    if (cur_target) {
        Surface *c = cur_target->surface;
        if (c->behind && !scissor_on && !pixel_mask) {   /* what it had is gone: no need to copy it */
            free_later(c->ram);
            c->ram = NULL; c->behind = 0;
            bytes_change(cur_target, 0);
            surface_tiles(cur_target);
        }
        target_touch();
        canvas_fill(cur_target->w, cur_target->h, pack_color(L, 1));
        if (depth.of == cur_target) { depth_clear(0); if (!scissor_on) depth.top = 0; }
        alpha_apply();
        return 0;
    }
    if (flip_pending) WAITING(PROFILE_SCREEN, idle_collect(L, flip_vcount));
    wait_flip();
    if (win.on && !bars_drawn[screen_draw_off != 0]) {
        sceGuScissor(0, 0, SCR_W, SCR_H);
        sceGuClearColor(0);
        sceGuClear(GU_COLOR_BUFFER_BIT);
        scissor_apply();
        bars_drawn[screen_draw_off != 0] = 1;
    }
    sceGuClearColor(pack_color(L, 1));
    sceGuClearStencil(0);
    sceGuClear(GU_COLOR_BUFFER_BIT | GU_STENCIL_BUFFER_BIT);
    return 0;
}
/* display_sleep(on): off, as LÖVE starts, keeps the screen lit when no button is pressed */
static int display_sleep;
static int l_display_sleep(lua_State *L) { display_sleep = lua_toboolean(L, 1); return 0; }
void eng_flip(void) {
    wait_flip();   /* a frame that drew nothing: at most one flip in flight */
    trace("swap");
    sceGuSwapBuffers();
    flip_vcount = sceDisplayGetVcount(); flip_pending = 1;   /* read after the flip: a vblank in between only costs a wait */
    screen_draw_off = screen_draw_off ? 0 : 0x88000;
}
/* For osk.c, between end_frame and begin_frame */
void eng_screen_begin(void) { wait_flip(); sceGuStart(GU_DIRECT, gu_list); }
void eng_screen_end(void) { sceGuFinish(); sceGuSync(0, 0); bars_drawn[0] = bars_drawn[1] = 0; }
unsigned eng_screen_offset(void) { return screen_draw_off; }
static int l_end(lua_State *L) {
    trace("finish");
    flush_batch();
    if (cur_target) { target_leave(); target_apply(); }
    sceGuFinish(); trace("sync");
    WAITING(PROFILE_GPU, sceGuSync(0, 0));
    gpu_reads = 0;
    free_now();
    trace("vblank");
    eng_flip();
    frame_no++;
    if (!display_sleep && frame_no % 60 == 0) scePowerTick(PSP_POWER_TICK_DISPLAY);
    host_frame_end();
    return 0;
}
/* native.window([w, h]): the size of the game's window, drawn as large as it fits on the screen, in the middle of it: with a pixel to a unit
   or a whole number of them when it is smaller. Without a size it is the screen. */
static int l_window(lua_State *L) {
    int w = (int)luaL_optnumber(L, 1, SCR_W), h = (int)luaL_optnumber(L, 2, SCR_H);
    if (w < 1 || h < 1) return luaL_error(L, "window: a size of at least 1 x 1 expected");
    flush_batch();
    float across = (float)SCR_W / w, down = (float)SCR_H / h, scale = across < down ? across : down;
    win.scale = scale > 1 ? whole(scale) : scale;
    win.w = w; win.h = h;
    win.pw = (int)(w * win.scale + 0.5f); win.ph = (int)(h * win.scale + 0.5f);
    win.left = (SCR_W - win.pw) / 2; win.top = (SCR_H - win.ph) / 2;
    win.on = win.pw != SCR_W || win.ph != SCR_H;
    bars_drawn[0] = bars_drawn[1] = 0;
    base_apply();
    scissor_apply();
    lua_pushnumber(L, win.scale);
    return 1;
}
/* native.screen_rgba() -> the window's w*h*4 bytes (R, G, B, 255), w, h: the frame end_frame finished last, read from the uncached
   VRAM mirror. The swap has made that buffer the displayed one, so the display driver names it. */
static int l_screen_rgba(lua_State *L) {
    void *top = NULL; int bw = 0, fmt = 0;
    if (sceDisplayGetFrameBuf(&top, &bw, &fmt, PSP_DISPLAY_SETBUF_NEXTFRAME) != 0 || !top || bw < SCR_W) { lua_pushnil(L); return 1; }
    const volatile uint32_t *src = (const volatile uint32_t *)(((uintptr_t)top & 0x1FFFFFFFu) | 0x40000000u);
    uint32_t *px = big_alloc(L, (size_t)win.w * win.h * 4);
    if (!px) { lua_pushnil(L); return 1; }
    for (int y = 0; y < win.h; y++) {
        const volatile uint32_t *row = src + (win.top + (int)((y + 0.5f) * win.scale)) * bw + win.left;
        for (int x = 0; x < win.w; x++) px[y * win.w + x] = row[(int)((x + 0.5f) * win.scale)] | 0xFF000000u;
    }
    lua_pushlstring(L, (const char *)px, (size_t)win.w * win.h * 4);
    free(px);
    lua_pushinteger(L, win.w); lua_pushinteger(L, win.h);
    return 3;
}
/* -------------------------------------------------------------------- fonts */
#define GLYPH_HASH 8192   /* of a font file; an image font has as many places as it needs */
#define GLYPH_MAX 40   /* largest size glyphs are rasterized at; larger text is stretched from it */
/* One entry per character and raster size. The advance is in pixels of the font's own size, the bitmap in raster pixels; size 0
   has no bitmap. In an image font every glyph has size 0, u, v, w, h is its place in the image and xoff, yoff its place from the
   pen and the top of the line; page is then the tile that
   holds all of it, GLYPH_SPLIT when it lies on several, or -1 when nothing of it is visible. The tiles of its fallbacks' images count
   on from its own, and GLYPH_SPLIT - n is a glyph on several tiles of fallback n, from 1. */
#define GLYPH_SPLIT 0x7FFF
typedef struct Glyph { unsigned key; float adv; short xoff, yoff, w, h, u, v, page; } Glyph;
typedef struct { Tile tile; int cx, cy, rowh; } Page;
#define KERN_HASH 1024   /* kern_adv takes 10 bits of its hash */
typedef struct { int a, b; float k; } Kern;   /* b 0: free */
#define FALLBACKS 8
typedef struct Font {
    unsigned char *data; stbtt_fontinfo info;
    float size, lscale, ascent, descent, lineh, line1;   /* lineh: the step to the next line, line1 without setLineHeight */
    int pixelated;                                        /* not smoothed: text drawn larger shows the pixels of its own size */
    const Tex *image;                                     /* an image font; its environment keeps the texture alive */
    int hash, shift;                                      /* places in glyphs, and 32 minus the bits of that */
    Page *pages; int npages; Glyph *glyphs; Kern *kern;   /* kern NULL: the font has no kerning, or no memory */
    Kern *pairs; int npairs;                              /* of an image font: its kerning, sorted by a, then b */
    Glyph *own; int ownhash;                              /* of an image font with fallbacks: glyphs without theirs, else NULL */
    struct Font *fallbacks[FALLBACKS]; int nfallbacks;    /* where characters it lacks come from; its environment keeps them alive */
    unsigned version;                                     /* counts the calls of font_fallbacks */
} Font;

static int font_gc(lua_State *L) {
    Font *f = luaL_checkudata(L, 1, "balatro.font");
    text_forget(f);
    if (f->glyphs) stats.fonts--;
    for (int i = 0; i < f->npages; i++) free(f->pages[i].tile.px);
    free(f->pages); free(f->glyphs); free(f->own); f->own = NULL; free(f->kern); free(f->pairs); free(f->data); f->pairs = NULL; f->nfallbacks = 0; f->pages = NULL; f->glyphs = NULL; f->kern = NULL; f->data = NULL;
    return 0;
}
/* native.font_load(path, size) or (nil, size, bytes) -> font, ascent, descent, height, or nil and a message. size is that of the em. As in LÖVE, the
   metrics, the widths and the kerning are whole pixels, and kerning comes from the "kern" table alone. */
static int l_font_load(lua_State *L) { trace("fontload");
    size_t len;
    float size = luaL_checknumber(L, 2);
    Font *f = lua_newuserdata(L, sizeof(Font)); memset(f, 0, sizeof *f);
    luaL_getmetatable(L, "balatro.font"); lua_setmetatable(L, -2);
    f->data = file_bytes(L, luaL_optstring(L, 1, NULL), 3, &len);
    if (!f->data) return 2;
    int start = len > 12 ? stbtt_GetFontOffsetForIndex(f->data, 0) : -1;
    if (start < 0 || !stbtt_InitFont(&f->info, f->data, start)) { lua_pushnil(L); lua_pushstring(L, "bad font"); return 2; }
    f->info.gpos = 0;
    f->lscale = stbtt_ScaleForMappingEmToPixels(&f->info, size);
    f->size = size;
    int a, d, g; stbtt_GetFontVMetrics(&f->info, &a, &d, &g);
    f->ascent = ceilf(a * f->lscale); f->descent = floorf(d * f->lscale); f->lineh = f->line1 = floorf((a - d + g) * f->lscale + 0.5f);
    f->hash = GLYPH_HASH; f->shift = 19;
    f->glyphs = calloc(GLYPH_HASH, sizeof(Glyph));
    if (!f->glyphs) { lua_pushnil(L); lua_pushstring(L, "out of memory"); return 2; }
    if (f->info.kern) f->kern = calloc(KERN_HASH, sizeof(Kern));
    stats.fonts++;
    lua_pushnumber(L, f->ascent); lua_pushnumber(L, f->descent); lua_pushnumber(L, f->lineh);
    return 4;
}
/* Glyph pages hold one byte per pixel, the coverage; the palette turns it into white with that alpha. */
static uint32_t __attribute__((aligned(64))) glyph_clut[256];
static Page *font_new_page(Font *f) {
    if (!glyph_clut[255]) {
        for (unsigned i = 0; i < 256; i++) glyph_clut[i] = (i << 24) | 0x00FFFFFF;
        sceKernelDcacheWritebackRange(glyph_clut, sizeof glyph_clut);
    }
    uint32_t *px = memalign(64, TILE_MAX * TILE_MAX);
    Page *pages = px ? realloc(f->pages, (f->npages + 1) * sizeof(Page)) : NULL;
    if (!pages) { free(px); return NULL; }
    f->pages = pages;
    Page *p = &f->pages[f->npages++]; memset(p, 0, sizeof *p);
    p->tile.fmt = 1; p->tile.clut = glyph_clut;
    p->tile.swz = 1;
    p->tile.pw = p->tile.ph = TILE_MAX; p->tile.w = p->tile.h = TILE_MAX;
    p->tile.px = px;
    memset(px, 0, TILE_MAX * TILE_MAX);
    sceKernelDcacheWritebackRange(px, TILE_MAX * TILE_MAX);
    p->cx = p->cy = 1; p->rowh = 0;
    return p;
}
/* The raster size for text drawn px pixels high: every size up to 20, then coarser steps so few sizes fill the pages. */
static int glyph_size(float px) {
    int q = (int)(px + 0.5f);
    if (q > 28) q = (q + 2) & ~3; else if (q > 20) q = (q + 1) & ~1;
    return q < 4 ? 4 : q > GLYPH_MAX ? GLYPH_MAX : q;
}
#define GLYPH_KEY(cp, q) (((unsigned)(cp) << 6 | (unsigned)(q)) + 1)
#define GLYPH_SLOT(f, key) (((key) * 2654435761u) >> (f)->shift)
#define SHIFT_FOR(size) (__builtin_clz(size) + 1)   /* the shift of a table with size places, a power of two */
static Glyph *font_glyph_find(Font *f, int cp, int q);
/* a tab the font has no glyph for is four blanks wide */
static Glyph *font_tab(Font *f, Glyph *g, unsigned key) {
    const Glyph *blank = font_glyph_find(f, ' ', 0);
    float adv = blank ? blank->adv * 4 : 0;
    while (g->key) g = g + 1 < f->glyphs + f->hash ? g + 1 : f->glyphs;   /* the blank may have taken the place */
    g->key = key; g->page = -1; g->adv = adv;
    return g;
}
/* the font a character is drawn from: f itself, or the first fallback that has it when f does not */
static const Font *font_with(const Font *f, int cp) {
    if (f->nfallbacks && !stbtt_FindGlyphIndex(&f->info, cp))
        for (int i = 0; i < f->nfallbacks; i++) if (stbtt_FindGlyphIndex(&f->fallbacks[i]->info, cp)) return f->fallbacks[i];
    return f;
}
static Glyph *font_glyph_find(Font *f, int cp, int q) {
    if (cp == '\r') return NULL;
    unsigned key = GLYPH_KEY(cp, q), h = GLYPH_SLOT(f, key);
    for (int probe = 0; probe < f->hash; probe++, h = (h + 1) & (f->hash - 1)) {
        Glyph *g = &f->glyphs[h];
        if (g->key == key) return g;
        if (!g->key) {
            if (cp == '\t' && (f->image || !stbtt_FindGlyphIndex(&f->info, cp))) return font_tab(f, g, key);
            if (f->image) return NULL;
            g->key = key; g->page = -1;
            const Font *from = font_with(f, cp);
            int adv, lsb; stbtt_GetCodepointHMetrics(&from->info, cp, &adv, &lsb);
            g->adv = floorf(adv * from->lscale + 0.5f);
            if (!q) return g;
            float rs = stbtt_ScaleForMappingEmToPixels(&from->info, from == f ? q : q * from->size / f->size);
            int x0, y0, x1, y1; stbtt_GetCodepointBitmapBox(&from->info, cp, rs, rs, &x0, &y0, &x1, &y1);
            int bw = x1 - x0, bh = y1 - y0;
            if (bw > 0 && bh > 0 && bw + 2 <= TILE_MAX && bh + 2 <= TILE_MAX) {
                Page *p = f->npages ? &f->pages[f->npages - 1] : font_new_page(f);
                if (!p) return g;   /* out of memory: the glyph keeps its width and draws nothing */
                if (p->cx + bw + 1 > TILE_MAX) { p->cx = 1; p->cy += p->rowh + 1; p->rowh = 0; }
                if (p->cy + bh + 1 > TILE_MAX) { p = font_new_page(f); if (!p) return g; }
                unsigned char *bm = malloc(bw * bh);
                if (!bm) return g;
                stbtt_MakeCodepointBitmap(&from->info, bm, bw, bh, bw, rs, rs, cp);
                for (int y = 0; y < bh; y++) {
                    unsigned char *row = (unsigned char *)p->tile.px + SWZ_ROW(TILE_MAX, p->cy + y);
                    for (int x = 0; x < bw; x++) row[SWZ_X(p->cx + x)] = bm[y * bw + x];
                }
                free(bm);
                int b0 = p->cy >> 3, b1 = (p->cy + bh - 1) >> 3;   /* the 8-row blocks the glyph touches */
                sceKernelDcacheWritebackRange((unsigned char *)p->tile.px + b0 * TILE_MAX * 8, (b1 - b0 + 1) * TILE_MAX * 8);
                if (bound_px == p->tile.px) bound_px = NULL;       /* bind again: the GE caches texture blocks */
                g->page = f->npages - 1;
                g->u = p->cx; g->v = p->cy; g->xoff = x0; g->yoff = y0; g->w = bw; g->h = bh;
                p->cx += bw + 1; if (bh > p->rowh) p->rowh = bh;
            }
            return g;
        }
    }
    return NULL;
}
static inline Glyph *font_glyph(Font *f, int cp, int q) {
    unsigned key = GLYPH_KEY(cp, q);
    Glyph *g = &f->glyphs[GLYPH_SLOT(f, key)];
    return g->key == key ? g : font_glyph_find(f, cp, q);
}
static inline int utf8_next(const unsigned char **s) {
    const unsigned char *p = *s; int c = *p++;
    if (c < 0x80) { *s = p; return c; }
    int n = (c >= 0xF0) ? 3 : (c >= 0xE0) ? 2 : 1; int cp = c & (0x3F >> n);
    while (n-- && (*p & 0xC0) == 0x80) cp = (cp << 6) | (*p++ & 0x3F);
    *s = p; return cp;
}
/* a glyph of an image font itself, not of its fallbacks */
static const Glyph *own_glyph(const Font *f, int cp) {
    const Glyph *in = f->own ? f->own : f->glyphs;
    int size = f->own ? f->ownhash : f->hash;
    unsigned key = GLYPH_KEY(cp, 0), h = key * 2654435761u >> SHIFT_FOR(size);
    while (in[h].key && in[h].key != key) h = (h + 1) & (size - 1);
    return in[h].key && cp != '\t' ? &in[h] : NULL;
}
/* Looking a pair up in the font walks its tables, so each pair is kept, in one of two places. */
static float kern_find(Font *f, Kern *k, Kern *other, int a, int b) {
    if (other->a == a && other->b == b) return other->k;
    if (k->b && !other->b) k = other;
    k->a = a; k->b = b;
    if (!f->image) {   /* less of it in small sizes, as FreeType has it */
        k->k = floorf(stbtt_GetCodepointKernAdvance(&f->info, a, b) * f->lscale * (f->size < 25 ? f->size / 25 : 1) + 0.5f);
        return k->k;
    }
    k->k = 0;
    for (int n = -1; n < f->nfallbacks; n++) {   /* the first font that has both characters tells */
        const Font *from = n < 0 ? f : f->fallbacks[n];
        if (!own_glyph(from, a) || !own_glyph(from, b)) continue;
        for (int low = 0, high = from->npairs; low < high; ) {
            int i = (low + high) / 2;
            const Kern *p = &from->pairs[i];
            if (p->a == a && p->b == b) { k->k = p->k; break; }
            if (p->a < a || (p->a == a && p->b < b)) low = i + 1; else high = i;
        }
        break;
    }
    return k->k;
}
static inline float kern_adv(Font *f, int a, int b) {
    if (!f->kern || !a) return 0;
    unsigned h = (((unsigned)a << 11 ^ (unsigned)b) * 2654435761u) >> 22;
    Kern *k = &f->kern[h];
    return k->a == a && k->b == b ? k->k : kern_find(f, k, &f->kern[h ^ 1], a, b);
}
/* adds a character to a line w pixels wide that ends in *prev */
static float pen_add(Font *f, float w, int *prev, int cp) {
    Glyph *g = font_glyph(f, cp, 0);
    if (!g) return w;
    w += g->adv + kern_adv(f, *prev, cp); *prev = cp;
    return w;
}

float eng_font_width(Font *f, const unsigned char *s) {
    float w = 0, best = 0; int prev = 0;
    while (*s) {
        int cp = utf8_next(&s);
        if (cp == '\n') { if (w > best) best = w; w = 0; prev = 0; continue; }
        w = pen_add(f, w, &prev, cp);
    }
    return w > best ? w : best;
}
static int l_font_width(lua_State *L) { trace("fwidth");
    lua_pushnumber(L, eng_font_width(luaL_checkudata(L, 1, "balatro.font"), (const unsigned char *)luaL_checkstring(L, 2)));
    return 1;
}
static int l_font_has(lua_State *L) {
    Font *f = luaL_checkudata(L, 1, "balatro.font");
    const unsigned char *s = (const unsigned char *)luaL_checkstring(L, 2);
    while (*s) {
        int cp = utf8_next(&s);
        if (f->image ? cp != '\n' && !font_glyph(f, cp, 0) : !stbtt_FindGlyphIndex(&font_with(f, cp)->info, cp)) { lua_pushboolean(L, 0); return 1; }
    }
    lua_pushboolean(L, 1); return 1;
}
/* native.font_image(tex, glyphs, extra) -> a font. The top
   row of the image separates the glyphs: its first pixel is the colour of the gaps. `extra` pixels follow each glyph. */
static Font *image_font(lua_State *L, Tex *t, int glyphs) {   /* with the texture at stack index 1; the font goes on the stack */
    int bits = 4;
    while ((1 << bits) < glyphs * 2) bits++;
    Font *f = lua_newuserdata(L, sizeof(Font)); memset(f, 0, sizeof *f);
    luaL_getmetatable(L, "balatro.font"); lua_setmetatable(L, -2);
    f->hash = 1 << bits; f->shift = 32 - bits;
    f->glyphs = calloc(f->hash, sizeof(Glyph));
    if (!f->glyphs) luaL_error(L, "not enough memory for an image font");
    stats.fonts++;
    f->image = t;
    lua_createtable(L, 0, 1); lua_pushvalue(L, 1); lua_setfield(L, -2, "image"); lua_setfenv(L, -2);
    return f;
}
static Glyph *image_glyph(Font *f, int cp) {
    unsigned key = GLYPH_KEY(cp, 0), h = GLYPH_SLOT(f, key);
    while (f->glyphs[h].key && f->glyphs[h].key != key) h = (h + 1) & (f->hash - 1);
    f->glyphs[h].key = key;
    return &f->glyphs[h];
}
/* the tile that holds all of a part of the image, or GLYPH_SPLIT */
static int image_page(const Tex *t, int x, int y, int w, int h) {
    int column = x / TILE_MAX, row = y / TILE_MAX;
    return (x + w - 1) / TILE_MAX == column && (y + h - 1) / TILE_MAX == row ? row * t->ntx + column : GLYPH_SPLIT;
}
static int by_pair(const void *a, const void *b) {
    const Kern *p = a, *q = b;
    return p->a != q->a ? (p->a > q->a) - (p->a < q->a) : (p->b > q->b) - (p->b < q->b);
}
static float number_in(lua_State *L, int table, int i) { lua_rawgeti(L, table, i); float v = (float)lua_tonumber(L, -1); lua_pop(L, 1); return v; }
/* native.font_bitmap(tex, ascent, line height, glyphs, kernings) -> a font. glyphs has 8 numbers for each: the character, x, y, w, h in the
   image, its place from the pen and from the top of the line, and the advance; kernings has 3: a character, the next one, the space between. */
static int l_font_bitmap(lua_State *L) {
    Tex *t = luaL_checkudata(L, 1, "balatro.tex");
    luaL_checktype(L, 4, LUA_TTABLE); luaL_checktype(L, 5, LUA_TTABLE);
    int n = lua_objlen(L, 4) / 8, pairs = lua_objlen(L, 5) / 3;
    Font *f = image_font(L, t, n);
    f->ascent = luaL_checknumber(L, 2); f->size = f->lineh = f->line1 = luaL_checknumber(L, 3);
    for (int i = 0; i < n; i++) {
        float v[8];
        for (int k = 0; k < 8; k++) v[k] = number_in(L, 4, i * 8 + k + 1);
        Glyph *g = image_glyph(f, (int)v[0]);
        g->u = v[1]; g->v = v[2]; g->w = v[3]; g->h = v[4]; g->xoff = v[5]; g->yoff = v[6]; g->adv = v[7];
        g->page = g->w > 0 && g->h > 0 ? image_page(t, g->u, g->v, g->w, g->h) : -1;
    }
    if (pairs) {
        f->pairs = malloc(pairs * sizeof(Kern)); f->kern = calloc(KERN_HASH, sizeof(Kern));
        if (!f->pairs || !f->kern) return luaL_error(L, "not enough memory for the kerning of a font");
        for (int i = 0; i < pairs; i++) {
            f->pairs[i].a = number_in(L, 5, i * 3 + 1); f->pairs[i].b = number_in(L, 5, i * 3 + 2); f->pairs[i].k = number_in(L, 5, i * 3 + 3);
        }
        qsort(f->pairs, f->npairs = pairs, sizeof(Kern), by_pair);
    }
    return 1;
}
/* the glyphs of an image font and those only its fallbacks have, in one table */
static int join_fallbacks(Font *f) {
    int n = 0, first = f->image->ntx * f->image->nty;
    if (f->own) { free(f->glyphs); f->glyphs = f->own; f->hash = f->ownhash; f->own = NULL; }
    for (int i = 0; i < f->nfallbacks; i++) n += f->fallbacks[i]->own ? f->fallbacks[i]->ownhash : f->fallbacks[i]->hash;
    if (n) {
        int bits = 4;
        while ((1 << bits) < f->hash + n) bits++;   /* the tables are half full at most, so this one is */
        Glyph *all = calloc((size_t)1 << bits, sizeof(Glyph));
        if (!all) return 0;
        f->own = f->glyphs; f->ownhash = f->hash; f->glyphs = all; f->hash = 1 << bits;
    }
    f->shift = SHIFT_FOR(f->hash);
    for (int i = -1; f->own && i < f->nfallbacks; i++) {
        const Font *from = i < 0 ? f : f->fallbacks[i];
        const Glyph *in = from->own ? from->own : from->glyphs;
        for (int k = 0, size = from->own ? from->ownhash : from->hash; k < size; k++) {
            if (!in[k].key || in[k].key == GLYPH_KEY('\t', 0)) continue;
            unsigned h = GLYPH_SLOT(f, in[k].key);
            while (f->glyphs[h].key && f->glyphs[h].key != in[k].key) h = (h + 1) & (f->hash - 1);
            if (f->glyphs[h].key) continue;
            f->glyphs[h] = in[k];
            if (i >= 0 && in[k].page >= 0) f->glyphs[h].page = in[k].page == GLYPH_SPLIT ? GLYPH_SPLIT - i - 1 : in[k].page + first;
        }
        if (i >= 0) first += from->image->ntx * from->image->nty;
    }
    if (f->nfallbacks && !f->kern) f->kern = calloc(KERN_HASH, sizeof(Kern));
    return 1;
}
/* the image a glyph lies on, and its tile there, or NULL when it lies on several */
static const Tex *glyph_image(const Font *f, int page, const Tile **tile) {
    const Tex *t = f->image;
    *tile = NULL;
    if (page >= GLYPH_SPLIT - FALLBACKS) return page == GLYPH_SPLIT ? t : f->fallbacks[GLYPH_SPLIT - page - 1]->image;
    for (int i = 0; i < f->nfallbacks && page >= t->ntx * t->nty; i++) { page -= t->ntx * t->nty; t = f->fallbacks[i]->image; }
    if (t->tiles) *tile = &t->tiles[page];
    return t;
}
/* native.font_fallbacks(font, { font, ... }): fonts of the same kind, from files or from images */
static int l_font_fallbacks(lua_State *L) {
    Font *f = luaL_checkudata(L, 1, "balatro.font");
    luaL_checktype(L, 2, LUA_TTABLE);
    int n = lua_objlen(L, 2);
    if (n > FALLBACKS) n = FALLBACKS;
    lua_createtable(L, n + 1, 0);
    f->nfallbacks = 0;
    for (int i = 0; i < n; i++) {
        lua_rawgeti(L, 2, i + 1);
        const Font *other = luaL_checkudata(L, -1, "balatro.font");
        if (!other->image != !f->image) return luaL_argerror(L, 2, "fonts of the same kind expected");
        lua_pop(L, 1);
    }
    if (f->image) { lua_getfenv(L, 1); lua_getfield(L, -1, "image"); lua_setfield(L, -3, "image"); lua_pop(L, 1); }
    for (int i = 0; i < n; i++) {
        lua_rawgeti(L, 2, i + 1);
        f->fallbacks[i] = lua_touserdata(L, -1);
        lua_rawseti(L, -2, i + 1);
    }
    lua_setfenv(L, 1);
    f->nfallbacks = n; f->version++;
    text_forget(f);
    if (!f->image) memset(f->glyphs, 0, f->hash * sizeof(Glyph));
    else {
        if (f->kern) memset(f->kern, 0, KERN_HASH * sizeof(Kern));
        if (!join_fallbacks(f)) { f->nfallbacks = 0; return luaL_error(L, "not enough memory for the fallbacks of a font"); }
    }
    return 0;
}
/* native.font_info(font) -> the widest advance and the number of glyphs; an image font tells no advance */
static int l_font_info(lua_State *L) {
    const Font *f = luaL_checkudata(L, 1, "balatro.font");
    int advance = 0, n = 0;
    if (f->image) { const Glyph *in = f->own ? f->own : f->glyphs; for (int i = 0, size = f->own ? f->ownhash : f->hash; i < size; i++) n += in[i].key && in[i].key != GLYPH_KEY('\t', 0); }
    else {
        const unsigned char *widest = f->data + f->info.hhea + 10;   /* advanceWidthMax */
        advance = (int)((widest[0] << 8 | widest[1]) * f->lscale + 0.5f); n = f->info.numGlyphs;
    }
    lua_pushinteger(L, advance); lua_pushinteger(L, n);
    return 2;
}
/* native.font_glyph(font, character) -> width, height, advance, the bearings, then the picture, a white and an alpha byte for each pixel, or in
   an image font nil and its place in the image */
static int l_font_glyph(lua_State *L) {
    Font *f = luaL_checkudata(L, 1, "balatro.font");
    int cp = luaL_checkinteger(L, 2);
    if (f->image) {
        const Glyph none = { 0 }, *g = own_glyph(f, cp);
        if (!g) g = &none;
        lua_pushinteger(L, g->w); lua_pushinteger(L, g->h); lua_pushinteger(L, (int)g->adv); lua_pushinteger(L, g->xoff); lua_pushinteger(L, -g->yoff);
        lua_pushnil(L); lua_pushinteger(L, g->u); lua_pushinteger(L, g->v);
        return 8;
    }
    int adv, lsb, x0, y0, x1, y1;
    stbtt_GetCodepointHMetrics(&f->info, cp, &adv, &lsb);
    stbtt_GetCodepointBitmapBox(&f->info, cp, f->lscale, f->lscale, &x0, &y0, &x1, &y1);
    int w = x1 - x0, h = y1 - y0;
    lua_pushinteger(L, w); lua_pushinteger(L, h); lua_pushinteger(L, (int)(adv * f->lscale + 0.5f)); lua_pushinteger(L, x0); lua_pushinteger(L, -y0);
    unsigned char *px = calloc((size_t)w * h + 1, 2);
    if (!px) return luaL_error(L, "not enough memory for a glyph");
    stbtt_MakeCodepointBitmap(&f->info, px + (size_t)w * h, w, h, w, f->lscale, f->lscale, cp);
    for (int i = 0; i < w * h; i++) { unsigned char a = px[w * h + i]; px[i * 2] = 255; px[i * 2 + 1] = a; }   /* the coverage is the second half */
    lua_pushlstring(L, (char *)px, (size_t)w * h * 2);
    free(px);
    return 6;
}
static int l_font_image(lua_State *L) {
    Tex *t = luaL_checkudata(L, 1, "balatro.tex");
    const char *glyphs = luaL_checkstring(L, 2);
    float extra = luaL_checknumber(L, 3);
    if (!tex_readable(t, 0, 0)) return luaL_argerror(L, 1, "an image with pixels expected");
    int wanted = 0;
    for (const unsigned char *s = (const unsigned char *)glyphs; *s; wanted++) utf8_next(&s);
    Font *f = image_font(L, t, wanted);
    f->size = f->ascent = f->lineh = f->line1 = t->h;
    const unsigned char *s = (const unsigned char *)glyphs;
    unsigned gap = eng_tex_at(t, 0, 0);
    for (int x = 0; x < t->w; ) {
        if (eng_tex_at(t, x, 0) == gap) { x++; continue; }
        int start = x, seen = 0;
        for (; x < t->w && eng_tex_at(t, x, 0) != gap; x++)
            for (int y = 0; y < t->h && !seen; y++) seen = eng_tex_at(t, x, y) >> 24 != 0;
        if (!*s) break;
        Glyph *g = image_glyph(f, utf8_next(&s));
        g->adv = x - start + extra; g->u = start; g->v = 0; g->w = x - start; g->h = t->h;
        g->page = !seen ? -1 : image_page(t, start, 0, x - start, t->h);
    }
    return 1;
}
/* native.font_line_height(font, factor): the step from line to line, for text that breaks at "\n" */
static int l_font_line_height(lua_State *L) {
    Font *f = luaL_checkudata(L, 1, "balatro.font");
    f->lineh = f->line1 * (float)luaL_checknumber(L, 2);
    text_forget(f);
    return 0;
}
/* native.font_filter(font, smooth) */
static int l_font_filter(lua_State *L) {
    Font *f = luaL_checkudata(L, 1, "balatro.font");
    f->pixelated = !lua_toboolean(L, 2);
    text_forget(f);
    return 0;
}
/* How glyphs go to the screen under a matrix. They are rasterized at the size they are drawn at. Upright text then maps one texel
   to one pixel, on whole pixels; turned, stretched or very large text is filtered. */
typedef struct { float m[6]; unsigned color; int size, crisp, sampler, tw, th, left, top; float k; } Pen;   /* left, top: m[4], m[5] in whole pixels */
static void pen_set(Pen *p, const Font *f, const float *m, unsigned color) {
    p->tw = cur_target ? cur_target->w : SCR_W; p->th = cur_target ? cur_target->h : SCR_H;
    if (f->image) {
        memcpy(p->m, m, sizeof p->m); p->color = color; p->size = 0; p->k = 1;
        p->crisp = m[0] == 1 && m[1] == 0 && m[2] == 0 && m[3] == 1;
        return;
    }
    float sx = sqrtf(m[0] * m[0] + m[1] * m[1]), sy = sqrtf(m[2] * m[2] + m[3] * m[3]), px = f->size * sy;
    if (f->pixelated && sy > 1.06f) px = f->size;
    int q = glyph_size(px);
    p->sampler = f->pixelated && fabsf(f->size - q) <= 0.5f ? 0 : SMOOTH;   /* a glyph that is not of the font's size is always smoothed */
    memcpy(p->m, m, sizeof p->m); p->color = color; p->size = q; p->k = f->size / q;
    p->crisp = m[0] > 0 && m[3] > 0 && fabsf(m[1]) < 0.02f * sx && fabsf(m[2]) < 0.02f * sy
        && fabsf(sx - sy) < 0.06f * sy && fabsf(f->size * sy - q) <= 0.06f * px + 0.5f;
    if (p->crisp) {   /* the origin of a text goes to a whole pixel, so its glyphs keep their distances wherever it is */
        if (fabsf(m[4]) < 8192 && fabsf(m[5]) < 8192) { p->left = whole(m[4] + 0.5f); p->top = whole(m[5] + 0.5f); }
        else p->left = p->top = 32000;
    }
}
/* where an upright glyph goes, or 0: it is off the target or has no picture */
static inline int crisp_at(const Pen *p, const Glyph *g, float pen, float base, int *left, int *top) {
    float fx = p->m[0] * pen + p->m[2] * base + 0.5f, fy = p->m[1] * pen + p->m[3] * base + 0.5f;
    if (g->page < 0 || !(fx > -16384 && fx < 16384 && fy > -16384 && fy < 16384)) return 0;
    int x = whole(fx) + p->left + g->xoff, y = whole(fy) + p->top + g->yoff;
    *left = x; *top = y;
    return x < p->tw && y < p->th && x + g->w > 0 && y + g->h > 0;
}
#define PAIR(low, high) (((uint32_t)(low) & 0xFFFF) | (uint32_t)(high) << 16)
static inline void corners(VertG *v, uint32_t uv, uint32_t size, uint32_t color, int x, int y, int w, int h) {
    v[0].uv = uv; v[0].color = color; v[0].xy = PAIR(x, y); v[0].z = (unsigned)eng_z;
    v[1].uv = uv + size; v[1].color = color; v[1].xy = PAIR(x + w, y + h); v[1].z = (unsigned)eng_z;
}
static inline void crisp_put(VertG *v, const Glyph *g, unsigned color, int x, int y, int u0, int v0) {
    corners(v, PAIR(g->u - u0, g->v - v0), PAIR(g->w, g->h), color, x, y, g->w, g->h);
}
/* Glyphs in the vertices the batch has room for; at the end nbg takes them in. */
typedef struct { VertG *v, *end; int page; } Row;
static inline void row_put(Row *r, const Pen *p, const Font *f, const Glyph *g, float pen, float base) {
    int x, y;
    if (!crisp_at(p, g, pen, base, &x, &y)) return;
    if (g->page != r->page || r->v == r->end) {
        if (r->v) nbg = r->v - bg;
        r->v = glyph_reserve(&f->pages[g->page].tile);
        r->end = bg + (bg_cap & ~1); r->page = g->page;
    }
    crisp_put(r->v, g, p->color, x, y, 0, 0);
    r->v += 2;
}
static inline void row_end(const Row *r) { if (r->v) nbg = r->v - bg; }
static void put_filtered(const Pen *p, const Font *f, const Glyph *g, float pen, float base) {
    if (g->page < 0) return;
    float x = pen + g->xoff * p->k, y = base + g->yoff * p->k;
    emit_quad(&f->pages[g->page].tile, p->sampler, g->u, g->v, g->u + g->w, g->v + g->h, x, y, x + g->w * p->k, y + g->h * p->k, p->m, p->color);
}
/* A glyph of an image font. At its own size and on whole pixels it is a sprite like those above, otherwise a part of the image. */
static void put_image(const Pen *p, const Font *f, const Glyph *g, float pen, float base) {
    if (g->page < 0) return;
    const Tile *k;
    const Tex *t = glyph_image(f, g->page, &k);
    if (!t->tiles) return;
    float top = base - f->ascent + g->yoff;
    pen += g->xoff;
    float fx = p->m[4] + pen, fy = p->m[5] + top;
    if (p->crisp && k && fx > -8192 && fx < 8192 && fy > -8192 && fy < 8192) {
        int x = (int)fx, y = (int)fy;
        if (x >= p->tw || y >= p->th || x + g->w < 0 || y + g->h < 0) return;
        if (x == fx && y == fy) {
            VertG *v = glyph_reserve(k);
            crisp_put(v, g, p->color, x, y, k->x0, k->y0);
            nbg += 2;
            return;
        }
    }
    float rect[4] = { g->u, g->v, g->w, g->h }, m[6];
    memcpy(m, p->m, sizeof m);
    m[4] += m[0] * pen + m[2] * top; m[5] += m[1] * pen + m[3] * top;
    eng_draw_region(t, rect, m, p->color);
}
/* one or more lines of text with their top left at (left, down) under m */
void eng_draw_text(Font *f, const unsigned char *s, const float *m, float left, float down, unsigned col) {
    if (suppress_draw) return;
    float pen = 0, base = f->ascent + down; int prev = 0, line = 0;
    Pen p; pen_set(&p, f, m, col);
    if (f->image) {
        while (*s) {
            int cp = utf8_next(&s);
            if (cp == '\n') { pen = 0; base = f->ascent + down + ++line * f->lineh; prev = 0; continue; }
            Glyph *g = font_glyph(f, cp, 0); if (!g) continue;
            pen += kern_adv(f, prev, cp); prev = cp;
            put_image(&p, f, g, pen + left, base);
            pen += g->adv;
        }
        return;
    }
    if (p.crisp) {
        const Pen c = p; Row r = { NULL, NULL, -1 };
        while (*s) {
            int cp = utf8_next(&s);
            if (cp == '\n') { pen = 0; base = f->ascent + down + ++line * f->lineh; prev = 0; continue; }
            Glyph *g = font_glyph(f, cp, c.size); if (!g) continue;
            pen += kern_adv(f, prev, cp); prev = cp;
            row_put(&r, &c, f, g, pen + left, base);
            pen += g->adv;
        }
        row_end(&r);
        return;
    }
    while (*s) {
        int cp = utf8_next(&s);
        if (cp == '\n') { pen = 0; base = f->ascent + down + ++line * f->lineh; prev = 0; continue; }
        Glyph *g = font_glyph(f, cp, p.size); if (!g) continue;
        pen += kern_adv(f, prev, cp); prev = cp;
        put_filtered(&p, f, g, pen + left, base);
        pen += g->adv;
    }
}
/* ---- for text.c */
Font *eng_font(lua_State *L, int arg) { return luaL_checkudata(L, arg, "balatro.font"); }
void eng_font_lines(const Font *f, float *ascent, float *height) { *ascent = f->ascent; *height = f->lineh; }
unsigned eng_font_version(const Font *f) { return f->version; }
int eng_utf8(const unsigned char **s) { return utf8_next(s); }
int eng_draws_blanks(const Font *f) { return f->image != NULL; }
float eng_pen(Font *f, float *pen, int *prev, int cp) {
    Glyph *g = font_glyph(f, cp, 0);
    if (!g) return *pen;
    float x = *pen + kern_adv(f, *prev, cp);
    *prev = cp; *pen = x + g->adv;
    return x;
}
void eng_draw_glyphs(Font *f, GlyphAt *a, int n, int *size, const float *m, unsigned color) {
    if (suppress_draw) return;
    Pen p; pen_set(&p, f, m, color);
    if (*size != p.size) {
        for (int i = 0; i < n; i++) a[i].g = font_glyph(f, a[i].cp, p.size);
        *size = p.size;
    }
    if (f->image) { for (int i = 0; i < n; i++) if (a[i].g) put_image(&p, f, a[i].g, a[i].x, a[i].y); }
    else if (p.crisp) {
        const Pen c = p; Row r = { NULL, NULL, -1 };
        for (int i = 0; i < n; i++) if (a[i].g) row_put(&r, &c, f, a[i].g, a[i].x, a[i].y);
        row_end(&r);
    } else for (int i = 0; i < n; i++) if (a[i].g) put_filtered(&p, f, a[i].g, a[i].x, a[i].y);
}
/* ---- stamps: upright glyphs with their places in whole pixels from the origin of the text, for one scale. Drawing them again is
   an addition for each. */
int eng_stamps_new(Font *f, GlyphAt *a, int n, int *size, const float *m, Stamps *s) {
    if (m[1] != 0 || m[2] != 0) return 0;
    Pen p; pen_set(&p, f, m, 0);
    if (!p.crisp) return 0;
    if (*size != p.size) {
        for (int i = 0; i < n; i++) a[i].g = font_glyph(f, a[i].cp, p.size);
        *size = p.size;
    }
    if (n > s->cap) {
        Stamp *grown = realloc(s->at, (size_t)n * sizeof(Stamp));
        if (!grown) return 0;
        s->at = grown; s->cap = n;
    }
    int x0 = 32767, y0 = 32767, x1 = -32768, y1 = -32768, used = 0;
    for (int pass = 0; pass < 2; pass++)   /* the bounds, then the places in them */
        for (int i = 0; i < n; i++) {
            const Glyph *g = a[i].g;
            if (!g || g->page < 0) continue;
            float fx, fy; int x, y, u = g->u, v = g->v;
            if (f->image) {
                const Tile *k; glyph_image(f, g->page, &k);
                fx = a[i].x + g->xoff; fy = a[i].y - f->ascent + g->yoff;
                if (!k || !(fabsf(fx) < 4096 && fabsf(fy) < 4096)) return 0;
                x = (int)fx; y = (int)fy; u -= k->x0; v -= k->y0;
                if (x != fx || y != fy) return 0;
            } else {
                fx = p.m[0] * a[i].x + 0.5f; fy = p.m[3] * a[i].y + 0.5f;
                if (!(fabsf(fx) < 4096 && fabsf(fy) < 4096)) return 0;
                x = whole(fx) + g->xoff; y = whole(fy) + g->yoff;
            }
            if (!pass) {
                if (x < x0) x0 = x;
                if (y < y0) y0 = y;
                if (x + g->w > x1) x1 = x + g->w;
                if (y + g->h > y1) y1 = y + g->h;
                continue;
            }
            Stamp *q = &s->at[used++];
            q->uv = PAIR(u, v); q->size = PAIR(g->w, g->h); q->xy = PAIR(x - x0, y - y0); q->page = g->page;
        }
    s->n = used; s->x0 = x0; s->y0 = y0; s->x1 = x1; s->y1 = y1; s->sx = m[0]; s->sy = m[3];
    return 1;
}
int eng_stamps_draw(Font *f, const Stamps *s, const float *m, unsigned color) {
    if (m[1] != 0 || m[2] != 0 || m[0] != s->sx || m[3] != s->sy) return 0;
    if (suppress_draw || !s->n) return 1;
    if (!(fabsf(m[4]) < 8192 && fabsf(m[5]) < 8192)) return 1;
    int left = whole(m[4] + 0.5f), top = whole(m[5] + 0.5f), tw = SCR_W, th = SCR_H;
    const Tex *t = f->image;
    if (t && (left != m[4] || top != m[5] || !t->tiles)) return 0;   /* an image font off the pixels is filtered */
    if (cur_target) { tw = cur_target->w; th = cur_target->h; }
    left += s->x0; top += s->y0;
    int right = left + s->x1 - s->x0, bottom = top + s->y1 - s->y0;
    if (left >= tw || top >= th || right <= 0 || bottom <= 0) return 1;
    int inside = left >= 0 && top >= 0 && right <= tw && bottom <= th;
    uint32_t origin = PAIR(left, top);
    const Stamp *q = s->at, *last = q + s->n;
    while (q < last) {
        int page = q->page;
        const Tile *k;
        if (t) { glyph_image(f, page, &k); if (!k) return 1; } else k = &f->pages[page].tile;
        VertG *v = glyph_reserve(k), *end = bg + (bg_cap & ~1);
        if (inside) for (; q < last && q->page == page && v < end; q++, v += 2) {
            uint32_t uv = q->uv, size = q->size, xy = origin + q->xy;   /* no part is negative, so the halves do not mix */
            v[0].uv = uv; v[0].color = color; v[0].xy = xy; v[0].z = (unsigned)eng_z;
            v[1].uv = uv + size; v[1].color = color; v[1].xy = xy + size; v[1].z = (unsigned)eng_z;
        } else for (; q < last && q->page == page && v < end; q++) {
            int x = left + (int)(q->xy & 0xFFFF), y = top + (int)(q->xy >> 16), w = q->size & 0xFFFF, h = q->size >> 16;
            if (x >= tw || y >= th || x + w <= 0 || y + h <= 0) continue;
            corners(v, q->uv, q->size, color, x, y, w, h);
            v += 2;
        }
        nbg = v - bg;
    }
    return 1;
}
unsigned eng_frame(void) { return (unsigned)frame_no; }
/* native.font_draw(font, str, x,y,r,sx,sy,ox,oy, lx,ly, [cr,cg,cb,ca]) ; origin = top-left of the text line.
   lx,ly offset the pen in local space; cr..ca multiply the current colour (coloured text). */
static int l_font_draw(lua_State *L) {
    if (suppress_draw) return 0;
    trace("fdraw");
    Font *f = luaL_checkudata(L, 1, "balatro.font");
    const unsigned char *s = (const unsigned char *)luaL_checkstring(L, 2);
    float m[6]; eng_place(L, 3, m);
    float lx = luaL_optnumber(L, 10, 0), ly = luaL_optnumber(L, 11, 0);
    eng_draw_text(f, s, m, lx, ly, pack4(cur_r * luaL_optnumber(L, 12, 1), cur_g * luaL_optnumber(L, 13, 1), cur_b * luaL_optnumber(L, 14, 1), cur_a * luaL_optnumber(L, 15, 1)));
    return 0;
}

/* ---- word wrap, as LÖVE does it: a line breaks after its last blank, or inside a word that is wider than the limit. It keeps all its
   blanks, and the ones at its end do not count in its width. A character that is wider than the limit by itself is left out. */
static char *line_buf = NULL; static size_t line_cap = 0;
void eng_wrap_room(lua_State *L, size_t len) {
    if (len + 1 > line_cap) {
        char *grown = realloc(line_buf, len + 1);
        if (!grown) { luaL_error(L, "not enough memory to wrap a text"); return; }
        line_buf = grown; line_cap = len + 1;
    }
}
static const unsigned char *wrap_begin(lua_State *L, int i) {
    size_t len; const char *s = luaL_checklstring(L, i, &len);
    eng_wrap_room(L, len);
    return (const unsigned char *)s;
}
/* puts the next line in line_buf and its width in *width; returns where the text goes on, or NULL after the last line */
static const unsigned char *wrap_line(Font *f, const unsigned char *s, float limit, float *width) {
    char *out = line_buf, *cut = NULL;            /* cut: after the last blank, where the text goes on from `rest` */
    const unsigned char *rest = NULL;
    float w = 0, before = 0; int prev = 0;        /* before: the width up to the last blanks */
    while (*s && *s != '\n') {
        const unsigned char *c = s;
        int cp = utf8_next(&s), p = prev;
        if (cp == '\r') continue;
        float grown = pen_add(f, w, &p, cp);
        if (cp == ' ') { if (prev != ' ') before = w; }
        else if (grown > limit) {
            if (out == line_buf) c = s;
            else if (cut) { out = cut; w = before; c = rest; }
            *out = 0; *width = w;
            return c;
        }
        while (c < s) *out++ = *c++;
        w = grown; prev = p;
        if (cp == ' ') { cut = out; rest = s; }
    }
    *out = 0; *width = prev == ' ' ? before : w;
    return *s ? s + 1 : NULL;
}
const unsigned char *eng_wrap_line(Font *f, const unsigned char **s, float limit, float *width) {
    *s = wrap_line(f, *s, limit, width);
    return (const unsigned char *)line_buf;
}
/* native.font_wrap(font, text, limit) -> width of the widest line, table of lines */
static int l_font_wrap(lua_State *L) {
    Font *f = luaL_checkudata(L, 1, "balatro.font");
    const unsigned char *s = wrap_begin(L, 2);
    float limit = luaL_checknumber(L, 3), w, best = 0;
    lua_newtable(L);
    for (int n = 1; s; n++) {
        s = wrap_line(f, s, limit, &w);
        if (w > best) best = w;
        lua_pushstring(L, line_buf); lua_rawseti(L, -2, n);
    }
    lua_pushnumber(L, best); lua_insert(L, -2);
    return 2;
}
/* base64 / hex (LÖVE love.data.encode/decode); done in C: Lua gsub-based codecs need ~8x the input in garbage */
static const char B64[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
static int l_b64encode(lua_State *L) {
    size_t n; const unsigned char *s = (const unsigned char *)luaL_checklstring(L, 1, &n);
    size_t on = (n + 2) / 3 * 4; char *o = malloc(on + 1); if (!o) return luaL_error(L, "not enough memory");
    size_t j = 0;
    for (size_t i = 0; i < n; i += 3) {
        unsigned v = s[i] << 16 | (i + 1 < n ? s[i + 1] << 8 : 0) | (i + 2 < n ? s[i + 2] : 0);
        o[j++] = B64[v >> 18 & 63]; o[j++] = B64[v >> 12 & 63];
        o[j++] = i + 1 < n ? B64[v >> 6 & 63] : '='; o[j++] = i + 2 < n ? B64[v & 63] : '=';
    }
    lua_pushlstring(L, o, on); free(o); return 1;
}
static int l_b64decode(lua_State *L) {
    size_t n; const unsigned char *s = (const unsigned char *)luaL_checklstring(L, 1, &n);
    unsigned char map[256]; memset(map, 255, sizeof map);
    for (int i = 0; i < 64; i++) map[(unsigned char)B64[i]] = (unsigned char)i;
    unsigned char *o = malloc(n / 4 * 3 + 3); if (!o) return luaL_error(L, "not enough memory");
    size_t j = 0; unsigned acc = 0; int bits = 0;
    for (size_t i = 0; i < n; i++) {
        unsigned char m = map[s[i]]; if (m == 255) continue;   /* skips '=', whitespace, junk */
        acc = acc << 6 | m; bits += 6;
        if (bits >= 8) { bits -= 8; o[j++] = (unsigned char)(acc >> bits); acc &= (1u << bits) - 1; }
    }
    lua_pushlstring(L, (const char *)o, j); free(o); return 1;
}

/* -------------------------------------------------------------------- system */
static int l_pad(lua_State *L) { trace("pad");
    SceCtrlData pad; sceCtrlPeekBufferPositive(&pad, 1);
    lua_pushinteger(L, pad.Buttons);
    lua_pushnumber(L, (pad.Lx - 128) / 128.0); lua_pushnumber(L, (pad.Ly - 128) / 128.0);
    return 3;
}
static int l_time(lua_State *L) { lua_pushnumber(L, sceKernelGetSystemTimeWide() / 1000000.0); return 1; }
static int l_sleep(lua_State *L) { trace("sleep"); double s = luaL_checknumber(L, 1); if (s > 0) WAITING(PROFILE_SLEEP, sceKernelDelayThread((SceUInt)(s * 1e6))); return 0; }
static int l_palette(lua_State *L) { use_palette = lua_toboolean(L, 1); return 0; }
/* native.stats(table): the counts of love.graphics.getStats */
static int l_stats(lua_State *L) {
    lua_settop(L, 1);
    lua_pushinteger(L, stats.calls + (nbt > 0) + (nbc > 0) + (nbg > 0)); lua_setfield(L, 1, "drawcalls");
    lua_pushinteger(L, stats.switches); lua_setfield(L, 1, "canvasswitches");
    lua_pushinteger(L, stats.images); lua_setfield(L, 1, "images");
    lua_pushinteger(L, stats.canvases); lua_setfield(L, 1, "canvases");
    lua_pushinteger(L, stats.fonts); lua_setfield(L, 1, "fonts");
    lua_pushinteger(L, (lua_Integer)tex_bytes_total); lua_setfield(L, 1, "texturememory");
    return 1;
}
static int l_texmem(lua_State *L) { lua_pushinteger(L, (lua_Integer)tex_bytes_total); return 1; }
static int l_mem(lua_State *L) { lua_pushinteger(L, sceKernelTotalFreeMemSize()); lua_pushinteger(L, sceKernelMaxFreeMemSize()); return 2; }
// The C heap (PSP_HEAP_SIZE_KB) holds Lua, textures and stdio buffers; sceKernel*FreeMemSize only sees what is left
// outside it. Returns the bytes malloc has handed out and the bytes it has taken from the heap block so far.
static int l_heap(lua_State *L) {
    struct mallinfo mi = mallinfo();
    lua_pushinteger(L, (lua_Integer)mi.uordblks); lua_pushinteger(L, (lua_Integer)mi.arena); return 2;
}
/* power() -> LÖVE's state, percent and seconds left (nil for what the PSP does not tell) */
static int l_power(lua_State *L) {
    int percent = scePowerGetBatteryLifePercent(), minutes = scePowerGetBatteryLifeTime(), plugged = scePowerIsPowerOnline() == 1;
    if (scePowerIsBatteryExist() != 1) { lua_pushstring(L, "nobattery"); return 1; }
    lua_pushstring(L, !plugged ? "battery" : percent >= 100 ? "charged" : "charging");
    if (percent >= 0 && percent <= 100) lua_pushinteger(L, percent); else lua_pushnil(L);
    if (!plugged && minutes > 0) lua_pushinteger(L, minutes * 60); else lua_pushnil(L);
    return 3;
}
static int l_cpu(lua_State *L) { int mhz = (int)luaL_checkinteger(L, 1); scePowerSetClockFrequency(mhz, mhz, mhz / 2); return 0; }
/* exit_wanted(): the player has chosen to leave with HOME, and the game is about to be told. exit_due(): the frame that ends next is the last. */
static int l_exit_wanted(lua_State *L) { lua_pushboolean(L, host_exit_wanted()); return 1; }
static int l_exit_due(lua_State *L) { lua_pushboolean(L, host_exit_due()); return 1; }
static int l_exit(lua_State *L) { (void)L; fflush(NULL); sceKernelExitGame(); return 0; }
// The FPU traps the calling thread has on (fpu.h), and those of the mixer thread once it has started.
extern volatile int mixer_fpu_traps;
static int l_fpu_traps(lua_State *L) {
    lua_pushinteger(L, fpu_traps());
    if (mixer_fpu_traps < 0) return 1;
    lua_pushinteger(L, mixer_fpu_traps); return 2;
}

static int l_listdir(lua_State *L) { trace("listdir");
    DIR *d = opendir(luaL_checkstring(L, 1));
    if (!d) { lua_pushnil(L); return 1; }
    lua_newtable(L); int i = 1; struct dirent *e;
    while ((e = readdir(d))) {
        if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, "..")) continue;
        lua_pushstring(L, e->d_name); lua_rawseti(L, -2, i++);
    }
    closedir(d); return 1;
}
static int l_stat(lua_State *L) { trace("stat");
    struct stat st;
    if (stat(luaL_checkstring(L, 1), &st) != 0) { lua_pushnil(L); return 1; }
    SceIoStat io;   /* the C library takes the year and month of the PSP's date for tm_year and tm_mon */
    st.st_mtime = 0;
    if (sceIoGetstat(lua_tostring(L, 1), &io) >= 0) {
        struct tm date = { .tm_year = io.sce_st_mtime.year - 1900, .tm_mon = io.sce_st_mtime.month - 1, .tm_mday = io.sce_st_mtime.day,
                           .tm_hour = io.sce_st_mtime.hour, .tm_min = io.sce_st_mtime.minute, .tm_sec = io.sce_st_mtime.second };
        st.st_mtime = mktime(&date);
    }
    lua_pushstring(L, S_ISDIR(st.st_mode) ? "directory" : "file");
    lua_pushnumber(L, (lua_Number)st.st_size); lua_pushnumber(L, (lua_Number)st.st_mtime);
    return 3;
}
/* whether this is PPSSPP, where writing a file takes no time the player sees */
static int l_emulator(lua_State *L) { lua_pushboolean(L, sceIoDevctl("kemulator:", 3, NULL, 0, NULL, 0) == 0); return 1; }
static int l_mkdir(lua_State *L) { lua_pushboolean(L, mkdir(luaL_checkstring(L, 1), 0777) == 0); return 1; }
static int l_remove(lua_State *L) {
    const char *p = luaL_checkstring(L, 1);
    struct stat st;   /* sceIoRemove reports success for a directory it leaves in place */
    lua_pushboolean(L, stat(p, &st) == 0 && (S_ISDIR(st.st_mode) ? rmdir(p) : remove(p)) == 0); return 1;
}

static void png_chunk(unsigned char **out, const char *type, const unsigned char *data, uint32_t len) {
    unsigned char *p = *out;
    p[0] = len >> 24; p[1] = len >> 16; p[2] = len >> 8; p[3] = len; memcpy(p + 4, type, 4);
    if (len) memcpy(p + 8, data, len);
    uLong c = crc32(crc32(0L, Z_NULL, 0), p + 4, len + 4);
    p[8 + len] = c >> 24; p[9 + len] = c >> 16; p[10 + len] = c >> 8; p[11 + len] = c;
    *out = p + 12 + len;
}
/* png_encode(w, h, rgba) -> PNG file bytes: 8-bit RGBA, filter 0 on every row, one IDAT */
static int l_png_encode(lua_State *L) {
    int w = (int)luaL_checknumber(L, 1), h = (int)luaL_checknumber(L, 2);
    size_t len; const char *px = luaL_checklstring(L, 3, &len);
    if (w < 1 || h < 1 || len != (size_t)w * h * 4) { lua_pushnil(L); lua_pushstring(L, "bad size"); return 2; }
    size_t rowb = (size_t)w * 4 + 1, rawn = rowb * h;
    unsigned char *raw = malloc(rawn);
    uLongf cap = compressBound(rawn);
    unsigned char *out = raw ? malloc(8 + 25 + 12 + cap + 12) : NULL;
    if (!raw || !out) { free(raw); free(out); lua_pushnil(L); lua_pushstring(L, "out of memory"); return 2; }
    for (int y = 0; y < h; y++) { raw[y * rowb] = 0; memcpy(raw + y * rowb + 1, px + (size_t)y * w * 4, (size_t)w * 4); }
    if (compress2(out + 8 + 25 + 8, &cap, raw, rawn, 6) != Z_OK) { free(raw); free(out); lua_pushnil(L); lua_pushstring(L, "deflate failed"); return 2; }
    free(raw);
    static const unsigned char sig[8] = { 137, 80, 78, 71, 13, 10, 26, 10 };
    memcpy(out, sig, 8);
    unsigned char ihdr[13] = { w >> 24, w >> 16, w >> 8, w, h >> 24, h >> 16, h >> 8, h, 8, 6, 0, 0, 0 };
    unsigned char *p = out + 8;
    png_chunk(&p, "IHDR", ihdr, 13);
    unsigned char *idat = p;
    uint32_t dn = (uint32_t)cap;
    idat[0] = dn >> 24; idat[1] = dn >> 16; idat[2] = dn >> 8; idat[3] = dn; memcpy(idat + 4, "IDAT", 4);
    uLong c = crc32(crc32(0L, Z_NULL, 0), idat + 4, dn + 4);
    idat[8 + dn] = c >> 24; idat[9 + dn] = c >> 16; idat[10 + dn] = c >> 8; idat[11 + dn] = c;
    p = idat + 12 + dn;
    png_chunk(&p, "IEND", NULL, 0);
    lua_pushlstring(L, (char *)out, p - out); free(out);
    return 1;
}
/* ---------------------------------------------------------------------- init */
void engine_gu_init(void) {
    /* the list is written uncached: a dirty line left from clearing .bss must not be evicted over it later */
    sceKernelDcacheWritebackInvalidateAll();
    sceGuInit();
    sceGuStart(GU_DIRECT, gu_list);
    sceGuDrawBuffer(GU_PSM_8888, (void *)0, 512);
    sceGuDispBuffer(SCR_W, SCR_H, (void *)0x88000, 512);
    sceGuOffset(2048 - SCR_W / 2, 2048 - SCR_H / 2);
    sceGuViewport(2048, 2048, SCR_W, SCR_H);
    sceGuScissor(0, 0, SCR_W, SCR_H);
    sceGuEnable(GU_SCISSOR_TEST);
    sceGuDisable(GU_DEPTH_TEST); sceGuDisable(GU_CULL_FACE);
    sceGuEnable(GU_BLEND);
    sceGuBlendFunc(GU_ADD, GU_SRC_ALPHA, GU_ONE_MINUS_SRC_ALPHA, 0, 0);
    /* framebuffer alpha is the stencil buffer: without this, anything drawn into a canvas ends up with alpha 0 */
    sceGuEnable(GU_STENCIL_TEST); sceGuStencilFunc(GU_ALWAYS, 0xFF, 0xFF); sceGuStencilOp(GU_KEEP, GU_KEEP, GU_REPLACE);
    sceGuAlphaFunc(GU_GREATER, 0, 0xFF);
    sceGuTexFunc(GU_TFX_MODULATE, GU_TCC_RGBA);
    sceGuTexWrap(GU_CLAMP, GU_CLAMP);
    sceGuTexScale(1.0f, 1.0f);
    sceGuTexOffset(0.0f, 0.0f);
    sceGuTexEnvColor(0xFFFFFFFF);
    sceGuShadeModel(GU_SMOOTH);
    sceGuFinish(); sceGuSync(0, 0);
    sceDisplayWaitVblankStart();
    sceGuDisplay(GU_TRUE);
    /* sceGuInit leaves the flip immediate, which shows half-drawn frames on the console */
    guSwapBuffersBehaviour(PSP_DISPLAY_SETBUF_NEXTFRAME);
    sceCtrlSetSamplingCycle(0);
    sceCtrlSetSamplingMode(PSP_CTRL_MODE_ANALOG);
}

/* After lua_close, before the game starts again: ends the frame that is under way without showing it. */
void engine_close(void) {
    cur_target = NULL;
    target_apply();
    sceGuFinish(); sceGuSync(0, 0);
    gpu_reads = 0;
    free_now();
}
/* What a game may have changed, as it is at the start. begin_frame tells the GE. */
static void state_reset(void) {
    use_palette = 1; tex_bytes_kept = 0;
    stencil = (EngStencil){ GU_ALWAYS, 0, GU_KEEP, 0 };
    blend = (EngBlend){ GU_ADD, GU_SRC_ALPHA, GU_ONE_MINUS_SRC_ALPHA, 0, 0, 0, 1 };
    scissor_on = 0; pixel_mask = 0; shader_leaves = 0; cull = 0;
    win.on = win.left = win.top = 0; win.w = win.pw = SCR_W; win.h = win.ph = SCR_H; win.scale = 1;
    bars_drawn[0] = bars_drawn[1] = 0;
    sp = 0;
    static const float same[6] = { 1, 0, 0, 1, 0, 0 };
    memcpy(M, same, sizeof M);
    cur_r = cur_g = cur_b = cur_a = 1;
    display_sleep = 0;
}

int physics_open(lua_State *L);   /* src/physics/love.cpp */
static const luaL_Reg funcs[] = {
    {"image_load", l_image_load}, {"image_from_rgba", l_image_from_rgba}, {"tex_filter", l_tex_filter}, {"tex_wrap", l_tex_wrap}, {"tex_blocks", l_tex_blocks}, {"tex_mips", l_tex_mips}, {"tex_mip_filter", l_tex_mip_filter}, {"color_mask", l_color_mask}, {"tex_pixel", l_tex_pixel}, {"draw", l_draw}, {"draw_mesh", l_draw_mesh}, {"b64encode", l_b64encode}, {"b64decode", l_b64decode}, {"set_color", l_set_color}, {"get_color", l_get_color}, {"stack_methods", l_stack_methods},
    {"prep_draw", l_prep_draw}, {"origin", l_origin}, {"reset_stack", l_reset_stack}, {"translate", l_translate}, {"scale", l_scale}, {"rotate", l_rotate},
    {"stack_depth", l_stack_depth}, {"shear", l_shear}, {"get_matrix", l_get_matrix}, {"set_matrix", l_set_matrix}, {"mul_matrix", l_mul_matrix}, {"transform_point", l_transform_point}, {"inverse_transform_point", l_inverse_transform_point},
    {"begin_frame", l_begin}, {"clear", l_clear}, {"end_frame", l_end},
    {"font_load", l_font_load}, {"font_image", l_font_image}, {"font_bitmap", l_font_bitmap}, {"font_fallbacks", l_font_fallbacks}, {"font_info", l_font_info}, {"font_glyph", l_font_glyph}, {"font_line_height", l_font_line_height}, {"font_filter", l_font_filter}, {"font_width", l_font_width}, {"font_has", l_font_has}, {"font_draw", l_font_draw}, {"font_wrap", l_font_wrap},
    {"pad", l_pad}, {"time", l_time}, {"sleep", l_sleep}, {"mem", l_mem}, {"heap", l_heap}, {"tex_mem", l_texmem}, {"stats", l_stats}, {"mesh_cull", l_mesh_cull}, {"canvas_new", l_canvas_new}, {"canvas_free", l_canvas_free}, {"canvas_set", l_canvas_set}, {"suppress", l_suppress}, {"canvas_pixel", l_canvas_pixel}, {"palette", l_palette}, {"cpu", l_cpu}, {"fpu_traps", l_fpu_traps}, {"exit", l_exit},
    {"listdir", l_listdir}, {"stat", l_stat}, {"mkdir", l_mkdir}, {"remove", l_remove},
    {"power", l_power}, {"display_sleep", l_display_sleep}, {"physics", physics_open}, {"emulator", l_emulator}, {"png_encode", l_png_encode}, {"screen_rgba", l_screen_rgba}, {"window", l_window}, {"exit_wanted", l_exit_wanted}, {"exit_due", l_exit_due}, {NULL, NULL}
};
void audio_register(lua_State *L);
void sound_register(lua_State *L);
void hash_register(lua_State *L);
void filejob_register(lua_State *L);
void sprite_register(lua_State *L);
void shapes_register(lua_State *L);
void particles_register(lua_State *L);
void zip_register(lua_State *L);
void text_register(lua_State *L);
void pixels_register(lua_State *L);
void noise_register(lua_State *L);
void mathobj_register(lua_State *L);
void random_register(lua_State *L);
void slice_register(lua_State *L);
void gstate_register(lua_State *L);
void osk_register(lua_State *L);
void shader_register(lua_State *L);
void profile_register(lua_State *L);
#ifdef GAME_BALATRO
int balatro_open(lua_State *L);
#endif
/* Every *_register also puts the settings of its file back to where a game finds them at its start. */
int luaopen_native(lua_State *L) {
    state_reset();
    luaL_newmetatable(L, "balatro.tex"); lua_pushcfunction(L, tex_gc); lua_setfield(L, -2, "__gc"); lua_pop(L, 1);
    luaL_newmetatable(L, "balatro.font"); lua_pushcfunction(L, font_gc); lua_setfield(L, -2, "__gc"); lua_pop(L, 1);
    luaL_register(L, "native", funcs);
    audio_register(L);
    sound_register(L);
    hash_register(L);
    filejob_register(L);
    sprite_register(L);
    shapes_register(L);
    particles_register(L);
    zip_register(L);
    text_register(L);
    pixels_register(L);
    noise_register(L);
    mathobj_register(L);
    random_register(L);
    slice_register(L);
    gstate_register(L);
    osk_register(L);
    shader_register(L);
    profile_register(L);
#ifdef GAME_BALATRO
    balatro_open(L);
#endif
    return 1;
}
