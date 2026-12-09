// The soundtrack on Windows: the same API as `decoder.c`'s MediaCodec one,
// over Media Foundation's source reader, which decodes AAC in an MPEG-4
// container (and MP3) with Windows' own codecs, so the desktop ships the
// same audio bytes the IPA and the APK do.
//
// Positions are frames counted as they are handed out, as on Android; a seek
// lands where the reader's first sample says, then throws decoded frames
// away until the frame asked for.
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
    /// The frame the sample in hand starts at, by its time stamp.
    int64_t pendingStart;
    int ended;
};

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
int64_t ska_audio_frame(const SkaAudioDecoder *decoder) { return decoder ? decoder->frame : 0; }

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
        if (written == 0 && position_us) {
            *position_us = decoder->frame * 1000000 / decoder->sampleRate;
        }
        int64_t take = decoder->pendingFrames - decoder->pendingOffset;
        if (take > frames - written) { take = frames - written; }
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
    if (!decoder) { return false; }
    if (frame < 0) { frame = 0; }
    int64_t start = frame - kSeekPrerollFrames;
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
    if (frame == 0) {
        // The top, as opened: counted from 0 whatever the first stamp says.
        decoder->frame = 0;
        return true;
    }
    if (!ska_fill(decoder)) {
        decoder->frame = frame;
        return false;
    }
    // Where the reader landed; then decoded frames thrown away up to `frame`.
    decoder->frame = decoder->pendingStart;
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
