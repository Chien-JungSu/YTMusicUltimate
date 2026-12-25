#import "YTMUPlayingIndicator.h"

static const CGFloat kBarWidth = 2.5;
static const CGFloat kBarSpacing = 3;
static const CGFloat kBarHeight = 14;
static const CGFloat kMargin = 5;

@interface YTMUPlayingIndicator ()
@property (nonatomic, copy) NSArray<CALayer *> *bars;
@property (nonatomic) BOOL isPlaying;
@end

@implementation YTMUPlayingIndicator

+ (void)showOnView:(UIView *)view isVisible:(BOOL)isVisible isPlaying:(BOOL)isPlaying {
    YTMUPlayingIndicator *indicator;
    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:self]) indicator = (YTMUPlayingIndicator *)subview;
    }

    if (!isVisible) {
        [indicator removeFromSuperview];
        return;
    }
    if (!indicator) {
        indicator = [[self alloc] initWithFrame:view.bounds];
        indicator.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [view addSubview:indicator];
    }
    indicator.isPlaying = isPlaying;
    [indicator updateAnimation];
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.userInteractionEnabled = NO;
    self.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.35]; // For covers that are bright
    self.layer.cornerRadius = 6; // Like the cover

    NSMutableArray<CALayer *> *bars = [NSMutableArray array];
    for (NSUInteger index = 0; index < 3; index++) {
        CALayer *bar = [CALayer layer];
        bar.backgroundColor = [UIColor whiteColor].CGColor;
        bar.cornerRadius = 1;
        bar.anchorPoint = CGPointMake(0.5, 1);
        [self.layer addSublayer:bar];
        [bars addObject:bar];
    }
    self.bars = bars;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(updateAnimation) name:UIApplicationWillEnterForegroundNotification object:nil];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGFloat right = CGRectGetMaxX(self.bounds) - kMargin - kBarWidth / 2;
    [self.bars enumerateObjectsUsingBlock:^(CALayer *bar, NSUInteger index, BOOL *stop) {
        bar.bounds = CGRectMake(0, 0, kBarWidth, kBarHeight);
        bar.position = CGPointMake(right - (2 - index) * (kBarWidth + kBarSpacing), CGRectGetMaxY(self.bounds) - kMargin);
    }];
    [CATransaction commit];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self updateAnimation]; // Views without a window lose their animations
}

- (void)updateAnimation {
    NSArray<NSArray<NSNumber *> *> *heights = @[
        @[@0.85, @0.3, @0.65, @0.2, @1.0, @0.45, @0.85],
        @[@0.4, @0.9, @0.25, @0.75, @0.5, @1.0, @0.4],
        @[@1.0, @0.5, @0.85, @0.35, @0.7, @0.2, @1.0]
    ];
    BOOL isMoving = self.isPlaying && self.window && !UIAccessibilityIsReduceMotionEnabled();

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [self.bars enumerateObjectsUsingBlock:^(CALayer *bar, NSUInteger index, BOOL *stop) {
        bar.transform = CATransform3DMakeScale(1, self.isPlaying ? heights[index][0].doubleValue : 0.3, 1);
        [bar removeAllAnimations];
        if (!isMoving) return;

        CAKeyframeAnimation *animation = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale.y"];
        animation.values = heights[index];
        animation.duration = 2.0 + index * 0.3; // So that it doesn't look like it repeats
        animation.repeatCount = HUGE_VALF;
        animation.calculationMode = kCAAnimationCubic;
        [bar addAnimation:animation forKey:@"height"];
    }];
    [CATransaction commit];
}

@end
