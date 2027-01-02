#import <UIKit/UIKit.h>

// What YTMUTV shows
@interface YTMUTVPage : UIViewController
@property (nonatomic) BOOL showsQueue;
- (void)refresh; // Often, while it is visible
@end
