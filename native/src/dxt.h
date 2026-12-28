#ifndef DXT_H
#define DXT_H
#include <stdint.h>
/* DXT blocks as the GE reads them. kind: 1, 3 or 5. A block is 4 x 4 pixels in 8 bytes for DXT1, in 16 for the others. */
#define DXT_BLOCK(kind) ((kind) == 1 ? 8 : 16)
/* Copies w x h pixels of a compressed image to a texture pw pixels wide and ph high. from: their first block; row: blocks in a row of
 * the image. What a smoothed texture reads beyond its last pixels repeats them. */
void dxt_copy(uint8_t *to, int pw, int ph, int kind, const uint8_t *from, int row, int w, int h);
#endif
