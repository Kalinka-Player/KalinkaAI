// One decoder per worker. All offsets are in the original file.
#include <emscripten.h>
#include <stdint.h>
#define DR_FLAC_NO_STDIO
#define DR_FLAC_NO_OGG
#define DR_FLAC_IMPLEMENTATION
#include "dr_flac.h"
#define DR_WAV_NO_STDIO
#define DR_WAV_IMPLEMENTATION
#include "dr_wav.h"

static drflac *flac;
static drwav wav;
static int64_t cursor, length;
static float samples[65536 * 2];

EM_ASYNC_JS(int, read_range, (double at, void *dest, int size), {
    return await Module.readRange(at, HEAPU8.subarray(dest, dest + size));
});

static size_t read_bytes(void *user, void *dest, size_t bytes) {
    if (bytes > length - cursor) bytes = length - cursor;
    if (bytes == 0) return 0;
    int count = read_range(cursor, dest, bytes);
    cursor += count;
    return count;
}

static int move(int64_t base, int offset) {
    const int64_t next = base + offset;
    if (next < 0 || next > length) return 0;
    cursor = next;
    return 1;
}

static drflac_bool32 flac_seek(void *user, int offset, drflac_seek_origin origin) {
    return move(origin == DRFLAC_SEEK_SET ? 0 : origin == DRFLAC_SEEK_CUR ? cursor : length, offset);
}

static drwav_bool32 wav_seek(void *user, int offset, drwav_seek_origin origin) {
    return move(origin == DRWAV_SEEK_SET ? 0 : origin == DRWAV_SEEK_CUR ? cursor : length, offset);
}

static drflac_bool32 flac_tell(void *user, drflac_int64 *at) {
    *at = cursor;
    return 1;
}

static drwav_bool32 wav_tell(void *user, drwav_int64 *at) {
    *at = cursor;
    return 1;
}

EMSCRIPTEN_KEEPALIVE
int cue_open(int isFlac, double bytes) {
    length = bytes;
    if (isFlac) {
        flac = drflac_open(read_bytes, flac_seek, flac_tell, NULL, NULL);
        return flac ? flac->channels : 0;
    }
    if (!drwav_init(&wav, read_bytes, wav_seek, wav_tell, NULL, NULL)) return 0;
    return wav.channels;
}

EMSCRIPTEN_KEEPALIVE
double cue_length(void) {
    return flac ? flac->totalPCMFrameCount : wav.totalPCMFrameCount;
}

EMSCRIPTEN_KEEPALIVE
int cue_rate(void) {
    return flac ? flac->sampleRate : wav.sampleRate;
}

EMSCRIPTEN_KEEPALIVE
int cue_depth(void) {
    return flac ? flac->bitsPerSample : wav.bitsPerSample;
}

EMSCRIPTEN_KEEPALIVE
int cue_seek(double first) {
    return flac ? drflac_seek_to_pcm_frame(flac, first)
                : drwav_seek_to_pcm_frame(&wav, first);
}

EMSCRIPTEN_KEEPALIVE
float *cue_samples(void) { return samples; }

EMSCRIPTEN_KEEPALIVE
unsigned cue_read_some(unsigned count) {
    if (count > 65536 || (flac ? flac->channels : wav.channels) > 2) return 0;
    return flac ? drflac_read_pcm_frames_f32(flac, count, samples)
                : drwav_read_pcm_frames_f32(&wav, count, samples);
}

// Exact reads keep the ABI used by already open browser tabs.
EMSCRIPTEN_KEEPALIVE
float *cue_read(unsigned count) {
    return cue_read_some(count) == count ? samples : NULL;
}
