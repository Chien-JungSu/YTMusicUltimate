#import <UIKit/UIKit.h>

// The shuffle and repeat buttons, pink with a dot below while they are on
@interface YTMUPlayerIcons : NSObject
@property (class, nonatomic, readonly) UIColor *activeColor;
+ (UIImage *)shuffleIconActive:(BOOL)isActive;
+ (UIImage *)repeatIconActive:(BOOL)isActive isOne:(BOOL)isOne;
@end
