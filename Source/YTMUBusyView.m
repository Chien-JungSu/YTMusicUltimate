#import "YTMUBusyView.h"
#import "YTMUKTVControls.h"
#import "YTMUPlayerIcons.h"
#import "Headers/Localization.h"

static const CGFloat kRingSize = 104;
static const CGFloat kRingWidth = 7;
static const CGFloat kCardWidth = 300;

@interface YTMUBusyView ()
@property (nonatomic, weak) UIViewController *page;
@property (nonatomic, copy) void (^cancel)(void);
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *percentLabel;
@property (nonatomic, strong) CAShapeLayer *ring;
@property (nonatomic) BOOL wasIdleTimerDisabled;
@property (nonatomic) CFTimeInterval showDate;
@end

@implementation YTMUBusyView

+ (instancetype)showOn:(UIViewController *)page hint:(NSString *)hint cancel:(void (^)(void))cancel {
    YTMUBusyView *view = [[self alloc] initWithHint:hint];
    view.page = page;
    view.cancel = cancel;
    view.frame = page.view.bounds;
    view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    view.alpha = 0;
    view.showDate = CACurrentMediaTime();
    [page.view endEditing:YES];
    [page.view addSubview:view];
    page.modalInPresentation = YES; // A sheet can't be swiped away
    view.wasIdleTimerDisabled = [UIApplication sharedApplication].idleTimerDisabled;
    [UIApplication sharedApplication].idleTimerDisabled = YES;
    [UIView animateWithDuration:0.2 animations:^{
        view.alpha = 1;
    }];
    UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification, view.titleLabel);
    return view;
}

- (CAShapeLayer *)newRingWithColor:(UIColor *)color {
    CGFloat radius = (kRingSize - kRingWidth) / 2;
    CAShapeLayer *ring = [CAShapeLayer layer];
    ring.path = [UIBezierPath bezierPathWithArcCenter:CGPointMake(kRingSize / 2, kRingSize / 2) radius:radius startAngle:-M_PI_2 endAngle:1.5 * M_PI clockwise:YES].CGPath;
    ring.fillColor = nil;
    ring.strokeColor = color.CGColor;
    ring.lineWidth = kRingWidth;
    ring.lineCap = kCALineCapRound;
    return ring;
}

- (instancetype)initWithHint:(NSString *)hint {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.backgroundColor = [UIColor colorWithWhite:0 alpha:0.7];
    self.accessibilityViewIsModal = YES;

    UIView *rings = [[UIView alloc] init];
    [rings.layer addSublayer:[self newRingWithColor:[UIColor colorWithWhite:1.0 alpha:0.15]]];
    self.ring = [self newRingWithColor:YTMUPlayerIcons.activeColor];
    self.ring.strokeEnd = 0;
    [rings.layer addSublayer:self.ring];
    self.percentLabel = [YTMUKTVControls labelWithText:nil size:24 weight:UIFontWeightBold alpha:1];
    self.percentLabel.textAlignment = NSTextAlignmentCenter;
    [YTMUKTVControls pin:self.percentLabel to:rings insets:UIEdgeInsetsMake(0, 14, 0, 14)];
    [rings.widthAnchor constraintEqualToConstant:kRingSize].active = YES;
    [rings.heightAnchor constraintEqualToConstant:kRingSize].active = YES;

    self.titleLabel = [YTMUKTVControls labelWithText:nil size:17 weight:UIFontWeightSemibold alpha:1];
    UILabel *hintLabel = [YTMUKTVControls labelWithText:hint size:13 weight:UIFontWeightRegular alpha:0.75];
    for (UILabel *label in @[self.titleLabel, hintLabel]) {
        label.numberOfLines = 0;
        label.textAlignment = NSTextAlignmentCenter;
    }
    UIButton *cancelButton = [YTMUKTVControls buttonWithTitle:LOC(@"CANCEL") icon:nil size:16 height:44 target:self action:@selector(didCancel)];

    UIStackView *stack = [YTMUKTVControls stackOf:@[rings, self.titleLabel, hintLabel, cancelButton] axis:UILayoutConstraintAxisVertical spacing:18];
    stack.alignment = UIStackViewAlignmentCenter;
    [stack setCustomSpacing:8 afterView:self.titleLabel];
    UIView *card = [[UIView alloc] init];
    card.backgroundColor = [UIColor colorWithWhite:0.15 alpha:1.0];
    card.layer.cornerRadius = 32;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    [YTMUKTVControls pin:stack to:card insets:UIEdgeInsetsMake(28, 22, 22, 22)];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:card];
    [NSLayoutConstraint activateConstraints:@[
        [card.widthAnchor constraintEqualToConstant:kCardWidth],
        [card.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [cancelButton.widthAnchor constraintGreaterThanOrEqualToConstant:140]
    ]];
    return self;
}

- (void)showTitle:(NSString *)title progress:(float)progress {
    progress = MAX(0, MIN(1, progress));
    self.titleLabel.text = title;
    self.percentLabel.text = [NSString stringWithFormat:@"%d%%", (int)(progress * 100)];
    self.ring.strokeEnd = progress;
}

- (void)didCancel {
    void (^cancel)(void) = self.cancel;
    [self close];
    if (cancel) cancel();
}

- (void)close {
    if (!self.userInteractionEnabled) return;
    self.userInteractionEnabled = NO;
    self.accessibilityViewIsModal = NO;
    self.cancel = nil;
    self.page.modalInPresentation = NO;
    [UIApplication sharedApplication].idleTimerDisabled = self.wasIdleTimerDisabled;
    if (CACurrentMediaTime() - self.showDate < 0.05) return [self removeFromSuperview]; // Nothing had to be done
    [UIView animateWithDuration:0.2 animations:^{
        self.alpha = 0;
    } completion:^(BOOL finished) {
        [self removeFromSuperview];
    }];
}

@end
