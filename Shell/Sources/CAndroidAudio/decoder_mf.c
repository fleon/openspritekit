// The soundtrack on Windows: the same API as `decoder.c`'s MediaCodec one,
// over Media Foundation's source reader, which decodes AAC in an MPEG-4
// container (and MP3) with Windows' own codecs, so the desktop ships the
// same audio bytes the IPA and the APK do.
//
// Positions are frames counted as they are handed out, as on Android; a seek
// lands where the reader's first sample says, then throws decoded frames
// away until the frame asked for.
//
// Media Foundation hands back the encoder's priming and the padding after
// the last frame, which Apple's and Android's decoders trim: they're read
// from the file (iTunes' `iTunSMPB`, else the edit list) and trimmed here,
// so frame 0 is the music's first and a loop point is the same frame on
// every platform.
#ifdef _WIN32
#define COBJMACROS
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <propidl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "CAndroidAudio.h"

/// How far before a seek's frame decoding starts, as in `decoder.c`.
static const int64_t kSeekPrerollFrames = 4096;
static const DWORD kAudioStream = (DWORD)MF_SOURCE_READER_FIRST_AUDIO_STREAM;

struct SkaAudioDecoder {
    IMFSourceReader *reader;
    int32_t sampleRate;
    int32_t channels;
    int64_t durationUs;
    /// The frame the next read hands out.
    int64_t frame;
    /// The sample in hand, decoded: `pendingFrames` frames, `pendingOffset` of them handed out.
    int16_t *pending;
    int64_t pendingCapacity;
    int64_t pendingFrames;
    int64_t pendingOffset;
    /// The decoded frame the sample in hand starts at, by its time stamp.
    int64_t pendingStart;
    /// The encoder's priming, in decoded frames, and the music's own length
    /// after it (0 when the file doesn't say).
    int64_t priming;
    int64_t valid;
    int ended;
    /// The reader reported a stream error: it takes no more calls, so the
    /// track stays ended, seeks included (a looping track seeks back).
    int failed;
};

/// `needle` in `bytes`, from `from`; -1 if it isn't there.
static int64_t ska_find(const unsigned char *bytes, int64_t length, int64_t from, const char *needle) {
    const size_t size = strlen(needle);
    for (int64_t at = from; at + (int64_t)size <= length; at++) {
        if (bytes[at] == (unsigned char)needle[0] && memcmp(bytes + at, needle, size) == 0) { return at; }
    }
    return -1;
}

static uint32_t ska_be32(const unsigned char *bytes) {
    return (uint32_t)bytes[0] << 24 | (uint32_t)bytes[1] << 16 | (uint32_t)bytes[2] << 8 | bytes[3];
}

static uint64_t ska_be64(const unsigned char *bytes) {
    return (uint64_t)ska_be32(bytes) << 32 | ska_be32(bytes + 4);
}

static wchar_t *ska_wide(const char *path);

/// The priming and the music's length, in frames at `rate`, as the file
/// says: iTunes' `iTunSMPB` (" 00000000 <priming> <padding> <length> …", in
/// hex), else the first edit list's start, with its length in the movie's
/// timescale.
static void ska_gapless(const char *path, int32_t rate, int64_t *priming, int64_t *valid) {
    *priming = 0;
    *valid = 0;
    wchar_t *wide = ska_wide(path);
    FILE *file = wide ? _wfopen(wide, L"rb") : NULL;
    free(wide);
    if (!file) { return; }
    fseek(file, 0, SEEK_END);
    long length = ftell(file);
    fseek(file, 0, SEEK_SET);
    unsigned char *bytes = length > 0 ? malloc((size_t)length) : NULL;
    if (!bytes || fread(bytes, 1, (size_t)length, file) != (size_t)length) {
        free(bytes);
        fclose(file);
        return;
    }
    fclose(file);

    int64_t tag = ska_find(bytes, length, 0, "iTunSMPB");
    int64_t text = tag >= 0 ? ska_find(bytes, length, tag, "data") : -1;
    if (text >= 0 && text + 12 < length) {
        // The data atom's type and locale, then the text.
        char value[160] = { 0 };
        int64_t start = text + 12;
        int64_t count = length - start < (int64_t)sizeof value - 1 ? length - start : (int64_t)sizeof value - 1;
        memcpy(value, bytes + start, (size_t)count);
        unsigned int zero = 0, first = 0, padding = 0;
        unsigned long long frames = 0;
        if (sscanf(value, " %x %x %x %llx", &zero, &first, &padding, &frames) == 4) {
            *priming = first;
            *valid = (int64_t)frames;
            free(bytes);
            return;
        }
    }

    int64_t movie = ska_find(bytes, length, 0, "mvhd");
    int64_t edits = ska_find(bytes, length, 0, "elst");
    if (movie >= 0 && edits >= 0 && edits + 32 < length && movie + 32 < length) {
        const unsigned char *m = bytes + movie + 4;
        uint64_t timescale = m[0] == 1 ? ska_be32(m + 4 + 16) : ska_be32(m + 4 + 8);
        const unsigned char *e = bytes + edits + 4;
        // An atom of its own (its size just before its name) with a few
        // entries, not the four letters in some other atom's bytes.
        uint32_t size = ska_be32(bytes + edits - 4);
        uint32_t entries = ska_be32(e + 4);
        if (size >= 28 && size <= 4096 && entries >= 1 && entries <= 16 && timescale > 0) {
            uint64_t duration;
            int64_t mediaTime;
            if (e[0] == 1) {
                duration = ska_be64(e + 8);
                mediaTime = (int64_t)ska_be64(e + 16);
            } else {
                duration = ska_be32(e + 8);
                mediaTime = (int32_t)ska_be32(e + 12);
            }
            if (mediaTime > 0 && mediaTime < rate) { *priming = mediaTime; }
            *valid = (int64_t)(duration * (uint64_t)rate / timescale);
        }
    }
    free(bytes);
}

static void ska_mf_log(const char *what, HRESULT hr) {
    fprintf(stderr, "E audio: %s failed (HRESULT 0x%08lx)\n", what, (unsigned long)hr);
    fflush(stderr);
}

/// COM on the calling thread (the opener's queue and the mixer's thread
/// both call in), then Media Foundation, once.
static int ska_mf_ready(void) {
    static volatile LONG started = 0;
    HRESULT hr = CoInitializeEx(NULL, COINIT_MULTITHREADED);
    (void)hr; // S_FALSE when already, RPC_E_CHANGED_MODE on an STA thread: both usable
    if (InterlockedCompareExchange(&started, 1, 0) == 0) {
        HRESULT startup = MFStartup(MF_VERSION, MFSTARTUP_LITE);
        if (FAILED(startup)) {
            ska_mf_log("MFStartup", startup);
            InterlockedExchange(&started, -1);
            return 0;
        }
        InterlockedExchange(&started, 2);
    }
    while (started == 1) { Sleep(0); }
    return started == 2;
}

static wchar_t *ska_wide(const char *path) {
    int length = MultiByteToWideChar(CP_UTF8, 0, path, -1, NULL, 0);
    if (length <= 0) { return NULL; }
    wchar_t *wide = malloc(sizeof(wchar_t) * (size_t)length);
    if (wide) { MultiByteToWideChar(CP_UTF8, 0, path, -1, wide, length); }
    return wide;
}

SkaAudioDecoder *ska_audio_open_path(const char *path) {
    if (!path || !ska_mf_ready()) { return NULL; }
    wchar_t *wide = ska_wide(path);
    if (!wide) { return NULL; }
    IMFSourceReader *reader = NULL;
    HRESULT hr = MFCreateSourceReaderFromURL(wide, NULL, &reader);
    free(wide);
    if (FAILED(hr)) { ska_mf_log("MFCreateSourceReaderFromURL", hr); return NULL; }

    IMFSourceReader_SetStreamSelection(reader, (DWORD)MF_SOURCE_READER_ALL_STREAMS, FALSE);
    IMFSourceReader_SetStreamSelection(reader, kAudioStream, TRUE);

    // Signed 16-bit PCM at the file's own rate and channels.
    IMFMediaType *wanted = NULL;
    hr = MFCreateMediaType(&wanted);
    if (SUCCEEDED(hr)) { hr = IMFMediaType_SetGUID(wanted, &MF_MT_MAJOR_TYPE, &MFMediaType_Audio); }
    if (SUCCEEDED(hr)) { hr = IMFMediaType_SetGUID(wanted, &MF_MT_SUBTYPE, &MFAudioFormat_PCM); }
    if (SUCCEEDED(hr)) { hr = IMFMediaType_SetUINT32(wanted, &MF_MT_AUDIO_BITS_PER_SAMPLE, 16); }
    if (SUCCEEDED(hr)) { hr = IMFSourceReader_SetCurrentMediaType(reader, kAudioStream, NULL, wanted); }
    if (wanted) { IMFMediaType_Release(wanted); }
    if (FAILED(hr)) { ska_mf_log("asking for 16-bit PCM", hr); IMFSourceReader_Release(reader); return NULL; }

    IMFMediaType *actual = NULL;
    UINT32 rate = 0, channels = 0;
    hr = IMFSourceReader_GetCurrentMediaType(reader, kAudioStream, &actual);
    if (SUCCEEDED(hr)) {
        IMFMediaType_GetUINT32(actual, &MF_MT_AUDIO_SAMPLES_PER_SECOND, &rate);
        IMFMediaType_GetUINT32(actual, &MF_MT_AUDIO_NUM_CHANNELS, &channels);
        IMFMediaType_Release(actual);
    }
    if (rate == 0 || channels == 0) { ska_mf_log("reading the PCM format", hr); IMFSourceReader_Release(reader); return NULL; }

    SkaAudioDecoder *decoder = calloc(1, sizeof(SkaAudioDecoder));
    if (!decoder) { IMFSourceReader_Release(reader); return NULL; }
    decoder->reader = reader;
    decoder->sampleRate = (int32_t)rate;
    decoder->channels = (int32_t)channels;

    PROPVARIANT duration;
    PropVariantInit(&duration);
    if (SUCCEEDED(IMFSourceReader_GetPresentationAttribute(reader, (DWORD)MF_SOURCE_READER_MEDIASOURCE, &MF_PD_DURATION, &duration))
        && duration.vt == VT_UI8) {
        decoder->durationUs = (int64_t)(duration.uhVal.QuadPart / 10);
    }
    PropVariantClear(&duration);

    ska_gapless(path, decoder->sampleRate, &decoder->priming, &decoder->valid);
    if (decoder->valid > 0) { decoder->durationUs = decoder->valid * 1000000 / decoder->sampleRate; }
    // The priming's frames come first and are thrown away as they're read.
    decoder->frame = -decoder->priming;
    return decoder;
}

/// Next to the executable, the APK's assets are files.
SkaAudioDecoder *ska_audio_open_asset(const char *path) {
    return ska_audio_open_path(path);
}

bool ska_audio_has_asset(const char *path) {
    wchar_t *wide = path ? ska_wide(path) : NULL;
    if (!wide) { return false; }
    DWORD attributes = GetFileAttributesW(wide);
    free(wide);
    return attributes != INVALID_FILE_ATTRIBUTES && !(attributes & FILE_ATTRIBUTE_DIRECTORY);
}

bool ska_audio_use_asset_manager(void *jni_env, void *activity) {
    (void)jni_env;
    (void)activity;
    return true;
}

int32_t ska_audio_sample_rate(const SkaAudioDecoder *decoder) { return decoder ? decoder->sampleRate : 0; }
int32_t ska_audio_channels(const SkaAudioDecoder *decoder) { return decoder ? decoder->channels : 0; }
int64_t ska_audio_duration_us(const SkaAudioDecoder *decoder) { return decoder ? decoder->durationUs : 0; }
int64_t ska_audio_frame(const SkaAudioDecoder *decoder) { return decoder && decoder->frame > 0 ? decoder->frame : 0; }

/// Decodes the next sample into `pending`. False at the end, or on an error.
static int ska_fill(SkaAudioDecoder *decoder) {
    decoder->pendingFrames = 0;
    decoder->pendingOffset = 0;
    if (decoder->ended) { return 0; }
    ska_mf_ready();
    for (;;) {
        DWORD flags = 0;
        LONGLONG stamp = 0;
        IMFSample *sample = NULL;
        HRESULT hr = IMFSourceReader_ReadSample(decoder->reader, kAudioStream, 0, NULL, &flags, &stamp, &sample);
        if (FAILED(hr)) {
            ska_mf_log("ReadSample", hr);
            decoder->ended = 1;
            return 0;
        }
        // A decode or stream error ends the track for good: the reader
        // takes no more calls once it has set the flag.
        if (flags & MF_SOURCE_READERF_ERROR) {
            if (sample) { IMFSample_Release(sample); }
            fprintf(stderr, "E audio: ReadSample reported a stream error; the track ends\n");
            fflush(stderr);
            decoder->failed = 1;
            decoder->ended = 1;
            return 0;
        }
        if (flags & MF_SOURCE_READERF_ENDOFSTREAM) {
            if (sample) { IMFSample_Release(sample); }
            decoder->ended = 1;
            return 0;
        }
        if (!sample) { continue; }
        IMFMediaBuffer *buffer = NULL;
        int64_t frames = 0;
        if (SUCCEEDED(IMFSample_ConvertToContiguousBuffer(sample, &buffer))) {
            BYTE *data = NULL;
            DWORD length = 0;
            if (SUCCEEDED(IMFMediaBuffer_Lock(buffer, &data, NULL, &length))) {
                const int64_t frameBytes = (int64_t)decoder->channels * 2;
                frames = (int64_t)length / frameBytes;
                if (frames > decoder->pendingCapacity) {
                    int16_t *grown = realloc(decoder->pending, (size_t)(frames * frameBytes));
                    if (grown) {
                        decoder->pending = grown;
                        decoder->pendingCapacity = frames;
                    } else {
                        frames = 0;
                    }
                }
                if (frames > 0) { memcpy(decoder->pending, data, (size_t)(frames * frameBytes)); }
                IMFMediaBuffer_Unlock(buffer);
            }
            IMFMediaBuffer_Release(buffer);
        }
        IMFSample_Release(sample);
        if (frames > 0) {
            decoder->pendingFrames = frames;
            decoder->pendingStart = (int64_t)((stamp * (LONGLONG)decoder->sampleRate + 5000000) / 10000000);
            return 1;
        }
    }
}

int64_t ska_audio_read(SkaAudioDecoder *decoder, int16_t *out, int64_t frames, int64_t *position_us) {
    if (!decoder || !out || frames <= 0) { return 0; }
    int64_t written = 0;
    while (written < frames) {
        if (decoder->pendingOffset >= decoder->pendingFrames && !ska_fill(decoder)) { break; }
        int64_t available = decoder->pendingFrames - decoder->pendingOffset;
        // The priming, before frame 0, is never handed out.
        if (decoder->frame < 0) {
            int64_t skip = -decoder->frame < available ? -decoder->frame : available;
            decoder->pendingOffset += skip;
            decoder->frame += skip;
            continue;
        }
        // Nor the padding after the music's last frame.
        if (decoder->valid > 0 && decoder->frame >= decoder->valid) {
            decoder->ended = 1;
            break;
        }
        if (written == 0 && position_us) {
            *position_us = decoder->frame * 1000000 / decoder->sampleRate;
        }
        int64_t take = available;
        if (take > frames - written) { take = frames - written; }
        if (decoder->valid > 0 && take > decoder->valid - decoder->frame) { take = decoder->valid - decoder->frame; }
        memcpy(out + written * decoder->channels,
               decoder->pending + decoder->pendingOffset * decoder->channels,
               (size_t)(take * decoder->channels * 2));
        decoder->pendingOffset += take;
        decoder->frame += take;
        written += take;
    }
    return written;
}

bool ska_audio_seek_frame(SkaAudioDecoder *decoder, int64_t frame) {
    if (!decoder || decoder->failed) { return false; }
    if (frame < 0) { frame = 0; }
    if (decoder->valid > 0 && frame > decoder->valid) { frame = decoder->valid; }
    // Decoded frames count the priming; positions don't.
    int64_t start = frame + decoder->priming - kSeekPrerollFrames;
    if (start < 0) { start = 0; }
    ska_mf_ready();
    PROPVARIANT position;
    PropVariantInit(&position);
    position.vt = VT_I8;
    position.hVal.QuadPart = start * 10000000 / decoder->sampleRate;
    const GUID timeFormat = { 0 }; // GUID_NULL: 100-nanosecond units
    HRESULT hr = IMFSourceReader_SetCurrentPosition(decoder->reader, &timeFormat, &position);
    PropVariantClear(&position);
    if (FAILED(hr)) { ska_mf_log("SetCurrentPosition", hr); return false; }
    decoder->ended = 0;
    decoder->pendingFrames = 0;
    decoder->pendingOffset = 0;
    if (start == 0) {
        // The top, as opened: counted from the first decoded frame whatever
        // its stamp says, the priming thrown away as it's read.
        decoder->frame = -decoder->priming;
    } else {
        if (!ska_fill(decoder)) {
            decoder->frame = frame;
            return false;
        }
        // Where the reader landed.
        decoder->frame = decoder->pendingStart - decoder->priming;
    }
    // Decoded frames thrown away up to `frame`.
    while (decoder->frame < frame) {
        if (decoder->pendingOffset >= decoder->pendingFrames && !ska_fill(decoder)) { return false; }
        int64_t skip = decoder->pendingFrames - decoder->pendingOffset;
        if (skip > frame - decoder->frame) { skip = frame - decoder->frame; }
        decoder->pendingOffset += skip;
        decoder->frame += skip;
    }
    return true;
}

bool ska_audio_seek(SkaAudioDecoder *decoder, int64_t position_us) {
    if (!decoder) { return false; }
    return ska_audio_seek_frame(decoder, (position_us * decoder->sampleRate + 500000) / 1000000);
}

void ska_audio_close(SkaAudioDecoder *decoder) {
    if (!decoder) { return; }
    if (decoder->reader) { IMFSourceReader_Release(decoder->reader); }
    free(decoder->pending);
    free(decoder);
}
#endif /* _WIN32 */
