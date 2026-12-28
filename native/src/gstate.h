/* What gstate.c needs from the renderer in engine.c. */
#ifndef GSTATE_H
#define GSTATE_H
/* The arguments of sceGuBlendFunc, and what the mode does to the alpha of a canvas: keeps_alpha leaves it, and with cuts a pixel of
   alpha 0 draws nothing. */
typedef struct { int op, src, dst; unsigned src_fix, dst_fix; int keeps_alpha, cuts; } EngBlend;
void eng_blend(const EngBlend *b);
/* The stencil of the screen, or of a canvas set with one, where "increment" and "decrement" step from the greatest value there is. func and op as sceGuStencilFunc and sceGuStencilOp take them; writes: only the stencil changes. */
typedef struct { int func, value, op, writes; } EngStencil;
void eng_stencil(lua_State *L, const EngStencil *s, int clear);   /* clear: the value the whole stencil gets first, or -1 */
int eng_no_stencil(void);           /* the canvas that is drawn to was set without one */
void eng_scissor(const int *box);   /* x, y, w, h, or NULL for the whole target. All of these end the current batch. */
#endif
