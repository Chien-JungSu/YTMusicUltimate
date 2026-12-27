#import <UIKit/UIKit.h>
#import "YTMULyricsLineView.h"

// A page to share some lines of lyrics as a picture with the cover and title of the song, in a color of choice
@interface YTMULyricsCard : UIViewController
- (instancetype)initWithLines:(NSArray<YTMULyricsLineView *> *)lines title:(NSString *)title artist:(NSString *)artist;
- (void)loadCoverFromURL:(NSURL *)url; // Of a file or on the internet
@property (nonatomic, copy) void (^didShare)(void); // The page is closed by then
@end
