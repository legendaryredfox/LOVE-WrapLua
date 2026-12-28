/* What shapes.c needs from the renderer in engine.c. */
#ifndef SHAPES_H
#define SHAPES_H
extern float eng_z;                                            /* the depth of all that is drawn now */
typedef struct { unsigned int color; float x, y, z; } VertC;   /* a corner of a triangle in one colour, in screen coordinates */
VertC *eng_shape(int most);                                    /* room for that many, or NULL while nothing is to be drawn */
void eng_shape_end(int used);                                  /* how many of them were written */
unsigned eng_pack(float r, float g, float b, float a);         /* a colour in 0..1; eng_color in sprite.h has the current one in it */
const float *eng_matrix(void);                                 /* the current transform */
#endif
