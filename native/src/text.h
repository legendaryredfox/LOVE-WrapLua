/* What text.c needs from the fonts in engine.c. */
#ifndef TEXT_H
#define TEXT_H
struct Font;
struct Glyph;
typedef struct { const struct Glyph *g; int cp; float x, y; } GlyphAt;   /* a character and its pen position; y is the baseline */
struct Font *eng_font(lua_State *L, int arg);
void eng_font_lines(const struct Font *f, float *ascent, float *height);   /* the first baseline, and the step to the next */
int eng_utf8(const unsigned char **s);
/* moves the pen over cp and returns where cp itself goes; *prev is the character before it, 0 at the start of a line */
float eng_pen(struct Font *f, float *pen, int *prev, int cp);
float eng_font_width(struct Font *f, const unsigned char *s);                 /* of the widest line */
int eng_is_blank(int c);
void eng_wrap_room(lua_State *L, size_t len);                               /* before eng_wrap_line on a text of len bytes */
/* the next line of s and its width; *s moves on, to NULL after the last line. The line is valid until the next call. */
const unsigned char *eng_wrap_line(struct Font *f, const unsigned char **s, float limit, float *width);
int eng_draws_blanks(const struct Font *f);                                 /* its blanks may have a picture */
/* draws n glyphs; *size is the raster size their g belongs to, and both change when m asks for another. -1 at first. */
void eng_draw_glyphs(struct Font *f, GlyphAt *a, int n, int *size, const float *m, unsigned color);
void text_forget(const struct Font *f);                                      /* the font is about to go */
#endif
