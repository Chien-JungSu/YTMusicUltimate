#import <Foundation/Foundation.h>

@class YTMUOfflineSong;

// The audio of parts of a song. If it isn't saved, only what is needed gets downloaded, and is kept until the
// clip is released. All methods must be called on the main thread.
@interface YTMUSongClip : NSObject
+ (instancetype)clipOfSong:(YTMUOfflineSong *)song;
+ (instancetype)clipOfManifestURL:(NSString *)manifestURL; // Of the app's player, loading fails with nil

// The file has at least this part, if the song is long enough, and starts at the offset in the song. It is nil
// if it couldn't be loaded.
- (void)loadFrom:(NSTimeInterval)start to:(NSTimeInterval)end completion:(void (^)(NSURL *url, NSTimeInterval offset))completion;
@end
