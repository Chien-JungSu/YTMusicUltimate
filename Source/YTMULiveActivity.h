#import <Foundation/Foundation.h>

// Shows the progress of YTMUPlaylistDownloader on the lock screen and in the Dynamic Island. Does
// nothing if the app was built without LiveActivity/build.sh, or if they are turned off.
//
// iOS doesn't let an app update its own Live Activity in the background if it only runs there
// because it plays audio, which is how the download continues. Since iOS 26 the system can show the
// progress of a task itself, so that is used if possible. The own one remains for everything else.
@interface YTMULiveActivity : NSObject
+ (void)start; // Only possible in the foreground
+ (void)endWithResult:(NSString *)result; // nil removes it immediately
@end
