/* What text.c needs from the fonts in engine.c. */
#ifndef TEXT_H
#define TEXT_H
struct Font;
struct Glyph;
typedef struct { const struct Glyph *g; int cp; float x, y; } GlyphAt;   /* a character and its pen position; y is the baseline */
struct Font *eng_font(lua_State *L, int arg);
void eng_font_lines(const struct Font *f, float *ascent, float *height);   /* the first baseline, and the step to the next */
unsigned eng_font_version(const struct Font *f);                            /* changes when its glyphs are not those of before */
int eng_utf8(const unsigned char **s);
/* moves the pen over cp and returns where cp itself goes; *prev is the character before it, 0 at the start of a line */
float eng_pen(struct Font *f, float *pen, int *prev, int cp);
float eng_font_width(struct Font *f, const unsigned char *s);                 /* of the widest line */
void eng_wrap_room(lua_State *L, size_t len);                               /* before eng_wrap_line on a text of len bytes */
/* the next line of s and its width; *s moves on, to NULL after the last line. The line is valid until the next call. */
const unsigned char *eng_wrap_line(struct Font *f, const unsigned char **s, float limit, float *width);
int eng_draws_blanks(const struct Font *f);                                 /* its blanks may have a picture */
/* draws n glyphs; *size is the raster size their g belongs to, and both change when m asks for another. -1 at first. */
void eng_draw_glyphs(struct Font *f, GlyphAt *a, int n, int *size, const float *m, unsigned color);
/* one or more lines, "\n" between them, with their top left at (left, down) under m */
void eng_draw_text(struct Font *f, const unsigned char *s, const float *m, float left, float down, unsigned color);
/* upright glyphs at one scale, placed in whole pixels from the origin of the text; xy counts from (x0, y0) */
typedef struct { unsigned uv, size, xy; int page; } Stamp;
typedef struct { Stamp *at; int n, cap, x0, y0, x1, y1; float sx, sy; } Stamps;
int eng_stamps_new(struct Font *f, GlyphAt *a, int n, int *size, const float *m, Stamps *s);   /* 0: not possible under m */
int eng_stamps_draw(struct Font *f, const Stamps *s, const float *m, unsigned color);          /* 0: they do not fit m */
unsigned eng_frame(void);                                                                      /* the number of the frame */
void text_forget(const struct Font *f);                                                        /* what is kept of its texts is void */
#endif
