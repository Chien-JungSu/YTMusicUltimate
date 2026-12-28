#import "YTMUMiniProgressBar.h"
#import "YTMUGlass.h"

static const CGFloat kHeight = 2;
static const CGFloat kGlassBottomInset = 4; // Free of the bright edge
static const CGFloat kGlassSideInset = 28; // Within the rounded edge

@implementation YTMUMiniProgressBar {
    UIView *_playedView;
    CGFloat _progress;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.userInteractionEnabled = NO;
    self.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.25];
    self.clipsToBounds = YES;
    if (YTMUGlass.isEnabled) self.layer.cornerRadius = kHeight / 2;
    _playedView = [[UIView alloc] init];
    _playedView.backgroundColor = [UIColor whiteColor];
    [self addSubview:_playedView];
    return self;
}

- (void)setTime:(NSTimeInterval)time ofDuration:(NSTimeInterval)duration {
    CGFloat progress = duration > 0 && isfinite(time / duration) ? MAX(0, MIN(1, time / duration)) : 0;
    if (progress == _progress) return;
    _progress = progress;
    [self setNeedsLayout];
}

- (void)placeInBounds:(CGRect)bounds {
    BOOL isGlass = YTMUGlass.isEnabled;
    CGFloat side = isGlass ? kGlassSideInset : 0, bottom = isGlass ? kGlassBottomInset : 0;
    self.frame = CGRectMake(CGRectGetMinX(bounds) + side, CGRectGetMaxY(bounds) - bottom - kHeight, MAX(0, CGRectGetWidth(bounds) - 2 * side), kHeight);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = CGRectGetWidth(self.bounds), played = width * _progress;
    BOOL isRTL = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    _playedView.frame = CGRectMake(isRTL ? width - played : 0, 0, played, CGRectGetHeight(self.bounds));
}

@end
