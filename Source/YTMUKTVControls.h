#import <UIKit/UIKit.h>
#import "YTMUKTVSong.h"

// The controls of the pages of KTV mode, with Liquid Glass if it is on
@interface YTMUKTVControls : NSObject
+ (UIButton *)buttonWithTitle:(NSString *)title icon:(NSString *)icon size:(CGFloat)size height:(CGFloat)height target:(id)target action:(SEL)action;
+ (UIButton *)mainButtonWithTitle:(NSString *)title icon:(NSString *)icon target:(id)target action:(SEL)action; // Pink
+ (void)setTitle:(NSString *)title icon:(NSString *)icon ofButton:(UIButton *)button;
+ (void)repeatButton:(UIButton *)button; // Its action again and again while it is held
+ (UILabel *)labelWithText:(NSString *)text size:(CGFloat)size weight:(UIFontWeight)weight alpha:(CGFloat)alpha;
+ (UIStackView *)stackOf:(NSArray<UIView *> *)views axis:(UILayoutConstraintAxis)axis spacing:(CGFloat)spacing;
+ (UIView *)cardAround:(UIView *)content;
+ (void)pin:(UIView *)view to:(UIView *)container insets:(UIEdgeInsets)insets; // Adds it
+ (NSString *)textOfTime:(NSTimeInterval)time hasTenths:(BOOL)hasTenths;
+ (NSString *)textOfDelay:(NSTimeInterval)delay; // "0.30 s later"
+ (NSString *)textOfKey:(NSInteger)key; // "+2"
@end

// One of a few options
@interface YTMUKTVChoice : UIStackView
- (instancetype)initWithTitles:(NSArray<NSString *> *)titles;
@property (nonatomic) NSInteger index;
@property (nonatomic, copy) void (^didChoose)(NSInteger index);
@end

@interface YTMUKTVSlider : UIView
- (instancetype)initWithTitle:(NSString *)title from:(float)minimum to:(float)maximum text:(NSString *(^)(float value))text;
@property (nonatomic) float value;
@property (nonatomic, copy) void (^didChange)(float value);
@property (nonatomic, strong, readonly) UIView *accessory; // Next to the title, empty
@end

// The whole song with the part that is sung, which can be moved and changed at its ends
@interface YTMUKTVPartView : UIView
- (instancetype)initWithSong:(YTMUKTVSong *)song;
@property (nonatomic, copy) void (^didChange)(void);
@property (nonatomic) NSTimeInterval time; // Of a line over it, NAN for none
- (void)refresh;
@end

// The last seconds of the microphone
@interface YTMUKTVMeter : UIView
- (void)addLevel:(float)level;
@end
