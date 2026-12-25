#import <UIKit/UIKit.h>

// Full screen player for saved songs
@interface YTMUOfflinePlayerPage : UIViewController
+ (void)presentFrom:(UIViewController *)viewController;
@end

// Small bar with the current song, opens the page when tapped
@interface YTMUOfflineMiniPlayer : UIView
@property (nonatomic, weak) UIViewController *viewController;
@end
