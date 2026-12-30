#import "YTMUKTVControls.h"
#import "YTMUGlass.h"
#import "Headers/Localization.h"
#import "YTMUPlayerIcons.h"
#import <objc/runtime.h>

static const CGFloat kBarWidth = 3;
static const CGFloat kHandleWidth = 14;
static const CGFloat kMaxTouchDistance = 30;

// Calls the action of a button while it is held
@interface YTMUKTVRepeater : NSObject
@property (nonatomic, weak) UIButton *button;
@property (nonatomic, strong) NSTimer *timer;
@end

@implementation YTMUKTVRepeater

- (void)start {
    [self stop];
    __weak YTMUKTVRepeater *weakSelf = self;
    __block int ticks = 0;
    self.timer = [NSTimer scheduledTimerWithTimeInterval:0.08 repeats:YES block:^(NSTimer *timer) {
        UIButton *button = weakSelf.button;
        if (!button.window) return [timer invalidate];
        if (++ticks > 5) [button sendActionsForControlEvents:UIControlEventTouchUpInside];
    }];
}

- (void)stop {
    [self.timer invalidate];
    self.timer = nil;
}

@end

@implementation YTMUKTVControls

+ (UIButton *)buttonWithTitle:(NSString *)title icon:(NSString *)icon size:(CGFloat)size height:(CGFloat)height target:(id)target action:(SEL)action {
    return [self buttonWithTitle:title icon:icon size:size height:height color:nil target:target action:action];
}

+ (UIButton *)mainButtonWithTitle:(NSString *)title icon:(NSString *)icon target:(id)target action:(SEL)action {
    return [self buttonWithTitle:title icon:icon size:17 height:52 color:YTMUPlayerIcons.activeColor target:target action:action];
}

// Without a color for ordinary ones
+ (UIButton *)buttonWithTitle:(NSString *)title icon:(NSString *)icon size:(CGFloat)size height:(CGFloat)height color:(UIColor *)color target:(id)target action:(SEL)action {
    UIButton *button = [YTMUGlass buttonWithTitle:title icon:icon size:size isProminent:color != nil];
    if (button) {
        if (@available(iOS 15.0, *)) {
            UIButtonConfiguration *configuration = button.configuration;
            if (color) configuration.baseBackgroundColor = color;
            configuration.titleLineBreakMode = NSLineBreakByTruncatingTail;
            button.configuration = configuration;
        }
    } else {
        button = [UIButton buttonWithType:UIButtonTypeSystem];
        button.titleLabel.font = [UIFont systemFontOfSize:size weight:UIFontWeightSemibold];
        button.titleLabel.adjustsFontSizeToFitWidth = YES;
        button.titleLabel.minimumScaleFactor = 0.7;
        button.tintColor = color ? [UIColor blackColor] : [UIColor whiteColor];
        button.backgroundColor = color ?: [UIColor colorWithWhite:1.0 alpha:0.14];
        button.layer.cornerRadius = height / 2;
        button.contentEdgeInsets = UIEdgeInsetsMake(0, title ? 14 : 0, 0, title ? 14 : 0);
        [self setTitle:title icon:icon ofButton:button];
    }
    [button.heightAnchor constraintEqualToConstant:height].active = YES;
    NSLayoutConstraint *width = [button.widthAnchor constraintGreaterThanOrEqualToConstant:height];
    width.active = YES;
    if (target) [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

+ (void)setTitle:(NSString *)title icon:(NSString *)icon ofButton:(UIButton *)button {
    if (YTMUGlass.isEnabled) return [YTMUGlass setTitle:title icon:icon ofButton:button];
    UIImageSymbolConfiguration *configuration = [UIImageSymbolConfiguration configurationWithPointSize:button.titleLabel.font.pointSize weight:UIImageSymbolWeightSemibold];
    [button setTitle:title && icon ? [@" " stringByAppendingString:title] : title forState:UIControlStateNormal];
    [button setImage:icon ? [UIImage systemImageNamed:icon withConfiguration:configuration] : nil forState:UIControlStateNormal];
}

+ (void)repeatButton:(UIButton *)button {
    YTMUKTVRepeater *repeater = [[YTMUKTVRepeater alloc] init];
    repeater.button = button;
    objc_setAssociatedObject(button, _cmd, repeater, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [button addTarget:repeater action:@selector(start) forControlEvents:UIControlEventTouchDown];
    [button addTarget:repeater action:@selector(stop) forControlEvents:UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
    // sendActionsForControlEvents: calls this one too, only the finger ends it
    UILongPressGestureRecognizer *recognizer = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(didHold:)];
    recognizer.minimumPressDuration = 0;
    recognizer.cancelsTouchesInView = NO;
    recognizer.delaysTouchesEnded = NO;
    [button addGestureRecognizer:recognizer];
}

+ (void)didHold:(UIGestureRecognizer *)recognizer {
    if (recognizer.state == UIGestureRecognizerStateBegan || recognizer.state == UIGestureRecognizerStateChanged) return;
    [(YTMUKTVRepeater *)objc_getAssociatedObject(recognizer.view, @selector(repeatButton:)) stop];
}

+ (UILabel *)labelWithText:(NSString *)text size:(CGFloat)size weight:(UIFontWeight)weight alpha:(CGFloat)alpha {
    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.font = [UIFont monospacedDigitSystemFontOfSize:size weight:weight];
    label.textColor = [UIColor colorWithWhite:1.0 alpha:alpha];
    label.adjustsFontSizeToFitWidth = YES; // Some texts are longer in other languages
    label.minimumScaleFactor = 0.7;
    return label;
}

+ (UIStackView *)stackOf:(NSArray<UIView *> *)views axis:(UILayoutConstraintAxis)axis spacing:(CGFloat)spacing {
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:views];
    stack.axis = axis;
    stack.spacing = spacing;
    stack.alignment = axis == UILayoutConstraintAxisHorizontal ? UIStackViewAlignmentCenter : UIStackViewAlignmentFill;
    return stack;
}

// Glass on glass isn't readable, and these have buttons
+ (UIView *)cardAround:(UIView *)content {
    UIView *card = [[UIView alloc] init];
    card.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
    card.layer.cornerRadius = 24;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    [self pin:content to:card insets:UIEdgeInsetsMake(16, 16, 16, 16)];
    return card;
}

+ (void)pin:(UIView *)view to:(UIView *)container insets:(UIEdgeInsets)insets {
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [container addSubview:view];
    [NSLayoutConstraint activateConstraints:@[
        [view.topAnchor constraintEqualToAnchor:container.topAnchor constant:insets.top],
        [view.bottomAnchor constraintEqualToAnchor:container.bottomAnchor constant:-insets.bottom],
        [view.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:insets.left],
        [view.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-insets.right]
    ]];
}

+ (NSString *)textOfKey:(NSInteger)key {
    return key == 0 ? LOC(@"KTV_ORIGINAL_KEY") : [NSString stringWithFormat:@"%@%ld", key > 0 ? @"+" : @"−", labs((long)key)];
}

+ (NSString *)textOfDelay:(NSTimeInterval)delay {
    if (fabs(delay) < 0.005) return LOC(@"KTV_ON_TIME");
    return [NSString stringWithFormat:LOC(delay > 0 ? @"KTV_LATER" : @"KTV_EARLIER"), fabs(delay)];
}

+ (NSString *)textOfTime:(NSTimeInterval)time hasTenths:(BOOL)hasTenths {
    long tenths = lround(MAX(0, time) * 10);
    if (!hasTenths) return [NSString stringWithFormat:@"%ld:%02ld", tenths / 600, tenths / 10 % 60];
    return [NSString stringWithFormat:@"%ld:%02ld.%ld", tenths / 600, tenths / 10 % 60, tenths % 10];
}

@end

#pragma mark - Choice

@interface YTMUKTVChoice ()
// Glass can't change between both looks, so there is one of each for every option
@property (nonatomic, copy) NSArray<UIButton *> *buttons;
@property (nonatomic, copy) NSArray<UIButton *> *chosenButtons;
@end

@implementation YTMUKTVChoice

- (instancetype)initWithTitles:(NSArray<NSString *> *)titles {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.spacing = 8;
    NSMutableArray *buttons = [NSMutableArray array], *chosenButtons = [NSMutableArray array];
    for (NSString *title in titles) {
        UIButton *button = [YTMUKTVControls buttonWithTitle:title icon:nil size:14 height:38 target:self action:@selector(choose:)];
        UIButton *chosenButton = [YTMUKTVControls buttonWithTitle:title icon:nil size:14 height:38 color:[UIColor whiteColor] target:nil action:nil];
        button.tag = buttons.count;
        chosenButton.accessibilityTraits |= UIAccessibilityTraitSelected;
        [buttons addObject:button];
        [chosenButtons addObject:chosenButton];
        [self addArrangedSubview:button];
        [self addArrangedSubview:chosenButton];
    }
    self.buttons = buttons;
    self.chosenButtons = chosenButtons;
    self.index = 0;
    return self;
}

- (void)setIndex:(NSInteger)index {
    _index = index;
    for (NSInteger i = 0; i < (NSInteger)self.buttons.count; i++) {
        self.buttons[i].hidden = i == index;
        self.chosenButtons[i].hidden = i != index;
    }
}

- (void)choose:(UIButton *)button {
    self.index = button.tag;
    [[[UISelectionFeedbackGenerator alloc] init] selectionChanged];
    if (self.didChoose) self.didChoose(button.tag);
}

@end

#pragma mark - Slider

@interface YTMUKTVSlider ()
@property (nonatomic, strong) UISlider *slider;
@property (nonatomic, strong) UILabel *label;
@property (nonatomic, strong) UIStackView *accessory;
@property (nonatomic, copy) NSString *(^text)(float value);
@end

@implementation YTMUKTVSlider

- (instancetype)initWithTitle:(NSString *)title from:(float)minimum to:(float)maximum text:(NSString *(^)(float))text {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.text = text;
    UILabel *titleLabel = [YTMUKTVControls labelWithText:title size:14 weight:UIFontWeightMedium alpha:0.7];
    [titleLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    self.label = [YTMUKTVControls labelWithText:nil size:14 weight:UIFontWeightSemibold alpha:1];
    self.accessory = [[UIStackView alloc] init];
    UIView *space = [[UIView alloc] init];
    [space setContentHuggingPriority:1 forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *row = [YTMUKTVControls stackOf:@[titleLabel, self.accessory, space, self.label] axis:UILayoutConstraintAxisHorizontal spacing:8];
    self.slider = [[UISlider alloc] init];
    self.slider.minimumValue = minimum;
    self.slider.maximumValue = maximum;
    self.slider.minimumTrackTintColor = [UIColor whiteColor];
    self.slider.accessibilityLabel = title;
    [self.slider addTarget:self action:@selector(slide) forControlEvents:UIControlEventValueChanged];
    [YTMUKTVControls pin:[YTMUKTVControls stackOf:@[row, self.slider] axis:UILayoutConstraintAxisVertical spacing:2] to:self insets:UIEdgeInsetsZero];
    return self;
}

- (float)value {
    return self.slider.value;
}

- (void)setValue:(float)value {
    self.slider.value = value;
    self.label.text = self.text(self.slider.value);
    self.slider.accessibilityValue = self.label.text;
}

- (void)slide {
    self.value = self.slider.value;
    if (self.didChange) self.didChange(self.slider.value);
}

@end

#pragma mark - Part

@interface YTMUKTVPartView () <UIGestureRecognizerDelegate>
@property (nonatomic, strong) YTMUKTVSong *song;
@property (nonatomic, copy) NSArray<NSNumber *> *peaks; // For the current width
@property (nonatomic, strong) UIView *cursor;
@property (nonatomic) NSInteger edge; // -1 is the start, 1 the end, 0 both
@property (nonatomic) NSTimeInterval oldStart, oldEnd;
@end

@implementation YTMUKTVPartView

- (instancetype)initWithSong:(YTMUKTVSong *)song {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.song = song;
    self.backgroundColor = [UIColor clearColor];
    self.contentMode = UIViewContentModeRedraw;
    self.cursor = [[UIView alloc] init];
    self.cursor.backgroundColor = [UIColor whiteColor];
    self.cursor.layer.cornerRadius = 1;
    self.cursor.hidden = YES;
    [self addSubview:self.cursor];
    UIPanGestureRecognizer *recognizer = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pan:)];
    recognizer.delegate = self;
    [self addGestureRecognizer:recognizer];
    return self;
}

- (void)refresh {
    self.peaks = nil;
    [self setNeedsDisplay];
}

// The handles are next to the part, not over it
- (CGFloat)xOfTime:(NSTimeInterval)time {
    CGFloat width = CGRectGetWidth(self.bounds) - 2 * kHandleWidth;
    return kHandleWidth + (self.song.duration > 0 ? width * time / self.song.duration : 0);
}

- (void)setTime:(NSTimeInterval)time {
    _time = time;
    self.cursor.hidden = isnan(time) || self.song.duration <= 0;
    if (!self.cursor.hidden) self.cursor.frame = CGRectMake([self xOfTime:MAX(0, time)] - 1, 6, 2, CGRectGetHeight(self.bounds) - 12);
}

- (void)findPeaks {
    NSUInteger bars = (CGRectGetWidth(self.bounds) - 2 * kHandleWidth) / (2 * kBarWidth), count = self.song.loudness.length / sizeof(float);
    const float *loudness = self.song.loudness.bytes;
    NSMutableArray<NSNumber *> *peaks = [NSMutableArray array];
    float highest = 0.001;
    for (NSUInteger bar = 0; bar < bars && count > 0; bar++) {
        float sum = 0;
        NSUInteger first = bar * count / bars, last = MAX(first + 1, (bar + 1) * count / bars);
        for (NSUInteger i = first; i < MIN(last, count); i++) sum += loudness[i];
        sum /= last - first;
        highest = MAX(highest, sum);
        [peaks addObject:@(sum)];
    }
    for (NSUInteger bar = 0; bar < peaks.count; bar++) peaks[bar] = @(peaks[bar].floatValue / highest);
    self.peaks = peaks;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self refresh];
}

- (void)drawRect:(CGRect)rect {
    if (!self.peaks) [self findPeaks];
    CGFloat height = CGRectGetHeight(self.bounds);
    CGFloat start = [self xOfTime:self.song.start], end = [self xOfTime:self.song.end];
    BOOL hasSong = self.song.duration > 0;
    UIColor *pink = YTMUPlayerIcons.activeColor;
    for (NSUInteger bar = 0; bar < self.peaks.count; bar++) {
        CGFloat x = kHandleWidth + 2 * bar * kBarWidth, barHeight = MAX(kBarWidth, self.peaks[bar].doubleValue * (height - 22));
        BOOL isInside = x + kBarWidth / 2 >= start && x + kBarWidth / 2 <= end;
        [isInside ? pink : [UIColor colorWithWhite:1.0 alpha:0.25] setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(x, (height - barHeight) / 2, kBarWidth, barHeight) cornerRadius:kBarWidth / 2] fill];
    }
    if (!hasSong) return;

    CGRect frame = CGRectMake(start - kHandleWidth, 0, end - start + 2 * kHandleWidth, height);
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:frame cornerRadius:10];
    [path appendPath:[UIBezierPath bezierPathWithRect:CGRectMake(start, 3, end - start, height - 6)]];
    path.usesEvenOddFillRule = YES;
    [pink setFill];
    [path fill];
    [[UIColor colorWithWhite:0.0 alpha:0.45] setFill];
    for (NSNumber *x in @[@(start - kHandleWidth / 2), @(end + kHandleWidth / 2)]) {
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(x.doubleValue - 1.25, height / 2 - 9, 2.5, 18) cornerRadius:1.25] fill];
    }
}

// The page scrolls the other way
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)recognizer {
    if (![recognizer isKindOfClass:[UIPanGestureRecognizer class]]) return YES;
    CGPoint velocity = [(UIPanGestureRecognizer *)recognizer velocityInView:self];
    return self.song.duration > 0 && fabs(velocity.x) > fabs(velocity.y);
}

- (void)pan:(UIPanGestureRecognizer *)recognizer {
    CGFloat translation = [recognizer translationInView:self].x;
    if (recognizer.state == UIGestureRecognizerStateBegan) {
        CGFloat x = [recognizer locationInView:self].x - translation;
        CGFloat start = [self xOfTime:self.song.start] - kHandleWidth / 2, end = [self xOfTime:self.song.end] + kHandleWidth / 2;
        BOOL isNearEdge = MIN(fabs(x - start), fabs(x - end)) < kMaxTouchDistance;
        self.edge = isNearEdge || x < start || x > end ? (fabs(x - start) < fabs(x - end) ? -1 : 1) : 0;
        self.oldStart = self.song.start;
        self.oldEnd = self.song.end;
    }
    NSTimeInterval change = translation / MAX(1, CGRectGetWidth(self.bounds) - 2 * kHandleWidth) * self.song.duration;
    if (self.edge < 0) {
        [self.song setStart:MIN(self.oldStart + change, self.oldEnd - 3) end:self.oldEnd];
    } else if (self.edge > 0) {
        [self.song setStart:self.oldStart end:self.oldEnd + change];
    } else {
        change = MAX(-self.oldStart, MIN(self.song.duration - self.oldEnd, change));
        [self.song setStart:self.oldStart + change end:self.oldEnd + change];
    }
    [self setNeedsDisplay];
    if (self.didChange) self.didChange();
}

@end

#pragma mark - Meter

@interface YTMUKTVMeter ()
@property (nonatomic, strong) NSMutableArray<NSNumber *> *levels;
@end

@implementation YTMUKTVMeter

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.levels = [NSMutableArray array];
    self.backgroundColor = [UIColor clearColor];
    self.contentMode = UIViewContentModeRedraw;
    return self;
}

- (void)addLevel:(float)level {
    [self.levels addObject:@(level)];
    if (self.levels.count > 100) [self.levels removeObjectAtIndex:0];
    [self setNeedsDisplay];
}

- (void)drawRect:(CGRect)rect {
    CGFloat height = CGRectGetHeight(self.bounds), x = CGRectGetWidth(self.bounds) - kBarWidth;
    for (NSInteger i = self.levels.count - 1; x >= 0; i--, x -= 2 * kBarWidth) {
        // In decibels, quiet voices should be visible
        float level = i >= 0 ? self.levels[i].floatValue : 0;
        CGFloat share = level > 0 ? MAX(0, MIN(1, 1 + 20 * log10(level) / 48)) : 0;
        CGFloat barHeight = MAX(kBarWidth, share * height);
        UIColor *color = i < 0 ? [UIColor colorWithWhite:1.0 alpha:0.2] : level > 0.97 ? [UIColor systemRedColor] : [UIColor colorWithRed:0.5 green:0.9 blue:0.65 alpha:1.0];
        [color setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(x, (height - barHeight) / 2, kBarWidth, barHeight) cornerRadius:kBarWidth / 2] fill];
    }
}

@end
