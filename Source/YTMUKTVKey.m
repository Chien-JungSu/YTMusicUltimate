#import "YTMUKTVKey.h"
#import "YTMUKTVAnalysis.h"
#import <AVFoundation/AVFoundation.h>

const float YTMUKTVKeyLevel = 0.7;

enum {
    kChunk = 4096,
    kLead = 2 * YTMUKTVSampleRate, // Bursts and silence before the part, to find out how late everything comes out
    kMeasured = kLead * 9 / 10 / kChunk * kChunk
};
static const NSTimeInterval kTolerance = 0.02; // The bursts are not found more exactly than that

// Frames that everything comes out later
static int64_t latencyOf(const float *output, AVAudioUnitTimePitch *pitch) {
    double reported = pitch.AUAudioUnit.latency * YTMUKTVSampleRate, measured = YTMUKTVFindBursts(output, kMeasured);
    BOOL isRight = isnan(measured) || fabs(measured - reported) < kTolerance * YTMUKTVSampleRate;
    double latency = isRight ? reported : measured;
    return llround(MAX(-(kLead - kMeasured), MIN(YTMUKTVSampleRate / 2, latency)));
}

NSData *YTMUKTVChangeKey(NSInteger semitones, const int16_t *samples, const int16_t *without, int64_t frames, NSURL *file, BOOL (^isCancelled)(void), void (^progress)(float)) {
    NSMutableData *lead = [NSMutableData dataWithLength:kLead * sizeof(float)], *start = [NSMutableData dataWithLength:kMeasured * sizeof(float)];
    YTMUKTVGetBursts(lead.mutableBytes, kLead);
    const float *bursts = lead.bytes;

    AVAudioFormat *format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:YTMUKTVSampleRate channels:2];
    __block int64_t position = -kLead;
    AVAudioSourceNode *source = [[AVAudioSourceNode alloc] initWithFormat:format renderBlock:^OSStatus(BOOL *isSilence, const AudioTimeStamp *time, AVAudioFrameCount count, AudioBufferList *output) {
        (void)lead; // Has to stay
        if (output->mNumberBuffers < 2) return kAudioUnitErr_FormatNotSupported;
        for (int channel = 0; channel < 2; channel++) {
            float *values = output->mBuffers[channel].mData;
            for (AVAudioFrameCount i = 0; i < count; i++) {
                int64_t frame = position + i, sample = 2 * frame + channel;
                values[i] = frame < 0 ? bursts[kLead + frame] : frame < frames ? (samples[sample] - (without ? without[sample] : 0)) / 32768.0f : 0;
            }
        }
        position += count;
        return noErr;
    }];

    AVAudioEngine *engine = [[AVAudioEngine alloc] init];
    AVAudioUnitTimePitch *pitch = [[AVAudioUnitTimePitch alloc] init];
    pitch.pitch = 100 * semitones;
    NSError *error;
    @try {
        if (![engine enableManualRenderingMode:AVAudioEngineManualRenderingModeOffline format:format maximumFrameCount:kChunk error:&error]) {
            NSLog(@"[YTMusicUltimate] KTV: %@", error);
            return nil;
        }
        [engine attachNode:source];
        [engine attachNode:pitch];
        [engine connect:source to:pitch format:format];
        [engine connect:pitch to:engine.mainMixerNode format:format];
        if (![engine startAndReturnError:&error]) {
            NSLog(@"[YTMusicUltimate] KTV: %@", error);
            return nil;
        }
    } @catch (NSException *exception) {
        NSLog(@"[YTMusicUltimate] KTV: %@", exception);
        return nil;
    }

    AVAudioPCMBuffer *buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:engine.manualRenderingFormat frameCapacity:kChunk];
    FILE *stream = buffer ? fopen(file.fileSystemRepresentation, "wb") : NULL;
    BOOL isOK = stream != NULL;
    int64_t rendered = 0, written = 0, first = INT64_MAX; // Where the part starts in what comes out
    int16_t result[2 * kChunk];
    int retries = 0, lastPercent = -1;
    while (isOK && written < frames && !isCancelled()) {
        @autoreleasepool {
            // Exactly up to where the latency is known
            AVAudioFrameCount wanted = rendered < kMeasured ? (AVAudioFrameCount)MIN(kChunk, kMeasured - rendered) : kChunk;
            AVAudioEngineManualRenderingStatus status = [engine renderOffline:wanted toBuffer:buffer error:&error];
            if (status == AVAudioEngineManualRenderingStatusCannotDoInCurrentContext && retries++ < 100) continue;
            AVAudioFrameCount count = buffer.frameLength;
            if (status != AVAudioEngineManualRenderingStatusSuccess || count == 0 || count > wanted || buffer.format.channelCount < 2 || !buffer.floatChannelData) {
                NSLog(@"[YTMusicUltimate] KTV: %ld %@", (long)status, error);
                isOK = NO;
                continue;
            }
            const float *left = buffer.floatChannelData[0], *right = buffer.floatChannelData[1];
            size_t stride = buffer.stride;
            if (rendered < kMeasured) {
                float *values = (float *)start.mutableBytes + rendered;
                for (AVAudioFrameCount i = 0; i < count; i++) values[i] = left[i * stride];
                if (rendered + count == kMeasured) first = kLead + latencyOf(start.bytes, pitch);
            }
            int length = 0;
            for (AVAudioFrameCount i = 0; i < count; i++) {
                if (rendered + i < first || written + length >= frames) continue;
                result[2 * length] = (int16_t)lrintf(fmaxf(-1, fminf(1, YTMUKTVKeyLevel * left[i * stride])) * 32767);
                result[2 * length + 1] = (int16_t)lrintf(fmaxf(-1, fminf(1, YTMUKTVKeyLevel * right[i * stride])) * 32767);
                length++;
            }
            if (length > 0) isOK = fwrite(result, 2 * sizeof(int16_t), length, stream) == (size_t)length;
            rendered += count;
            written += length;

            int percent = (int)(100 * written / MAX(1, frames));
            if (percent != lastPercent) progress((lastPercent = percent) / 100.0f);
        }
    }
    [engine stop];
    if (stream && fclose(stream) != 0) isOK = NO; // The iPhone may be full
    return isOK && written == frames ? [NSData dataWithContentsOfURL:file options:NSDataReadingMappedAlways error:nil] : nil;
}
