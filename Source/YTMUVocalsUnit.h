#import <AudioToolbox/AudioToolbox.h>

// Lowers the vocals of songs with the model that Apple Music has for this in iOS. Plain C, because it is
// used while audio plays. All formats are 32 bit floats with separate buffers for one or two channels.

// A step that failed, and why
typedef struct {
    const char *step;
    OSStatus status;
} YTMUVocalsError;

// The model, which is loaded by creating this. That takes a while.
typedef struct YTMUVocalsUnit YTMUVocalsUnit;
YTMUVocalsUnit *YTMUVocalsUnitCreate(Float64 sampleRate, const char *directory, YTMUVocalsError *error);
void YTMUVocalsUnitFree(YTMUVocalsUnit *unit);
UInt32 YTMUVocalsUnitGetLatency(const YTMUVocalsUnit *unit); // In frames
// The first audio takes longer than the rest. This does that in advance, before the unit is used.
void YTMUVocalsUnitWarmUp(YTMUVocalsUnit *unit);

// Changes between the original and the result of the model without a gap
typedef struct YTMUVocalsMixer YTMUVocalsMixer;
bool YTMUVocalsMixerSupports(const AudioStreamBasicDescription *format);
// The original is delayed as much as the result will be, otherwise a part would be repeated or missing
YTMUVocalsMixer *YTMUVocalsMixerCreate(const AudioStreamBasicDescription *format, UInt32 delay);
void YTMUVocalsMixerFree(YTMUVocalsMixer *mixer);

// After something was skipped, for example by seeking
void YTMUVocalsMixerReset(YTMUVocalsMixer *mixer, UInt32 delay);
// A level of 1 is the original, which needs no unit and doesn't calculate anything. 0 has no vocals. The
// buffers are changed in place. The original goes on if it fails, the unit isn't used again then.
// If the result is much louder than the original or no longer a part of it, it is noise. The original goes on
// then and the unit is reset. Peaks that would be distorted are lowered.
OSStatus YTMUVocalsMixerProcess(YTMUVocalsMixer *mixer, YTMUVocalsUnit *unit, AudioBufferList *buffers, UInt32 frames, float level);
UInt32 YTMUVocalsMixerGetNoiseCount(const YTMUVocalsMixer *mixer); // How often that happened
// How well the result goes together with the original. About 1 or more, and 0 for noise.
float YTMUVocalsMixerGetMatch(const YTMUVocalsMixer *mixer);
