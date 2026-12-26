#import <Foundation/Foundation.h>

// Picture in Picture with the lyrics of YTMUNowLyrics. Starts when the user leaves the app and ends when they
// return, or stays until it is closed if it was opened by hand.
@interface YTMULyricsPicture : NSObject
+ (void)start;
+ (void)open; // Right now, says why if it isn't possible
@end
