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
#include "text.h"

#define STB_IMAGE_IMPLEMENTATION
#define STBI_ONLY_PNG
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
static unsigned int __attribute__((aligned(64))) gu_list[GU_LIST_WORDS];

/* ---------------------------------------------------------------- textures */
/* fmt: 0 = RGBA8888, 1 = 8-bit indices + CLUT (256 entries), 2 = 4-bit indices + CLUT (16 entries). Pixel-art sheets
   almost always have <= 256 colours, so they are stored paletted (4x / 8x less RAM, and less texture bandwidth). */
/* swz: stored swizzled, in blocks of 16 bytes x 8 rows. The GE's texture cache reads those far faster than plain rows, mostly
   when a big sheet is drawn smaller than it is. Images and glyph pages are; canvases are not (the GE draws into them). */
typedef struct { int x0, y0, w, h, pw, ph; uint32_t *px; int fmt; const uint32_t *clut; int swz; } Tile;
/* start of row y in a swizzled texture of rb bytes per row (a multiple of 16); byte xb of the row is at SWZ_X(xb) from it */
#define SWZ_ROW(rb, y) ((size_t)((y) >> 3) * (rb) * 8 + (size_t)((y) & 7) * 16)
#define SWZ_X(xb) ((size_t)((xb) >> 4) * 128 + ((xb) & 15))
static size_t tile_row_bytes(const Tile *k) { return k->fmt == 0 ? (size_t)k->pw * 4 : k->fmt == 1 ? (size_t)k->pw : (size_t)k->pw / 2; }
typedef struct Tex { int w, h, ntx, nty, linear; Tile *tiles; uint32_t *clut; size_t bytes; unsigned vram_off; } Tex;   /* vram_off != 0: canvas (pixels live in VRAM) */
static size_t tex_bytes_total = 0;
static int use_palette = 1;          /* native.palette(false) stores everything as RGBA8888 (A/B and fallback) */   /* live texture RAM (pixels + palettes), for telemetry */

static void flush_batch(void);
static const uint32_t *bound_px; static const uint32_t *bound_clut;
static int pow2ge(int n) { int p = 8; while (p < n) p <<= 1; return p; }

/* ---- VRAM pool for canvases: what is left after the two 480x272 RGBA screen buffers (0x000000-0x110000) */
#define VRAM_BASE 0x04000000u
#define VRAM_POOL_START 0x110000u
#define VRAM_POOL_END 0x200000u
#define CANVAS_STRIDE 512
typedef struct { unsigned off, size; int used; } VBlock;
static VBlock vblk[32]; static int nvblk = 0;
static unsigned vram_alloc(unsigned size) {
    if (!nvblk) { vblk[0].off = VRAM_POOL_START; vblk[0].size = VRAM_POOL_END - VRAM_POOL_START; vblk[0].used = 0; nvblk = 1; }
    size = (size + 2047) & ~2047u;
    for (int i = 0; i < nvblk; i++) if (!vblk[i].used && vblk[i].size >= size) {
        if (vblk[i].size > size && nvblk < 32) {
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
static Tex *cur_target = NULL;     /* canvas being drawn to (NULL = screen) */
static unsigned screen_draw_off = 0;   /* offset of the screen buffer currently drawn to (toggles on swap) */
static int suppress_draw = 0;      /* a canvas that could not get VRAM: drop draws instead of corrupting the screen */

static void tex_free(Tex *t) {
    if (!t || !t->tiles) return;
    flush_batch();                       /* pending draws may still point at these pixels */
    bound_px = NULL; bound_clut = NULL;
    if (t->vram_off) { if (cur_target == t) cur_target = NULL; vram_free(t->vram_off); t->vram_off = 0; }
    else for (int i = 0; i < t->ntx * t->nty; i++) free(t->tiles[i].px);
    free(t->tiles); t->tiles = NULL;
    free(t->clut); t->clut = NULL;
    tex_bytes_total -= t->bytes; t->bytes = 0;
}
static int tex_gc(lua_State *L) { tex_free((Tex *)luaL_checkudata(L, 1, "balatro.tex")); return 0; }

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
    Tex *t = lua_newuserdata(L, sizeof(Tex));
    memset(t, 0, sizeof *t);
    luaL_getmetatable(L, "balatro.tex"); lua_setmetatable(L, -2);
    t->w = w; t->h = h;
    t->ntx = (w + TILE_MAX - 1) / TILE_MAX; t->nty = (h + TILE_MAX - 1) / TILE_MAX;
    t->tiles = calloc(t->ntx * t->nty, sizeof(Tile));
    if (!t->tiles) { lua_pop(L, 1); return 0; }
    t->linear = 0;
    if (fmt) {
        t->clut = memalign(16, 256 * 4);
        if (!t->clut) { tex_free(t); lua_pop(L, 1); return 0; }
        memset(t->clut, 0, 256 * 4);
        memcpy(t->clut, pal, npal * 4);
        sceKernelDcacheWritebackRange(t->clut, 256 * 4);
        t->bytes += 256 * 4;
    }
    /* lookup colour -> index for the conversion pass */
    static uint32_t ck[1024]; static short cv[1024];
    if (fmt) {
        memset(cv, -1, sizeof cv);
        for (int i = 0; i < npal; i++) { unsigned hsh = (pal[i] * 2654435761u) >> 22; while (cv[hsh] >= 0) hsh = (hsh + 1) & 1023; ck[hsh] = pal[i]; cv[hsh] = (short)i; }
    }
    for (int ty = 0; ty < t->nty; ty++) for (int tx = 0; tx < t->ntx; tx++) {
        Tile *k = &t->tiles[ty * t->ntx + tx];
        k->x0 = tx * TILE_MAX; k->y0 = ty * TILE_MAX;
        k->w = (w - k->x0 < TILE_MAX) ? w - k->x0 : TILE_MAX;
        k->h = (h - k->y0 < TILE_MAX) ? h - k->y0 : TILE_MAX;
        k->fmt = fmt; k->clut = t->clut; k->swz = 1;
        k->pw = pow2ge(k->w); k->ph = pow2ge(k->h);
        if (fmt == 1 && k->pw < 16) k->pw = 16;     /* texture rows must be 16-byte aligned */
        if (fmt == 2 && k->pw < 32) k->pw = 32;
        size_t bytes = fmt == 0 ? (size_t)k->pw * k->ph * 4 : fmt == 1 ? (size_t)k->pw * k->ph : (size_t)k->pw * k->ph / 2;
        k->px = memalign(16, bytes);
        if (!k->px) { tex_free(t); lua_pop(L, 1); return 0; }
        memset(k->px, 0, bytes);
        t->bytes += bytes;
        unsigned char *dst = (unsigned char *)k->px;
        size_t rb = tile_row_bytes(k);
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
        sceKernelDcacheWritebackRange(k->px, bytes);
    }
    tex_bytes_total += t->bytes;
    return 1;
}

static int l_image_load(lua_State *L) { trace("imgload");
    size_t len; const char *path = luaL_checkstring(L, 1);
    FILE *f = fopen(path, "rb");
    if (!f) { lua_pushnil(L); lua_pushfstring(L, "cannot open %s", path); return 2; }
    fseek(f, 0, SEEK_END); len = ftell(f); fseek(f, 0, SEEK_SET);
    unsigned char *buf = malloc(len);
    if (!buf || fread(buf, 1, len, f) != len) { fclose(f); free(buf); lua_pushnil(L); lua_pushstring(L, "read error"); return 2; }
    fclose(f);
    int w, h, n;
    unsigned char *img = stbi_load_from_memory(buf, (int)len, &w, &h, &n, 4);
    free(buf);
    if (!img) { lua_pushnil(L); lua_pushfstring(L, "decode failed: %s", stbi_failure_reason()); return 2; }
    if (!tex_from_rgba(L, img, w, h)) { stbi_image_free(img); lua_pushnil(L); lua_pushstring(L, "out of memory"); return 2; }
    stbi_image_free(img);
    lua_pushinteger(L, w); lua_pushinteger(L, h);
    return 3;
}
static int l_image_from_rgba(lua_State *L) {
    int w = (int)luaL_checknumber(L, 1), h = (int)luaL_checknumber(L, 2);
    size_t len; const char *str = luaL_checklstring(L, 3, &len);
    if (w < 1 || h < 1 || len != (size_t)w * h * 4) { lua_pushnil(L); lua_pushstring(L, "bad size"); return 2; }
    unsigned char *img = malloc(len);
    if (!img) { lua_pushnil(L); lua_pushstring(L, "out of memory"); return 2; }
    memcpy(img, str, len);
    int ok = tex_from_rgba(L, img, w, h);
    free(img);
    if (!ok) { lua_pushnil(L); lua_pushstring(L, "out of memory"); return 2; }
    return 1;
}

static int tex_readable(const Tex *t, int x, int y) { return t->tiles && !t->vram_off && x >= 0 && y >= 0 && x < t->w && y < t->h; }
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
int eng_tex_new(lua_State *L, unsigned char *rgba, int w, int h) { return tex_from_rgba(L, rgba, w, h); }
static int l_tex_pixel(lua_State *L) {
    Tex *t = luaL_checkudata(L, 1, "balatro.tex");
    int x = (int)luaL_checknumber(L, 2), y = (int)luaL_checknumber(L, 3);
    if (!tex_readable(t, x, y)) return luaL_error(L, "tex_pixel: out of range or not CPU readable");
    unsigned c = eng_tex_at(t, x, y);
    lua_pushinteger(L, c & 255); lua_pushinteger(L, (c >> 8) & 255); lua_pushinteger(L, (c >> 16) & 255); lua_pushinteger(L, c >> 24);
    return 4;
}
static int l_tex_filter(lua_State *L) {
    Tex *t = luaL_checkudata(L, 1, "balatro.tex"); t->linear = lua_toboolean(L, 2); return 0;
}

/* ------------------------------------------------------------------ drawing */
typedef struct { float u, v; unsigned int color; float x, y, z; } VertT;
typedef struct { unsigned int color; float x, y, z; } VertC;

static int bound_linear = -1;
static int tex_mode_on = 0;

static unsigned pack_color(lua_State *L, int i) {
    float r = luaL_checknumber(L, i), g = luaL_checknumber(L, i + 1), b = luaL_checknumber(L, i + 2), a = luaL_optnumber(L, i + 3, 1);
    #define C8(v) ((unsigned)((v) < 0 ? 0 : (v) > 1 ? 255 : (v) * 255.0f + 0.5f))
    return (C8(a) << 24) | (C8(b) << 16) | (C8(g) << 8) | C8(r);
}
static void bind_tile(const Tile *k, int linear) {
    if (!tex_mode_on) { sceGuEnable(GU_TEXTURE_2D); tex_mode_on = 1; }
    if (bound_px != k->px) {
        if (k->fmt) {
            if (bound_clut != k->clut) { sceGuClutMode(GU_PSM_8888, 0, 0xFF, 0); sceGuClutLoad(k->fmt == 1 ? 32 : 2, k->clut); bound_clut = k->clut; }
            sceGuTexMode(k->fmt == 1 ? GU_PSM_T8 : GU_PSM_T4, 0, 0, k->swz);
        } else sceGuTexMode(GU_PSM_8888, 0, 0, k->swz);
        sceGuTexImage(0, k->pw, k->ph, k->pw, k->px);
        sceGuTexFlush();
        bound_px = k->px;
    }
    if (bound_linear != linear) {
        sceGuTexFilter(linear ? GU_LINEAR : GU_NEAREST, linear ? GU_LINEAR : GU_NEAREST);
        bound_linear = linear;
    }
}
/* ---- draw batching: consecutive quads/polygons with the same texture (or untextured) go out as one
   GU_TRIANGLES draw. Vertices are written straight into display-list memory (sceGuGetMemory). Order is kept:
   any change of kind/texture/filter, scissor, blend, clear or frame end flushes first. */
#define BATCH_CHUNK 1536
static VertT *bt = NULL; static int nbt = 0, bt_cap = 0;    /* textured: draw start, count, free verts from start */
static VertC *bc = NULL; static int nbc = 0, bc_cap = 0;    /* untextured */
/* Upright glyphs go out as GU_SPRITES, two corners each: they sit on whole pixels, one texel to a pixel. */
typedef struct { uint16_t u, v; uint32_t color; int16_t x, y, z, pad; } VertG;
#define GLYPH_CHUNK 1024
static VertG *bg = NULL; static int nbg = 0, bg_cap = 0;
static Tile bg_tile;
static Tile bt_tile; static int bt_linear = -1;
static void poly_begin(void) { if (tex_mode_on) { sceGuDisable(GU_TEXTURE_2D); tex_mode_on = 0; } }
/* A flip is latched for the next vsync, so until then the buffer this frame draws into is still on the screen. */
static unsigned flip_vcount; static int flip_pending = 0;
static void wait_flip(void) {
    if (!flip_pending) return;
    if (sceDisplayGetVcount() == flip_vcount) sceDisplayWaitVblankStart();
    flip_pending = 0;
}
static void flush_batch(void) {
    if ((nbt || nbc || nbg) && !cur_target) wait_flip();
    if (nbt) {
        bind_tile(&bt_tile, bt_linear);
        sceGuDrawArray(GU_TRIANGLES, GU_TEXTURE_32BITF | GU_COLOR_8888 | GU_VERTEX_32BITF | GU_TRANSFORM_2D, nbt, 0, bt);
        bt += nbt; bt_cap -= nbt; nbt = 0;
    }
    if (nbc) {
        poly_begin();
        sceGuDrawArray(GU_TRIANGLES, GU_COLOR_8888 | GU_VERTEX_32BITF | GU_TRANSFORM_2D, nbc, 0, bc);
        bc += nbc; bc_cap -= nbc; nbc = 0;
    }
    if (nbg) {
        bind_tile(&bg_tile, 0);
        sceGuDrawArray(GU_SPRITES, GU_TEXTURE_16BIT | GU_COLOR_8888 | GU_VERTEX_16BIT | GU_TRANSFORM_2D, nbg, 0, bg);
        bg += nbg; bg_cap -= nbg; nbg = 0;
    }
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
static VertT *tex_reserve(const Tile *k, int linear, int n) {
    if (nbc || nbg) flush_batch();
    if (nbt && (bt_tile.px != k->px || bt_linear != linear)) flush_batch();
    if (nbt + n > bt_cap) {
        flush_batch();
        int cap = n > BATCH_CHUNK ? n : BATCH_CHUNK;
        bt = sceGuGetMemory(cap * sizeof(VertT)); bt_cap = cap;
    }
    bt_tile = *k; bt_linear = linear;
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
static void emit_quad(const Tile *k, int linear, float ix0, float iy0, float ix1, float iy1,
                      float lx0, float ly0, float lx1, float ly1, const float *m, unsigned col) {
    VertT *v = tex_reserve(k, linear, 6);
    /* GU_TRANSFORM_2D (through mode): UVs are in texels, not normalized */
    float xs[4] = {lx0, lx1, lx0, lx1}, ys[4] = {ly0, ly0, ly1, ly1};
    float us[4] = {ix0, ix1, ix0, ix1}, vs[4] = {iy0, iy0, iy1, iy1};
    VertT q[4];
    for (int i = 0; i < 4; i++) {
        q[i].u = us[i]; q[i].v = vs[i]; q[i].color = col;
        q[i].x = m[0] * xs[i] + m[2] * ys[i] + m[4];
        q[i].y = m[1] * xs[i] + m[3] * ys[i] + m[5];
        q[i].z = 0;
    }
    v[0] = q[0]; v[1] = q[1]; v[2] = q[2]; v[3] = q[1]; v[4] = q[3]; v[5] = q[2];
    nbt += 6;
}
static void getm(lua_State *L, int i, float *m) { for (int k = 0; k < 6; k++) m[k] = (float)luaL_checknumber(L, i + k); }

/* ---------------------------------------------------------- graphics state (matrix stack, colour) */
static float M[6] = {1, 0, 0, 1, 0, 0};
static float stk[64][6]; static int sp = 0;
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
static int l_push(lua_State *L) { (void)L; if (sp < 64) memcpy(stk[sp++], M, sizeof M); return 0; }
static int l_pop(lua_State *L) { (void)L; if (sp > 0) memcpy(M, stk[--sp], sizeof M); return 0; }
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
    if (sp < 64) memcpy(stk[sp++], M, sizeof M);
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
/* o = B * T(x,y) R(r) S(sx,sy) T(-ox,-oy) */
static void compose(const float *B, float x, float y, float r, float sx, float sy, float ox, float oy, float *o) {
    float la, lb, lc, ld;
    if (r != 0) { float c = vfpu_cosf(r), s = vfpu_sinf(r); la = c * sx; lb = s * sx; lc = -s * sy; ld = c * sy; }
    else { la = sx; lb = 0; lc = 0; ld = sy; }
    float le = x - (la * ox + lc * oy), lf = y - (lb * ox + ld * oy);
    o[0] = B[0] * la + B[2] * lb; o[1] = B[1] * la + B[3] * lb;
    o[2] = B[0] * lc + B[2] * ld; o[3] = B[1] * lc + B[3] * ld;
    o[4] = B[0] * le + B[2] * lf + B[4]; o[5] = B[1] * le + B[3] * lf + B[5];
}
static void compose_under(lua_State *L, int i, const float *B, float *o) {
    float x = luaL_optnumber(L, i, 0), y = luaL_optnumber(L, i + 1, 0), r = luaL_optnumber(L, i + 2, 0);
    float sx = luaL_optnumber(L, i + 3, 1), sy = luaL_optnumber(L, i + 4, sx);
    float ox = luaL_optnumber(L, i + 5, 0), oy = luaL_optnumber(L, i + 6, 0);
    compose(B, x, y, r, sx, sy, ox, oy, o);
}
static void compose_args(lua_State *L, int i, float *o) { compose_under(L, i, M, o); }
void eng_place(lua_State *L, int i, float *o) { compose_under(L, i, M, o); }
void eng_local(lua_State *L, int i, float *o) {
    static const float identity[6] = {1, 0, 0, 1, 0, 0};
    compose_under(L, i, identity, o);
}
unsigned eng_color(float r, float g, float b, float a) { return pack4(cur_r * r, cur_g * g, cur_b * b, cur_a * a); }
void eng_tex_size(const Tex *t, float *w, float *h) { *w = t->w; *h = t->h; }

/* the part of the texture in rect (x, y, w, h), one quad per tile it touches */
void eng_draw_region(const Tex *t, const float *rect, const float *m, unsigned col) {
    if (suppress_draw || !t->tiles) return;
    float sx = rect[0], sy = rect[1], ex = sx + rect[2], ey = sy + rect[3];
    for (int i = 0, n = t->ntx * t->nty; i < n; i++) {
        const Tile *k = &t->tiles[i];
        float tx0 = k->x0, ty0 = k->y0, tx1 = k->x0 + k->w, ty1 = k->y0 + k->h;
        float ix0 = sx > tx0 ? sx : tx0, iy0 = sy > ty0 ? sy : ty0, ix1 = ex < tx1 ? ex : tx1, iy1 = ey < ty1 ? ey : ty1;
        if (ix1 <= ix0 || iy1 <= iy0) continue;
        emit_quad(k, t->linear, ix0 - tx0, iy0 - ty0, ix1 - tx0, iy1 - ty0, ix0 - sx, iy0 - sy, ix1 - sx, iy1 - sy, m, col);
    }
}

/* native.draw(tex, qx,qy,qw,qh, [x,y,r,sx,sy,ox,oy]) with current matrix+colour */
static int l_draw(lua_State *L) {
    if (suppress_draw) return 0;
    Tex *t = luaL_checkudata(L, 1, "balatro.tex");
    float rect[4], m[6];
    for (int i = 0; i < 4; i++) rect[i] = luaL_checknumber(L, 2 + i);
    compose_args(L, 6, m);
    eng_draw_region(t, rect, m, eng_color(1, 1, 1, 1));
    return 0;
}

/* ---- shapes: points in local coords, gathered in one buffer and then filled or stroked */
static float *pts = NULL; static int pts_cap = 0;
static float *pts_reserve(lua_State *L, int n) {
    if (n > pts_cap) {
        float *grown = realloc(pts, (size_t)n * 2 * sizeof(float));
        if (!grown) { luaL_error(L, "not enough memory for a shape of %d points", n); return NULL; }
        pts = grown; pts_cap = n;
    }
    return pts;
}
/* a fan from the first point: right for a convex shape, and for a pie that starts at its centre */
static void fill_points(int n) {
    if (suppress_draw || n < 3) return;
    unsigned col = pack4(cur_r, cur_g, cur_b, cur_a);
    VertC *v = col_reserve((n - 2) * 3);
    VertC first, prev, cur;
    float m[6]; memcpy(m, M, sizeof m);   /* a copy: writing vertices could change M, for all the compiler knows */
    for (int i = 0; i < n; i++) {
        float x = pts[2 * i], y = pts[2 * i + 1];
        cur.x = m[0] * x + m[2] * y + m[4]; cur.y = m[1] * x + m[3] * y + m[5]; cur.z = 0; cur.color = col;
        if (i == 0) first = cur;
        else if (i >= 2) { *v++ = first; *v++ = prev; *v++ = cur; }
        prev = cur;
    }
    nbc += (n - 2) * 3;
}
static inline void put_quad(VertC *v, unsigned col, float x0, float y0, float x1, float y1, float x2, float y2, float x3, float y3) {
    v[0].color = col; v[0].x = x0; v[0].y = y0; v[0].z = 0;
    v[1].color = col; v[1].x = x1; v[1].y = y1; v[1].z = 0;
    v[2].color = col; v[2].x = x2; v[2].y = y2; v[2].z = 0;
    v[3].color = col; v[3].x = x0; v[3].y = y0; v[3].z = 0;
    v[4].color = col; v[4].x = x2; v[4].y = y2; v[4].z = 0;
    v[5].color = col; v[5].x = x3; v[5].y = y3; v[5].z = 0;
}
/* one quad per segment, lw wide in local coords */
static void stroke_points(int n, int closed, float lw) {
    int segs = closed ? n : n - 1;
    if (suppress_draw || n < 2) return;
    unsigned col = pack4(cur_r, cur_g, cur_b, cur_a);
    VertC *v = col_reserve(segs * 6);
    const float *p = pts;
    float m0 = M[0], m1 = M[1], m2 = M[2], m3 = M[3], m4 = M[4], m5 = M[5], half = lw / 2;
    float ax = p[0], ay = p[1], sax = m0 * ax + m2 * ay + m4, say = m1 * ax + m3 * ay + m5;   /* sax, say: a on the screen */
    int quads = 0;
    for (int i = 1; i <= segs; i++) {
        const float *b = i < n ? &p[2 * i] : p;
        float bx = b[0], by = b[1], dx = bx - ax, dy = by - ay, len = sqrtf(dx * dx + dy * dy);
        if (len == 0) continue;
        float k = half / len, nx = -dy * k, ny = dx * k, ox = m0 * nx + m2 * ny, oy = m1 * nx + m3 * ny;
        float sbx = m0 * bx + m2 * by + m4, sby = m1 * bx + m3 * by + m5;
        put_quad(v, col, sax + ox, say + oy, sbx + ox, sby + oy, sbx - ox, sby - oy, sax - ox, say - oy);
        v += 6; quads++;
        ax = bx; ay = by; sax = sbx; say = sby;
    }
    nbc += quads * 6;
}
static void shape(int fill, int n, float lw) { if (fill) fill_points(n); else stroke_points(n, 1, lw); }
/* the points of argument i: a flat table {x1, y1, ...}, or this and the following arguments; returns how many */
static int pts_args(lua_State *L, int i) {
    int table = lua_istable(L, i), count = (table ? (int)lua_objlen(L, i) : lua_gettop(L) - i + 1) & ~1;
    if (count <= 0) return 0;
    float *p = pts_reserve(L, count / 2);
    for (int k = 0; k < count; k++) {
        if (table) lua_rawgeti(L, i, k + 1); else lua_pushvalue(L, i + k);
        if (!lua_isnumber(L, -1)) return luaL_error(L, "coordinate %d is not a number", k + 1);
        p[k] = (float)lua_tonumber(L, -1);
        lua_pop(L, 1);
    }
    return count / 2;
}
/* cos and sin of k/n of a turn, kept per n */
#define CIRCLE_MAX 256
static const float *circle_points(lua_State *L, int n) {
    static float *kept[CIRCLE_MAX + 1];
    if (!kept[n]) {
        kept[n] = malloc((size_t)n * 2 * sizeof(float));
        if (!kept[n]) { luaL_error(L, "not enough memory for a circle"); return NULL; }
        for (int k = 0; k < n; k++) {
            double a = 2 * 3.14159265358979 * k / n;
            kept[n][2 * k] = (float)cos(a); kept[n][2 * k + 1] = (float)sin(a);
        }
    }
    return kept[n];
}
static int seg_count(lua_State *L, int i, int low) {
    lua_Number n = luaL_checknumber(L, i);
    return n < low ? low : n > CIRCLE_MAX ? CIRCLE_MAX : (int)n;
}
/* native.polygon(fill, line width, points): convex when filled. points: a flat table, or the coordinates themselves */
static int l_polygon(lua_State *L) {
    float lw = luaL_checknumber(L, 2);
    shape(lua_toboolean(L, 1), pts_args(L, 3), lw);
    return 0;
}
/* native.polyline(line width, points) */
static int l_polyline(lua_State *L) {
    float lw = luaL_checknumber(L, 1);
    stroke_points(pts_args(L, 2), 0, lw);
    return 0;
}
/* native.ellipse(fill, line width, x, y, rx, ry, segments) */
static int l_ellipse(lua_State *L) {
    float lw = luaL_checknumber(L, 2), x = luaL_checknumber(L, 3), y = luaL_checknumber(L, 4), rx = luaL_checknumber(L, 5), ry = luaL_checknumber(L, 6);
    int n = seg_count(L, 7, 3);
    const float *c = circle_points(L, n);
    float *p = pts_reserve(L, n);
    for (int k = 0; k < n; k++) { p[2 * k] = x + c[2 * k] * rx; p[2 * k + 1] = y + c[2 * k + 1] * ry; }
    shape(lua_toboolean(L, 1), n, lw);
    return 0;
}
/* native.arc(fill, line width, type, x, y, radius, angle1, angle2, segments): type "pie", "open" or "closed"; a filled arc is a pie */
static int l_arc(lua_State *L) {
    int fill = lua_toboolean(L, 1);
    const char *type = luaL_checkstring(L, 3);
    float lw = luaL_checknumber(L, 2), x = luaL_checknumber(L, 4), y = luaL_checknumber(L, 5), r = luaL_checknumber(L, 6);
    float a1 = luaL_checknumber(L, 7), a2 = luaL_checknumber(L, 8);
    int segs = seg_count(L, 9, 1), pie = fill || type[0] == 'p', n = 0;
    float *p = pts_reserve(L, segs + 2);
    if (pie) { p[0] = x; p[1] = y; n = 1; }
    for (int k = 0; k <= segs; k++, n++) {
        float a = a1 + (a2 - a1) * k / segs;
        p[2 * n] = x + vfpu_cosf(a) * r; p[2 * n + 1] = y + vfpu_sinf(a) * r;
    }
    if (fill) fill_points(n); else stroke_points(n, type[0] != 'o', lw);
    return 0;
}
/* native.round_rect(fill, line width, x, y, w, h [, rx, ry]): no radius gives square corners */
static int l_round_rect(lua_State *L) {
    float lw = luaL_checknumber(L, 2), x = luaL_checknumber(L, 3), y = luaL_checknumber(L, 4), w = luaL_checknumber(L, 5), h = luaL_checknumber(L, 6);
    float rx = fminf(luaL_optnumber(L, 7, 0), w / 2), ry = fminf(luaL_optnumber(L, 8, rx), h / 2);
    int n = 0;
    float *p = pts_reserve(L, 28);
    if (rx <= 0) {
        float square[8] = {x, y, x + w, y, x + w, y + h, x, y + h};
        memcpy(p, square, sizeof square); n = 4;
    } else {
        const float *c = circle_points(L, 24);
        float cx[4] = {x + w - rx, x + rx, x + rx, x + w - rx}, cy[4] = {y + h - ry, y + h - ry, y + ry, y + ry};
        for (int corner = 0; corner < 4; corner++) for (int k = 0; k <= 6; k++, n++) {
            const float *u = &c[2 * ((corner * 6 + k) % 24)];
            p[2 * n] = cx[corner] + u[0] * rx; p[2 * n + 1] = cy[corner] + u[1] * ry;
        }
    }
    shape(lua_toboolean(L, 1), n, lw);
    return 0;
}
static void quad4(const float *px, const float *py) {
    if (suppress_draw) return;
    unsigned col = pack4(cur_r, cur_g, cur_b, cur_a);
    VertC *v = col_reserve(6), q[4];
    for (int i = 0; i < 4; i++) {
        q[i].x = M[0] * px[i] + M[2] * py[i] + M[4]; q[i].y = M[1] * px[i] + M[3] * py[i] + M[5]; q[i].z = 0; q[i].color = col;
    }
    v[0] = q[0]; v[1] = q[1]; v[2] = q[2]; v[3] = q[0]; v[4] = q[2]; v[5] = q[3];
    nbc += 6;
}
static int l_fill_rect(lua_State *L) {
    float x = luaL_checknumber(L, 1), y = luaL_checknumber(L, 2), w = luaL_checknumber(L, 3), h = luaL_checknumber(L, 4);
    float px[4] = {x, x + w, x + w, x}, py[4] = {y, y, y + h, y + h};
    quad4(px, py); return 0;
}
/* love.graphics.points: points(x1, y1, ...), points({x1, y1, ...}) or points({{x, y [, r, g, b [, a]]}, ...}). A point is a square,
   point_size wide in local coords. One without a colour takes that of the point before it, the first one the current colour. */
static float point_size = 1;
static int l_point_size(lua_State *L) { point_size = luaL_checknumber(L, 1); return 0; }
static float point_field(lua_State *L, int i, int k, int n) {
    lua_rawgeti(L, i, k);
    if (!lua_isnumber(L, -1) && !(k == 6 && lua_isnil(L, -1))) return luaL_error(L, "value %d of point %d is not a number", k, n);
    float v = lua_isnil(L, -1) ? 1 : (float)lua_tonumber(L, -1);
    lua_pop(L, 1);
    return v;
}
static int l_points(lua_State *L) {
    int coloured = 0, n;
    if (lua_istable(L, 1)) { lua_rawgeti(L, 1, 1); coloured = lua_istable(L, -1); lua_settop(L, 1); }
    unsigned col = pack4(cur_r, cur_g, cur_b, cur_a);
    unsigned *cols = NULL;
    if (coloured) {
        /* the colours stay in the buffer behind the coordinates until everything is read: an error must leave no half batch */
        n = (int)lua_objlen(L, 1);
        float *p = pts_reserve(L, n + (n + 1) / 2);
        cols = (unsigned *)(p + 2 * n);
        for (int i = 0; i < n; i++) {
            lua_rawgeti(L, 1, i + 1);
            if (!lua_istable(L, 2)) return luaL_error(L, "point %d is not a table", i + 1);
            p[2 * i] = point_field(L, 2, 1, i + 1); p[2 * i + 1] = point_field(L, 2, 2, i + 1);
            lua_rawgeti(L, 2, 3);
            if (!lua_isnil(L, -1)) {
                float r = point_field(L, 2, 3, i + 1), g = point_field(L, 2, 4, i + 1), b = point_field(L, 2, 5, i + 1);
                col = pack4(r, g, b, point_field(L, 2, 6, i + 1));
            }
            cols[i] = col;
            lua_settop(L, 1);
        }
    } else n = pts_args(L, 1);
    if (suppress_draw || n < 1) return 0;
    VertC *v = col_reserve(n * 6);
    const float *p = pts;
    float m0 = M[0], m1 = M[1], m2 = M[2], m3 = M[3], m4 = M[4], m5 = M[5], h = point_size / 2;
    float ax = (m0 + m2) * h, ay = (m1 + m3) * h, bx = (m0 - m2) * h, by = (m1 - m3) * h;   /* centre to the corners (h, h) and (h, -h) */
    for (int i = 0; i < n; i++, v += 6) {
        float x = p[2 * i], y = p[2 * i + 1], sx = m0 * x + m2 * y + m4, sy = m1 * x + m3 * y + m5;
        put_quad(v, cols ? cols[i] : col, sx - ax, sy - ay, sx + bx, sy + by, sx + ax, sy + ay, sx - bx, sy - by);
    }
    nbc += n * 6;
    return 0;
}
/* native.draw_mesh(tex|nil, flat, mode, map|nil, first, last): LOVE's Mesh. `flat` holds 8 numbers per vertex
   (x, y, u, v, r, g, b, a; u and v in 0..1, colour in 0..1), `mode` is 1 fan, 2 strip, 3 triangles. `map` is an
   optional 1-based vertex map; first..last (1-based) picks the entries drawn. The vertex colour is multiplied by the
   current colour. A texture drawn here must be a single tile (up to 512x512); a larger one is not drawn. */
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
    float tw = t ? (float)t->w : 1, th = t ? (float)t->h : 1;
    int used = 0;
    for (int i = 0; i < n; i++) {
        int vi = first + i;
        if (has_map) { lua_rawgeti(L, 4, vi); vi = (int)lua_tointeger(L, -1); lua_pop(L, 1); }
        if (vi < 1 || vi > nverts) continue;
        int base = (vi - 1) * 8;
        float f[8];
        for (int k = 0; k < 8; k++) { lua_rawgeti(L, 2, base + k + 1); f[k] = (float)lua_tonumber(L, -1); lua_pop(L, 1); }
        VertT *q = &pv[used++];
        q->x = M[0] * f[0] + M[2] * f[1] + M[4]; q->y = M[1] * f[0] + M[3] * f[1] + M[5]; q->z = 0;
        q->u = f[2] * tw; q->v = f[3] * th;
        q->color = pack4(f[4] * cr, f[5] * cg, f[6] * cb, f[7] * ca);
    }
    int ntri = 0;
    if (used >= 3) ntri = (mode == 3) ? used / 3 : used - 2;
    if (ntri > 0) {
        if (t) {
            VertT *v = tex_reserve(&t->tiles[0], t->linear, ntri * 3);
            for (int i = 0; i < ntri; i++) {
                if (mode == 3) { v[3 * i] = pv[3 * i]; v[3 * i + 1] = pv[3 * i + 1]; v[3 * i + 2] = pv[3 * i + 2]; }
                else if (mode == 2) { v[3 * i] = pv[i]; v[3 * i + 1] = pv[i + 1]; v[3 * i + 2] = pv[i + 2]; }
                else { v[3 * i] = pv[0]; v[3 * i + 1] = pv[i + 1]; v[3 * i + 2] = pv[i + 2]; }
            }
            nbt += ntri * 3;
        } else {
            VertC *v = col_reserve(ntri * 3);
            for (int i = 0; i < ntri; i++) {
                int a, b, c;
                if (mode == 3) { a = 3 * i; b = 3 * i + 1; c = 3 * i + 2; } else if (mode == 2) { a = i; b = i + 1; c = i + 2; } else { a = 0; b = i + 1; c = i + 2; }
                v[3 * i].x = pv[a].x; v[3 * i].y = pv[a].y; v[3 * i].z = 0; v[3 * i].color = pv[a].color;
                v[3 * i + 1].x = pv[b].x; v[3 * i + 1].y = pv[b].y; v[3 * i + 1].z = 0; v[3 * i + 1].color = pv[b].color;
                v[3 * i + 2].x = pv[c].x; v[3 * i + 2].y = pv[c].y; v[3 * i + 2].z = 0; v[3 * i + 2].color = pv[c].color;
            }
            nbc += ntri * 3;
        }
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
static int l_begin(lua_State *L) {
    (void)L;
    trace("begin");
    sceGuStart(GU_DIRECT, gu_list);
    batch_reset();
    cur_target = NULL; suppress_draw = 0;
    bound_px = NULL; bound_clut = NULL; bound_linear = -1; tex_mode_on = 0;
    sceGuDisable(GU_TEXTURE_2D);   /* the GPU keeps the enable bit across frames: make it match tex_mode_on */
    sceGuScissor(0, 0, SCR_W, SCR_H);
    return 0;
}
/* native.canvas_new(w,h) -> tex | nil (no VRAM). RGBA8888, stride 512, usable as a texture with native.draw. */
static int l_canvas_new(lua_State *L) {
    int w = (int)luaL_checknumber(L, 1), h = (int)luaL_checknumber(L, 2);
    if (w < 1 || h < 1 || w > CANVAS_STRIDE || h > 512) { lua_pushnil(L); lua_pushstring(L, "canvas size must be 1..512"); return 2; }
    int ph = pow2ge(h);
    unsigned off = vram_alloc((unsigned)CANVAS_STRIDE * ph * 4);
    if (!off) { lua_pushnil(L); lua_pushstring(L, "out of VRAM"); return 2; }
    Tex *t = lua_newuserdata(L, sizeof(Tex)); memset(t, 0, sizeof *t);
    luaL_getmetatable(L, "balatro.tex"); lua_setmetatable(L, -2);
    t->w = w; t->h = h; t->ntx = t->nty = 1; t->linear = 0; t->vram_off = off;
    t->tiles = calloc(1, sizeof(Tile));
    if (!t->tiles) { t->vram_off = 0; vram_free(off); lua_pushnil(L); lua_pushstring(L, "out of memory"); return 2; }
    Tile *k = &t->tiles[0];
    k->w = w; k->h = h; k->pw = CANVAS_STRIDE; k->ph = ph; k->px = (uint32_t *)(VRAM_BASE + off);
    return 1;
}
static void target_scissor(void) {
    if (cur_target) sceGuScissor(0, 0, cur_target->w, cur_target->h); else sceGuScissor(0, 0, SCR_W, SCR_H);
}
/* native.canvas_set(tex|nil): redirect drawing to a canvas, or back to the screen */
static int l_canvas_set(lua_State *L) {
    flush_batch();
    Tex *t = lua_isnoneornil(L, 1) ? NULL : (Tex *)luaL_checkudata(L, 1, "balatro.tex");
    if (t && !t->vram_off) t = NULL;
    cur_target = t;
    if (t) sceGuDrawBufferList(GU_PSM_8888, (void *)(uintptr_t)t->vram_off, CANVAS_STRIDE);
    else sceGuDrawBufferList(GU_PSM_8888, (void *)(uintptr_t)screen_draw_off, 512);
    target_scissor();
    bound_px = NULL;                      /* the canvas just rendered must be re-flushed in the texture cache */
    return 0;
}
/* native.canvas_pixel(tex, x, y) -> r,g,b,a (0..255): CPU read of canvas VRAM (uncached mirror). Only valid after the
   frame's GE work finished, i.e. after end_frame (love.graphics.present). Debug / ImageData:getPixel. */
static int l_canvas_pixel(lua_State *L) {
    Tex *t = (Tex *)luaL_checkudata(L, 1, "balatro.tex");
    int x = (int)luaL_checknumber(L, 2), y = (int)luaL_checknumber(L, 3);
    if (!t->vram_off || x < 0 || y < 0 || x >= t->w || y >= t->h) return 0;
    uint32_t c = *(volatile uint32_t *)(0x44000000u + t->vram_off + ((unsigned)y * CANVAS_STRIDE + x) * 4);
    lua_pushinteger(L, c & 255); lua_pushinteger(L, c >> 8 & 255); lua_pushinteger(L, c >> 16 & 255); lua_pushinteger(L, c >> 24);
    return 4;
}
static int l_suppress(lua_State *L) { flush_batch(); suppress_draw = lua_toboolean(L, 1); return 0; }

void idle_collect(lua_State *L, unsigned vcount);   /* idlegc.c */
static int l_clear(lua_State *L) { trace("clear");
    flush_batch();
    if (cur_target) {   /* sceGuClear always clears 480x272: overwrite the canvas with a no-blend rect instead */
        unsigned col = pack_color(L, 1);
        VertC *v = sceGuGetMemory(4 * sizeof(VertC));
        float w = (float)cur_target->w, h = (float)cur_target->h;
        float xs[4] = {0, w, w, 0}, ys[4] = {0, 0, h, h};
        for (int i = 0; i < 4; i++) { v[i].x = xs[i]; v[i].y = ys[i]; v[i].z = 0; v[i].color = col; }
        poly_begin(); sceGuDisable(GU_BLEND);
        sceGuStencilFunc(GU_ALWAYS, col >> 24, 0xFF);          /* stencil/alpha := requested alpha */
        sceGuDrawArray(GU_TRIANGLE_FAN, GU_COLOR_8888 | GU_VERTEX_32BITF | GU_TRANSFORM_2D, 4, 0, v);
        sceGuStencilFunc(GU_ALWAYS, 0xFF, 0xFF);
        sceGuEnable(GU_BLEND);
        return 0;
    }
    if (flip_pending) idle_collect(L, flip_vcount);
    wait_flip();
    sceGuClearColor(pack_color(L, 1));
    sceGuClear(GU_COLOR_BUFFER_BIT);
    return 0;
}
static int l_end(lua_State *L) {
    trace("finish");
    flush_batch();
    if (cur_target) { cur_target = NULL; sceGuDrawBufferList(GU_PSM_8888, (void *)(uintptr_t)screen_draw_off, 512); target_scissor(); }
    sceGuFinish(); trace("sync");
    sceGuSync(0, 0);
    trace("vblank");
    wait_flip();   /* a frame that drew nothing: at most one flip in flight */
    trace("swap");
    sceGuSwapBuffers();
    flip_vcount = sceDisplayGetVcount(); flip_pending = 1;   /* read after the flip: a vblank in between only costs a wait */
    screen_draw_off = screen_draw_off ? 0 : 0x88000;
    frame_no++;
    host_frame_end();
    return 0;
}
/* native.screen_rgba() -> 480*272*4 bytes (R, G, B, 255): the frame end_frame finished last, read from the uncached
   VRAM mirror. The swap has made that buffer the displayed one, so the display driver names it. */
static int l_screen_rgba(lua_State *L) {
    void *top = NULL; int bw = 0, fmt = 0;
    if (sceDisplayGetFrameBuf(&top, &bw, &fmt, PSP_DISPLAY_SETBUF_NEXTFRAME) != 0 || !top || bw < SCR_W) { lua_pushnil(L); return 1; }
    const volatile uint32_t *src = (const volatile uint32_t *)(((uintptr_t)top & 0x1FFFFFFFu) | 0x40000000u);
    luaL_Buffer b; luaL_buffinit(L, &b);
    uint32_t row[480];
    for (int y = 0; y < 272; y++) {
        for (int x = 0; x < 480; x++) row[x] = src[y * bw + x] | 0xFF000000u;
        luaL_addlstring(&b, (const char *)row, sizeof row);
    }
    luaL_pushresult(&b);
    return 1;
}
static int l_scissor(lua_State *L) { trace("scissor");
    flush_batch();
    if (lua_isnoneornil(L, 1)) { target_scissor(); return 0; }
    int x = (int)luaL_checknumber(L, 1), y = (int)luaL_checknumber(L, 2), w = (int)luaL_checknumber(L, 3), h = (int)luaL_checknumber(L, 4);
    if (x < 0) { w += x; x = 0; } if (y < 0) { h += y; y = 0; }
    if (w < 0) w = 0; if (h < 0) h = 0;
    sceGuScissor(x, y, w, h);
    return 0;
}
static int l_blend(lua_State *L) { trace("blend");
    flush_batch();
    int m = (int)luaL_checkinteger(L, 1);
    if (m == 1) sceGuBlendFunc(GU_ADD, GU_SRC_ALPHA, GU_FIX, 0, 0xFFFFFFFF);
    else if (m == 2) sceGuBlendFunc(GU_ADD, GU_DST_COLOR, GU_FIX, 0, 0);
    else sceGuBlendFunc(GU_ADD, GU_SRC_ALPHA, GU_ONE_MINUS_SRC_ALPHA, 0, 0);
    return 0;
}

/* -------------------------------------------------------------------- fonts */
#define GLYPH_HASH 8192   /* of a font file; an image font has as many places as it needs */
#define GLYPH_MAX 40   /* largest size glyphs are rasterized at; larger text is stretched from it */
/* One entry per character and raster size. The advance is in pixels of the font's own size, the bitmap in raster pixels; size 0
   has no bitmap. In an image font every glyph has size 0 and u, v, w, h is its place in the image; page is then the tile that
   holds all of it, GLYPH_SPLIT when it lies on several, or -1 when nothing of it is visible. */
#define GLYPH_SPLIT 0x7FFF
typedef struct Glyph { unsigned key; float adv; short xoff, yoff, w, h, u, v, page; } Glyph;
typedef struct { Tile tile; int cx, cy, rowh; } Page;
#define KERN_HASH 1024   /* kern_adv takes 10 bits of its hash */
typedef struct { int a, b; float k; } Kern;   /* b 0: free */
typedef struct Font {
    unsigned char *data; stbtt_fontinfo info;
    float size, lscale, ascent, descent, lineh, line1;   /* lineh: the step to the next line, line1 without setLineHeight */
    const Tex *image;                                     /* an image font; its environment keeps the texture alive */
    int hash, shift;                                      /* places in glyphs, and 32 minus the bits of that */
    Page *pages; int npages; Glyph *glyphs; Kern *kern;   /* kern NULL: the font has no kerning, or no memory */
} Font;

static int font_gc(lua_State *L) {
    Font *f = luaL_checkudata(L, 1, "balatro.font");
    for (int i = 0; i < f->npages; i++) free(f->pages[i].tile.px);
    free(f->pages); free(f->glyphs); free(f->kern); free(f->data); f->pages = NULL; f->glyphs = NULL; f->kern = NULL; f->data = NULL;
    return 0;
}
static int l_font_load(lua_State *L) { trace("fontload");
    const char *path = luaL_checkstring(L, 1);
    float size = luaL_checknumber(L, 2);
    FILE *fp = fopen(path, "rb");
    if (!fp) { lua_pushnil(L); lua_pushfstring(L, "cannot open %s", path); return 2; }
    fseek(fp, 0, SEEK_END); long len = ftell(fp); fseek(fp, 0, SEEK_SET);
    Font *f = lua_newuserdata(L, sizeof(Font)); memset(f, 0, sizeof *f);
    luaL_getmetatable(L, "balatro.font"); lua_setmetatable(L, -2);
    f->data = malloc(len);
    if (!f->data || fread(f->data, 1, len, fp) != (size_t)len) { fclose(fp); lua_pushnil(L); lua_pushstring(L, "read error"); return 2; }
    fclose(fp);
    if (!stbtt_InitFont(&f->info, f->data, stbtt_GetFontOffsetForIndex(f->data, 0))) { lua_pushnil(L); lua_pushstring(L, "bad font"); return 2; }
    f->lscale = stbtt_ScaleForPixelHeight(&f->info, size);
    f->size = size;
    int a, d, g; stbtt_GetFontVMetrics(&f->info, &a, &d, &g);
    f->ascent = a * f->lscale; f->descent = d * f->lscale; f->lineh = f->line1 = (a - d + g) * f->lscale;
    f->hash = GLYPH_HASH; f->shift = 19;
    f->glyphs = calloc(GLYPH_HASH, sizeof(Glyph));
    if (!f->glyphs) { lua_pushnil(L); lua_pushstring(L, "out of memory"); return 2; }
    if (f->info.kern || f->info.gpos) f->kern = calloc(KERN_HASH, sizeof(Kern));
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
static Glyph *font_glyph_find(Font *f, int cp, int q) {
    unsigned key = GLYPH_KEY(cp, q), h = GLYPH_SLOT(f, key);
    for (int probe = 0; probe < f->hash; probe++, h = (h + 1) & (f->hash - 1)) {
        Glyph *g = &f->glyphs[h];
        if (g->key == key) return g;
        if (!g->key) {
            if (f->image) return NULL;
            g->key = key; g->page = -1;
            int adv, lsb; stbtt_GetCodepointHMetrics(&f->info, cp, &adv, &lsb);
            g->adv = adv * f->lscale;
            if (!q) return g;
            float rs = stbtt_ScaleForPixelHeight(&f->info, q);
            int x0, y0, x1, y1; stbtt_GetCodepointBitmapBox(&f->info, cp, rs, rs, &x0, &y0, &x1, &y1);
            int bw = x1 - x0, bh = y1 - y0;
            if (bw > 0 && bh > 0 && bw + 2 <= TILE_MAX && bh + 2 <= TILE_MAX) {
                Page *p = f->npages ? &f->pages[f->npages - 1] : font_new_page(f);
                if (!p) return g;   /* out of memory: the glyph keeps its width and draws nothing */
                if (p->cx + bw + 1 > TILE_MAX) { p->cx = 1; p->cy += p->rowh + 1; p->rowh = 0; }
                if (p->cy + bh + 1 > TILE_MAX) { p = font_new_page(f); if (!p) return g; }
                unsigned char *bm = malloc(bw * bh);
                if (!bm) return g;
                stbtt_MakeCodepointBitmap(&f->info, bm, bw, bh, bw, rs, rs, cp);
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
/* Looking a pair up in the font walks its tables, so each pair is kept, in one of two places. */
static float kern_find(Font *f, Kern *k, Kern *other, int a, int b) {
    if (other->a == a && other->b == b) return other->k;
    if (k->b && !other->b) k = other;
    k->a = a; k->b = b; k->k = stbtt_GetCodepointKernAdvance(&f->info, a, b) * f->lscale;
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

static int l_font_width(lua_State *L) { trace("fwidth");
    Font *f = luaL_checkudata(L, 1, "balatro.font");
    const unsigned char *s = (const unsigned char *)luaL_checkstring(L, 2);
    float w = 0, best = 0; int prev = 0;
    while (*s) {
        int cp = utf8_next(&s);
        if (cp == '\n') { if (w > best) best = w; w = 0; prev = 0; continue; }
        w = pen_add(f, w, &prev, cp);
    }
    lua_pushnumber(L, w > best ? w : best);
    return 1;
}
static int l_font_has(lua_State *L) {
    Font *f = luaL_checkudata(L, 1, "balatro.font");
    const unsigned char *s = (const unsigned char *)luaL_checkstring(L, 2);
    while (*s) {
        int cp = utf8_next(&s);
        if (f->image ? cp != '\n' && !font_glyph(f, cp, 0) : !stbtt_FindGlyphIndex(&f->info, cp)) { lua_pushboolean(L, 0); return 1; }
    }
    lua_pushboolean(L, 1); return 1;
}
/* native.font_image(tex, glyphs, extra) -> a font, or nil, the glyphs in the image and those in the string when they differ. The top
   row of the image separates the glyphs: its first pixel is the colour of the gaps. `extra` pixels follow each glyph. */
static int l_font_image(lua_State *L) {
    Tex *t = luaL_checkudata(L, 1, "balatro.tex");
    const char *glyphs = luaL_checkstring(L, 2);
    float extra = luaL_checknumber(L, 3);
    if (!tex_readable(t, 0, 0)) return luaL_argerror(L, 1, "an image with pixels expected");
    int wanted = 0, found = 0, bits = 4;
    for (const unsigned char *s = (const unsigned char *)glyphs; *s; wanted++) utf8_next(&s);
    while ((1 << bits) < wanted * 2) bits++;
    Font *f = lua_newuserdata(L, sizeof(Font)); memset(f, 0, sizeof *f);
    luaL_getmetatable(L, "balatro.font"); lua_setmetatable(L, -2);
    f->hash = 1 << bits; f->shift = 32 - bits;
    f->glyphs = calloc(f->hash, sizeof(Glyph));
    if (!f->glyphs) return luaL_error(L, "not enough memory for an image font");
    f->image = t; f->size = f->ascent = f->lineh = f->line1 = t->h;
    lua_createtable(L, 1, 0); lua_pushvalue(L, 1); lua_rawseti(L, -2, 1); lua_setfenv(L, -2);
    const unsigned char *s = (const unsigned char *)glyphs;
    unsigned gap = eng_tex_at(t, 0, 0);
    for (int x = 0; x < t->w; ) {
        if (eng_tex_at(t, x, 0) == gap) { x++; continue; }
        int start = x, seen = 0;
        for (; x < t->w && eng_tex_at(t, x, 0) != gap; x++)
            for (int y = 0; y < t->h && !seen; y++) seen = eng_tex_at(t, x, y) >> 24 != 0;
        found++;
        if (!*s) continue;
        unsigned key = GLYPH_KEY(utf8_next(&s), 0), h = GLYPH_SLOT(f, key);
        while (f->glyphs[h].key && f->glyphs[h].key != key) h = (h + 1) & (f->hash - 1);
        Glyph *g = &f->glyphs[h];
        g->key = key; g->adv = x - start + extra; g->u = start; g->v = 0; g->w = x - start; g->h = t->h;
        g->page = !seen ? -1 : t->nty == 1 && start / TILE_MAX == (x - 1) / TILE_MAX ? start / TILE_MAX : GLYPH_SPLIT;
    }
    if (found == wanted) return 1;
    lua_pushnil(L); lua_pushinteger(L, found); lua_pushinteger(L, wanted);
    return 3;
}
/* native.font_line_height(font, factor): the step from line to line, for text that breaks at "\n" */
static int l_font_line_height(lua_State *L) {
    Font *f = luaL_checkudata(L, 1, "balatro.font");
    f->lineh = f->line1 * (float)luaL_checknumber(L, 2);
    return 0;
}
/* How glyphs go to the screen under a matrix. They are rasterized at the size they are drawn at. Upright text then maps one texel
   to one pixel, on whole pixels; turned, stretched or very large text is filtered. */
typedef struct { float m[6]; unsigned color; int size, crisp, tw, th; float k; } Pen;
static void pen_set(Pen *p, const Font *f, const float *m, unsigned color) {
    p->tw = cur_target ? cur_target->w : SCR_W; p->th = cur_target ? cur_target->h : SCR_H;
    if (f->image) {
        memcpy(p->m, m, sizeof p->m); p->color = color; p->size = 0; p->k = 1;
        p->crisp = m[0] == 1 && m[1] == 0 && m[2] == 0 && m[3] == 1;
        return;
    }
    float sx = sqrtf(m[0] * m[0] + m[1] * m[1]), sy = sqrtf(m[2] * m[2] + m[3] * m[3]), px = f->size * sy;
    int q = glyph_size(px);
    memcpy(p->m, m, sizeof p->m); p->color = color; p->size = q; p->k = f->size / q;
    p->crisp = m[0] > 0 && m[3] > 0 && fabsf(m[1]) < 0.02f * sx && fabsf(m[2]) < 0.02f * sy
        && fabsf(sx - sy) < 0.06f * sy && fabsf(px - q) <= 0.06f * px + 0.5f;
}
/* the glyph's corners at v, or 0: it is off the target or has no picture */
static inline int crisp_at(const Pen *p, const Glyph *g, float pen, float base, int *left, int *top) {
    float fx = p->m[0] * pen + p->m[2] * base + p->m[4] + 0.5f, fy = p->m[1] * pen + p->m[3] * base + p->m[5] + 0.5f;
    if (g->page < 0 || !(fx > -1024 && fx < 1024 && fy > -1024 && fy < 1024)) return 0;
    int x = (int)fx, y = (int)fy;   /* floor: whole pixels */
    x += g->xoff - (fx < x); y += g->yoff - (fy < y);
    *left = x; *top = y;
    return x < p->tw && y < p->th && x + g->w > 0 && y + g->h > 0;
}
static inline void crisp_put(VertG *v, const Glyph *g, unsigned color, int x, int y) {
    int u0 = g->u, v0 = g->v, w = g->w, h = g->h;
    v[0].u = u0; v[0].v = v0; v[0].color = color; v[0].x = x; v[0].y = y; v[0].z = 0;
    v[1].u = u0 + w; v[1].v = v0 + h; v[1].color = color; v[1].x = x + w; v[1].y = y + h; v[1].z = 0;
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
    crisp_put(r->v, g, p->color, x, y);
    r->v += 2;
}
static inline void row_end(const Row *r) { if (r->v) nbg = r->v - bg; }
static void put_filtered(const Pen *p, const Font *f, const Glyph *g, float pen, float base) {
    if (g->page < 0) return;
    float x = pen + g->xoff * p->k, y = base + g->yoff * p->k;
    emit_quad(&f->pages[g->page].tile, 1, g->u, g->v, g->u + g->w, g->v + g->h, x, y, x + g->w * p->k, y + g->h * p->k, p->m, p->color);
}
/* A glyph of an image font. At its own size and on whole pixels it is a sprite like those above, otherwise a part of the image. */
static void put_image(const Pen *p, const Font *f, const Glyph *g, float pen, float base) {
    const Tex *t = f->image;
    if (g->page < 0 || !t->tiles) return;
    float top = base - g->h, fx = p->m[4] + pen, fy = p->m[5] + top;
    if (p->crisp && g->page != GLYPH_SPLIT && fx > -8192 && fx < 8192 && fy > -8192 && fy < 8192) {
        int x = (int)fx, y = (int)fy;
        if (x >= p->tw || y >= p->th || x + g->w < 0 || y + g->h < 0) return;
        if (x == fx && y == fy) {
            const Tile *k = &t->tiles[g->page];
            VertG *v = glyph_reserve(k);
            crisp_put(v, g, p->color, x, y);
            v[0].u -= k->x0; v[1].u -= k->x0;
            nbg += 2;
            return;
        }
    }
    float rect[4] = { g->u, g->v, g->w, g->h }, m[6];
    memcpy(m, p->m, sizeof m);
    m[4] += m[0] * pen + m[2] * top; m[5] += m[1] * pen + m[3] * top;
    eng_draw_region(t, rect, m, p->color);
}
/* one or more lines of text; m places the top left of the first */
static void draw_text(Font *f, const unsigned char *s, const float *m, unsigned col) {
    float pen = 0, base = f->ascent; int prev = 0;
    Pen p; pen_set(&p, f, m, col);
    if (f->image) {
        while (*s) {
            int cp = utf8_next(&s);
            if (cp == '\n') { pen = 0; base += f->lineh; continue; }
            Glyph *g = font_glyph(f, cp, 0); if (!g) continue;
            put_image(&p, f, g, pen, base);
            pen += g->adv;
        }
        return;
    }
    if (p.crisp) {
        const Pen c = p; Row r = { NULL, NULL, -1 };
        while (*s) {
            int cp = utf8_next(&s);
            if (cp == '\n') { pen = 0; base += f->lineh; prev = 0; continue; }
            Glyph *g = font_glyph(f, cp, c.size); if (!g) continue;
            pen += kern_adv(f, prev, cp); prev = cp;
            row_put(&r, &c, f, g, pen, base);
            pen += g->adv;
        }
        row_end(&r);
        return;
    }
    while (*s) {
        int cp = utf8_next(&s);
        if (cp == '\n') { pen = 0; base += f->lineh; prev = 0; continue; }
        Glyph *g = font_glyph(f, cp, p.size); if (!g) continue;
        pen += kern_adv(f, prev, cp); prev = cp;
        put_filtered(&p, f, g, pen, base);
        pen += g->adv;
    }
}
/* ---- for text.c */
Font *eng_font(lua_State *L, int arg) { return luaL_checkudata(L, arg, "balatro.font"); }
void eng_font_lines(const Font *f, float *ascent, float *height) { *ascent = f->ascent; *height = f->lineh; }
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
/* native.font_draw(font, str, x,y,r,sx,sy,ox,oy, lx,ly, [cr,cg,cb,ca]) ; origin = top-left of the text line.
   lx,ly offset the pen in local space; cr..ca multiply the current colour (coloured text). */
static int l_font_draw(lua_State *L) {
    if (suppress_draw) return 0;
    trace("fdraw");
    Font *f = luaL_checkudata(L, 1, "balatro.font");
    const unsigned char *s = (const unsigned char *)luaL_checkstring(L, 2);
    float m[6]; compose_args(L, 3, m);
    float lx = luaL_optnumber(L, 10, 0), ly = luaL_optnumber(L, 11, 0);
    m[4] += m[0] * lx + m[2] * ly; m[5] += m[1] * lx + m[3] * ly;
    draw_text(f, s, m, pack4(cur_r * luaL_optnumber(L, 12, 1), cur_g * luaL_optnumber(L, 13, 1), cur_b * luaL_optnumber(L, 14, 1), cur_a * luaL_optnumber(L, 15, 1)));
    return 0;
}

/* native.print_object(other) returns love.graphics.print: a string or a number in the font given to native.print_font goes
   straight to the glyphs; other(...) prints anything else, and everything while there is no such font. */
static Font *print_font = NULL; static int print_ref = LUA_NOREF;
static int l_print_font(lua_State *L) {
    Font *f = lua_isnoneornil(L, 1) ? NULL : luaL_checkudata(L, 1, "balatro.font");
    luaL_unref(L, LUA_REGISTRYINDEX, print_ref); print_ref = LUA_NOREF;
    if (f) { lua_pushvalue(L, 1); print_ref = luaL_ref(L, LUA_REGISTRYINDEX); }
    print_font = f;
    return 0;
}
static int print_any(lua_State *L) {
    if (!print_font || !lua_isstring(L, 1)) {
        int n = lua_gettop(L);
        lua_pushvalue(L, lua_upvalueindex(1)); lua_insert(L, 1);
        lua_call(L, n, 0);
        return 0;
    }
    if (suppress_draw) return 0;
    float m[6]; compose_args(L, 2, m);
    draw_text(print_font, (const unsigned char *)lua_tostring(L, 1), m, pack4(cur_r, cur_g, cur_b, cur_a));
    return 0;
}
static int l_print_object(lua_State *L) {
    luaL_checktype(L, 1, LUA_TFUNCTION);
    lua_settop(L, 1);
    lua_pushcclosure(L, print_any, 1);
    return 1;
}

/* ---- word wrap. Words are joined by one space; a word wider than the limit keeps a line of its own. */
static int is_blank(int c) { return c == ' ' || (c >= '\t' && c <= '\r'); }
int eng_is_blank(int c) { return is_blank(c); }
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
    char *out = line_buf; float w = 0; int prev = 0;
    for (;;) {
        while (*s != '\n' && is_blank(*s)) s++;
        if (!*s || *s == '\n') break;
        int p = prev; float grown = out == line_buf ? 0 : pen_add(f, w, &p, ' ');
        const unsigned char *e = s;
        while (*e && !is_blank(*e)) grown = pen_add(f, grown, &p, utf8_next(&e));
        if (out != line_buf) {
            if (grown > limit) { *out = 0; *width = w; return s; }
            *out++ = ' ';
        }
        memcpy(out, s, e - s); out += e - s;
        w = grown; prev = p; s = e;
    }
    *out = 0; *width = w;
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
/* native.font_printf(font, text, limit, align, line height, x,y,r,sx,sy,ox,oy): align "center", "right", or anything else for left */
static int l_font_printf(lua_State *L) {
    if (suppress_draw) return 0;
    Font *f = luaL_checkudata(L, 1, "balatro.font");
    const unsigned char *s = wrap_begin(L, 2);
    float limit = luaL_checknumber(L, 3), lh = luaL_checknumber(L, 5), w;
    const char *align = luaL_optstring(L, 4, "left");
    float m[6]; compose_args(L, 6, m);
    unsigned col = pack4(cur_r, cur_g, cur_b, cur_a);
    for (int n = 0; s; n++) {
        s = wrap_line(f, s, limit, &w);
        float dx = !strcmp(align, "center") ? (limit - w) / 2 : !strcmp(align, "right") ? limit - w : 0, dy = n * lh;
        float at[6] = {m[0], m[1], m[2], m[3], m[4] + m[0] * dx + m[2] * dy, m[5] + m[1] * dx + m[3] * dy};
        draw_text(f, (const unsigned char *)line_buf, at, col);
    }
    return 0;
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
static int l_sleep(lua_State *L) { trace("sleep"); double s = luaL_checknumber(L, 1); if (s > 0) sceKernelDelayThread((SceUInt)(s * 1e6)); return 0; }
static int l_palette(lua_State *L) { use_palette = lua_toboolean(L, 1); return 0; }
static int l_texmem(lua_State *L) { lua_pushinteger(L, (lua_Integer)tex_bytes_total); return 1; }
static int l_mem(lua_State *L) { lua_pushinteger(L, sceKernelTotalFreeMemSize()); lua_pushinteger(L, sceKernelMaxFreeMemSize()); return 2; }
// The C heap (PSP_HEAP_SIZE_KB) holds Lua, textures and stdio buffers; sceKernel*FreeMemSize only sees what is left
// outside it. Returns the bytes malloc has handed out and the bytes it has taken from the heap block so far.
static int l_heap(lua_State *L) {
    struct mallinfo mi = mallinfo();
    lua_pushinteger(L, (lua_Integer)mi.uordblks); lua_pushinteger(L, (lua_Integer)mi.arena); return 2;
}
static int l_cpu(lua_State *L) { int mhz = (int)luaL_checkinteger(L, 1); scePowerSetClockFrequency(mhz, mhz, mhz / 2); return 0; }
static int l_exit_wanted(lua_State *L) { lua_pushboolean(L, host_exit_wanted()); return 1; }
static int l_exit(lua_State *L) { (void)L; sceKernelExitGame(); return 0; }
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
    lua_pushstring(L, S_ISDIR(st.st_mode) ? "directory" : "file");
    lua_pushnumber(L, (lua_Number)st.st_size); lua_pushnumber(L, (lua_Number)st.st_mtime);
    return 3;
}
static int l_mkdir(lua_State *L) { lua_pushboolean(L, mkdir(luaL_checkstring(L, 1), 0777) == 0); return 1; }
static int l_remove(lua_State *L) {
    const char *p = luaL_checkstring(L, 1);
    lua_pushboolean(L, remove(p) == 0 || rmdir(p) == 0); return 1;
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
static int l_deflate(lua_State *L) { trace("deflate");
    size_t n; const char *s = luaL_checklstring(L, 1, &n);
    int level = luaL_optinteger(L, 2, -1);
    if (level < 0 || level > 9) level = Z_DEFAULT_COMPRESSION;
    uLongf cap = compressBound(n); unsigned char *out = malloc(cap);
    if (!out) return luaL_error(L, "not enough memory");
    if (compress2(out, &cap, (const Bytef *)s, n, level) != Z_OK) { free(out); lua_pushnil(L); return 1; }
    lua_pushlstring(L, (char *)out, cap); free(out); return 1;
}
static int l_inflate(lua_State *L) { trace("inflate");
    size_t n; const char *s = luaL_checklstring(L, 1, &n);
    z_stream z; memset(&z, 0, sizeof z);
    if (inflateInit(&z) != Z_OK) { lua_pushnil(L); return 1; }
    size_t cap = n * 4 + 1024, len = 0; unsigned char *out = malloc(cap);
    if (!out) { inflateEnd(&z); return luaL_error(L, "not enough memory"); }
    z.next_in = (Bytef *)s; z.avail_in = n; int r;
    do {
        if (len == cap) {
            unsigned char *grown = realloc(out, cap * 2);
            if (!grown) { free(out); inflateEnd(&z); return luaL_error(L, "not enough memory"); }
            out = grown; cap *= 2;
        }
        z.next_out = out + len; z.avail_out = cap - len;
        r = inflate(&z, Z_NO_FLUSH);
        len = cap - z.avail_out;
    } while (r == Z_OK);
    inflateEnd(&z);
    if (r != Z_STREAM_END) { free(out); lua_pushnil(L); return 1; }
    lua_pushlstring(L, (char *)out, len); free(out); return 1;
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

static const luaL_Reg funcs[] = {
    {"image_load", l_image_load}, {"image_from_rgba", l_image_from_rgba}, {"tex_filter", l_tex_filter}, {"tex_pixel", l_tex_pixel}, {"draw", l_draw}, {"polygon", l_polygon}, {"polyline", l_polyline}, {"ellipse", l_ellipse}, {"arc", l_arc}, {"round_rect", l_round_rect},
    {"fill_rect", l_fill_rect}, {"points", l_points}, {"point_size", l_point_size}, {"draw_mesh", l_draw_mesh}, {"b64encode", l_b64encode}, {"b64decode", l_b64decode}, {"set_color", l_set_color}, {"get_color", l_get_color}, {"push", l_push}, {"pop", l_pop},
    {"prep_draw", l_prep_draw}, {"origin", l_origin}, {"reset_stack", l_reset_stack}, {"translate", l_translate}, {"scale", l_scale}, {"rotate", l_rotate},
    {"stack_depth", l_stack_depth}, {"shear", l_shear}, {"get_matrix", l_get_matrix}, {"set_matrix", l_set_matrix}, {"mul_matrix", l_mul_matrix}, {"transform_point", l_transform_point}, {"inverse_transform_point", l_inverse_transform_point},
    {"begin_frame", l_begin}, {"clear", l_clear}, {"end_frame", l_end}, {"scissor", l_scissor}, {"blend", l_blend},
    {"font_load", l_font_load}, {"font_image", l_font_image}, {"font_line_height", l_font_line_height}, {"font_width", l_font_width}, {"font_has", l_font_has}, {"font_draw", l_font_draw}, {"print_object", l_print_object}, {"print_font", l_print_font}, {"font_wrap", l_font_wrap}, {"font_printf", l_font_printf},
    {"pad", l_pad}, {"time", l_time}, {"sleep", l_sleep}, {"mem", l_mem}, {"heap", l_heap}, {"tex_mem", l_texmem}, {"canvas_new", l_canvas_new}, {"canvas_set", l_canvas_set}, {"suppress", l_suppress}, {"canvas_pixel", l_canvas_pixel}, {"palette", l_palette}, {"cpu", l_cpu}, {"fpu_traps", l_fpu_traps}, {"exit", l_exit},
    {"listdir", l_listdir}, {"stat", l_stat}, {"mkdir", l_mkdir}, {"remove", l_remove},
    {"png_encode", l_png_encode}, {"screen_rgba", l_screen_rgba}, {"exit_wanted", l_exit_wanted}, {"deflate", l_deflate}, {"inflate", l_inflate}, {NULL, NULL}
};
void audio_register(lua_State *L);
void hash_register(lua_State *L);
void filejob_register(lua_State *L);
void sprite_register(lua_State *L);
void particles_register(lua_State *L);
void text_register(lua_State *L);
void pixels_register(lua_State *L);
void noise_register(lua_State *L);
void mathobj_register(lua_State *L);
#ifdef GAME_BALATRO
int balatro_open(lua_State *L);
#endif
int luaopen_native(lua_State *L) {
    luaL_newmetatable(L, "balatro.tex"); lua_pushcfunction(L, tex_gc); lua_setfield(L, -2, "__gc"); lua_pop(L, 1);
    luaL_newmetatable(L, "balatro.font"); lua_pushcfunction(L, font_gc); lua_setfield(L, -2, "__gc"); lua_pop(L, 1);
    luaL_register(L, "native", funcs);
    audio_register(L);
    hash_register(L);
    filejob_register(L);
    sprite_register(L);
    particles_register(L);
    text_register(L);
    pixels_register(L);
    noise_register(L);
    mathobj_register(L);
#ifdef GAME_BALATRO
    balatro_open(L);
#endif
    return 1;
}
