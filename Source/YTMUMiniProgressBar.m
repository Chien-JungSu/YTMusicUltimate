#import "YTMUMiniProgressBar.h"
#import "YTMUGlass.h"

static const CGFloat kLineHeight = 2;
static const NSTimeInterval kMoveDuration = 0.25;

@implementation YTMUMiniProgressBar {
    UIView *_playedView;
    UIView *_remainingView;
    CGFloat _progress;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    BOOL isGlass = YTMUGlass.isEnabled;
    self.userInteractionEnabled = NO;
    self.clipsToBounds = YES;
    // Both, so that it is visible on glass over dark and over bright pages
    _playedView = [[UIView alloc] init];
    _playedView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:isGlass ? 0.14 : 1.0];
    _remainingView = [[UIView alloc] init];
    _remainingView.backgroundColor = isGlass ? [UIColor colorWithWhite:0 alpha:0.22] : [UIColor colorWithWhite:1.0 alpha:0.25];
    [self addSubview:_playedView];
    [self addSubview:_remainingView];
    return self;
}

- (void)setTime:(NSTimeInterval)time ofDuration:(NSTimeInterval)duration {
    CGFloat progress = duration > 0 && isfinite(time / duration) ? MAX(0, MIN(1, time / duration)) : 0;
    if (progress == _progress) return;
    _progress = progress;
    if (!self.window) return [self setNeedsLayout];
    UIViewAnimationOptions options = UIViewAnimationOptionCurveLinear | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction;
    [UIView animateWithDuration:kMoveDuration delay:0 options:options animations:^{
        [self placeParts];
    } completion:nil];
}

- (void)placeInBounds:(CGRect)bounds {
    CGRect frame = bounds;
    if (!YTMUGlass.isEnabled) {
        frame.origin.y = CGRectGetMaxY(bounds) - kLineHeight;
        frame.size.height = kLineHeight;
    } else {
        self.layer.cornerRadius = CGRectGetHeight(bounds) / 2; // Like the glass
    }
    if (!CGRectEqualToRect(self.frame, frame)) self.frame = frame;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self placeParts];
}

- (void)placeParts {
    CGFloat width = CGRectGetWidth(self.bounds), height = CGRectGetHeight(self.bounds), played = width * _progress;
    BOOL isRTL = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    _playedView.frame = CGRectMake(isRTL ? width - played : 0, 0, played, height);
    _remainingView.frame = CGRectMake(isRTL ? 0 : played, 0, width - played, height);
}

@end
