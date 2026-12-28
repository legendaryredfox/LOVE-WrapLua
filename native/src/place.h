#ifndef PLACE_H
#define PLACE_H

/* How loud a source is in each ear, as OpenAL Soft plays it for LÖVE on stereo speakers. A mono source has a place, a direction and
 * a speed, heard from the listener; one with two channels only its volume. No platform headers: tests/native_c/place_test.c compiles
 * this on the host. */

enum { DIST_NONE, DIST_INVERSE, DIST_INVERSE_CLAMPED, DIST_LINEAR, DIST_LINEAR_CLAMPED, DIST_EXPONENT, DIST_EXPONENT_CLAMPED };

typedef struct {
    float pos[3], vel[3], forward[3], up[3];
    float doppler;
    int model;                     /* DIST_* */
} Listener;

typedef struct {
    float pos[3], vel[3], dir[3];
    int relative;                  /* the place is already as seen by the listener */
    float inner, outer, outer_volume, outer_high;   /* the cone: whole angles in degrees, and what is left outside of it */
    float ref, max, rolloff, air;
    float volume, low, high;       /* of the source; its limits */
    float filter_volume, filter_low, filter_high;   /* 1, 1, 1 without a filter */
} Place;

typedef struct {
    float left, right;             /* what a sample is multiplied by */
    float low, high;               /* what is left of low and of high tones, 1 for all of it */
    float pitch;                   /* from the speeds */
} Heard;

void place_default(Place *p);
void listener_default(Listener *l);
void place_heard(const Listener *l, const Place *p, int channels, Heard *h);

#endif
