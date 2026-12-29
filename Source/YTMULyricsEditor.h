#import <UIKit/UIKit.h>
#import "YTMULyrics.h"
#import "YTMUSongClip.h"

// A page for writing the lyrics of a song, and another one for the times of its lines. It plays the song itself, the
// others are paused meanwhile.
@interface YTMULyricsEditor : UINavigationController
- (instancetype)initWithSource:(YTMULyricsSource *)source lyrics:(YTMULyrics *)lyrics clip:(YTMUSongClip *)clip; // With the current lyrics, if there are any
@end
