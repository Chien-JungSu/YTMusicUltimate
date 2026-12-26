#import <UIKit/UIKit.h>

// Liquid Glass for the pages of this tweak and the app's tab bar, since iOS 26. The SDK is older, so
// its classes are looked up. Everything here returns nil or does nothing if isEnabled is NO.
@interface YTMUGlass : NSObject

@property (class, nonatomic, readonly) BOOL isAvailable; // Whether iOS has it
// The settings, both on by default. Read once, pages that are open can't change their design.
@property (class, nonatomic, readonly) BOOL isEnabled;
@property (class, nonatomic, readonly) BOOL isTabBarEnabled;

+ (UIVisualEffect *)effect;
// A radius of 0 is a capsule
+ (UIVisualEffectView *)viewWithRadius:(CGFloat)radius;
+ (void)setRadius:(CGFloat)radius ofView:(UIView *)view;
// Pins the content to the edges of a new capsule
+ (UIVisualEffectView *)viewAround:(UIView *)content insets:(UIEdgeInsets)insets;

// Prominent buttons are white. They need setTitle:icon:ofButton: to change what they show.
+ (UIButton *)buttonWithTitle:(NSString *)title icon:(NSString *)icon size:(CGFloat)size isProminent:(BOOL)isProminent;
+ (void)setTitle:(NSString *)title icon:(NSString *)icon ofButton:(UIButton *)button;

// Highlights a row of a table that has no background otherwise
+ (void)styleCell:(UITableViewCell *)cell isHighlighted:(BOOL)isHighlighted;

// For the background of a page, nil without a cover
+ (UIImage *)blurredCover:(UIImage *)cover;
@end
