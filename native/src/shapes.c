/* love.graphics' rectangle, circle, ellipse, arc, polygon, line and points, each one C function with LÖVE's own arguments.
 *
 * Segments and joins follow LÖVE 11.5 (Graphics.cpp, Polyline.cpp): without a count a curve gets segments for its size on the
 * screen, and the parts of an outline join in a miter, a bevel or not at all. Lines have hard edges: there is no smooth style.
 * native.line_width(w), line_join("miter" | "bevel" | "none") and point_size(s) set what the next shapes use. */
#define LUA_CORE
#include <math.h>
#include <pspmath.h>
#include <stdlib.h>
#include <string.h>
#include "lua.h"
#include "lauxlib.h"
#include "lvm.h"
#include "luafield.h"
#include "sprite.h"
#include "shapes.h"

static float line_width = 1, point_size = 1;
static enum { JOIN_NONE, JOIN_BEVEL, JOIN_MITER } line_join = JOIN_MITER;

/* ---- arguments */
static inline float num(lua_State *L, int i) {
    const TValue *v = arg_at(L, i);
    return ttisnumber(v) ? (float)nvalue(v) : (float)luaL_checknumber(L, i);
}
static inline float opt(lua_State *L, int i, float other) { return ttisnil(arg_at(L, i)) ? other : num(L, i); }
/* argument 1, the draw mode: 1 for "fill", 0 for "line" */
static int filled(lua_State *L) {
    const char *mode = luaL_checkstring(L, 1);
    if (!strcmp(mode, "fill")) return 1;
    if (strcmp(mode, "line")) luaL_error(L, "Invalid draw mode '%s', expected one of: 'fill', 'line'", mode);
    return 0;
}

/* points in local coordinates, gathered here and then filled or stroked */
static float *pts = NULL; static int pts_cap = 0;
static float *pts_reserve(lua_State *L, int n) {
    if (n > pts_cap) {
        float *grown = realloc(pts, (size_t)n * 2 * sizeof(float));
        if (!grown) { luaL_error(L, "not enough memory for a shape of %d points", n); return NULL; }
        pts = grown; pts_cap = n;
    }
    return pts;
}
/* the points of argument i: a flat table {x1, y1, ...}, or this and the following arguments; returns how many */
static int pts_args(lua_State *L, int i) {
    const TValue *a = arg_at(L, i);
    Table *t = ttistable(a) ? hvalue(a) : NULL;
    int count = (t ? luaH_getn(t) : lua_gettop(L) - i + 1) & ~1;
    if (count <= 0) return 0;
    float *p = pts_reserve(L, count / 2);
    for (int k = 0; k < count; k++) {
        const TValue *v = !t ? arg_at(L, i + k) : k < t->sizearray ? &t->array[k] : luaH_getnum(t, k + 1);
        TValue parsed;
        if (!ttisnumber(v) && !(v = luaV_tonumber(v, &parsed))) return luaL_error(L, "coordinate %d is not a number", k + 1);
        p[k] = (float)nvalue(v);
    }
    return count / 2;
}

/* ---- segments */
#define CIRCLE_MAX 256
/* cos and sin of k/n of a turn, kept per n */
static const float *circle_points(lua_State *L, int n) {
    static float *kept[CIRCLE_MAX + 1];
    if (!kept[n]) {
        float *c = malloc((size_t)n * 2 * sizeof(float));
        if (!c) { luaL_error(L, "not enough memory for a circle"); return NULL; }
        for (int k = 0; k < n; k++) {
            double a = 2 * 3.14159265358979 * k / n;
            c[2 * k] = (float)cos(a); c[2 * k + 1] = (float)sin(a);
        }
        kept[n] = c;
    }
    return kept[n];
}
/* how many segments a whole ellipse of these radii gets */
static int turn_segments(float rx, float ry) {
    const float *m = eng_matrix();
    float scale = (sqrtf(m[0] * m[0] + m[1] * m[1]) + sqrtf(m[2] * m[2] + m[3] * m[3])) / 2;
    float n = sqrtf(fabsf(rx + ry) / 2 * 20 * scale);
    return n > CIRCLE_MAX ? CIRCLE_MAX : n > 8 ? (int)n : 8;
}
static int segments_arg(lua_State *L, int i, int low) {
    float n = num(L, i);
    return n > CIRCLE_MAX ? CIRCLE_MAX : n > low ? (int)n : low;
}

/* ---- fills and outlines */
/* `half` a width in local coordinates, or half a pixel where that is less: what is thinner than a pixel falls between two of them */
static float half_width(float half) {
    const float *m = eng_matrix();
    float x = m[0] * m[0] + m[1] * m[1], y = m[2] * m[2] + m[3] * m[3], most = x > y ? x : y;   /* squared */
    return half * half * most < 0.2499f && half > 0 && most > 0 ? 0.5f / sqrtf(most) : half;
}
static inline void put_quad(VertC *v, unsigned col, float x0, float y0, float x1, float y1, float x2, float y2, float x3, float y3) {
    v[0].color = col; v[0].x = x0; v[0].y = y0; v[0].z = eng_z;
    v[1].color = col; v[1].x = x1; v[1].y = y1; v[1].z = eng_z;
    v[2].color = col; v[2].x = x2; v[2].y = y2; v[2].z = eng_z;
    v[3].color = col; v[3].x = x0; v[3].y = y0; v[3].z = eng_z;
    v[4].color = col; v[4].x = x2; v[4].y = y2; v[4].z = eng_z;
    v[5].color = col; v[5].x = x3; v[5].y = y3; v[5].z = eng_z;
}
static inline void put_triangle(VertC *v, unsigned col, float x0, float y0, float x1, float y1, float x2, float y2) {
    v[0].color = col; v[0].x = x0; v[0].y = y0; v[0].z = eng_z;
    v[1].color = col; v[1].x = x1; v[1].y = y1; v[1].z = eng_z;
    v[2].color = col; v[2].x = x2; v[2].y = y2; v[2].z = eng_z;
}
/* a fan from the first of n points under m: right for a convex shape, and for a pie that starts at its centre */
static void fan(const float *p, int n, const float *m) {
    VertC *v = n < 3 ? NULL : eng_shape(3 * (n - 2));
    if (!v) return;
    unsigned col = eng_color(1, 1, 1, 1);
    float m0 = m[0], m1 = m[1], m2 = m[2], m3 = m[3], m4 = m[4], m5 = m[5];
    float x0 = m0 * p[0] + m2 * p[1] + m4, y0 = m1 * p[0] + m3 * p[1] + m5;
    float ax = m0 * p[2] + m2 * p[3] + m4, ay = m1 * p[2] + m3 * p[3] + m5;
    for (int i = 2; i < n; i++, v += 3) {
        float bx = m0 * p[2 * i] + m2 * p[2 * i + 1] + m4, by = m1 * p[2 * i] + m3 * p[2 * i + 1] + m5;
        put_triangle(v, col, x0, y0, ax, ay, bx, by);
        ax = bx; ay = by;
    }
    eng_shape_end(3 * (n - 2));
}

/* An outline in the making. (ux, uy) is the direction of the last segment, the t and b points the two corners it starts with on
   the screen. A joint sits at a point of the line; the offsets from there to the corners are in local coordinates until map(). */
typedef struct { VertC *v; unsigned col; float m0, m1, m2, m3, m4, m5, half, ux, uy, tx, ty, bx, by; int begun; } Stroke;
#define PARALLEL 0.05f
static inline void joint(Stroke *s, float px, float py, float tx, float ty) {
    float half = s->half, ux = s->ux, uy = s->uy, cross = ux * ty - uy * tx, dot = ux * tx + uy * ty;
    float x = s->m0 * px + s->m2 * py + s->m4, y = s->m1 * px + s->m3 * py + s->m5;
    #define MAP(NX, NY, OX, OY) float OX = s->m0 * (NX) + s->m2 * (NY), OY = s->m1 * (NX) + s->m3 * (NY)
    int parallel = fabsf(cross) < PARALLEL;
    s->ux = tx; s->uy = ty;
    if (line_join == JOIN_MITER || parallel) {
        float k = parallel ? half : half / (1 + dot), nx = parallel ? -uy : -uy - ty, ny = parallel ? ux : ux + tx;
        MAP(nx * k, ny * k, ox, oy);
        float ax = x + ox, ay = y + oy, bx = x - ox, by = y - oy;
        if (s->begun) { put_quad(s->v, s->col, s->tx, s->ty, ax, ay, bx, by, s->bx, s->by); s->v += 6; }
        if (parallel && dot < 0) { s->tx = bx; s->ty = by; s->bx = ax; s->by = ay; }   /* the line turns back: its sides change places */
        else { s->tx = ax; s->ty = ay; s->bx = bx; s->by = by; }
    } else {
        MAP(-uy * half, ux * half, ex, ey);
        MAP(-ty * half, tx * half, sx, sy);
        float e1x = ex, e1y = ey, e2x = -ex, e2y = -ey, s1x = sx, s1y = sy, s2x = -sx, s2y = -sy;
        if (line_join == JOIN_BEVEL) {
            float k = 1 / (1 + dot), dx = (ex + sx) * k, dy = (ey + sy) * k;   /* where the inner sides meet */
            if (cross > 0) { e1x = s1x = dx; e1y = s1y = dy; } else { e2x = s2x = -dx; e2y = s2y = -dy; }
            if (s->begun) {
                if (cross > 0) put_triangle(s->v, s->col, x + dx, y + dy, x + e2x, y + e2y, x + s2x, y + s2y);
                else put_triangle(s->v, s->col, x - dx, y - dy, x + e1x, y + e1y, x + s1x, y + s1y);
                s->v += 3;
            }
        }
        if (s->begun) { put_quad(s->v, s->col, s->tx, s->ty, x + e1x, y + e1y, x + e2x, y + e2y, s->bx, s->by); s->v += 6; }
        s->tx = x + s1x; s->ty = y + s1y; s->bx = x + s2x; s->by = y + s2y;
    }
    s->begun = 1;
}
static void stroke(const float *p, int n, int closed) {
    if (closed) while (n > 1 && p[2 * n - 2] == p[0] && p[2 * n - 1] == p[1]) n--;
    if (n < 2) return;
    int segments = closed ? n : n - 1;
    VertC *start = eng_shape(segments * 9);   /* a quad each, and the triangle of a bevel */
    if (!start) return;
    const float *m = eng_matrix();
    Stroke s = { start, eng_color(1, 1, 1, 1), m[0], m[1], m[2], m[3], m[4], m[5], half_width(line_width / 2) };
    float ax = p[0], ay = p[1], first_x = 0, first_y = 0;
    if (closed) {
        float dx = ax - p[2 * n - 2], dy = ay - p[2 * n - 1], k = 1 / sqrtf(dx * dx + dy * dy);
        s.ux = dx * k; s.uy = dy * k;
    }
    for (int i = 1; i <= segments; i++) {
        const float *b = i < n ? &p[2 * i] : p;
        float dx = b[0] - ax, dy = b[1] - ay, len2 = dx * dx + dy * dy;
        if (len2 == 0) continue;
        float k = 1 / sqrtf(len2), tx = dx * k, ty = dy * k;
        if (!s.begun) {
            first_x = tx; first_y = ty;
            if (!closed) { s.ux = tx; s.uy = ty; }
        }
        joint(&s, ax, ay, tx, ty);
        ax = b[0]; ay = b[1];
    }
    if (s.begun) {
        if (closed) joint(&s, ax, ay, first_x, first_y); else joint(&s, ax, ay, s.ux, s.uy);
    }
    eng_shape_end(s.v - start);
}
/* the outline of a circle with mitered joints: every corner lies on the line from the centre through its point */
static void ring(const float *c, int n, float x, float y, float r) {
    VertC *v = eng_shape(n * 6);
    if (!v) return;
    unsigned col = eng_color(1, 1, 1, 1);
    const float *m = eng_matrix();
    float m0 = m[0], m1 = m[1], m2 = m[2], m3 = m[3], cx = m0 * x + m2 * y + m[4], cy = m1 * x + m3 * y + m[5];
    float half = half_width(line_width / 2) / vfpu_cosf((float)M_PI / n), out = r + half, in = r - half;
    float ox = 0, oy = 0, ix = 0, iy = 0;
    for (int k = 0; k <= n; k++) {
        const float *u = k < n ? &c[2 * k] : c;
        float ux = m0 * u[0] + m2 * u[1], uy = m1 * u[0] + m3 * u[1];
        float px = cx + ux * out, py = cy + uy * out, qx = cx + ux * in, qy = cy + uy * in;
        if (k) { put_quad(v, col, ox, oy, px, py, qx, qy, ix, iy); v += 6; }
        ox = px; oy = py; ix = qx; iy = qy;
    }
    eng_shape_end(n * 6);
}
static void shape(int fill, int n) { if (fill) fan(pts, n, eng_matrix()); else stroke(pts, n, 1); }

/* ---- love.graphics */
static void ellipse(lua_State *L, int fill, float x, float y, float rx, float ry, int n) {
    const float *c = circle_points(L, n);
    if (fill) {
        const float *m = eng_matrix();
        float under[6] = { m[0] * rx, m[1] * rx, m[2] * ry, m[3] * ry, m[0] * x + m[2] * y + m[4], m[1] * x + m[3] * y + m[5] };
        fan(c, n, under);
    } else if (rx == ry && line_join == JOIN_MITER) {
        if (rx != 0) ring(c, n, x, y, rx);
    } else {
        float *p = pts_reserve(L, n);
        for (int k = 0; k < n; k++) { p[2 * k] = x + c[2 * k] * rx; p[2 * k + 1] = y + c[2 * k + 1] * ry; }
        stroke(p, n, 1);
    }
}
static int l_ellipse(lua_State *L) {
    int fill = filled(L);
    float x = num(L, 2), y = num(L, 3), rx = num(L, 4), ry = opt(L, 5, rx);
    ellipse(L, fill, x, y, rx, ry, ttisnil(arg_at(L, 6)) ? turn_segments(rx, ry) : segments_arg(L, 6, 3));
    return 0;
}
static int l_circle(lua_State *L) {
    int fill = filled(L);
    float x = num(L, 2), y = num(L, 3), r = num(L, 4);
    ellipse(L, fill, x, y, r, r, ttisnil(arg_at(L, 5)) ? turn_segments(r, r) : segments_arg(L, 5, 3));
    return 0;
}
/* arc(mode, [type,] x, y, radius, angle1, angle2 [, segments]) */
static int l_arc(lua_State *L) {
    const float turn = 2 * (float)M_PI;
    int fill = filled(L), i = 2;
    char type = 'p';
    const TValue *second = arg_at(L, 2);
    if (ttisstring(second)) {
        const char *name = svalue(second);
        if (strcmp(name, "pie") && strcmp(name, "open") && strcmp(name, "closed"))
            return luaL_error(L, "Invalid arc mode '%s', expected one of: 'open', 'closed', 'pie'", name);
        type = name[0]; i = 3;
    } else if (ttisnil(second)) i = 3;
    float x = num(L, i), y = num(L, i + 1), r = num(L, i + 2), a1 = num(L, i + 3), a2 = num(L, i + 4), angle = fabsf(a2 - a1);
    int n;
    if (ttisnil(arg_at(L, i + 5))) {
        float all = turn_segments(r, r);
        n = (int)((angle < turn ? all * angle / turn : all) + 0.5f);
    } else n = segments_arg(L, i + 5, 0);
    if (n < 1 || !(angle > 0)) return 0;
    if (angle >= turn) { ellipse(L, fill, x, y, r, r, n < 3 ? 3 : n); return 0; }
    if (!fill && type == 'c' && angle < turn * 4 / 360) type = 'o';   /* a miter there would be a long spike */
    /* each point is the one before it, turned by the same angle */
    float step = (a2 - a1) / n, c = vfpu_cosf(a1) * r, s = vfpu_sinf(a1) * r, dc = vfpu_cosf(step), ds = vfpu_sinf(step);
    float *p = pts_reserve(L, n + 2);
    int count = 0;
    if (type == 'p') { p[0] = x; p[1] = y; count = 1; }
    for (int k = 0; k <= n; k++, count++) {
        p[2 * count] = x + c; p[2 * count + 1] = y + s;
        float next = c * dc - s * ds; s = s * dc + c * ds; c = next;
    }
    if (fill) fan(p, count, eng_matrix()); else stroke(p, count, type != 'o');
    return 0;
}
/* A side of a rectangle that a large window makes shorter than a pixel is a pixel long, around the same middle. */
static void at_least_pixel(float *ox, float *oy, float *x, float *y) {
    float len = sqrtf(*x * *x + *y * *y);
    if (len >= 1 || len == 0) return;
    float k = 1 / len, nx = *x * k, ny = *y * k;
    *ox -= (nx - *x) / 2; *oy -= (ny - *y) / 2;
    *x = nx; *y = ny;
}
/* rectangle(mode, x, y, w, h [, rx [, ry [, segments]]]) */
static int l_rectangle(lua_State *L) {
    int fill = filled(L);
    float x = num(L, 2), y = num(L, 3), w = num(L, 4), h = num(L, 5), rx = opt(L, 6, 0), ry = opt(L, 7, rx);
    const float *m = eng_matrix();
    if (rx > 0 && ry > 0) {
        if (w >= 0.02f) rx = fminf(rx, w / 2);
        if (h >= 0.02f) ry = fminf(ry, h / 2);
        int side = (ttisnil(arg_at(L, 8)) ? turn_segments(rx, ry) : segments_arg(L, 8, 0)) / 4, n = 0;
        side = side < 1 ? 2 : side >= CIRCLE_MAX / 4 ? CIRCLE_MAX / 4 : side + 1;   /* segments of one corner */
        const float *c = circle_points(L, 4 * side);
        float *p = pts_reserve(L, 4 * (side + 1));
        float cx[4] = { x + w - rx, x + rx, x + rx, x + w - rx }, cy[4] = { y + h - ry, y + h - ry, y + ry, y + ry };
        for (int corner = 0; corner < 4; corner++) for (int k = 0; k <= side; k++, n++) {
            const float *u = &c[2 * ((corner * side + k) % (4 * side))];
            p[2 * n] = cx[corner] + u[0] * rx; p[2 * n + 1] = cy[corner] + u[1] * ry;
        }
        shape(fill, n);
        return 0;
    }
    float ox = m[0] * x + m[2] * y + m[4], oy = m[1] * x + m[3] * y + m[5];
    float wx = m[0] * w, wy = m[1] * w, hx = m[2] * h, hy = m[3] * h;   /* the sides on the screen */
    if (fill) {
        VertC *v = eng_shape(6);
        if (!v) return 0;
        if (eng_base_scale() < 1) { at_least_pixel(&ox, &oy, &wx, &wy); at_least_pixel(&ox, &oy, &hx, &hy); }
        put_quad(v, eng_color(1, 1, 1, 1), ox, oy, ox + wx, oy + wy, ox + wx + hx, oy + wy + hy, ox + hx, oy + hy);
        eng_shape_end(6);
    } else if (line_join == JOIN_MITER && w != 0 && h != 0) {
        VertC *v = eng_shape(24);
        if (!v) return 0;
        unsigned col = eng_color(1, 1, 1, 1);
        float half = half_width(line_width / 2), a = half / fabsf(w), b = half / fabsf(h);
        float ax = wx * a, ay = wy * a, bx = hx * b, by = hy * b;           /* half the line width along either side */
        float dx = ax + bx, dy = ay + by, ex = ax - bx, ey = ay - by;       /* from a corner to the outline's own */
        float x1 = ox + wx, y1 = oy + wy, x2 = x1 + hx, y2 = y1 + hy, x3 = ox + hx, y3 = oy + hy;
        put_quad(v, col, ox - dx, oy - dy, x1 + ex, y1 + ey, x1 - ex, y1 - ey, ox + dx, oy + dy);
        put_quad(v + 6, col, x1 + ex, y1 + ey, x2 + dx, y2 + dy, x2 - dx, y2 - dy, x1 - ex, y1 - ey);
        put_quad(v + 12, col, x2 + dx, y2 + dy, x3 - ex, y3 - ey, x3 + ex, y3 + ey, x2 - dx, y2 - dy);
        put_quad(v + 18, col, x3 - ex, y3 - ey, ox - dx, oy - dy, ox + dx, oy + dy, x3 + ex, y3 + ey);
        eng_shape_end(24);
    } else {
        float square[8] = { x, y, x, y + h, x + w, y + h, x + w, y };
        stroke(square, 4, 1);
    }
    return 0;
}
/* polygon(mode, points): convex when filled */
static int l_polygon(lua_State *L) {
    int fill = filled(L);
    shape(fill, pts_args(L, 2));
    return 0;
}
/* line(points): one that ends where it starts is closed */
static int l_line(lua_State *L) {
    int n = pts_args(L, 1);
    stroke(pts, n, n > 2 && pts[0] == pts[2 * n - 2] && pts[1] == pts[2 * n - 1]);
    return 0;
}
static int l_line_width(lua_State *L) { line_width = num(L, 1); return 0; }
static int l_line_join(lua_State *L) {
    const char *name = luaL_checkstring(L, 1);
    line_join = !strcmp(name, "none") ? JOIN_NONE : !strcmp(name, "bevel") ? JOIN_BEVEL : JOIN_MITER;
    return 0;
}

/* love.graphics.points: points(x1, y1, ...), points({x1, y1, ...}) or points({{x, y [, r, g, b [, a]]}, ...}). A point is a square,
   point_size wide in local coords. One without a colour takes that of the point before it, the first one the current colour. */
static int l_point_size(lua_State *L) { point_size = num(L, 1); return 0; }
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
    unsigned col = eng_color(1, 1, 1, 1);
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
                col = eng_pack(r, g, b, point_field(L, 2, 6, i + 1));
            }
            cols[i] = col;
            lua_settop(L, 1);
        }
    } else n = pts_args(L, 1);
    VertC *v = n < 1 ? NULL : eng_shape(n * 6);
    if (!v) return 0;
    const float *p = pts, *m = eng_matrix();
    float m0 = m[0], m1 = m[1], m2 = m[2], m3 = m[3], m4 = m[4], m5 = m[5], h = half_width(point_size / 2);
    float ax = (m0 + m2) * h, ay = (m1 + m3) * h, bx = (m0 - m2) * h, by = (m1 - m3) * h;   /* centre to the corners (h, h) and (h, -h) */
    for (int i = 0; i < n; i++, v += 6) {
        float x = p[2 * i], y = p[2 * i + 1], sx = m0 * x + m2 * y + m4, sy = m1 * x + m3 * y + m5;
        put_quad(v, cols ? cols[i] : col, sx - ax, sy - ay, sx + bx, sy + by, sx + ax, sy + ay, sx - bx, sy - by);
    }
    eng_shape_end(n * 6);
    return 0;
}

static const luaL_Reg funcs[] = {
    {"rectangle", l_rectangle}, {"circle", l_circle}, {"ellipse", l_ellipse}, {"arc", l_arc}, {"polygon", l_polygon}, {"line", l_line},
    {"points", l_points}, {"line_width", l_line_width}, {"line_join", l_line_join}, {"point_size", l_point_size}, {NULL, NULL}
};
/* with the module table on top of the stack */
void shapes_register(lua_State *L) {
    line_width = point_size = 1; line_join = JOIN_MITER;
    luaL_register(L, NULL, funcs);
}
