#import "YTMUVocalsUnit.h"
#import <math.h>
#import <stdlib.h>
#import <string.h>

// AUSoundIsolation is available since iOS 16. It is for speech, these are what Apple Music sets to use its
// own model, which is trained with songs and has two channels.
static const OSType kSoundIsolation = 'vois';
static const AudioUnitParameterID kMixParameter = 0; // 0 is the original, 100 has no vocals
static const AudioUnitParameterID kUsesTuningParameter = 0x17626;
static const AudioUnitParameterID kTuningParameter = 0x17627;
static const AudioUnitPropertyID kModelFileProperty = 30000;
static const AudioUnitPropertyID kModelDirectoryProperty = 40000;
static const AudioUnitPropertyID kDereverbFileProperty = 50000;

enum {
    kChannels = 2,
    kMaxFrames = 4096, // Processed at once
    kStepFrames = 512, // While the level changes
    kMaxShift = 64,
    kDelayCapacity = 1 << 16 // Frames, a power of two
};

// Without the vocals, a song is rarely louder than with them
static const float kNoisePeak = 2.2;
static const float kNoiseEnergy = 2.5;
static const float kLevelStep = 0.05; // A faster change would click
static const double kMatchTime = 0.1;
static const double kTrustTime = 3; // Of results that match, before others are noise
static const float kGoodMatch = 0.7;
static const float kBadMatch = 0.4;
static const float kLimitTime = 0.1;

typedef struct {
    AudioBufferList list;
    AudioBuffer second;
} StereoBuffers;

#pragma mark - Unit

struct YTMUVocalsUnit {
    AudioUnit unit;
    float mix; // The last one that was set
    UInt32 latency;
    Float64 sampleTime;
    float *input[kChannels]; // Only while it renders
};

static OSStatus provideInput(void *context, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time, UInt32 bus, UInt32 frames, AudioBufferList *buffers) {
    YTMUVocalsUnit *unit = context;
    if (frames > kMaxFrames) return kAudioUnitErr_TooManyFramesToProcess;
    for (UInt32 i = 0; i < buffers->mNumberBuffers; i++) {
        float *input = unit->input[i < kChannels ? i : 0];
        AudioBuffer *buffer = &buffers->mBuffers[i];
        if (buffer->mData) {
            memcpy(buffer->mData, input, frames * sizeof(float));
        } else {
            buffer->mData = input;
        }
        buffer->mDataByteSize = frames * sizeof(float);
    }
    return noErr;
}

static OSStatus setString(AudioUnit unit, AudioUnitPropertyID property, const char *directory, const char *file) {
    CFStringRef string = CFStringCreateWithFormat(NULL, NULL, CFSTR("%s%s"), directory, file);
    if (!string) return kAudioUnitErr_InvalidPropertyValue;
    OSStatus status = AudioUnitSetProperty(unit, property, kAudioUnitScope_Global, 0, &string, sizeof(string));
    CFRelease(string);
    return status;
}

YTMUVocalsUnit *YTMUVocalsUnitCreate(Float64 sampleRate, const char *directory, YTMUVocalsError *error) {
    AudioComponentDescription description = {.componentType = kAudioUnitType_Effect, .componentSubType = kSoundIsolation, .componentManufacturer = kAudioUnitManufacturer_Apple};
    AudioComponent component = AudioComponentFindNext(NULL, &description);
    YTMUVocalsUnit *unit = component && directory ? calloc(1, sizeof(YTMUVocalsUnit)) : NULL;
    if (!unit) {
        *error = (YTMUVocalsError){component ? "model" : "component", kAudioUnitErr_InvalidElement};
        return NULL;
    }
    unit->mix = NAN;

    AudioStreamBasicDescription format = {
        .mSampleRate = sampleRate,
        .mFormatID = kAudioFormatLinearPCM,
        .mFormatFlags = kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved,
        .mBytesPerPacket = sizeof(float),
        .mFramesPerPacket = 1,
        .mBytesPerFrame = sizeof(float),
        .mChannelsPerFrame = kChannels,
        .mBitsPerChannel = 32
    };
    UInt32 maxFrames = kMaxFrames;
    AURenderCallbackStruct callback = {provideInput, unit};
    Float64 latency = 0;
    UInt32 size = sizeof(latency);
    #define TRY(name, call) do { OSStatus result = (call); if (result != noErr) { *error = (YTMUVocalsError){name, result}; goto failed; } } while (0)

    TRY("open", AudioComponentInstanceNew(component, &unit->unit));
    TRY("input format", AudioUnitSetProperty(unit->unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &format, sizeof(format)));
    TRY("output format", AudioUnitSetProperty(unit->unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &format, sizeof(format)));
    TRY("frames", AudioUnitSetProperty(unit->unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maxFrames, sizeof(maxFrames)));
    TRY("input", AudioUnitSetProperty(unit->unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &callback, sizeof(callback)));
    TRY("model file", setString(unit->unit, kModelFileProperty, directory, "/aufx-nnet-appl.plist"));
    TRY("model directory", setString(unit->unit, kModelDirectoryProperty, directory, ""));
    TRY("dereverb", setString(unit->unit, kDereverbFileProperty, "", "")); // Off
    TRY("tuning", AudioUnitSetParameter(unit->unit, kUsesTuningParameter, kAudioUnitScope_Global, 0, 1, 0));
    TRY("tuning", AudioUnitSetParameter(unit->unit, kTuningParameter, kAudioUnitScope_Global, 0, 0, 0));
    TRY("start", AudioUnitInitialize(unit->unit));
    #undef TRY

    // Only makes the change to the original smoother
    if (AudioUnitGetProperty(unit->unit, kAudioUnitProperty_Latency, kAudioUnitScope_Global, 0, &latency, &size) == noErr && latency > 0) {
        unit->latency = (UInt32)fmin(round(latency * sampleRate), kDelayCapacity - kMaxFrames);
    }
    *error = (YTMUVocalsError){NULL, noErr};
    return unit;

failed:
    YTMUVocalsUnitFree(unit);
    return NULL;
}

void YTMUVocalsUnitFree(YTMUVocalsUnit *unit) {
    if (!unit) return;
    if (unit->unit) {
        AudioUnitUninitialize(unit->unit);
        AudioComponentInstanceDispose(unit->unit);
    }
    free(unit);
}

UInt32 YTMUVocalsUnitGetLatency(const YTMUVocalsUnit *unit) {
    return unit->latency;
}

static OSStatus renderUnit(YTMUVocalsUnit *unit, float *input[kChannels], float *output[kChannels], UInt32 frames, float level) {
    float mix = 100 * (1 - level);
    if (mix != unit->mix) {
        OSStatus status = AudioUnitSetParameter(unit->unit, kMixParameter, kAudioUnitScope_Global, 0, mix, 0);
        if (status != noErr) return status;
        unit->mix = mix;
    }

    StereoBuffers buffers = {.list.mNumberBuffers = kChannels};
    AudioBuffer *outputs = buffers.list.mBuffers;
    for (UInt32 i = 0; i < kChannels; i++) {
        unit->input[i] = input[i];
        outputs[i] = (AudioBuffer){.mNumberChannels = 1, .mDataByteSize = frames * sizeof(float), .mData = output[i]};
    }
    AudioTimeStamp time = {.mSampleTime = unit->sampleTime, .mFlags = kAudioTimeStampSampleTimeValid};
    AudioUnitRenderActionFlags flags = 0;
    OSStatus status = AudioUnitRender(unit->unit, &flags, &time, 0, frames, &buffers.list);
    if (status != noErr) return status;
    unit->sampleTime += frames;

    for (UInt32 i = 0; i < kChannels; i++) {
        // It may have used its own buffers
        if (outputs[i].mData && outputs[i].mData != output[i]) memcpy(output[i], outputs[i].mData, frames * sizeof(float));
        for (UInt32 frame = 0; frame < frames; frame++) {
            if (!isfinite(output[i][frame])) return kAudioUnitErr_Uninitialized;
        }
    }
    return noErr;
}

void YTMUVocalsUnitWarmUp(YTMUVocalsUnit *unit) {
    enum { kFrames = 1024, kCount = 16 };
    float *samples = calloc(2 * kChannels * kFrames, sizeof(float));
    if (!samples) return;
    float *input[kChannels], *output[kChannels];
    for (UInt32 i = 0; i < kChannels; i++) {
        input[i] = samples + 2 * i * kFrames;
        output[i] = input[i] + kFrames;
        for (UInt32 frame = 0; frame < kFrames; frame++) input[i][frame] = 1e-4f * sinf(0.1f * frame); // Not quite silent
    }
    OSStatus status = noErr;
    for (int i = 0; i < kCount && status == noErr; i++) status = renderUnit(unit, input, output, kFrames, 0);
    free(samples);
}

#pragma mark - Loudness

typedef struct {
    float peak, energy; // The highest ones of the last second or so
    float current; // The energy of the last milliseconds
} Loudness;

static void measure(Loudness *loudness, float *const buffers[kChannels], UInt32 channels, UInt32 frames, Float64 sampleRate, float holdTime) {
    float smoothing = 1 - expf(-1 / (0.03f * sampleRate)), decay = holdTime > 0 ? expf(-1 / (holdTime * sampleRate)) : 0;
    float peak = loudness->peak, energy = loudness->energy, current = loudness->current;
    for (UInt32 frame = 0; frame < frames; frame++) {
        float highest = 0, sum = 0;
        for (UInt32 i = 0; i < channels; i++) {
            float sample = buffers[i][frame];
            highest = fmaxf(highest, fabsf(sample));
            sum += sample * sample;
        }
        current += smoothing * (sum / channels - current);
        peak = fmaxf(highest, peak * decay);
        energy = fmaxf(current, energy * decay);
    }
    *loudness = (Loudness){peak, energy, current};
}

#pragma mark - Mixer

struct YTMUVocalsMixer {
    UInt32 channels;
    Float64 sampleRate;
    UInt32 fadeFrames;
    UInt32 warmUpFrames;

    float *history[kChannels]; // The last frames of the original
    UInt32 position; // In it, of the next frame
    UInt32 delay;
    float *input[kChannels], *output[kChannels];

    const YTMUVocalsUnit *failedUnit;
    bool isFresh; // Nothing was heard yet, so nothing has to fade
    bool isRunning; // The unit gets all frames
    UInt32 framesToWait; // Until its result is good
    UInt32 framesToMute; // The unit may still have audio from before it was reset
    float level; // The last one of the unit, which it keeps while the original takes over
    Loudness loudness, resultLoudness;
    double product, energy, originalEnergy; // Of the result and the original in the last moment
    float match;
    UInt32 matchingFrames;
    UInt32 noiseCount;
    float gain; // Lowers peaks
    float share; // Of the result in what is heard, the rest is the original
};

bool YTMUVocalsMixerSupports(const AudioStreamBasicDescription *format) {
    bool isFloat = format->mFormatID == kAudioFormatLinearPCM && (format->mFormatFlags & kAudioFormatFlagIsFloat) && format->mBitsPerChannel == 32;
    bool isSeparate = (format->mFormatFlags & kAudioFormatFlagIsNonInterleaved) || format->mChannelsPerFrame == 1;
    return isFloat && isSeparate && format->mChannelsPerFrame >= 1 && format->mChannelsPerFrame <= kChannels;
}

YTMUVocalsMixer *YTMUVocalsMixerCreate(const AudioStreamBasicDescription *format, UInt32 delay) {
    YTMUVocalsMixer *mixer = YTMUVocalsMixerSupports(format) ? calloc(1, sizeof(YTMUVocalsMixer)) : NULL;
    if (!mixer) return NULL;
    mixer->channels = format->mChannelsPerFrame;
    mixer->sampleRate = format->mSampleRate;
    mixer->fadeFrames = (UInt32)fmax(1, format->mSampleRate * 0.05);
    mixer->warmUpFrames = (UInt32)(format->mSampleRate * 0.15);
    mixer->gain = 1;
    for (UInt32 i = 0; i < kChannels; i++) {
        mixer->history[i] = calloc(kDelayCapacity, sizeof(float));
        mixer->input[i] = calloc(kMaxFrames, sizeof(float));
        mixer->output[i] = calloc(kMaxFrames, sizeof(float));
        if (!mixer->history[i] || !mixer->input[i] || !mixer->output[i]) {
            YTMUVocalsMixerFree(mixer);
            return NULL;
        }
    }
    YTMUVocalsMixerReset(mixer, delay);
    return mixer;
}

void YTMUVocalsMixerFree(YTMUVocalsMixer *mixer) {
    if (!mixer) return;
    for (UInt32 i = 0; i < kChannels; i++) {
        free(mixer->history[i]);
        free(mixer->input[i]);
        free(mixer->output[i]);
    }
    free(mixer);
}

void YTMUVocalsMixerReset(YTMUVocalsMixer *mixer, UInt32 delay) {
    mixer->delay = delay < kDelayCapacity - kMaxFrames ? delay : kDelayCapacity - kMaxFrames;
    for (UInt32 i = 0; i < kChannels; i++) {
        memset(mixer->history[i], 0, kDelayCapacity * sizeof(float));
    }
    mixer->isFresh = true;
    mixer->isRunning = false; // Resets the unit
    mixer->loudness = (Loudness){0};
}

UInt32 YTMUVocalsMixerGetNoiseCount(const YTMUVocalsMixer *mixer) {
    return mixer->noiseCount;
}

float YTMUVocalsMixerGetMatch(const YTMUVocalsMixer *mixer) {
    return mixer->match;
}

// Of the two, with the original as much later as the latency. The energy is that of the result.
static double productOfResult(const YTMUVocalsMixer *mixer, UInt32 latency, UInt32 frames) {
    double product = 0;
    for (UInt32 i = 0; i < mixer->channels; i++) {
        const float *history = mixer->history[i], *result = mixer->output[i];
        float sum = 0;
        for (UInt32 frame = 0; frame < frames; frame++) sum += history[(mixer->position + frame - latency) % kDelayCapacity] * result[frame];
        product += sum;
    }
    return product;
}

// The result is the original without some of it. Whatever was removed, the original contains all of the result
// then. The model always puts it out as much later as its latency, but this is only relied on once it was so.
static bool isUnrelated(YTMUVocalsMixer *mixer, UInt32 latency, UInt32 frames) {
    double product = productOfResult(mixer, latency, frames), energy = 0, originalEnergy = 0;
    for (UInt32 i = 0; i < mixer->channels; i++) {
        const float *history = mixer->history[i], *result = mixer->output[i];
        for (UInt32 frame = 0; frame < frames; frame++) {
            float original = history[(mixer->position + frame - latency) % kDelayCapacity];
            energy += result[frame] * result[frame];
            originalEnergy += original * original;
        }
    }
    double keep = exp(-(double)frames / (kMatchTime * mixer->sampleRate));
    mixer->product = keep * mixer->product + product;
    mixer->energy = keep * mixer->energy + energy;
    mixer->originalEnergy = keep * mixer->originalEnergy + originalEnergy;
    // What is left of a voice alone or of silence doesn't tell anything
    if (mixer->energy < 0.25 * mixer->originalEnergy || mixer->energy < 1e-5 * kMatchTime * mixer->sampleRate) return false;

    mixer->match = mixer->product / mixer->energy;
    bool isTrusted = mixer->matchingFrames >= kTrustTime * mixer->sampleRate;
    if (!isTrusted) mixer->matchingFrames = mixer->match > kGoodMatch ? mixer->matchingFrames + frames : 0;
    if (!isTrusted || mixer->match >= kBadMatch) return false;

    // High tones alone don't match if the latency is slightly different
    for (UInt32 shift = 1; shift <= kMaxShift; shift++) {
        if (latency >= shift) product = fmax(product, productOfResult(mixer, latency - shift, frames));
        product = fmax(product, productOfResult(mixer, latency + shift, frames));
    }
    return product < kBadMatch * energy;
}

// Without the vocals, single peaks can be higher than before. Over AirPlay, they would be cut off.
static void limitPeaks(YTMUVocalsMixer *mixer, float *buffers[kChannels], UInt32 frames) {
    float limit = fmaxf(1, mixer->loudness.peak), recovery = expf(-1 / (kLimitTime * mixer->sampleRate)), gain = mixer->gain;
    for (UInt32 frame = 0; frame < frames; frame++) {
        float highest = 0;
        for (UInt32 i = 0; i < mixer->channels; i++) highest = fmaxf(highest, fabsf(buffers[i][frame]));
        gain = 1 - (1 - gain) * recovery;
        if (highest * gain > limit) gain = limit / highest;
        for (UInt32 i = 0; i < mixer->channels; i++) buffers[i][frame] *= gain;
    }
    mixer->gain = gain;
}

static bool isNoise(YTMUVocalsMixer *mixer, UInt32 frames) {
    Loudness *result = &mixer->resultLoudness;
    result->peak = result->energy = 0;
    measure(result, mixer->output, kChannels, frames, mixer->sampleRate, 1);
    return result->peak > kNoisePeak * mixer->loudness.peak + 0.02f || result->energy > kNoiseEnergy * mixer->loudness.energy + 0.0005f;
}

static OSStatus processSlice(YTMUVocalsMixer *mixer, YTMUVocalsUnit *unit, float *buffers[kChannels], UInt32 frames, float level) {
    if (unit && unit == mixer->failedUnit) unit = NULL;
    bool isOn = unit && level < 1;

    if (mixer->isFresh) {
        mixer->share = isOn ? 1 : 0;
        if (isOn) mixer->delay = unit->latency;
        mixer->framesToMute = mixer->delay;
    } else if (!unit) {
        mixer->share = 0;
    }

    measure(&mixer->loudness, buffers, mixer->channels, frames, mixer->sampleRate, 1);
    for (UInt32 i = 0; i < mixer->channels; i++) {
        for (UInt32 frame = 0; frame < frames; frame++) mixer->history[i][(mixer->position + frame) % kDelayCapacity] = buffers[i][frame];
    }

    // The unit also runs until the original has taken over
    OSStatus status = noErr;
    if (isOn || mixer->share > 0) {
        if (!mixer->isRunning) {
            AudioUnitReset(unit->unit, kAudioUnitScope_Global, 0);
            mixer->framesToWait = mixer->isFresh ? 0 : unit->latency + mixer->warmUpFrames;
            mixer->isRunning = true;
            mixer->resultLoudness = (Loudness){0};
            mixer->product = mixer->energy = mixer->originalEnergy = 0;
        }
        for (UInt32 i = 0; i < kChannels; i++) {
            memcpy(mixer->input[i], buffers[i < mixer->channels ? i : 0], frames * sizeof(float));
        }
        if (isOn) mixer->level = level;
        status = renderUnit(unit, mixer->input, mixer->output, frames, mixer->level);
        if (status != noErr) {
            mixer->failedUnit = unit;
            mixer->isRunning = false;
            mixer->share = 0;
        } else if (isNoise(mixer, frames) || (mixer->framesToWait == 0 && isUnrelated(mixer, unit->latency, frames))) {
            mixer->noiseCount++;
            mixer->isRunning = false; // Starts again
            mixer->share = 0;
        }
    } else {
        mixer->isRunning = false;
    }
    mixer->isFresh = false;

    bool isReady = mixer->isRunning && mixer->framesToWait == 0;
    float target = isOn && isReady ? 1 : 0;
    float step = 1.0f / mixer->fadeFrames;
    float share = mixer->share;
    bool isOriginal = share == 0 && target == 0;
    for (UInt32 i = 0; i < mixer->channels; i++) {
        float *history = mixer->history[i], *result = mixer->output[i], *buffer = buffers[i];
        share = mixer->share;
        for (UInt32 frame = 0; frame < frames; frame++) {
            UInt32 position = mixer->position + frame;
            float original = history[(position - mixer->delay) % kDelayCapacity];
            if (share < target) {
                share = fminf(share + step, target);
            } else if (share > target) {
                share = fmaxf(share - step, target);
            }
            buffer[frame] = share > 0 ? original + share * (result[frame] - original) : original;
        }
        memset(buffer, 0, (frames < mixer->framesToMute ? frames : mixer->framesToMute) * sizeof(float));
    }
    if (isOriginal) {
        mixer->gain = 1;
    } else {
        limitPeaks(mixer, buffers, frames);
    }
    mixer->position = (mixer->position + frames) % kDelayCapacity;
    mixer->share = share;
    // The original can't be heard now, so it can move to the same time as the result
    if (share == 1) mixer->delay = unit->latency;
    mixer->framesToWait -= frames < mixer->framesToWait ? frames : mixer->framesToWait;
    mixer->framesToMute -= frames < mixer->framesToMute ? frames : mixer->framesToMute;
    return status;
}

OSStatus YTMUVocalsMixerProcess(YTMUVocalsMixer *mixer, YTMUVocalsUnit *unit, AudioBufferList *buffers, UInt32 frames, float level) {
    if (buffers->mNumberBuffers < mixer->channels) return kAudioUnitErr_FormatNotSupported;
    level = fminf(fmaxf(level, 0), 1);
    OSStatus result = noErr;
    for (UInt32 offset = 0; offset < frames;) {
        UInt32 count = frames - offset < kMaxFrames ? frames - offset : kMaxFrames;
        float next = level;
        if (level < 1 && mixer->share > 0 && fabsf(level - mixer->level) > kLevelStep) {
            count = count < kStepFrames ? count : kStepFrames;
            next = mixer->level + (level > mixer->level ? kLevelStep : -kLevelStep);
        }
        float *slices[kChannels] = {NULL};
        for (UInt32 i = 0; i < mixer->channels; i++) {
            slices[i] = (float *)buffers->mBuffers[i].mData + offset;
        }
        OSStatus status = processSlice(mixer, unit, slices, count, next);
        if (status != noErr) result = status;
        offset += count;
    }
    return result;
}
