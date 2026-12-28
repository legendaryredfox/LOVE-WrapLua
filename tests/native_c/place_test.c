/* Host test of native/src/place.c and the filter of native/src/mix.c against what desktop LÖVE 11.5 played (OpenAL Soft 1.23, stereo speakers,
 * recorded with its wave writer): a constant 0.5 in a mono Source, and the highest value of tones of 0.5. */
#include <math.h>
#include <stdio.h>
#include "../../native/src/mix.h"
#include "../../native/src/place.h"

static int cases, bad;
static void near(const char *what, float got, float want, float tolerance) {
    cases++;
    if (fabsf(got - want) > tolerance) { bad++; printf("%s: want %.4f, got %.4f\n", what, want, got); }
}
static Listener l;
static Place p;
static Heard h;
static void fresh(void) { listener_default(&l); place_default(&p); }
static void at(float *v, float x, float y, float z) { v[0] = x; v[1] = y; v[2] = z; }
static void heard(const char *what, float left, float right) {
    place_heard(&l, &p, 1, &h);
    near(what, h.left * 0.5f, left, 1.5e-4f); near(what, h.right * 0.5f, right, 1.5e-4f);
}
static float level(float low, float high, float gain, int tone) {
    static int32_t in[8820 * 2], out[8820 * 2];
    Shelves s = { 0 };
    shelves_set(&s, 44100, low, high);
    for (int i = 0; i < 8820; i++) { in[i * 2] = in[i * 2 + 1] = (int32_t)(0.2978 * gain * (1 << 24) * cos(6.283185307179586 * tone * i / 44100)); out[i * 2] = out[i * 2 + 1] = 0; }
    shelves_run(&s, in, out, 8820);
    float most = 0;
    for (int i = 4410; i < 8820; i++) if (fabsf((float)out[i * 2] / (1 << 24)) > most) most = fabsf((float)out[i * 2] / (1 << 24));
    return most;
}

int main(void) {
    fresh(); heard("nowhere", 0.2978f, 0.2978f);
    static const float round[][3] = { { 0, .2978f, .2978f }, { 15, .1985f, .3898f }, { 30, .1070f, .4606f }, { 45, .0373f, .4992f }, { 60, 0, .5f }, { 75, 0, .5f }, { 90, 0, .5f },
        { 120, .0096f, .4426f }, { 135, .0394f, .3929f }, { 180, .2022f, .2022f }, { 270, .5f, 0 } };
    for (unsigned i = 0; i < sizeof round / sizeof *round; i++) { float a = round[i][0] / 57.29577951f; at(p.pos, sinf(a), 0, -cosf(a)); heard("around", round[i][1], round[i][2]); }
    static const float places[][5] = { { .1f, 0, 0, 0, .5f }, { 2, 0, 0, 0, .25f }, { 4, 0, 0, 0, .125f }, { 0, 0, .5f, .2022f, .2022f }, { 0, 3, 0, .0833f, .0833f }, { 1, 1, 0, .0518f, .3018f },
        { 3, 4, 0, .02f, .08f }, { .3f, .4f, 0, .1f, .4f } };
    for (unsigned i = 0; i < sizeof places / sizeof *places; i++) { at(p.pos, places[i][0], places[i][1], places[i][2]); heard("place", places[i][3], places[i][4]); }
    static const float models[7][3] = { { .2978f, .2978f, .2978f }, { .2978f, .1752f, .0662f }, { .2978f, .1752f, .0784f }, { .2978f, .2457f, .0372f }, { .2978f, .2457f, .0893f }, { .2978f, .1833f, .0850f }, { .2978f, .1833f, .0965f } };
    static const float away[3] = { 1, 4, 12 };
    for (int m = 0; m < 7; m++) for (int d = 0; d < 3; d++) { fresh(); l.model = m; p.ref = 2; p.max = 10; p.rolloff = .7f; at(p.pos, 0, 0, -away[d]); heard("distance model", models[m][d], models[m][d]); }
    fresh(); at(l.forward, 1, 0, 0); at(p.pos, 1, 0, 0); heard("turned, in front", .2978f, .2978f); at(p.pos, 0, 0, 1); heard("turned, right", 0, .5f);
    fresh(); at(l.pos, 5, 0, 0); at(p.pos, 4, 0, 0); heard("moved", .5f, 0); p.relative = 1; at(p.pos, -1, 0, 0); heard("relative", .5f, 0);
    fresh(); at(p.pos, 0, 0, -1); p.inner = 57; p.outer = 114; p.outer_volume = .2f;
    at(p.dir, 0, 0, 1); heard("cone, inside", .2978f, .2978f); at(p.dir, sinf(.7f), 0, cosf(.7f)); heard("cone, between", .2008f, .2008f); at(p.dir, 0, 0, -1); heard("cone, outside", .0596f, .0596f);
    fresh(); p.high = .6f; heard("limit", .1787f, .1787f); p.low = .2f; p.volume = .1f; heard("least", .0596f, .0596f);
    fresh(); at(p.pos, 0, 0, -1); at(p.vel, 0, 0, 34.33f); place_heard(&l, &p, 1, &h); near("coming", h.pitch, 1.1111f, 2e-4f);
    at(p.vel, 0, 0, -34.33f); place_heard(&l, &p, 1, &h); near("going", h.pitch, .9091f, 2e-4f);
    at(p.vel, 0, 0, 0); at(l.vel, 0, 0, -34.33f); place_heard(&l, &p, 1, &h); near("listener coming", h.pitch, 1.1f, 2e-4f);
    fresh(); l.doppler = 2; at(p.pos, 0, 0, -1); at(p.vel, 0, 0, 34.33f); place_heard(&l, &p, 1, &h); near("twice the effect", h.pitch, 1.2503f, 5e-4f);
    fresh(); at(p.pos, 9, 0, 0); place_heard(&l, &p, 2, &h); near("two channels", h.left, 1, 1e-6f);

    /* tone, then lowpass (high 0.2), highpass (volume 0.8, low 0.2), bandpass (low 0.1, high 0.4) */
    static const float tones[][4] = { { 100, .2978f, .0122f, .0056f }, { 250, .2978f, .0477f, .0298f }, { 1000, .2929f, .2275f, .2517f }, { 5000, .0596f, .2382f, .1191f }, { 10000, .0162f, .2383f, .0524f }, { 20000, .0119f, .2383f, .0476f } };
    for (unsigned i = 0; i < sizeof tones / sizeof *tones; i++) {
        int t = (int)tones[i][0];
        near("lowpass", level(1, .2f, 1, t), tones[i][1], 6e-4f); near("highpass", level(.2f, 1, .8f, t), tones[i][2], 6e-4f); near("bandpass", level(.1f, .4f, 1, t), tones[i][3], 6e-4f);
    }
    near("nothing high", level(1, 0, 1, 20000), 0, 1e-4f);
    if (!bad) printf("place: %d cases ok\n", cases);
    return bad != 0;
}
