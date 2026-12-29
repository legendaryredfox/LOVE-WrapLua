/* What engine.c needs from shader.c: the shader that is set, as a function from one colour to another. */
#ifndef SHADER_H
#define SHADER_H
#include <stdint.h>
struct Tex;
typedef struct Shader Shader;
extern const Shader *shader_now;                 /* NULL without one */
int shader_cuts(void);                           /* it leaves pixels out, which get alpha 0 */
int shader_mixed(void);                          /* the vertex colour does more than multiply the result, so it has to be known beforehand */
unsigned shader_fixed(void);                     /* FF in the channels where the vertex colour does nothing */
unsigned shader_color(unsigned color);           /* what a shape in that colour gets */
/* What the n colours at `from` become with that vertex colour, for the GE. The same colours are not computed twice; when no memory is left
   to keep them they are in the display list. */
const uint32_t *shader_palette(const uint32_t *from, int n, unsigned color);
/* A pixel of 4 bytes as the sum of what each of its bytes gives, with that vertex colour: out[0] what a black one with that alpha
   gives, out[1] to out[3] what red, green and blue add to it, out[4] to out[6] what they take away, NULL for nothing. 0 when the shader is no such sum. */
int shader_split(unsigned color, const uint32_t *out[7]);
void shader_ge_done(void);                       /* the GE has read all that was handed out */
void shader_forget(const uint32_t *from);        /* these colours change or go away; NULL: any may have changed */
/* in engine.c: */
unsigned eng_tex_sample(const struct Tex *t, float u, float v);   /* the colour at a place from 0 to 1 */
int eng_tex_can_sample(const struct Tex *t);
unsigned eng_tex_serial(const struct Tex *t);
void eng_shader_changes(int cuts);               /* ends the batch before the shader or its numbers change */
uint32_t *eng_list_memory(int bytes);
#endif
