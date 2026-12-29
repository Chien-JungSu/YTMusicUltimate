#import <stdbool.h>
#import <stddef.h>
#import <stdint.h>
#import "YTMUKTVAnalysis.h"

// How high somebody sings, which notes a song has, and how well a voice fits them. Plain C like the other
// analysis, with YTMUKTVEnvelopeRate values per second. Pitches are in semitones, 69 is 440 Hz, NAN if nobody sings.
enum { YTMUKTVPitchCandidates = 5, YTMUKTVPitchWindow = 2248 }; // Frames that one value needs, half of them before it

// What it may be at one time
typedef struct {
    float pitches[YTMUKTVPitchCandidates], costs[YTMUKTVPitchCandidates];
    int count;
    float loudness;
} YTMUKTVPitchFrame;
void YTMUKTVGetPitch(const float *window, YTMUKTVPitchFrame *frame);
// The most likely way through all of them
void YTMUKTVFindPitches(const YTMUKTVPitchFrame *frames, size_t count, float loudest, float *pitches);

// Strong voices may have a harmonic that is much louder than the pitch itself, which then seems to be an octave or
// more higher. Only needed for notes, other voices are compared in the closest octave.
void YTMUKTVCorrectPitches(const YTMUKTVPitchFrame *frames, size_t count, float *pitches);

typedef struct {
    int32_t start, end; // Values
    float pitch;
} YTMUKTVNote;
// Of the original singer. Returns how many there are, notes has space for count / 6 + 1.
size_t YTMUKTVFindNotes(const float *pitches, const float *loudness, size_t count, YTMUKTVNote *notes);
// The same as for the pitches, but also for notes that are too short to tell on their own
void YTMUKTVCorrectNotes(const YTMUKTVPitchFrame *frames, const float *pitches, YTMUKTVNote *notes, size_t noteCount);

// The first note of a line of the lyrics that starts about at this value, also if that isn't exact: the one after
// the longest break near it. noteCount if there is none before the end of the part, which has count values.
size_t YTMUKTVFindLineStart(const YTMUKTVNote *notes, size_t noteCount, double value, double count);

// How one note was sung
typedef struct {
    float share; // That was right, up to 1
    float difference; // Of the pitch in the same octave, NAN if it wasn't sung
    float unsteadiness; // Semitones, NAN if it is too short to tell
    float delay; // Values, NAN if it isn't the first one after a break
    float loudness;
    bool hasVibrato, hasScoop, hasTurn; // Started from below, and a short turn to another note
} YTMUKTVNoteResult;

// To the closest octave
float YTMUKTVPitchDifference(float pitch, float note);
// The key is added to the notes. isRight has count values, for the parts of the notes to be colored. What is
// before the first note stays as it is.
void YTMUKTVJudge(const YTMUKTVNote *notes, size_t noteCount, size_t first, float key, const float *pitches, const float *loudness, size_t count, uint8_t *isRight, YTMUKTVNoteResult *results);
// How many values the voice is later than the notes, 0 if that isn't clear
int YTMUKTVFindNoteDelay(const YTMUKTVNote *notes, size_t noteCount, float key, const float *pitches, size_t count);

// Notes that are sung without a break
typedef struct {
    int32_t first, last; // Notes
} YTMUKTVPhrase;
size_t YTMUKTVFindPhrases(const YTMUKTVNote *notes, size_t noteCount, YTMUKTVPhrase *phrases); // Space for noteCount
// Pages with the same number of measures for the whole song. Their length in measures of four beats, so that a page
// takes a few seconds, and where the first one starts, on a beat and not in the middle of notes. Both in values.
int YTMUKTVMeasuresOfPage(double beat);
double YTMUKTVFindFirstPage(const YTMUKTVNote *notes, size_t noteCount, double beat, double firstBeat);
typedef enum {
    YTMUKTVGradeNone,
    YTMUKTVGradeGood,
    YTMUKTVGradeGreat,
    YTMUKTVGradePerfect
} YTMUKTVGrade;
YTMUKTVGrade YTMUKTVGradeOf(YTMUKTVPhrase phrase, const YTMUKTVNote *notes, const YTMUKTVNoteResult *results);

// The share of the notes that is right, up to 1. Nobody sings all of a note.
float YTMUKTVShareOf(YTMUKTVNoteResult result);

// All up to 100
typedef struct {
    float total, pitch, steadiness, rhythm, dynamics;
    float longNotes; // NAN if there are none
    int vibratos, scoops, turns;
} YTMUKTVRating;
YTMUKTVRating YTMUKTVRate(const YTMUKTVNote *notes, const YTMUKTVNoteResult *results, size_t noteCount);
