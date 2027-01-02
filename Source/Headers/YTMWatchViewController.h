#import "YTPlayerViewController.h"

@interface YTMWatchViewController : UIViewController
@property (nonatomic, weak, readwrite) YTPlayerViewController *playerViewController;

- (void)resetMiniplayerRestrictions;
- (NSUInteger)shuffleMode; // 1 if it is on
- (NSUInteger)loopMode; // Off, all, one
@end