#import "YTMUVocalsUnit.h"

// Audio of a player that the vocals are lowered in, and what all of them share. The model is loaded once it
// is needed, until then the original goes on. Plain C, because it is used while audio plays.
typedef struct YTMUVocalsStream YTMUVocalsStream;

YTMUVocalsStream *YTMUVocalsStreamCreate(void);
void YTMUVocalsStreamFree(YTMUVocalsStream *stream);

// Before and after audio is processed, not meanwhile. Keeps the model if the format stays the same. Takes a
// while if the vocals are already lowered, otherwise the audio would start with them.
bool YTMUVocalsStreamPrepare(YTMUVocalsStream *stream, const AudioStreamBasicDescription *format);
void YTMUVocalsStreamUnprepare(YTMUVocalsStream *stream);
// Whether the vocals should be lowered, but the model isn't loaded. This doesn't change after it failed.
bool YTMUVocalsStreamNeedsModel(YTMUVocalsStream *stream);
void YTMUVocalsStreamLoadModel(YTMUVocalsStream *stream); // Takes a while

// After something was skipped
void YTMUVocalsStreamReset(YTMUVocalsStream *stream);
// Changes the buffers in place
void YTMUVocalsStreamProcess(YTMUVocalsStream *stream, AudioBufferList *buffers, UInt32 frames);

// 1 is the original, 0 has no vocals
float YTMUVocalsGetLevel(void);
void YTMUVocalsSetLevel(float level);
// The last step that failed, which is NULL if everything works
YTMUVocalsError YTMUVocalsGetFailure(void);
void YTMUVocalsSetFailure(const char *step, OSStatus status);
// Of the model in iOS, NULL if there is none
const char *YTMUVocalsModelDirectory(void);
