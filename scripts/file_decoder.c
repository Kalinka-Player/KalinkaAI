// One decoder, demuxer and input window per worker. The worker terminates
// when its track ends or is cancelled. No files or sockets inside Wasm.
#include <emscripten.h>
#include <stdint.h>
#include <string.h>
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libswresample/swresample.h>
#include <mpc/mpcdec.h>

#define API EMSCRIPTEN_KEEPALIVE
#define BLOCK 65536

static int64_t cursor, length, position, frames, limit;
static int channels, rate;
static float output[BLOCK * 2];
static int available, used;
static const char *failure;

EM_ASYNC_JS(int, read_range, (double at, void *dest, int size), {
    return await Module.readRange(at, HEAPU8.subarray(dest, dest + size));
});

static int read_bytes(void *opaque, uint8_t *dest, int count) {
    if (length >= 0 && count > length - cursor) count = length - cursor;
    if (count <= 0) return AVERROR_EOF;
    const int got = read_range(cursor, dest, count);
    if (got <= 0) return AVERROR_EOF;
    cursor += got;
    return got;
}

static int64_t move(void *opaque, int64_t offset, int whence) {
    whence &= ~AVSEEK_FORCE;
    if (whence == AVSEEK_SIZE) return length;
    if (whence == SEEK_CUR) offset += cursor;
    else if (whence == SEEK_END) offset += length;
    else if (whence != SEEK_SET) return -1;
    if (offset < 0 || offset > length) return -1;
    return cursor = offset;
}

static int fail(const char *reason) {
    failure = reason;
    return -1;
}

// libmpcdec supplies gapless sample counts and sample seeking for SV7 and SV8.
static mpc_demux *mpc;
static float mpc_samples[MPC_DECODER_BUFFER_LENGTH];

static mpc_int32_t mpc_read(mpc_reader *r, void *dest, mpc_int32_t n) {
    const int got = read_bytes(NULL, dest, n);
    return got > 0 ? got : 0;
}

static mpc_bool_t mpc_seek(mpc_reader *r, mpc_int32_t at) {
    return move(NULL, at, SEEK_SET) >= 0;
}

static mpc_int32_t mpc_tell(mpc_reader *r) { return cursor; }
static mpc_int32_t mpc_length(mpc_reader *r) { return length; }
static mpc_bool_t mpc_seekable(mpc_reader *r) { return MPC_TRUE; }
static mpc_reader reader = {mpc_read, mpc_seek, mpc_tell, mpc_length, mpc_seekable, NULL};

static int open_mpc(void) {
    if (length <= 0 || length > INT32_MAX) return fail("Unsupported Musepack file length");
    mpc = mpc_demux_init(&reader);
    if (!mpc) return fail("Invalid Musepack file");
    mpc_streaminfo info;
    mpc_demux_get_info(mpc, &info);
    rate = info.sample_freq;
    channels = info.channels;
    frames = limit = mpc_streaminfo_get_length_samples(&info);
    return 0;
}

static int next_mpc(void) {
    mpc_frame_info part = {.buffer = mpc_samples};
    do {
        if (mpc_demux_decode(mpc, &part) != MPC_STATUS_OK)
            return fail("Musepack decoding failed");
        if (part.bits == -1) return 0;
    } while (!part.samples);
    return part.samples;
}

static AVFormatContext *format;
static AVCodecContext *codec;
static AVStream *stream;
static AVPacket *packet;
static AVFrame *frame;
static SwrContext *convert;
static int draining;
static int64_t start_time;

// The demuxer communicates encoder delay and padding to the decoder via
// packet side data. Drain the decoder even after the input is exhausted.
static int next_av(void) {
    for (;;) {
        int result = avcodec_receive_frame(codec, frame);
        if (result == 0) {
            if (frame->sample_rate != rate || frame->ch_layout.nb_channels != channels)
                return fail("Audio format changed mid-track");
            return frame->nb_samples;
        }
        if (result == AVERROR_EOF) return 0;
        if (result != AVERROR(EAGAIN) || draining) return fail("Audio decoding failed");
        for (;;) {
            result = av_read_frame(format, packet);
            if (result == AVERROR_EOF) {
                draining = 1;
                result = avcodec_send_packet(codec, NULL);
                break;
            }
            if (result < 0) return fail("Cannot read audio packet");
            const int audio = packet->stream_index == stream->index;
            if (audio) result = avcodec_send_packet(codec, packet);
            av_packet_unref(packet);
            if (audio) break;
        }
        if (result < 0) return fail("Cannot decode audio packet");
    }
}

static int open_av(void) {
    av_log_set_level(AV_LOG_ERROR);
    format = avformat_alloc_context();
    uint8_t *buffer = av_malloc(32768);
    if (!format || !buffer) return fail("Out of memory");
    format->pb = avio_alloc_context(buffer, 32768, 0, NULL, read_bytes, NULL,
                                    length > 0 ? move : NULL);
    if (!format->pb) return fail("Cannot allocate audio input");
    format->flags |= AVFMT_FLAG_CUSTOM_IO;
    format->probesize = 512 * 1024;
    format->max_analyze_duration = AV_TIME_BASE / 2;
    if (avformat_open_input(&format, NULL, NULL, NULL) < 0 ||
        avformat_find_stream_info(format, NULL) < 0)
        return fail("Cannot identify the audio file");
    const AVCodec *decoder = NULL;
    const int index = av_find_best_stream(format, AVMEDIA_TYPE_AUDIO, -1, -1, &decoder, 0);
    if (index < 0) return fail("No supported audio track");
    stream = format->streams[index];
    codec = avcodec_alloc_context3(decoder);
    packet = av_packet_alloc();
    frame = av_frame_alloc();
    if (!codec || !packet || !frame ||
        avcodec_parameters_to_context(codec, stream->codecpar) < 0)
        return fail("Invalid audio track");
    codec->pkt_timebase = stream->time_base;
    if (avcodec_open2(codec, decoder, NULL) < 0) return fail("Cannot open audio decoder");
    channels = codec->ch_layout.nb_channels;
    rate = codec->sample_rate;
    if (rate <= 0 || channels <= 0 || channels > 2) return fail("Expected mono or stereo audio");
    // Only change sample representation. Web Audio owns device resampling.
    if (swr_alloc_set_opts2(&convert, &codec->ch_layout, AV_SAMPLE_FMT_FLT, rate,
                            &codec->ch_layout, codec->sample_fmt, rate, 0, NULL) < 0 ||
        swr_init(convert) < 0)
        return fail("Unsupported sample format");
    start_time = stream->start_time == AV_NOPTS_VALUE ? 0 : stream->start_time;
    if (stream->duration > 0) {
        frames = av_rescale_q(stream->duration, stream->time_base, (AVRational){1, rate});
        // MP4 edit lists can end partway through the final AAC packet.
        // A bitrate estimate (e.g. raw ADTS) is never a cut point.
        if (codec->codec_id == AV_CODEC_ID_AAC &&
            !strncmp(format->iformat->name, "mov", 3) &&
            format->duration_estimation_method != AVFMT_DURATION_FROM_BITRATE)
            limit = frames;
    }
    return 0;
}

static int next(void) {
    used = 0;
    available = mpc ? next_mpc() : next_av();
    return available;
}

static int seek_to(int64_t target) {
    if (limit && target >= limit) {
        position = limit;
        return 0;
    }
    if (mpc) {
        if (mpc_demux_seek_sample(mpc, target) != MPC_STATUS_OK)
            return fail("Cannot seek Musepack file");
        position = target;
        return 0;
    }
    // Pre-roll transform codecs and the MP3 bit reservoir. Discard through
    // the requested sample, including when the nearest index is much earlier.
    const AVRational clock = {1, rate};
    if (length > 0 && target > rate && strcmp(format->iformat->name, "aac")) {
        const int64_t at = start_time + av_rescale_q(target - rate, clock, stream->time_base);
        if (av_seek_frame(format, stream->index, at, AVSEEK_FLAG_BACKWARD) >= 0) {
            avcodec_flush_buffers(codec);
            if (next() <= 0) return failure ? -1 : 0;
            if (frame->pts == AV_NOPTS_VALUE) return fail("Missing timestamp after seek");
            position = av_rescale_q(frame->pts - start_time, stream->time_base, clock);
            if (position > target) return fail("Seek skipped the requested sample");
        }
    }
    while (position < target) {
        if (used == available && next() <= 0) return failure ? -1 : 0;
        const int skip = FFMIN(available - used, target - position);
        position += skip;
        used += skip;
    }
    return 0;
}

API int audio_open(double bytes, int musepack, double offset_ms) {
    length = bytes;
    if ((musepack ? open_mpc() : open_av()) < 0) return 0;
    if (rate <= 0 || channels <= 0 || channels > 2) return fail("Invalid audio format");
    if (offset_ms > 0 && seek_to((int64_t)offset_ms * rate / 1000) < 0) return 0;
    return channels;
}

API int audio_rate(void) { return rate; }
API double audio_length(void) { return frames; }
API double audio_position(void) { return position; }
API const char *audio_error(void) { return failure; }
API float *audio_samples(void) { return output; }

API int audio_read(int count) {
    if (count <= 0 || count > BLOCK) return fail("Invalid audio block size");
    if (limit) count = FFMIN(count, limit - position);
    int done = 0;
    while (done < count) {
        if (used == available && next() <= 0) break;
        const int n = FFMIN(count - done, available - used);
        float *dest = output + done * channels;
        if (mpc) {
            memcpy(dest, mpc_samples + used * channels, n * channels * sizeof(float));
        } else {
            const int planar = av_sample_fmt_is_planar(frame->format);
            const int stride = av_get_bytes_per_sample(frame->format) * (planar ? 1 : channels);
            const uint8_t *in[2] = {frame->data[0] + used * stride,
                                    planar && channels == 2 ? frame->data[1] + used * stride : NULL};
            uint8_t *out = (uint8_t *)dest;
            if (swr_convert(convert, &out, n, in, n) != n)
                return fail("Sample conversion failed");
        }
        used += n;
        done += n;
        position += n;
    }
    return failure ? -1 : done;
}
