#import <UIKit/UIKit.h>
#import "YTMULyricsLineView.h"

@class YTMULyricsVideo;

// A page to share some lines of lyrics as a picture with the cover and title of the song, in a color of choice.
// With a swipe, it is a video of the song that starts with them.
@interface YTMULyricsCard : UIViewController
- (instancetype)initWithLines:(NSArray<YTMULyricsLineView *> *)lines title:(NSString *)title artist:(NSString *)artist;
@property (nonatomic, strong) YTMULyricsVideo *video; // Before the page is opened, nil if there is only a picture
- (void)loadCoverFromURL:(NSURL *)url; // Of a file or on the internet
@property (nonatomic, copy) void (^didShare)(void); // The page is closed by then
@end
