/* What gstate.c needs from the renderer in engine.c. */
#ifndef GSTATE_H
#define GSTATE_H
typedef struct { int op, src, dst; unsigned src_fix, dst_fix; } EngBlend;   /* the arguments of sceGuBlendFunc */
void eng_blend(const EngBlend *b);
void eng_scissor(const int *box);   /* x, y, w, h, or NULL for the whole target. Both end the current batch. */
#endif
