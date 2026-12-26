#import "YTMUPlayingIndicator.h"

static const CGFloat kBarWidth = 2.5;
static const CGFloat kBarSpacing = 3;
static const CGFloat kBarHeight = 14;
static const CGFloat kDotHeight = kBarWidth;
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
        indicator.isPlaying = isPlaying;
        [view addSubview:indicator];
        [indicator updateAnimation];
    } else if (indicator.isPlaying != isPlaying) {
        indicator.isPlaying = isPlaying;
        [indicator animateChange];
    }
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
        bar.cornerRadius = kBarWidth / 2;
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
        bar.bounds = CGRectMake(0, 0, kBarWidth, CGRectGetHeight(bar.bounds));
        bar.position = CGPointMake(right - (2 - index) * (kBarWidth + kBarSpacing), CGRectGetMaxY(self.bounds) - kMargin);
    }];
    [CATransaction commit];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self updateAnimation]; // Views without a window lose their animations
}

- (NSArray<NSNumber *> *)heightsOfBar:(NSUInteger)index {
    NSArray<NSArray<NSNumber *> *> *heights = @[
        @[@12, @4, @9, @3, @14, @6, @12],
        @[@6, @13, @4, @11, @7, @14, @6],
        @[@14, @7, @12, @5, @10, @3, @14]
    ];
    return heights[index];
}

- (void)setHeight:(CGFloat)height ofBar:(CALayer *)bar {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    bar.bounds = CGRectMake(0, 0, kBarWidth, height);
    [CATransaction commit];
}

- (void)moveBar:(CALayer *)bar index:(NSUInteger)index afterDelay:(NSTimeInterval)delay {
    CAKeyframeAnimation *animation = [CAKeyframeAnimation animationWithKeyPath:@"bounds.size.height"];
    animation.values = [self heightsOfBar:index];
    animation.duration = 2.0 + index * 0.3; // So that it doesn't look like it repeats
    animation.repeatCount = HUGE_VALF;
    animation.calculationMode = kCAAnimationCubic;
    if (delay > 0) animation.beginTime = [bar convertTime:CACurrentMediaTime() fromLayer:nil] + delay;
    [bar addAnimation:animation forKey:@"moving"];
}

// Moving bars, or dots while paused
- (void)updateAnimation {
    [self.bars enumerateObjectsUsingBlock:^(CALayer *bar, NSUInteger index, BOOL *stop) {
        [bar removeAllAnimations];
        [self setHeight:self.isPlaying ? [self heightsOfBar:index][0].doubleValue : kDotHeight ofBar:bar];
        if (self.isPlaying && self.window && !UIAccessibilityIsReduceMotionEnabled()) [self moveBar:bar index:index afterDelay:0];
    }];
}

// When paused, all bars grow to the same height and then shrink to dots together
- (void)animateChange {
    if (!self.window || UIAccessibilityIsReduceMotionEnabled()) {
        [self updateAnimation];
        return;
    }

    [self.bars enumerateObjectsUsingBlock:^(CALayer *bar, NSUInteger index, BOOL *stop) {
        CGFloat height = CGRectGetHeight((bar.presentationLayer ?: bar).bounds);
        CGFloat newHeight = self.isPlaying ? [self heightsOfBar:index][0].doubleValue : kDotHeight;
        [bar removeAllAnimations];
        [self setHeight:newHeight ofBar:bar];

        CAKeyframeAnimation *change = [CAKeyframeAnimation animationWithKeyPath:@"bounds.size.height"];
        if (self.isPlaying) {
            change.values = @[@(height), @(newHeight)];
            change.duration = 0.25;
        } else {
            change.values = @[@(height), @(kBarHeight), @(kBarHeight), @(newHeight)];
            change.keyTimes = @[@0, @0.4, @0.5, @1];
            change.duration = 0.6;
        }
        CAMediaTimingFunction *timing = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        change.timingFunctions = self.isPlaying ? @[timing] : @[timing, timing, timing];
        [bar addAnimation:change forKey:@"change"];
        if (self.isPlaying) [self moveBar:bar index:index afterDelay:change.duration];
    }];
}

@end
