#import "YTMUKTVPitch.h"

// Compares the notes of YTMUKTVModelJoin with what is really sung. Plain C like the other analysis.
//
// The network rounds to the notes that are written most often: a vibrato that is wide or slow becomes several notes
// up and down. Many singers also start a syllable lower and slide into its note. The network makes a short note of its own
// of that, or doesn't notice it. Here it is part of the note, as its slide, also if it starts before the network's note.
// What only passes a pitch on the way to another one, or dips for a consonant, isn't a note there.
// Samples are the middle of both channels, YTMUKTVEnvelopeStep for each value. Space for 3 * count notes. Returns how
// many there are now, 0 if there is no memory.
size_t YTMUKTVCorrectNotes(const float *samples, size_t values, const YTMUKTVNote *notes, size_t count, YTMUKTVNote *corrected);
