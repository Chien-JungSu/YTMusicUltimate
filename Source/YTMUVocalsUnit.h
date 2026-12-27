#import <AudioToolbox/AudioToolbox.h>

// Lowers the vocals of audio with the voice isolation of iOS. Plain C, because it is used while audio plays.
typedef struct YTMUVocalsUnit YTMUVocalsUnit;

// A step that failed, and why
typedef struct {
    const char *step;
    OSStatus status;
} YTMUVocalsError;

// Loads the model, so this takes a while. Only for 32 bit floats with separate buffers for the channels.
YTMUVocalsUnit *YTMUVocalsUnitCreate(const AudioStreamBasicDescription *format, UInt32 maxFrames, bool allowsHighQuality, YTMUVocalsError *error);
void YTMUVocalsUnitFree(YTMUVocalsUnit *unit);

// After something was skipped, for example by seeking
void YTMUVocalsUnitReset(YTMUVocalsUnit *unit);
// A level of 1 is the original and 0 has no vocals. The buffers are changed in place, and stay as they are if
// it fails. Everything comes out a bit later than it goes in.
OSStatus YTMUVocalsUnitProcess(YTMUVocalsUnit *unit, AudioBufferList *buffers, UInt32 frames, float level);

bool YTMUVocalsUnitHasHighQuality(const YTMUVocalsUnit *unit);
// Whether iOS lowers the vocals itself, otherwise they are isolated and subtracted
bool YTMUVocalsUnitIsDirect(const YTMUVocalsUnit *unit);
