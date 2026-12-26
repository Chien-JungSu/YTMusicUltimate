#import "YTMUConnectionNotice.h"
#import "YTMUGlass.h"
#import "YTMUOfflineMode.h"
#import "Headers/Localization.h"
#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, YTMUConnectionState) {
    YTMUConnectionOnline,
    YTMUConnectionLost,
    YTMUConnectionTurnedOff // Offline mode
};

static const NSTimeInterval kDelay = 0.5; // It may only change for a moment
static const NSTimeInterval kDuration = 3;
static const CGFloat kTopMargin = 6;

static YTMUConnectionState shownState;
static UIView *notice;
static NSUInteger changeCount;

@implementation YTMUConnectionNotice

+ (BOOL)isEnabled {
    return [[[NSUserDefaults standardUserDefaults] dictionaryForKey:@"YTMUltimate"][@"YTMUltimateIsEnabled"] boolValue];
}

+ (YTMUConnectionState)state {
    if (YTMUOfflineMode.isOn) return YTMUConnectionTurnedOff;
    return YTMUOfflineMode.isConnected ? YTMUConnectionOnline : YTMUConnectionLost;
}

+ (void)start {
    if (!self.isEnabled) return;
    shownState = [self state];
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(didChange) name:YTMUOfflineModeDidChange object:nil];
    [center addObserver:self selector:@selector(didChange) name:UIApplicationDidBecomeActiveNotification object:nil];
}

+ (void)didChange {
    NSUInteger count = ++changeCount;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (count == changeCount) [self showIfNeeded];
    });
}

+ (UIWindow *)window {
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]] || scene.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.isKeyWindow) return window;
        }
    }
    return nil;
}

// Otherwise once the app is active
+ (void)showIfNeeded {
    YTMUConnectionState state = [self state];
    UIWindow *window = [self window];
    if (state == shownState || !window) return;
    shownState = state;

    [self hide:notice];
    NSString *text = @[LOC(@"BACK_ONLINE"), LOC(@"NO_CONNECTION"), LOC(@"OFFLINE_MODE")][state];
    UIView *view = [self viewWithText:text icon:state == YTMUConnectionOnline ? @"wifi" : @"wifi.slash"];
    notice = view;
    [window addSubview:view];
    [NSLayoutConstraint activateConstraints:@[
        [view.topAnchor constraintEqualToAnchor:window.safeAreaLayoutGuide.topAnchor constant:kTopMargin],
        [view.centerXAnchor constraintEqualToAnchor:window.centerXAnchor],
        [view.widthAnchor constraintLessThanOrEqualToAnchor:window.widthAnchor constant:-40]
    ]];
    [window layoutIfNeeded];

    view.transform = [self hiddenTransformOfView:view];
    [UIView animateWithDuration:0.5 delay:0 usingSpringWithDamping:0.8 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
        view.transform = CGAffineTransformIdentity;
    } completion:nil];
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, text);

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kDuration * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self hide:view];
    });
}

// Above the screen
+ (CGAffineTransform)hiddenTransformOfView:(UIView *)view {
    return CGAffineTransformMakeTranslation(0, -view.center.y - CGRectGetHeight(view.bounds));
}

+ (UIView *)viewWithText:(NSString *)text icon:(NSString *)icon {
    UIImageSymbolConfiguration *configuration = [UIImageSymbolConfiguration configurationWithPointSize:14 weight:UIImageSymbolWeightSemibold];
    UIImageView *iconView = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:icon withConfiguration:configuration]];
    iconView.tintColor = [UIColor whiteColor];
    [iconView setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [iconView setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    label.textColor = [UIColor whiteColor];

    UIStackView *content = [[UIStackView alloc] initWithArrangedSubviews:@[iconView, label]];
    content.alignment = UIStackViewAlignmentCenter;
    content.spacing = 8;

    UIView *view = [YTMUGlass viewAround:content insets:UIEdgeInsetsMake(0, 18, 0, 18)];
    if (!view) {
        view = [[UIView alloc] init];
        view.translatesAutoresizingMaskIntoConstraints = NO;
        view.backgroundColor = [UIColor colorWithWhite:0.2 alpha:1.0];
        view.layer.cornerRadius = 20;
        content.translatesAutoresizingMaskIntoConstraints = NO;
        [view addSubview:content];
        [NSLayoutConstraint activateConstraints:@[
            [content.topAnchor constraintEqualToAnchor:view.topAnchor],
            [content.bottomAnchor constraintEqualToAnchor:view.bottomAnchor],
            [content.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:18],
            [content.trailingAnchor constraintEqualToAnchor:view.trailingAnchor constant:-18]
        ]];
    }
    [view.heightAnchor constraintEqualToConstant:40].active = YES;
    [view addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(didTap:)]];
    return view;
}

+ (void)didTap:(UITapGestureRecognizer *)recognizer {
    [self hide:recognizer.view];
}

+ (void)hide:(UIView *)view {
    if (!view.superview) return;
    if (view == notice) notice = nil;
    [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionCurveEaseIn | UIViewAnimationOptionBeginFromCurrentState animations:^{
        view.transform = [self hiddenTransformOfView:view];
    } completion:^(BOOL finished) {
        [view removeFromSuperview];
    }];
}

@end
