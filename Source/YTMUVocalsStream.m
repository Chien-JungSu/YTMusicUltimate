#import "YTMUVocalsStream.h"
#import "YTMUSoundLog.h"
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <os/lock.h>
#import <pthread.h>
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

#pragma mark - Models

// Each song may get a new player, and the next one is prepared while the last one plays. Loading the model again
// each time would take as much as processing many seconds, so those of the players that ended are kept.
enum {
    kMaxUnusedUnits = 2
};

typedef struct {
    YTMUVocalsUnit *unit;
    Float64 sampleRate;
} UnusedUnit;

static _Atomic double lastSampleRate; // Of the last song
static os_unfair_lock unusedLock = OS_UNFAIR_LOCK_INIT;
static UnusedUnit unusedUnits[kMaxUnusedUnits]; // The newest ones are last, and the first ones may be empty
static pthread_mutex_t loadLock = PTHREAD_MUTEX_INITIALIZER; // One after the other

static void freeLater(YTMUVocalsUnit *unit) {
    if (!unit) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        YTMUVocalsUnitFree(unit);
    });
}

static YTMUVocalsUnit *takeUnusedUnit(Float64 sampleRate) {
    YTMUVocalsUnit *unit = NULL;
    os_unfair_lock_lock(&unusedLock);
    for (int i = kMaxUnusedUnits - 1; i >= 0 && !unit; i--) {
        if (!unusedUnits[i].unit || unusedUnits[i].sampleRate != sampleRate) continue;
        unit = unusedUnits[i].unit;
        for (int j = i; j > 0; j--) unusedUnits[j] = unusedUnits[j - 1];
        unusedUnits[0] = (UnusedUnit){NULL, 0};
    }
    os_unfair_lock_unlock(&unusedLock);
    return unit;
}

static void keepUnit(YTMUVocalsUnit *unit, Float64 sampleRate) {
    os_unfair_lock_lock(&unusedLock);
    YTMUVocalsUnit *oldest = unusedUnits[0].unit;
    for (int i = 1; i < kMaxUnusedUnits; i++) unusedUnits[i - 1] = unusedUnits[i];
    unusedUnits[kMaxUnusedUnits - 1] = (UnusedUnit){unit, sampleRate};
    os_unfair_lock_unlock(&unusedLock);
    freeLater(oldest);
}

static void keepUnusedUnit(YTMUVocalsUnit *unit, Float64 sampleRate) {
    if (!unit) return;
    if (currentLevel == 1) return freeLater(unit);
    keepUnit(unit, sampleRate);
}

void YTMUVocalsFreeUnusedModels(void) {
    os_unfair_lock_lock(&unusedLock);
    for (int i = 0; i < kMaxUnusedUnits; i++) {
        freeLater(unusedUnits[i].unit);
        unusedUnits[i] = (UnusedUnit){NULL, 0};
    }
    os_unfair_lock_unlock(&unusedLock);
}

static YTMUVocalsUnit *loadUnit(Float64 sampleRate, YTMUVocalsError *error) {
    pthread_mutex_lock(&loadLock);
    YTMUVocalsUnit *unit = takeUnusedUnit(sampleRate); // Maybe loaded meanwhile
    if (!unit) {
        CFTimeInterval start = CACurrentMediaTime();
        unit = YTMUVocalsUnitCreate(sampleRate, YTMUVocalsModelDirectory(), error);
        if (unit) {
            saveDelay(sampleRate, YTMUVocalsUnitGetLatency(unit));
            YTMUVocalsUnitWarmUp(unit);
            YTMUSoundNote("loaded", CACurrentMediaTime() - start);
        }
    }
    pthread_mutex_unlock(&loadLock);
    return unit;
}

void YTMUVocalsPreloadModel(void) {
    double sampleRate = lastSampleRate;
    if (currentLevel < 1 || sampleRate <= 0) return; // It is already used
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        YTMUVocalsError error;
        YTMUVocalsUnit *unit = loadUnit(sampleRate, &error);
        if (unit) keepUnit(unit, sampleRate);
    });
}

#pragma mark - Stream

static const double kLoadTime = 1; // Of audio
static const double kMaxLoad = 0.85;
static const double kEnoughDelay = 0.5; // Of kMinDelay or more, when only being behind matters
static const double kMinDelay = 0.12; // Seconds that processing may be behind the song
static const double kSlowTime = 0.1;
static const double kNoiseTime = 20; // Between two times, otherwise it isn't a coincidence
static const double kRestTime = 4; // Longer each time if it doesn't get better
static const double kLongestRestTime = 120;
static const double kRecoveryTime = 30;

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
    double behindTime, maxBehindTime;
    double restTime; // Of the audio that follows without the model. Below 0, how long ago that was.
    double lastRestTime;
    UInt32 noiseCount;
    double noiseTime; // Since the last one
    float match; // The last one in the log
    BOOL didFailToRender;
    BOOL isUnitBad; // It failed or made noise, so no other song should get it
};

YTMUVocalsStream *YTMUVocalsStreamCreate(void) {
    YTMUVocalsStream *stream = calloc(1, sizeof(YTMUVocalsStream));
    if (!stream) return NULL;
    stream->lock = OS_UNFAIR_LOCK_INIT;
    stream->maxBehindTime = kMinDelay;
    stream->restTime = -INFINITY;
    stream->noiseTime = INFINITY;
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
    Float64 sampleRate = stream->sampleRate;
    BOOL isBad = stream->isUnitBad;
    stream->isUnitBad = NO;
    os_unfair_lock_unlock(&stream->lock);
    if (isBad) {
        freeLater(unit);
    } else {
        keepUnusedUnit(unit, sampleRate);
    }
    YTMUVocalsMixerFree(mixer);
}

// Only the one that is still needed
static void setUnit(YTMUVocalsStream *stream, YTMUVocalsUnit *unit, NSUInteger generation, Float64 sampleRate) {
    os_unfair_lock_lock(&stream->lock);
    if (stream->isPrepared && stream->generation == generation && !stream->unit) {
        stream->delay = YTMUVocalsUnitGetLatency(unit);
        stream->unit = unit;
        unit = NULL;
    }
    os_unfair_lock_unlock(&stream->lock);
    keepUnusedUnit(unit, sampleRate);
}

bool YTMUVocalsStreamPrepare(YTMUVocalsStream *stream, const AudioStreamBasicDescription *format, bool canWait) {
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
    lastSampleRate = format->mSampleRate;
    YTMUSoundNote("start", format->mSampleRate);
    if (!YTMUVocalsStreamNeedsModel(stream)) return true;

    Float64 sampleRate = format->mSampleRate;
    YTMUVocalsUnit *unit = takeUnusedUnit(sampleRate);
    if (unit) {
        setUnit(stream, unit, stream->generation, sampleRate);
    } else if (canWait) {
        YTMUVocalsStreamLoadModel(stream);
    }
    YTMUVocalsStreamReset(stream); // The delay may have changed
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

    YTMUVocalsError error = {0};
    YTMUVocalsUnit *unit = loadUnit(sampleRate, &error);
    if (!unit) {
        stream->didFail = true;
        return YTMUVocalsSetFailure(error.step, error.status);
    }
    setUnit(stream, unit, generation, sampleRate);
}

void YTMUVocalsStreamReset(YTMUVocalsStream *stream) {
    stream->spentTime = stream->audioTime = stream->behindTime = 0;
    if (stream->mixer) YTMUVocalsMixerReset(stream->mixer, stream->delay);
}

UInt32 YTMUVocalsStreamGetDelay(const YTMUVocalsStream *stream) {
    return stream->delay;
}

void YTMUVocalsStreamSetReserve(YTMUVocalsStream *stream, double reserve) {
    stream->maxBehindTime = MAX(kMinDelay, reserve / 3);
}

static void rest(YTMUVocalsStream *stream) {
    BOOL isRepeated = stream->restTime > -kRecoveryTime;
    stream->lastRestTime = isRepeated ? MIN(2 * stream->lastRestTime, kLongestRestTime) : kRestTime;
    stream->restTime = stream->lastRestTime;
    YTMUSoundTrouble("rest", stream->restTime);
}

// The song would stop if the model needs longer than it
static BOOL isTooSlow(YTMUVocalsStream *stream, double spent, double duration) {
    if (spent > kSlowTime) YTMUSoundNote("slow", spent);
    stream->behindTime = MAX(0, stream->behindTime + spent - duration);
    stream->spentTime += spent;
    stream->audioTime += duration;
    BOOL isBehind = stream->behindTime > stream->maxBehindTime;
    if (isBehind) stream->behindTime = 0;
    if (stream->audioTime < kLoadTime) return isBehind;

    double load = stream->spentTime / stream->audioTime;
    stream->spentTime = stream->audioTime = 0;
    if (load > 0.6) YTMUSoundNote("load", load);
    return isBehind || (load > kMaxLoad && stream->maxBehindTime < kEnoughDelay);
}

static BOOL isNoisy(YTMUVocalsStream *stream, double duration) {
    UInt32 noiseCount = YTMUVocalsMixerGetNoiseCount(stream->mixer);
    float match = YTMUVocalsMixerGetMatch(stream->mixer);
    BOOL isNoise = noiseCount != stream->noiseCount;
    if (isNoise) YTMUSoundTrouble("noise", match);
    if (!isNoise && fabsf(match - stream->match) > 0.5) {
        YTMUSoundNote("match", match);
        stream->match = match;
    }
    stream->noiseCount = noiseCount;
    stream->noiseTime += duration;
    if (!isNoise) return NO;
    BOOL isRepeated = stream->noiseTime < kNoiseTime;
    stream->noiseTime = 0;
    return isRepeated;
}

bool YTMUVocalsStreamIsResting(const YTMUVocalsStream *stream) {
    return stream->restTime > 0;
}

void YTMUVocalsStreamProcess(YTMUVocalsStream *stream, AudioBufferList *buffers, UInt32 frames) {
    if (!stream->mixer || frames == 0) return;
    float level = stream->restTime > 0 ? 1 : currentLevel;
    double duration = frames / stream->sampleRate, start = CACurrentMediaTime();
    // The square sounds more even
    OSStatus status = YTMUVocalsMixerProcess(stream->mixer, stream->unit, buffers, frames, level * level);
    if (status != noErr) {
        YTMUVocalsSetFailure("render", status);
        stream->didFailToRender = YES;
    } else if (stream->didFailToRender && level < 1) {
        YTMUVocalsSetFailure(NULL, noErr);
        stream->didFailToRender = NO;
    }

    stream->restTime -= duration;
    BOOL isSlow = isTooSlow(stream, CACurrentMediaTime() - start, duration), isNoise = isNoisy(stream, duration);
    if (status != noErr || stream->noiseTime == 0) stream->isUnitBad = YES;
    if ((isSlow || isNoise || status != noErr) && level < 1) rest(stream); // It may only fail for a while
}
