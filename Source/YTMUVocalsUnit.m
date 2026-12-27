#import "YTMUVocalsUnit.h"
#import <math.h>
#import <stdlib.h>
#import <string.h>

// AUSoundIsolation is available since iOS 16. Newer versions have more values than the SDK knows, so their
// ranges are read first.
static const OSType kSoundIsolation = 'vois';
static const AudioUnitParameterID kMixParameter = 0; // 100 is only the voice, negative values lower it
static const AudioUnitParameterID kModelParameter = 1;
static const float kHighQualityModel = 0;
static const float kStandardModel = 1;

// What Apple Music sets to use its own model, which is trained with songs
static const AudioUnitParameterID kUsesTuningParameter = 0x17626;
static const AudioUnitParameterID kTuningParameter = 0x17627;
static const AudioUnitPropertyID kModelFileProperty = 30000;
static const AudioUnitPropertyID kModelDirectoryProperty = 40000;
static const AudioUnitPropertyID kDereverbFileProperty = 50000;

enum { kMaxChannels = 2, kMaxFrames = 4096 };

struct YTMUVocalsUnit {
    AudioUnit unit;
    bool isDirect;
    float directMix; // The one without vocals, if direct
    float mix; // The last one that was set
    float level; // At the end of the last buffer, only if subtracted
    UInt32 channels;
    UInt32 maxFrames;
    Float64 sampleTime;
    float *input[kMaxChannels];
    float *output[kMaxChannels];
    // The original, as late as the vocals. Only if subtracted.
    float *delay[kMaxChannels];
    UInt32 delayFrames;
    UInt32 delayPosition;
};

static OSStatus provideInput(void *context, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time, UInt32 bus, UInt32 frames, AudioBufferList *buffers) {
    YTMUVocalsUnit *unit = context;
    if (frames > unit->maxFrames) return kAudioUnitErr_TooManyFramesToProcess;
    for (UInt32 i = 0; i < buffers->mNumberBuffers; i++) {
        float *input = unit->input[i < unit->channels ? i : 0];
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

static OSStatus getRange(AudioUnit unit, AudioUnitParameterID parameter, float *minimum, float *maximum) {
    AudioUnitParameterInfo info = {0};
    UInt32 size = sizeof(info);
    OSStatus status = AudioUnitGetProperty(unit, kAudioUnitProperty_ParameterInfo, kAudioUnitScope_Global, parameter, &info, &size);
    if (status != noErr) return status;
    if ((info.flags & kAudioUnitParameterFlag_CFNameRelease) && info.cfNameString) CFRelease(info.cfNameString);
    *minimum = info.minValue;
    *maximum = info.maxValue;
    return noErr;
}

static OSStatus setMix(YTMUVocalsUnit *unit, float mix) {
    if (mix == unit->mix) return noErr;
    OSStatus status = AudioUnitSetParameter(unit->unit, kMixParameter, kAudioUnitScope_Global, 0, mix, 0);
    if (status == noErr) unit->mix = mix;
    return status;
}

static OSStatus setString(AudioUnit unit, AudioUnitPropertyID property, const char *directory, const char *file) {
    CFStringRef string = CFStringCreateWithFormat(NULL, NULL, CFSTR("%s%s"), directory, file);
    if (!string) return kAudioUnitErr_InvalidPropertyValue;
    OSStatus status = AudioUnitSetProperty(unit, property, kAudioUnitScope_Global, 0, &string, sizeof(string));
    CFRelease(string);
    return status;
}

YTMUVocalsUnit *YTMUVocalsUnitCreate(const AudioStreamBasicDescription *format, UInt32 maxFrames, YTMUVocalsModel model, const char *directory, YTMUVocalsError *error) {
    bool isMusic = model == YTMUVocalsModelMusic;
    bool isFloat = format->mFormatID == kAudioFormatLinearPCM && (format->mFormatFlags & kAudioFormatFlagIsFloat) && format->mBitsPerChannel == 32;
    bool isSeparate = (format->mFormatFlags & kAudioFormatFlagIsNonInterleaved) || format->mChannelsPerFrame == 1;
    if (!isFloat || !isSeparate || format->mChannelsPerFrame < (isMusic ? 2 : 1) || format->mChannelsPerFrame > kMaxChannels || maxFrames == 0) {
        *error = (YTMUVocalsError){"audio", kAudioUnitErr_FormatNotSupported};
        return NULL;
    }
    if (isMusic && !directory) {
        *error = (YTMUVocalsError){"no model", 0};
        return NULL;
    }

    AudioComponentDescription description = {.componentType = kAudioUnitType_Effect, .componentSubType = kSoundIsolation, .componentManufacturer = kAudioUnitManufacturer_Apple};
    AudioComponent component = AudioComponentFindNext(NULL, &description);
    if (!component) {
        *error = (YTMUVocalsError){"component", kAudioUnitErr_InvalidElement};
        return NULL;
    }

    YTMUVocalsUnit *unit = calloc(1, sizeof(YTMUVocalsUnit));
    if (!unit) {
        *error = (YTMUVocalsError){"memory", -1};
        return NULL;
    }
    unit->channels = format->mChannelsPerFrame;
    unit->maxFrames = maxFrames < kMaxFrames ? maxFrames : kMaxFrames;
    unit->mix = NAN;
    unit->level = 1;

    float minimum = 0, maximum = 0;
    UInt32 size = 0;
    Float64 latency = 0;
    AURenderCallbackStruct callback = {provideInput, unit};
    #define TRY(name, call) do { OSStatus result = (call); if (result != noErr) { *error = (YTMUVocalsError){name, result}; goto failed; } } while (0)

    TRY("open", AudioComponentInstanceNew(component, &unit->unit));

    float value = model == YTMUVocalsModelVoiceHigh ? kHighQualityModel : kStandardModel;
    if (isMusic) {
        // The result of this model is the music and not the voice
        unit->isDirect = true;
        unit->directMix = 100;
    } else {
        TRY("model range", getRange(unit->unit, kModelParameter, &minimum, &maximum));
        if (value < minimum || value > maximum) {
            *error = (YTMUVocalsError){"model", kAudioUnitErr_InvalidParameterValue};
            goto failed;
        }
        TRY("mix range", getRange(unit->unit, kMixParameter, &minimum, &maximum));
        unit->isDirect = minimum < -1;
        unit->directMix = minimum;
    }

    for (int scope = 0; scope < 2; scope++) {
        TRY("format", AudioUnitSetProperty(unit->unit, kAudioUnitProperty_StreamFormat, scope == 0 ? kAudioUnitScope_Input : kAudioUnitScope_Output, 0, format, sizeof(*format)));
    }
    TRY("frames", AudioUnitSetProperty(unit->unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &unit->maxFrames, sizeof(unit->maxFrames)));
    TRY("input", AudioUnitSetProperty(unit->unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &callback, sizeof(callback)));
    if (isMusic) {
        TRY("model file", setString(unit->unit, kModelFileProperty, directory, "/aufx-nnet-appl.plist"));
        TRY("model directory", setString(unit->unit, kModelDirectoryProperty, directory, ""));
        TRY("dereverb", setString(unit->unit, kDereverbFileProperty, "", "")); // Off
        TRY("tuning", AudioUnitSetParameter(unit->unit, kUsesTuningParameter, kAudioUnitScope_Global, 0, 1, 0));
        TRY("tuning", AudioUnitSetParameter(unit->unit, kTuningParameter, kAudioUnitScope_Global, 0, 0, 0));
    } else {
        TRY("model", AudioUnitSetParameter(unit->unit, kModelParameter, kAudioUnitScope_Global, 0, value, 0));
    }
    TRY("start", AudioUnitInitialize(unit->unit));
    TRY("mix", setMix(unit, unit->isDirect ? 0 : maximum));

    if (!unit->isDirect) {
        size = sizeof(latency);
        TRY("latency", AudioUnitGetProperty(unit->unit, kAudioUnitProperty_Latency, kAudioUnitScope_Global, 0, &latency, &size));
        if (!(latency >= 0 && latency < 5)) {
            *error = (YTMUVocalsError){"latency", kAudioUnitErr_InvalidPropertyValue};
            goto failed;
        }
        unit->delayFrames = (UInt32)lround(latency * format->mSampleRate);
    }
    #undef TRY

    for (UInt32 i = 0; i < unit->channels; i++) {
        unit->input[i] = calloc(unit->maxFrames, sizeof(float));
        unit->output[i] = calloc(unit->maxFrames, sizeof(float));
        unit->delay[i] = calloc(unit->delayFrames + 1, sizeof(float));
        if (!unit->input[i] || !unit->output[i] || !unit->delay[i]) {
            *error = (YTMUVocalsError){"memory", -1};
            goto failed;
        }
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
    for (UInt32 i = 0; i < kMaxChannels; i++) {
        free(unit->input[i]);
        free(unit->output[i]);
        free(unit->delay[i]);
    }
    free(unit);
}

void YTMUVocalsUnitReset(YTMUVocalsUnit *unit) {
    AudioUnitReset(unit->unit, kAudioUnitScope_Global, 0);
    for (UInt32 i = 0; i < unit->channels; i++) {
        memset(unit->delay[i], 0, (unit->delayFrames + 1) * sizeof(float));
    }
    unit->delayPosition = 0;
}

// Writes the result over the output
static void subtract(YTMUVocalsUnit *unit, UInt32 frames, float level) {
    float step = (level - unit->level) / frames; // Without steps, which could be heard
    UInt32 position = unit->delayPosition;
    for (UInt32 i = 0; i < unit->channels; i++) {
        float *input = unit->input[i], *output = unit->output[i], *delay = unit->delay[i];
        position = unit->delayPosition;
        for (UInt32 frame = 0; frame < frames; frame++) {
            float original = input[frame];
            if (unit->delayFrames > 0) {
                original = delay[position];
                delay[position] = input[frame];
                if (++position == unit->delayFrames) position = 0;
            }
            output[frame] = original - (1 - (unit->level + step * (frame + 1))) * output[frame];
        }
    }
    unit->delayPosition = position;
    unit->level = level;
}

static OSStatus processSlice(YTMUVocalsUnit *unit, UInt32 frames, float level) {
    if (unit->isDirect) {
        OSStatus status = setMix(unit, unit->directMix * (1 - level));
        if (status != noErr) return status;
    }

    struct {
        AudioBufferList list;
        AudioBuffer second;
    } output = {0};
    output.list.mNumberBuffers = unit->channels;
    AudioBuffer *buffers = output.list.mBuffers;
    for (UInt32 i = 0; i < unit->channels; i++) {
        buffers[i] = (AudioBuffer){.mNumberChannels = 1, .mDataByteSize = frames * sizeof(float), .mData = unit->output[i]};
    }

    AudioTimeStamp time = {.mSampleTime = unit->sampleTime, .mFlags = kAudioTimeStampSampleTimeValid};
    AudioUnitRenderActionFlags flags = 0;
    OSStatus status = AudioUnitRender(unit->unit, &flags, &time, 0, frames, &output.list);
    if (status != noErr) return status;
    unit->sampleTime += frames;

    for (UInt32 i = 0; i < unit->channels; i++) {
        // It may have used its own buffers
        if (buffers[i].mData && buffers[i].mData != unit->output[i]) memcpy(unit->output[i], buffers[i].mData, frames * sizeof(float));
    }
    if (!unit->isDirect) subtract(unit, frames, level);

    for (UInt32 i = 0; i < unit->channels; i++) {
        for (UInt32 frame = 0; frame < frames; frame++) {
            if (!isfinite(unit->output[i][frame])) return kAudioUnitErr_Uninitialized;
        }
    }
    return noErr;
}

OSStatus YTMUVocalsUnitProcess(YTMUVocalsUnit *unit, AudioBufferList *buffers, UInt32 frames, float level) {
    if (buffers->mNumberBuffers < unit->channels) return kAudioUnitErr_FormatNotSupported;
    level = fminf(fmaxf(level, 0), 1);
    for (UInt32 offset = 0; offset < frames;) {
        UInt32 count = frames - offset < unit->maxFrames ? frames - offset : unit->maxFrames;
        for (UInt32 i = 0; i < unit->channels; i++) {
            memcpy(unit->input[i], (float *)buffers->mBuffers[i].mData + offset, count * sizeof(float));
        }
        OSStatus status = processSlice(unit, count, level);
        if (status != noErr) return status;
        for (UInt32 i = 0; i < unit->channels; i++) {
            memcpy((float *)buffers->mBuffers[i].mData + offset, unit->output[i], count * sizeof(float));
        }
        offset += count;
    }
    return noErr;
}

bool YTMUVocalsUnitIsDirect(const YTMUVocalsUnit *unit) {
    return unit->isDirect;
}
