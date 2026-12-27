#import "YTMUVocalsStream.h"
#import <Foundation/Foundation.h>
#import <os/lock.h>
#import <stdatomic.h>

static _Atomic float currentLevel = 1;
static _Atomic UInt32 lastLatency; // So that the original already starts with it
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

struct YTMUVocalsStream {
    os_unfair_lock lock; // Not for processing, which only happens while it is prepared
    BOOL isPrepared;
    NSUInteger generation;
    Float64 sampleRate;
    UInt32 channels;
    YTMUVocalsMixer *mixer;
    _Atomic(YTMUVocalsUnit *) unit; // Once it is needed. Stays while it is prepared.
    _Atomic bool didFail;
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
        YTMUVocalsMixerReset(stream->mixer);
    } else {
        YTMUVocalsStreamUnprepare(stream);
        YTMUVocalsMixer *mixer = YTMUVocalsMixerCreate(format, lastLatency);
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
    if (YTMUVocalsStreamNeedsModel(stream)) YTMUVocalsStreamLoadModel(stream);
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
    lastLatency = YTMUVocalsUnitGetLatency(unit);

    os_unfair_lock_lock(&stream->lock);
    if (stream->isPrepared && stream->generation == generation && !stream->unit) {
        stream->unit = unit;
        unit = NULL;
    }
    os_unfair_lock_unlock(&stream->lock);
    YTMUVocalsUnitFree(unit);
}

void YTMUVocalsStreamReset(YTMUVocalsStream *stream) {
    if (stream->mixer) YTMUVocalsMixerReset(stream->mixer);
}

void YTMUVocalsStreamProcess(YTMUVocalsStream *stream, AudioBufferList *buffers, UInt32 frames) {
    if (!stream->mixer || frames == 0) return;
    float level = currentLevel;
    // The square sounds more even
    OSStatus status = YTMUVocalsMixerProcess(stream->mixer, stream->unit, buffers, frames, level * level);
    if (status != noErr) YTMUVocalsSetFailure("render", status);
}
