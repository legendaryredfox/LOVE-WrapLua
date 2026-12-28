#ifndef MP3_H
#define MP3_H
#include <stdint.h>
#include <stdio.h>

/* One MP3 file or string with its sceAudiocodec context. The decoder always gives 16-bit stereo, for a mono file too.
 *
 * Frames (one sample for each ear) are counted as the encoder got them: its tag says how many the codec added at both ends, and those
 * are left out, so a loop has no gap and a sound is as long as the file it was made from. */
typedef struct Mp3 {
    FILE *fp;
    const unsigned char *mem;      /* the data instead of a file; the caller keeps it */
    unsigned long *ctx;            /* codec context, see PPSSPP's SceAudiocodecCodec for the layout */
    unsigned char *in;             /* the frame being decoded */
    int16_t *pcm;                  /* its output */
    int ctx_ready;                 /* the Media Engine memory is held */
    int rate, channels;            /* channels: of the sound, 1 for a file the package made from a mono one */
    long spf;                      /* frames in a decoded block: 1152, or 576 for MPEG-2 rates */
    long blocks;                   /* in the file, from the Xing/Info tag or the bit rate */
    long skip, length;             /* frames the encoder put in front, and the frames of the sound */
    long at;                       /* the first frame of the next block, counted from the file's first block */
    long want;                     /* the next frame to return, counted from the sound's first */
    long start, end, pos, fpos;    /* bytes: first audio frame, end of audio, next frame, where fp is */
} Mp3;

/* 0 when it cannot be played, then mp3_why says at which step. With mem the data is there and path is not used. */
int mp3_open(Mp3 *m, const char *path, const unsigned char *mem, long size);
void mp3_close(Mp3 *m);
/* The frames that follow, one block at most, valid until the next call; 0 at the end. */
long mp3_next(Mp3 *m, const int16_t **out);
/* Makes the next mp3_next start at `frame`. */
void mp3_seek(Mp3 *m, long frame);
extern char mp3_why[96];

#endif
