#import <stdbool.h>
#import <stddef.h>
#import "YTMUKTVPitch.h"

// The notes of the original singer in a song. Plain C like the rest of the analysis, and slower than what listens
// to the microphone, but also right for voices with effects, or with a second one that is an octave away.
enum { YTMUKTVVoiceCandidates = 8, YTMUKTVVoiceWindow = 8192 }; // Frames that one value needs, half of them before it

// What it may be at one time
typedef struct {
    float pitches[YTMUKTVVoiceCandidates], strengths[YTMUKTVVoiceCandidates];
    // How loud the odd harmonics are compared with the even ones, in dB, also if it was an octave lower. An octave
    // too low there is nearly nothing. In between somebody sings the same an octave higher.
    float odd[YTMUKTVVoiceCandidates], oddBelow[YTMUKTVVoiceCandidates];
    int count;
    float loudness;
    YTMUKTVPitchFrame periods; // Less often right, but of a much shorter time
} YTMUKTVVoiceFrame;

typedef struct YTMUKTVVoice YTMUKTVVoice; // Can be used by many threads at once
YTMUKTVVoice *YTMUKTVVoiceCreate(void); // NULL without memory
void YTMUKTVVoiceFree(YTMUKTVVoice *voice);
void YTMUKTVVoiceGet(const YTMUKTVVoice *voice, const float *window, YTMUKTVVoiceFrame *frame);

// Returns how many there are, notes has space for count / 6 + 1. pitches has the value of each frame, NAN if nobody sings.
size_t YTMUKTVVoiceFindNotes(const YTMUKTVVoiceFrame *frames, size_t count, float *pitches, YTMUKTVNote *notes);
