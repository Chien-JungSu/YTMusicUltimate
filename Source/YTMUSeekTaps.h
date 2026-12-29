#import <UIKit/UIKit.h>

// Two quick taps on the left or right third of the cover go back or forward by 10 seconds, like in the
// online player. Each further tap adds as much. Any other tap is passed on.
@interface YTMUSeekTaps : NSObject
- (instancetype)initWithView:(UIView *)view didTap:(void (^)(void))didTap;
@end
