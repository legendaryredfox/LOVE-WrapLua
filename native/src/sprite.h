/* What sprite.c needs from the renderer in engine.c. A matrix is 6 floats: x' = m0*x + m2*y + m4, y' = m1*x + m3*y + m5. */
#ifndef SPRITE_H
#define SPRITE_H
#include <stdint.h>
struct Tex;
void eng_tex_size(const struct Tex *t, float *w, float *h);         /* in units, which a canvas may have fewer pixels than */
unsigned eng_color(float r, float g, float b, float a);             /* the current colour times these, packed */
void eng_local(lua_State *L, int arg, float *m);                    /* mathobj.c: the matrix of the arguments x, y, r, sx, sy, ox, oy, kx, ky, or of a Transform */
void eng_place(lua_State *L, int arg, float *m);                    /* the same under the current transform */
void eng_draw_region(const struct Tex *t, const float *rect, const float *m, unsigned color);   /* rect: x, y, w, h in the texture */
void eng_count_sprites(int n);                                        /* for native.draw_calls */
/* for pixels.c: a pixel of a texture that is not a canvas, 0 outside; and a new texture on the stack, or 0 and nothing */
unsigned eng_tex_at(const struct Tex *t, int x, int y);
int eng_canvas_read(const struct Tex *t, int x, int y, int w, int h, uint32_t *to);   /* 0: not a canvas */
int eng_tex_new(lua_State *L, unsigned char *rgba, int w, int h);
int eng_tex_unpack(lua_State *L, int at);                /* a copy that eng_tex_write can write to, or 0 and nothing */
void eng_tex_write(struct Tex *t, int x, int y, int w, int h, const uint32_t *from);
#ifdef LUAFIELD_H
struct Tex *eng_tex_of(const Table *object);                          /* sprite.c: the texture of an Image or Canvas, or NULL */
void eng_quad_rect(lua_State *L, const Table *quad, int arg, float *rect);   /* sprite.c: its viewport; arg is for the error */
#endif
/* for mathobj.c: the current transform times this matrix, or this matrix in its place */
void eng_transform(const float *m, int replace);
float eng_base_scale(void);   /* pixels of the target to a unit where nothing is scaled: not 1 when the game's window is not of the size of the screen */
#endif
