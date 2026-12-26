#import <Foundation/Foundation.h>

// Shows the lyrics of YTMUNowLyrics on the lock screen and in the Dynamic Island, as a task of the system
// or as an own Live Activity if that isn't possible. See YTMULiveActivity for the reason.
@interface YTMULyricsActivity : NSObject
+ (void)start;
@end
