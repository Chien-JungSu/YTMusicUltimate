#import "YTMUKTVKey.h"
#import "YTMUKTVAnalysis.h"
#import "Utils/RubberBand/rubberband/rubberband-c.h"

const float YTMUKTVKeyLevel = 0.7;

enum { kChunk = 2048 };

// Without real time, Rubber Band makes up for its latency by itself, and gives as many frames as it gets
static BOOL changeKey(int semitones, BOOL isVoice, const int16_t *samples, const int16_t *without, int64_t frames, FILE *stream, BOOL (^isCancelled)(void), void (^progress)(float)) {
    RubberBandOptions options = RubberBandOptionProcessOffline | RubberBandOptionEngineFiner | RubberBandOptionThreadingNever;
    // Voices are in the middle
    if (isVoice) options |= RubberBandOptionFormantPreserved | RubberBandOptionChannelsTogether;
    RubberBandState state = rubberband_new(YTMUKTVSampleRate, 2, options, 1, pow(2, semitones / 12.0));
    if (!state) return NO;
    rubberband_set_max_process_size(state, kChunk);
    rubberband_set_expected_input_duration(state, (unsigned)frames);

    float left[kChunk], right[kChunk], *channels[] = {left, right};
    int16_t result[2 * kChunk];
    int64_t read = 0, written = 0;
    int lastPercent = -1;
    BOOL isOK = YES;
    while (isOK && read < frames && !isCancelled()) {
        int count = (int)MIN(kChunk, frames - read);
        for (int i = 0; i < count; i++) {
            int64_t sample = 2 * (read + i);
            left[i] = (samples[sample] - (without ? without[sample] : 0)) / 32768.0f;
            right[i] = (samples[sample + 1] - (without ? without[sample + 1] : 0)) / 32768.0f;
        }
        read += count;
        rubberband_process(state, (const float *const *)channels, count, read == frames);

        int available;
        while (isOK && written < frames && (available = rubberband_available(state)) > 0) {
            int length = (int)rubberband_retrieve(state, channels, (unsigned)MIN(MIN(available, kChunk), frames - written));
            if (length <= 0) break;
            for (int i = 0; i < length; i++) {
                result[2 * i] = (int16_t)lrintf(fmaxf(-1, fminf(1, YTMUKTVKeyLevel * left[i])) * 32767);
                result[2 * i + 1] = (int16_t)lrintf(fmaxf(-1, fminf(1, YTMUKTVKeyLevel * right[i])) * 32767);
            }
            isOK = fwrite(result, 2 * sizeof(int16_t), length, stream) == (size_t)length;
            written += length;
        }

        int percent = (int)(100 * read / frames);
        if (percent != lastPercent) progress((lastPercent = percent) / 100.0f);
    }
    rubberband_delete(state);
    if (!isOK || read < frames) return NO;
    // At most a few frames, if any
    memset(result, 0, sizeof(result));
    if (frames - written > kChunk) return NO;
    return fwrite(result, 2 * sizeof(int16_t), frames - written, stream) == (size_t)(frames - written);
}

NSData *YTMUKTVChangeKey(NSInteger semitones, BOOL isVoice, const int16_t *samples, const int16_t *without, int64_t frames, NSURL *file, BOOL (^isCancelled)(void), void (^progress)(float)) {
    if (frames <= 0 || frames > INT32_MAX) return nil;
    FILE *stream = fopen(file.fileSystemRepresentation, "wb");
    if (!stream) return nil;
    BOOL isOK = changeKey((int)semitones, isVoice, samples, without, frames, stream, isCancelled, progress);
    if (fclose(stream) != 0) isOK = NO; // The iPhone may be full
    return isOK ? [NSData dataWithContentsOfURL:file options:NSDataReadingMappedAlways error:nil] : nil;
}
