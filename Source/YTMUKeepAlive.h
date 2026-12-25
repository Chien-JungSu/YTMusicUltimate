#import <Foundation/Foundation.h>

// Plays silence, so that iOS keeps the app running in the background although no song is playing.
// Mixes with the audio of other apps. All methods must be called on the main thread.
@interface YTMUKeepAlive : NSObject
+ (void)start;
+ (void)stop;
@end
