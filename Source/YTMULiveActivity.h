#import <Foundation/Foundation.h>

// Shows the progress of YTMUPlaylistDownloader on the lock screen and in the Dynamic Island. Does
// nothing if the app was built without LiveActivity/build.sh, or if they are turned off.
@interface YTMULiveActivity : NSObject
+ (void)start; // Only possible in the foreground
+ (void)endWithResult:(NSString *)result; // nil removes it immediately
@end
