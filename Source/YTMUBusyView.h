#import <UIKit/UIKit.h>

// Covers a page while something takes long, so that nothing on it can be touched meanwhile. The screen stays on.
@interface YTMUBusyView : UIView
+ (instancetype)showOn:(UIViewController *)page hint:(NSString *)hint cancel:(void (^)(void))cancel;
- (void)showTitle:(NSString *)title progress:(float)progress;
- (void)close; // Before cancel is called too
@end
