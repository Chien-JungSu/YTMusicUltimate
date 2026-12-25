#import <Foundation/Foundation.h>
#import "Headers/YTPlayerViewController.h"

// Saves every song that gets played, one at a time, without interrupting playback.
// All methods must be called on the main thread.
@interface YTMUAutoDownloader : NSObject
+ (instancetype)sharedInstance;
// Safe to call often: does nothing unless the song changed.
- (void)playerDidUpdate:(YTPlayerViewController *)playerVC;
@end
