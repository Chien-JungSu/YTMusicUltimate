#import <Foundation/Foundation.h>
#import "Headers/YTPlayerViewController.h"

// Saves songs that get played, one at a time, without interrupting playback.
// All methods must be called on the main thread.
@interface YTMUAutoDownloader : NSObject
+ (instancetype)sharedInstance;

// YES if on mobile data while downloading over it is turned off.
@property (nonatomic, readonly) BOOL isBlockedByCellular;

// Safe to call often: does nothing unless the song changed.
- (void)playerDidUpdate:(YTPlayerViewController *)playerVC;

// Saves the song that is about to be opened, even if auto-download is turned off.
// The completion is called once, unless the request is cancelled or replaced.
- (void)requestVideoID:(NSString *)videoID completion:(void (^)(BOOL success))completion;
- (void)cancelRequest;

- (BOOL)isVideoDownloaded:(NSString *)videoID;
- (void)settingsDidChange;
@end
