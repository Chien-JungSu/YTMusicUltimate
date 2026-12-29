#import <stdbool.h>
#import <stddef.h>
#import <stdint.h>

// Takes the song that the speaker plays out of what the microphone records. What is played is known exactly, so
// only how it sounds in the room has to be found. That works better than what iOS does if somebody sings the same
// notes as the original singer from further away, which iOS takes for the song.
enum {
    YTMUKTVEchoStep = 512, // Frames that are calculated at once
    YTMUKTVEchoWindow = 2048,
    YTMUKTVEchoAhead = 1024 // Of the song, in case iOS thinks that it is heard later than it is
};
typedef struct YTMUKTVEcho YTMUKTVEcho;

YTMUKTVEcho *YTMUKTVEchoCreate(void); // NULL without enough memory
void YTMUKTVEchoFree(YTMUKTVEcho *echo);
// The microphone or something else in the way of the sound changed, so what was found only helps at the start
void YTMUKTVEchoRestart(YTMUKTVEcho *echo);
// The window of the microphone, and one of the song that ends YTMUKTVEchoAhead later. Moves on by a step each time.
// The output is the step at the start of the window.
void YTMUKTVEchoRemove(YTMUKTVEcho *echo, const float *microphone, const float *song, float *output);
