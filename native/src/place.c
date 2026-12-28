#include <math.h>
#include <string.h>
#include "place.h"

#define SOUND_SPEED 343.3f         /* metres a second */
#define AIR_HIGH 0.99426f          /* what a metre of air leaves of the high tones */
#define DEG 57.29577951f

static float dot(const float *a, const float *b) { return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]; }
static float unit(float *v) {
    float n = sqrtf(dot(v, v));
    if (n > 1e-7f) for (int i = 0; i < 3; i++) v[i] /= n; else v[0] = v[1] = v[2] = 0;
    return n;
}

void place_default(Place *p) {
    memset(p, 0, sizeof *p);
    p->inner = p->outer = 360; p->outer_high = 1;
    p->ref = 1; p->max = 3.4028234663852886e+38f; p->rolloff = 1;
    p->volume = p->high = 1;
    p->filter_volume = p->filter_low = p->filter_high = 1;
}
void listener_default(Listener *l) {
    memset(l, 0, sizeof *l);
    l->forward[2] = -1; l->up[1] = 1;
    l->doppler = 1; l->model = DIST_INVERSE_CLAMPED;
}

static float attenuation(int model, const Place *p, float *dist) {
    float ref = p->ref, max = p->max, k = p->rolloff;
    if (model == DIST_INVERSE_CLAMPED || model == DIST_LINEAR_CLAMPED || model == DIST_EXPONENT_CLAMPED) {
        if (max < ref) return 1;
        *dist = *dist < ref ? ref : *dist > max ? max : *dist;
    }
    switch (model) {
    case DIST_INVERSE: case DIST_INVERSE_CLAMPED: {
        float d = ref + k * (*dist - ref);
        return ref > 0 && d > 0 ? ref / d : 1;
    }
    case DIST_LINEAR: case DIST_LINEAR_CLAMPED: {
        if (max == ref) return 1;
        float g = 1 - k * (*dist - ref) / (max - ref);
        return g > 0 ? g : 0;
    }
    case DIST_EXPONENT: case DIST_EXPONENT_CLAMPED:
        return *dist > 0 && ref > 0 ? powf(*dist / ref, -k) : 1;
    }
    return 1;
}

void place_heard(const Listener *l, const Place *p, int channels, Heard *h) {
    float gain = p->volume, left = 1, right = 1;
    h->low = p->filter_low; h->high = p->filter_high; h->pitch = 1;
    if (channels == 1) {
        float at[3], vel[3], lvel[3] = { 0, 0, 0 }, dir[3];
        memcpy(at, p->pos, sizeof at); memcpy(vel, p->vel, sizeof vel); memcpy(dir, p->dir, sizeof dir);
        if (!p->relative) {        /* everything as the listener sees it: x to the right, y up, z to the back */
            float n[3], v[3], u[3];
            memcpy(n, l->forward, sizeof n); memcpy(v, l->up, sizeof v);
            unit(n); unit(v);
            u[0] = n[1] * v[2] - n[2] * v[1]; u[1] = n[2] * v[0] - n[0] * v[2]; u[2] = n[0] * v[1] - n[1] * v[0];
            unit(u);
            float rel[3] = { at[0] - l->pos[0], at[1] - l->pos[1], at[2] - l->pos[2] };
            at[0] = dot(rel, u); at[1] = dot(rel, v); at[2] = -dot(rel, n);
            float s[3] = { vel[0], vel[1], vel[2] }, d[3] = { dir[0], dir[1], dir[2] };
            vel[0] = dot(s, u); vel[1] = dot(s, v); vel[2] = -dot(s, n);
            dir[0] = dot(d, u); dir[1] = dot(d, v); dir[2] = -dot(d, n);
            lvel[0] = dot(l->vel, u); lvel[1] = dot(l->vel, v); lvel[2] = -dot(l->vel, n);
        }
        float dist = unit(at);
        int directed = unit(dir) > 0;
        gain *= attenuation(l->model, p, &dist);
        if (directed && p->inner < 360) {
            float c = -dot(dir, at);
            float angle = acosf(c < -1 ? -1 : c > 1 ? 1 : c) * 2 * DEG;
            float out = angle >= p->outer ? 1 : angle > p->inner ? (angle - p->inner) / (p->outer - p->inner) : 0;
            gain *= 1 + (p->outer_volume - 1) * out;
            h->high *= 1 + (p->outer_high - 1) * out;
        }
        if (p->air > 0 && dist > p->ref) h->high *= powf(AIR_HIGH, (dist - p->ref) * p->air);
        if (l->doppler > 0) {
            float ls = -dot(lvel, at) * l->doppler, ss = -dot(vel, at) * l->doppler;
            h->pitch = ls >= SOUND_SPEED ? 0 : ss >= SOUND_SPEED ? 1000 : (SOUND_SPEED - ls) / (SOUND_SPEED - ss);
        }
        /* In front the speakers stand at 60 degrees, so the angle counts one and a half times and a sound past them is all in one. */
        float side = at[0], front = -at[2];
        if (side == 0 && front == 0 && at[1] == 0) front = 1;
        float flat = sqrtf(side * side + front * front);
        if (front > 0) {
            float a = atan2f(fabsf(side), front) * 1.5f;
            if (a > 1.570796327f) a = 1.570796327f;
            front = flat * cosf(a);
            side = side < 0 ? -flat * sinf(a) : flat * sinf(a);
        }
        right = 0.5f + 0.5f * side + 0.0956f * front;
        left = 0.5f - 0.5f * side + 0.0956f * front;
    }
    gain = gain < p->low ? p->low : gain;
    gain = (gain > p->high ? p->high : gain) * p->filter_volume;
    h->left = left * gain; h->right = right * gain;
}
