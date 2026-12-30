#import <stdbool.h>
#import <stddef.h>
#import <stdint.h>

// What KTV mode finds out about audio by itself. Plain C, samples are 16 bit with one or two channels after
// each other, at 44100 per second.
enum {
    YTMUKTVSampleRate = 44100,
    YTMUKTVEnvelopeRate = 100, // Values per second
    YTMUKTVEnvelopeStep = YTMUKTVSampleRate / YTMUKTVEnvelopeRate // Frames
};

// How much starts at each time, mostly drums and chords. Has frames / YTMUKTVEnvelopeStep values.
void YTMUKTVGetOnsets(const int16_t *samples, size_t frames, float *onsets);
// The loudness of the first one without the second one, which may be NULL
void YTMUKTVGetLoudness(const int16_t *samples, const int16_t *without, unsigned channels, size_t frames, float *loudness);
// How many frames later the same music is in the second one, both with two channels. Negative if it is earlier.
int YTMUKTVFindMusicDelay(const int16_t *samples, const int16_t *music, size_t frames);
// Of the loud parts, so that breaks don't matter
float YTMUKTVTypicalLoudness(const float *loudness, size_t count);

// In beats per minute, 0 if there is nothing to hear
double YTMUKTVFindTempo(const float *onsets, size_t count);
// Seconds until the first beat, less than one beat
double YTMUKTVFindBeat(const float *onsets, size_t count, double tempo);

typedef struct {
    double time, end; // When it is heard, and until when it is shown
    int left; // 1 is the last one
} YTMUKTVCount;

// What is counted before the entry, on beats of the song, all in seconds. With a long intro, the song itself is
// counted in as well. There is always enough time after the last one. Gives up to twice the count.
int YTMUKTVGetCounts(double beat, double firstBeat, double entry, int count, YTMUKTVCount *counts);
// How many seconds the second one is later than the first one, at most the limit. NAN if that isn't clear.
double YTMUKTVFindDelay(const float *first, const float *second, size_t count, double limit);
