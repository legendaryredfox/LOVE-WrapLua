/* MP3 on the Media Engine, one frame per sceAudiocodecDecode call. sceMp3 would do the stream parsing but it has 2 handles; a codec
 * context has no count limit, only the Media Engine memory each one holds. The data is cut into frames here and the decoder keeps
 * its own state (bit reservoir, overlap) between calls. */
#include <pspkernel.h>
#include <stdlib.h>
#include <string.h>
#include <malloc.h>
#include <psputility.h>
#include <pspaudiocodec.h>
#include "mp3.h"

#define MP3_FRAME_MAX 1472        /* the longest Layer III frame is 1441 bytes; a multiple of the 64-byte cache line */
#define MP3_PCM     4608          /* one decoded frame: 1152 stereo frames of 16 bits */
#define MP3_CTX     128           /* the codec context the Media Engine reads, 65 words, cache line aligned */

char mp3_why[96];
static int mp3_state = 0;          /* 0 untried, 1 ready, -1 the module did not load */

static int mp3_boot(void) {
    if (mp3_state) return mp3_state > 0;
    mp3_state = -1;
    int r = sceUtilityLoadAvModule(PSP_AV_MODULE_AVCODEC);
    if (r < 0) { snprintf(mp3_why, sizeof mp3_why, "loading avcodec: %08x", (unsigned)r); return 0; }
    mp3_state = 1;
    return 1;
}

void mp3_close(Mp3 *m) {
    if (m->ctx_ready) sceAudiocodecReleaseEDRAM(m->ctx);
    if (m->fp) fclose(m->fp);
    free(m->ctx); free(m->in); free(m->pcm);
    memset(m, 0, sizeof *m);
}

/* Layer III frame header at h: returns the frame length in bytes (0 when it is not a usable header) and fills in the
 * stream parameters. */
static int mp3_header(const unsigned char *h, int *rate, int *channels, int *spf) {
    static const int br1[16] = { 0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0 };
    static const int br2[16] = { 0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 0 };
    static const int sr[3] = { 44100, 48000, 32000 };
    if (h[0] != 0xFF || (h[1] & 0xE0) != 0xE0) return 0;
    int ver = (h[1] >> 3) & 3, layer = (h[1] >> 1) & 3, bi = h[2] >> 4, si = (h[2] >> 2) & 3;
    if (ver == 1 || layer != 1 || bi == 0 || bi == 15 || si == 3) return 0;
    int r = sr[si] >> (ver == 3 ? 0 : ver == 2 ? 1 : 2);
    int kbps = ver == 3 ? br1[bi] : br2[bi];
    int len = (ver == 3 ? 144 : 72) * kbps * 1000 / r + ((h[2] >> 1) & 1);
    if (rate) *rate = r;
    if (channels) *channels = ((h[3] >> 6) & 3) == 3 ? 1 : 2;
    if (spf) *spf = ver == 3 ? 1152 : 576;
    return len;
}

/* n bytes at `at`, read through the file's own buffer when they follow the last ones. */
static int rd(Mp3 *m, long at, void *to, long n) {
    if (at < 0 || at + n > m->end) return 0;
    if (m->mem) { memcpy(to, m->mem + at, (size_t)n); return 1; }
    if (m->fpos != at && fseek(m->fp, at, SEEK_SET)) { m->fpos = -1; return 0; }
    if (fread(to, 1, (size_t)n, m->fp) != (size_t)n) { m->fpos = -1; return 0; }
    m->fpos = at + n;
    return 1;
}

/* Loads the next frame into m->in; returns its length, 0 at the end of the data. */
static int mp3_read_frame(Mp3 *m) {
    for (int skipped = 0; skipped < 8192; skipped++) {
        unsigned char h[4];
        if (!rd(m, m->pos, h, 4)) return 0;
        int len = mp3_header(h, NULL, NULL, NULL);
        if (len > 4 && len <= MP3_FRAME_MAX && m->pos + len <= m->end) {
            memcpy(m->in, h, 4);
            if (!rd(m, m->pos + 4, m->in + 4, len - 4)) return 0;
            m->pos += len;
            return len;
        }
        m->pos++;                                     /* not a frame here: look at the next byte */
    }
    return 0;
}

/* Skips the frames before `block` without decoding them. */
static void mp3_skip_to(Mp3 *m, long block) {
    m->pos = m->start;
    for (long i = 0; i < block; i++) {
        unsigned char h[4];
        if (!rd(m, m->pos, h, 4)) break;
        int len = mp3_header(h, NULL, NULL, NULL);
        if (len <= 4) break;
        m->pos += len;
    }
}

/* Decodes the next frame of the file into m->pcm. A frame that does not decode is silent, so what follows keeps its place. */
static int mp3_block(Mp3 *m) {
    int len = mp3_read_frame(m);
    if (!len) return 0;
    m->ctx[6] = (unsigned long)m->in;
    m->ctx[7] = (unsigned long)len;                   /* the input size: older emulators read it from here */
    m->ctx[8] = (unsigned long)m->pcm;
    m->ctx[9] = MP3_PCM;                              /* and the room for the output */
    sceKernelDcacheWritebackInvalidateRange(m->in, MP3_FRAME_MAX);
    sceKernelDcacheWritebackInvalidateRange(m->ctx, 0x80);
    int r = sceAudiocodecDecode(m->ctx, PSP_CODEC_MP3);
    sceKernelDcacheWritebackInvalidateRange(m->ctx, 0x80);
    sceKernelDcacheWritebackInvalidateRange(m->pcm, MP3_PCM);
    if (r < 0 || (int)m->ctx[9] <= 0) memset(m->pcm, 0, (size_t)m->spf * 4);
    return 1;
}

long mp3_next(Mp3 *m, const int16_t **out) {
    while (m->want < m->length && mp3_block(m)) {
        long first = m->at - m->skip;                 /* the block's first frame in the sound */
        m->at += m->spf;
        long from = m->want - first, to = m->length - first;
        if (from < 0) from = 0;
        if (to > m->spf) to = m->spf;
        if (from >= to) continue;
        *out = m->pcm + from * 2;
        m->want = first + to;
        return to - from;
    }
    return 0;
}

/* Two blocks in front are decoded and dropped, so the decoder's bit reservoir and overlap are warm. */
void mp3_seek(Mp3 *m, long frame) {
    long block = (frame + m->skip) / m->spf, pre = block < 2 ? block : 2;
    mp3_skip_to(m, block - pre);
    m->want = frame;
    for (long i = 0; i < pre; i++) if (!mp3_block(m)) break;
    m->at = block * m->spf;
}

/* Bytes of an ID3v2 tag at the start, 0 when there is none. *mono: `lovepsp package` marked the file as made from a mono one. */
static long id3_size(Mp3 *m, int *mono) {
    static const char mark[] = "channels\0001";
    unsigned char h[10], tag[512];
    if (!rd(m, 0, h, 10) || memcmp(h, "ID3", 3)) return 0;
    long n = ((long)(h[6] & 0x7F) << 21) | ((long)(h[7] & 0x7F) << 14) | ((long)(h[8] & 0x7F) << 7) | (h[9] & 0x7F);
    long look = n < (long)sizeof tag ? n : (long)sizeof tag;
    if (rd(m, 10, tag, look)) for (long i = 0; i + (long)sizeof mark - 1 <= look; i++) if (!memcmp(tag + i, mark, sizeof mark - 1)) *mono = 1;
    return 10 + n + ((h[5] & 0x10) ? 10 : 0);
}

static unsigned long be32(const unsigned char *p) { return ((unsigned long)p[0] << 24) | (p[1] << 16) | (p[2] << 8) | p[3]; }

/* The first frame of an encoder's file is often no audio but a tag, Xing or Info: how many frames follow and, from LAME and
 * FFmpeg, how many samples the codec added in front and at the end. Returns 0 when it is an audio frame. */
static int read_tag(Mp3 *m, int len, long *delay, long *padding) {
    const unsigned char *in = m->in;
    for (int i = 4; i + 12 <= len && i < 52; i++) {
        if (memcmp(in + i, "Xing", 4) && memcmp(in + i, "Info", 4)) continue;
        unsigned long flags = be32(in + i + 4);
        int at = i + 8;
        if (flags & 1) { m->blocks = (long)be32(in + at); at += 4; }
        if (flags & 2) at += 4;
        if (flags & 4) at += 100;
        if (flags & 8) at += 4;
        if (at + 24 <= len && in[at] == 'L') {
            *delay = in[at + 21] << 4 | in[at + 22] >> 4;
            *padding = (in[at + 22] & 15) << 8 | in[at + 23];
        }
        return 1;
    }
    return 0;
}

int mp3_open(Mp3 *m, const char *path, const unsigned char *mem, long size) {
    memset(m, 0, sizeof *m);
    if (!mp3_boot()) return 0;
    m->fpos = -1;
    if (mem) { m->mem = mem; m->end = size; }
    else {
        m->fp = fopen(path, "rb");
        if (!m->fp) { snprintf(mp3_why, sizeof mp3_why, "cannot open the file"); return 0; }
        fseek(m->fp, 0, SEEK_END);
        m->end = ftell(m->fp);
    }
    int mono = 0;
    char tag[3];
    m->start = m->pos = id3_size(m, &mono);
    if (rd(m, m->end - 128, tag, 3) && !memcmp(tag, "TAG", 3)) m->end -= 128;   /* an ID3v1 tag */
    m->ctx = memalign(64, MP3_CTX);
    m->in = memalign(64, MP3_FRAME_MAX);
    m->pcm = memalign(64, MP3_PCM);
    if (m->end <= m->start || !m->ctx || !m->in || !m->pcm) { snprintf(mp3_why, sizeof mp3_why, "empty file or out of memory"); mp3_close(m); return 0; }

    int len = mp3_read_frame(m), spf = 0;
    if (!len || !mp3_header(m->in, &m->rate, &m->channels, &spf)) { snprintf(mp3_why, sizeof mp3_why, "no MP3 frame found"); mp3_close(m); return 0; }
    if (mono) m->channels = 1;
    m->spf = spf;
    long delay = -1, padding = 0;
    if (read_tag(m, len, &delay, &padding)) m->start = m->pos;
    if (m->blocks <= 0) m->blocks = (m->end - m->start) / len;   /* constant bit rate estimate */
    m->length = m->blocks * m->spf;
    if (delay >= 0) {
        m->length -= delay + padding;
        m->skip = delay + 529;                        /* the decoder's own delay */
    }
    if (m->length <= 0) { snprintf(mp3_why, sizeof mp3_why, "no sound in the file"); mp3_close(m); return 0; }

    memset(m->ctx, 0, MP3_CTX);
    m->ctx[5] = 1;                                    /* inited */
    int r = sceAudiocodecCheckNeedMem(m->ctx, PSP_CODEC_MP3);
    if (r < 0) { snprintf(mp3_why, sizeof mp3_why, "sceAudiocodecCheckNeedMem: %08x", (unsigned)r); mp3_close(m); return 0; }
    r = sceAudiocodecGetEDRAM(m->ctx, PSP_CODEC_MP3);
    if (r < 0) { snprintf(mp3_why, sizeof mp3_why, "sceAudiocodecGetEDRAM: %08x", (unsigned)r); mp3_close(m); return 0; }
    m->ctx_ready = 1;
    m->ctx[10] = 0x5A1;                               /* largest frame, the decoder's upper bound for the input */
    r = sceAudiocodecInit(m->ctx, PSP_CODEC_MP3);
    if (r < 0) { snprintf(mp3_why, sizeof mp3_why, "sceAudiocodecInit: %08x", (unsigned)r); mp3_close(m); return 0; }
    m->pos = m->start;
    return 1;
}
