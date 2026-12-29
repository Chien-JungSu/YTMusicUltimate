#import "YTMUSeekTaps.h"
#import "YTMUOfflinePlayer.h"

static const NSTimeInterval kInterval = 10;
static const NSTimeInterval kDuration = 0.7; // How long a further tap is awaited

#pragma mark - Indicator

// At the left or right edge of the cover, round on the other side
@interface YTMUSeekIndicator : UIView
@property (nonatomic, readonly) CAShapeLayer *layer;
- (void)showInterval:(NSTimeInterval)interval isForward:(BOOL)isForward;
@end

@implementation YTMUSeekIndicator {
    UIImageView *_iconView;
    UILabel *_label;
    UIStackView *_stack;
    BOOL _isForward;
}
@dynamic layer;

+ (Class)layerClass {
    return [CAShapeLayer class];
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.userInteractionEnabled = NO;
    self.alpha = 0;
    self.layer.fillColor = [UIColor colorWithWhite:0 alpha:0.4].CGColor;

    _iconView = [[UIImageView alloc] init];
    _iconView.tintColor = [UIColor whiteColor];
    _iconView.contentMode = UIViewContentModeCenter;
    _iconView.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:22];
    _label = [[UILabel alloc] init];
    _label.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    _label.textColor = [UIColor whiteColor];
    _label.textAlignment = NSTextAlignmentCenter;
    _stack = [[UIStackView alloc] initWithArrangedSubviews:@[_iconView, _label]];
    _stack.axis = UILayoutConstraintAxisVertical;
    _stack.alignment = UIStackViewAlignmentCenter;
    _stack.spacing = 6;
    [self addSubview:_stack];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = CGRectGetWidth(self.bounds), height = CGRectGetHeight(self.bounds);
    CGSize size = [_stack systemLayoutSizeFittingSize:UILayoutFittingCompressedSize];
    _stack.bounds = CGRectMake(0, 0, size.width, size.height);
    _stack.center = CGPointMake(width / 2, height / 2);

    CGFloat edge = _isForward ? width : 0, inner = _isForward ? 0 : width;
    CGFloat curve = _isForward ? 36 : -36;
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:CGPointMake(edge, 0)];
    [path addLineToPoint:CGPointMake(inner + curve, 0)];
    [path addQuadCurveToPoint:CGPointMake(inner + curve, height) controlPoint:CGPointMake(inner - curve, height / 2)];
    [path addLineToPoint:CGPointMake(edge, height)];
    [path closePath];
    self.layer.path = path.CGPath;
}

- (void)showInterval:(NSTimeInterval)interval isForward:(BOOL)isForward {
    _isForward = isForward;
    _iconView.image = [UIImage systemImageNamed:isForward ? @"forward.fill" : @"backward.fill"];
    NSDateComponentsFormatter *formatter = [[NSDateComponentsFormatter alloc] init];
    formatter.allowedUnits = NSCalendarUnitSecond;
    formatter.unitsStyle = NSDateComponentsFormatterUnitsStyleFull;
    _label.text = [formatter stringFromTimeInterval:interval];
    [self setNeedsLayout];
    [self layoutIfNeeded];

    [UIView animateWithDuration:0.12 delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        self.alpha = 1;
    } completion:nil];
    // The arrows move a bit with each tap
    _iconView.transform = CGAffineTransformMakeTranslation(isForward ? -10 : 10, 0);
    [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.6 initialSpringVelocity:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        self->_iconView.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)hide {
    [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        self.alpha = 0;
    } completion:nil];
}

@end

#pragma mark - Taps

@interface YTMUSeekTaps () <UIGestureRecognizerDelegate>
@end

@implementation YTMUSeekTaps {
    __weak UIView *_view;
    void (^_didTap)(void);
    UITapGestureRecognizer *_tap;
    UITapGestureRecognizer *_doubleTap;
    UITapGestureRecognizer *_furtherTap; // Instead of the others for a moment after a double tap
    YTMUSeekIndicator *_indicator;

    YTMUOfflineSong *_song;
    NSTimeInterval _time; // The player only has it a bit later
    NSTimeInterval _interval; // All taps together
    BOOL _isForward;
}

- (instancetype)initWithView:(UIView *)view didTap:(void (^)(void))didTap {
    self = [super init];
    if (!self) return nil;
    _view = view;
    _didTap = [didTap copy];
    _tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped)];
    _doubleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(seek:)];
    _doubleTap.numberOfTapsRequired = 2;
    _doubleTap.delegate = self;
    _furtherTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(seek:)];
    _furtherTap.delegate = self;
    _furtherTap.enabled = NO;
    [_tap requireGestureRecognizerToFail:_doubleTap];
    for (UIGestureRecognizer *recognizer in @[_tap, _doubleTap, _furtherTap]) [view addGestureRecognizer:recognizer];
    return self;
}

// Without the middle, where a single tap doesn't have to wait for a second one
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldReceiveTouch:(UITouch *)touch {
    CGFloat x = [touch locationInView:_view].x, width = CGRectGetWidth(_view.bounds);
    return x < width / 3 || x > width * 2 / 3;
}

- (void)tapped {
    _didTap();
}

- (void)seek:(UITapGestureRecognizer *)recognizer {
    YTMUOfflinePlayer *player = [YTMUOfflinePlayer sharedInstance];
    NSTimeInterval duration = player.duration;
    if (duration <= 0) return;

    BOOL isForward = [recognizer locationInView:_view].x > CGRectGetWidth(_view.bounds) / 2;
    BOOL isFurther = recognizer == _furtherTap && _song == player.currentSong;
    if (!isFurther) _time = player.currentTime;
    if (!isFurther || isForward != _isForward) _interval = 0;
    _song = player.currentSong;
    _isForward = isForward;

    NSTimeInterval end = MAX(0, duration - 0.3); // Plays to the end by itself, which starts the next song
    BOOL isAtEnd = isForward ? _time >= end : _time <= 0;
    if (!isAtEnd || _interval == 0) _interval += kInterval;
    _time = MIN(MAX(_time + (isForward ? kInterval : -kInterval), 0), end);
    [player seekToTime:_time];
    [self showIndicator];

    _tap.enabled = _doubleTap.enabled = NO;
    _furtherTap.enabled = YES;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(finish) object:nil];
    [self performSelector:@selector(finish) withObject:nil afterDelay:kDuration inModes:@[NSRunLoopCommonModes]];
}

- (void)showIndicator {
    if (!_indicator) _indicator = [[YTMUSeekIndicator alloc] init];
    [_view addSubview:_indicator];
    CGRect bounds = _view.bounds;
    CGFloat width = CGRectGetWidth(bounds) * 0.4;
    [UIView performWithoutAnimation:^{
        self->_indicator.frame = CGRectMake(self->_isForward ? CGRectGetWidth(bounds) - width : 0, 0, width, CGRectGetHeight(bounds));
    }];
    [_indicator showInterval:_interval isForward:_isForward];
}

- (void)finish {
    _furtherTap.enabled = NO;
    _tap.enabled = _doubleTap.enabled = YES;
    _song = nil;
    [_indicator hide];
}

@end
