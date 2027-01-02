#import "YTMUVocalsUnit.h"

// Audio of a player that the vocals are lowered in, and what all of them share. The model is loaded once it
// is needed, until then the original goes on. Plain C, because it is used while audio plays.
typedef struct YTMUVocalsStream YTMUVocalsStream;

YTMUVocalsStream *YTMUVocalsStreamCreate(void);
void YTMUVocalsStreamFree(YTMUVocalsStream *stream);

// Before and after audio is processed, not meanwhile. Keeps the model if the format stays the same, or takes the
// one of a player that ended. Otherwise this takes a while if the vocals are already lowered, because the audio
// would start with them. Can't wait for that if other audio still plays.
bool YTMUVocalsStreamPrepare(YTMUVocalsStream *stream, const AudioStreamBasicDescription *format, bool canWait);
void YTMUVocalsStreamUnprepare(YTMUVocalsStream *stream);
// Whether the vocals should be lowered, but the model isn't loaded. This doesn't change after it failed.
bool YTMUVocalsStreamNeedsModel(YTMUVocalsStream *stream);
void YTMUVocalsStreamLoadModel(YTMUVocalsStream *stream); // Takes a while
void YTMUVocalsPreloadModel(void); // In the background, before the level is changed
void YTMUVocalsFreeUnusedModels(void); // They need memory

// After something was skipped
void YTMUVocalsStreamReset(YTMUVocalsStream *stream);
// How many seconds were processed in advance, and so how long the model may take. Much less is assumed at first.
void YTMUVocalsStreamSetReserve(YTMUVocalsStream *stream, double reserve);
bool YTMUVocalsStreamIsResting(const YTMUVocalsStream *stream); // After it took longer
// Changes the buffers in place. The original goes on for a while if the phone is too slow for the model.
void YTMUVocalsStreamProcess(YTMUVocalsStream *stream, AudioBufferList *buffers, UInt32 frames);

// How much later the audio comes out, whether the vocals are lowered or not
UInt32 YTMUVocalsStreamGetDelay(const YTMUVocalsStream *stream); // In frames
// The model tells it after it was loaded. This does that once for each version of iOS, in the background,
// so that the delay is already known when the first song starts.
void YTMUVocalsMeasureDelay(void);

// 1 is the original, 0 has no vocals
float YTMUVocalsGetLevel(void);
void YTMUVocalsSetLevel(float level);
// The last step that failed, which is NULL if everything works
YTMUVocalsError YTMUVocalsGetFailure(void);
void YTMUVocalsSetFailure(const char *step, OSStatus status);
// Of the model in iOS, NULL if there is none
const char *YTMUVocalsModelDirectory(void);
