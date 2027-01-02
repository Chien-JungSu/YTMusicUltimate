#import "YTMUVocalsStream.h"
#import "YTMUSoundLog.h"
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <os/lock.h>
#import <stdatomic.h>

static _Atomic float currentLevel = 1;
static _Atomic(const char *) failedStep;
static _Atomic OSStatus failedStatus;

float YTMUVocalsGetLevel(void) {
    return currentLevel;
}

void YTMUVocalsSetLevel(float level) {
    currentLevel = MIN(MAX(level, 0), 1);
}

YTMUVocalsError YTMUVocalsGetFailure(void) {
    return (YTMUVocalsError){failedStep, failedStatus};
}

void YTMUVocalsSetFailure(const char *step, OSStatus status) {
    failedStatus = status;
    failedStep = step;
    if (step) YTMUSoundNote(step, status);
}

// Apple Music's model is part of iOS, in a directory of this framework or the framework itself
const char *YTMUVocalsModelDirectory(void) {
    static NSString *directory;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *framework = @"/System/Library/PrivateFrameworks/MediaPlaybackCore.framework";
        NSArray<NSString *> *names = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:framework error:nil];
        // This one is in iOS 17 to 26, if the names can't be read
        for (NSString *name in [@[@"", @"czutbtg4y9"] arrayByAddingObjectsFromArray:names ?: @[]]) {
            NSString *path = [framework stringByAppendingPathComponent:name];
            NSDictionary *model = [NSDictionary dictionaryWithContentsOfFile:[path stringByAppendingPathComponent:@"aufx-nnet-appl.plist"]];
            // Those for speech only have one channel
            if (!model || [model[@"NumberOfInputChannels"] integerValue] == 1 || [model[@"NumberOfOutputChannels"] integerValue] == 1) continue;
            directory = path;
            break;
        }
    });
    return directory.fileSystemRepresentation;
}

#pragma mark - Delay

// In frames, for each sample rate
static NSString *const kDelaysKey = @"YTMUVocalsDelays";
static NSString *const kSystemKey = @"system";

static NSDictionary *savedDelays(void) {
    NSDictionary *delays = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kDelaysKey];
    return [delays[kSystemKey] isEqual:[NSProcessInfo processInfo].operatingSystemVersionString] ? delays : nil;
}

static NSString *keyOfRate(Float64 sampleRate) {
    return [NSString stringWithFormat:@"%.0f", sampleRate];
}

static void saveDelay(Float64 sampleRate, UInt32 delay) {
    @synchronized (kDelaysKey) {
        NSDictionary *saved = savedDelays();
        if ([saved[keyOfRate(sampleRate)] isEqual:@(delay)]) return;
        NSMutableDictionary *delays = [NSMutableDictionary dictionaryWithDictionary:saved];
        delays[kSystemKey] = [NSProcessInfo processInfo].operatingSystemVersionString;
        delays[keyOfRate(sampleRate)] = @(delay);
        [[NSUserDefaults standardUserDefaults] setObject:delays forKey:kDelaysKey];
    }
}

void YTMUVocalsMeasureDelay(void) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        for (NSNumber *sampleRate in @[@44100, @48000]) {
            if (savedDelays()[keyOfRate(sampleRate.doubleValue)] || !YTMUVocalsModelDirectory()) continue;
            YTMUVocalsError error;
            YTMUVocalsUnit *unit = YTMUVocalsUnitCreate(sampleRate.doubleValue, YTMUVocalsModelDirectory(), &error);
            if (unit) saveDelay(sampleRate.doubleValue, YTMUVocalsUnitGetLatency(unit));
            YTMUVocalsUnitFree(unit);
        }
    });
}

#pragma mark - Stream

static const double kLoadTime = 1; // Of audio
static const double kMaxLoad = 0.95;
static const double kRestTime = 10;

struct YTMUVocalsStream {
    os_unfair_lock lock; // Not for processing, which only happens while it is prepared
    BOOL isPrepared;
    NSUInteger generation;
    Float64 sampleRate;
    UInt32 channels;
    _Atomic UInt32 delay;
    YTMUVocalsMixer *mixer;
    _Atomic(YTMUVocalsUnit *) unit; // Once it is needed. Stays while it is prepared.
    _Atomic bool didFail;
    double spentTime, audioTime; // Of the last audio, to know whether the model is fast enough
    double restTime; // Of the audio that follows, while it isn't
    UInt32 noiseCount;
};

YTMUVocalsStream *YTMUVocalsStreamCreate(void) {
    YTMUVocalsStream *stream = calloc(1, sizeof(YTMUVocalsStream));
    if (stream) stream->lock = OS_UNFAIR_LOCK_INIT;
    return stream;
}

void YTMUVocalsStreamFree(YTMUVocalsStream *stream) {
    if (!stream) return;
    YTMUVocalsStreamUnprepare(stream);
    free(stream);
}

void YTMUVocalsStreamUnprepare(YTMUVocalsStream *stream) {
    os_unfair_lock_lock(&stream->lock);
    stream->isPrepared = NO;
    stream->generation++;
    YTMUVocalsUnit *unit = atomic_exchange(&stream->unit, NULL);
    YTMUVocalsMixer *mixer = stream->mixer;
    stream->mixer = NULL;
    os_unfair_lock_unlock(&stream->lock);
    YTMUVocalsUnitFree(unit);
    YTMUVocalsMixerFree(mixer);
}

bool YTMUVocalsStreamPrepare(YTMUVocalsStream *stream, const AudioStreamBasicDescription *format) {
    if (stream->isPrepared && stream->sampleRate == format->mSampleRate && stream->channels == format->mChannelsPerFrame) {
        YTMUVocalsStreamReset(stream);
    } else {
        YTMUVocalsStreamUnprepare(stream);
        stream->delay = [savedDelays()[keyOfRate(format->mSampleRate)] unsignedIntValue];
        YTMUVocalsMixer *mixer = YTMUVocalsMixerCreate(format, stream->delay);
        if (!mixer) {
            YTMUVocalsSetFailure("audio", kAudioUnitErr_FormatNotSupported);
            return false;
        }
        os_unfair_lock_lock(&stream->lock);
        stream->mixer = mixer;
        stream->sampleRate = format->mSampleRate;
        stream->channels = format->mChannelsPerFrame;
        stream->isPrepared = YES;
        os_unfair_lock_unlock(&stream->lock);
    }
    stream->didFail = false;
    stream->restTime = 0;
    YTMUSoundNote("start", format->mSampleRate);
    if (YTMUVocalsStreamNeedsModel(stream)) {
        YTMUVocalsStreamLoadModel(stream);
        YTMUVocalsStreamReset(stream); // The delay may have changed
    }
    return true;
}

bool YTMUVocalsStreamNeedsModel(YTMUVocalsStream *stream) {
    return currentLevel < 1 && !stream->unit && !stream->didFail;
}

void YTMUVocalsStreamLoadModel(YTMUVocalsStream *stream) {
    os_unfair_lock_lock(&stream->lock);
    BOOL isNeeded = stream->isPrepared && !stream->unit;
    NSUInteger generation = stream->generation;
    Float64 sampleRate = stream->sampleRate;
    os_unfair_lock_unlock(&stream->lock);
    if (!isNeeded) return;

    YTMUVocalsError error;
    YTMUVocalsUnit *unit = YTMUVocalsUnitCreate(sampleRate, YTMUVocalsModelDirectory(), &error);
    if (!unit) {
        stream->didFail = true;
        return YTMUVocalsSetFailure(error.step, error.status);
    }
    UInt32 delay = YTMUVocalsUnitGetLatency(unit);
    saveDelay(sampleRate, delay);

    os_unfair_lock_lock(&stream->lock);
    if (stream->isPrepared && stream->generation == generation && !stream->unit) {
        stream->delay = delay;
        stream->unit = unit;
        unit = NULL;
    }
    os_unfair_lock_unlock(&stream->lock);
    YTMUVocalsUnitFree(unit);
}

void YTMUVocalsStreamReset(YTMUVocalsStream *stream) {
    stream->spentTime = stream->audioTime = 0;
    if (stream->mixer) YTMUVocalsMixerReset(stream->mixer, stream->delay);
}

UInt32 YTMUVocalsStreamGetDelay(const YTMUVocalsStream *stream) {
    return stream->delay;
}

void YTMUVocalsStreamProcess(YTMUVocalsStream *stream, AudioBufferList *buffers, UInt32 frames) {
    if (!stream->mixer || frames == 0) return;
    // The song would stop if the model needs longer than the song, so it goes on with its vocals for a while
    float level = stream->restTime > 0 ? 1 : currentLevel;
    double duration = frames / stream->sampleRate, start = CACurrentMediaTime();
    // The square sounds more even
    OSStatus status = YTMUVocalsMixerProcess(stream->mixer, stream->unit, buffers, frames, level * level);
    if (status != noErr) YTMUVocalsSetFailure("render", status);

    stream->restTime -= duration;
    stream->spentTime += CACurrentMediaTime() - start;
    stream->audioTime += duration;
    if (stream->audioTime >= kLoadTime) {
        double load = stream->spentTime / stream->audioTime;
        stream->spentTime = stream->audioTime = 0;
        if (load > 0.6) YTMUSoundNote("load", load);
        if (load > kMaxLoad && level < 1) stream->restTime = kRestTime;
    }
    UInt32 noiseCount = YTMUVocalsMixerGetNoiseCount(stream->mixer);
    if (noiseCount > stream->noiseCount) YTMUSoundNote("noise", noiseCount);
    stream->noiseCount = noiseCount;
}
