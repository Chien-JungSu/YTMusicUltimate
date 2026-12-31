#import <Foundation/Foundation.h>

// The weights of YTMUKTVModel. They have a license that this tweak can't have (CC BY-NC-SA 4.0), so they aren't
// part of it, but are downloaded from their authors once. All methods must be called on the main thread.
@interface YTMUKTVModelFile : NSObject
@property (class, nonatomic, readonly) NSData *weights; // nil if it isn't there
// Goes on with the one that is running, whose blocks are replaced
+ (void)downloadWithProgress:(void (^)(float progress))progress completion:(void (^)(BOOL success))completion;
@end

// Of a voice, which is the difference of both. 16 bit, two channels. nil if it was cancelled or didn't work. The
// progress is called on any thread. Not on the main thread.
NSData *YTMUKTVModelNotesOf(NSData *weights, const int16_t *samples, const int16_t *without, int64_t frames, BOOL (^isCancelled)(void), void (^progress)(float progress));
