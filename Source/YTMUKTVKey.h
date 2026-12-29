#import <Foundation/Foundation.h>

// What the results are multiplied with, because other keys can have higher peaks
extern const float YTMUKTVKeyLevel;

// Changes the key of a part by semitones, but not its speed, and writes it to the file as 16 bit with two
// channels. If there is a second input, it is taken away from the first one. Both have as many frames. For a
// voice, only the notes change, so that it still sounds like the same person. The result has exactly the same
// times. nil if it fails or is cancelled. Takes a while, not for the main thread.
NSData *YTMUKTVChangeKey(NSInteger semitones, BOOL isVoice, const int16_t *samples, const int16_t *without, int64_t frames, NSURL *file, BOOL (^isCancelled)(void), void (^progress)(float progress));
