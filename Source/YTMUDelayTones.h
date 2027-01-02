#import <stdbool.h>
#import <stddef.h>

// Short sounds that the microphone can find, to measure how late a speaker plays them. Plain C, without
// anything from iOS.
double YTMUTonesDuration(void); // With silence before and after them, in seconds
double YTMUTonesEnd(void); // Nothing of them is heard later than this
size_t YTMUTonesCount(double rate); // Samples of all of it
void YTMUTonesMake(float *samples, double rate);

// How much later than start they are heard in the recording, where start is the second of it in which they should have begun.
// Returns false if they can't be found for sure.
bool YTMUTonesFind(const float *recording, size_t count, double rate, double start, double *delay);
