#import <UIKit/UIKit.h>
#import "YTMUKTVSong.h"

// KTV mode: the user sings a part of a song without its vocals, and gets a video of it. What is played is paused
// until it is closed.
@interface YTMUKTV : UINavigationController
@property (class, nonatomic, readonly) BOOL isAvailable; // It needs the model that lowers the vocals
- (instancetype)initWithSong:(YTMUKTVSong *)song;
- (void)close;
@end
