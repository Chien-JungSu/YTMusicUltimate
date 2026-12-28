#import <Foundation/Foundation.h>

@class YTMUOfflineSong;

// The audio of a part of a song. For songs that aren't saved, only this part is downloaded, and kept until
// the clip is released. All methods must be called on the main thread.
@interface YTMUSongClip : NSObject
+ (instancetype)clipOfSong:(YTMUOfflineSong *)song;
+ (instancetype)clipOfManifestURL:(NSString *)manifestURL; // Of the app's player, loading fails with nil

- (void)loadFrom:(NSTimeInterval)start to:(NSTimeInterval)end completion:(void (^)(BOOL success))completion;
// Once it is loaded
@property (nonatomic, readonly) NSURL *url;
@property (nonatomic, readonly) NSTimeInterval offset; // Where the file starts in the song
@end
