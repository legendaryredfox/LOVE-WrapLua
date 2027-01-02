#ifndef PROFILE_H
#define PROFILE_H
/* What the game waits for, 0 for nothing. The engine sets it around its waits, and the profiler reads it. */
enum { PROFILE_SCREEN = 1, PROFILE_GPU, PROFILE_SLEEP, PROFILE_WAITS = PROFILE_SLEEP };
extern volatile int profile_wait;
#define WAITING(what, x) do { profile_wait = (what); x; profile_wait = 0; } while (0)
#endif
