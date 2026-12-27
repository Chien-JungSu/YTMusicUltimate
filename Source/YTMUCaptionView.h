#import "YTMULyricsLineView.h"

// The line of YTMUNowLyrics in a player
@interface YTMUCaptionView : YTMULyricsLineView
@property (nonatomic, readonly) CGFloat rowHeight; // The same for all lines of a song, so that nothing else moves
- (void)refresh;
@end
