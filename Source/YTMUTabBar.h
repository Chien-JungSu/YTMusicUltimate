#import <UIKit/UIKit.h>

// The system's tab bar, whose glass flows from tab to tab. It lies above the floating tab bar of the
// app and has the same items, the app still does everything else.
@interface YTMUTabBar : UITabBar
+ (void)updateInPivotBar:(UIView *)pivotBar;
// Where it is visible, it is larger than that
+ (BOOL)pivotBar:(UIView *)pivotBar containsPoint:(CGPoint)point;
// The space beside its glass, for what floats above it
+ (CGFloat)margin;
@end
