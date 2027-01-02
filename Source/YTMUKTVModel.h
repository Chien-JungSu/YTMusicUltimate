#import <stdbool.h>
#import <stddef.h>
#import <stdint.h>
#import "YTMUKTVPitch.h"

// Finds the notes of a singer with GAME, a neural network for this by OpenVPI (https://github.com/openvpi/GAME).
// What was learned isn't part of this project, the file with it comes from there, see YTMUKTVModelFile. Plain C
// like the other analysis. The structure is that of the network, whose code has the MIT license.
extern const size_t YTMUKTVModelSize; // Floats

// Where the parts of a song start that are looked at by themselves, a few seconds each, and where the last one
// ends. Loudness has count values, YTMUKTVEnvelopeRate per second. Space for count / 800 + 2.
size_t YTMUKTVModelSplit(const float *loudness, size_t count, size_t *starts); // Returns how many parts

typedef struct {
    int32_t start, end; // Values
    float pitch;
    float shares[3]; // How likely an octave lower, this one, and an octave higher is
    float odd; // How loud its odd overtones are compared with the others, dB. An octave higher has only the others.
    float lowest; // How loud the lowest overtone is compared with the loudest other one, dB
    float width; // How loud the difference of both channels is at its overtones compared with their middle, dB
} YTMUKTVModelNote;
// Of one part. Samples are the middle of both channels, up to 1, YTMUKTVEnvelopeStep for each value, and sides half
// of their difference. Space for count notes.
// Can be called on several threads. Returns -1 if there is no memory or it was cancelled.
long YTMUKTVModelRun(const float *weights, const float *samples, const float *sides, size_t count, bool (^isCancelled)(void), YTMUKTVModelNote *notes);

// Decides which octaves fit together, and makes notes of all parts, without what is left of other instruments
// and without single quiet notes of the singers in the background. What they sing between the lines of the melody stays.
// Doubtful ones are only marked, for YTMUKTVCorrectNotes.
// Loudness has the same values as for YTMUKTVModelSplit. Space for count notes. Returns how many.
size_t YTMUKTVModelJoin(const YTMUKTVModelNote *found, size_t count, const float *loudness, size_t values, YTMUKTVNote *notes);

// Fourier transform of a power of 2, in place
void YTMUKTVModelTransform(float *real, float *imaginary, int size);
