#import <Foundation/Foundation.h>

// Saves a song that isn't open. The app is asked for what its player would get, so the current song goes on.
// All methods must be called on the main thread.
@interface YTMUSongDownloader : NSObject
+ (void)downloadVideoID:(NSString *)videoID;
@end
