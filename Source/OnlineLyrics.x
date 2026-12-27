#import "YTMUOnlineLyrics.h"
#import "YTMUCaptionView.h"
#import "YTMUNowLyrics.h"
#import "YTMUOfflinePlayer.h"

static const NSTimeInterval kInterval = 0.25;
static const CGFloat kSpacing = 8;

@interface YTMWatchView : UIView
- (NSInteger)currentLayout;
- (BOOL)isTransitioning;
- (BOOL)isPlayingAd;
- (UIView *)nowPlayingView;
@end

static __weak YTMWatchView *watchView;
static YTMUCaptionView *captionView;
static NSTimer *timer;

static void hideCaption(void) {
    if (captionView.alpha == 0) return;
    [UIView animateWithDuration:0.15 animations:^{
        captionView.alpha = 0;
    }];
}

static void update(void) {
    // Not in the mini player, or while the queue is open
    NSInteger layout = watchView.currentLayout;
    BOOL isLarge = watchView.window && (layout == 2 || layout == 3) && !watchView.isTransitioning;
    if (!isLarge || watchView.isPlayingAd || [YTMUOfflinePlayer sharedInstance].isActive) return hideCaption();

    [YTMUNowLyrics updateForApp];
    UIView *container = [watchView valueForKey:@"_centerContentView"]; // With the cover and title, below the queue
    UIView *nowPlayingView = watchView.nowPlayingView;
    UIView *header = [nowPlayingView isKindOfClass:%c(YTMNowPlayingView)] ? [nowPlayingView valueForKey:@"_headerView"] : nil;
    if (!YTMUNowLyrics.isAvailable || !container || !header.superview) return hideCaption();

    if (!captionView) {
        captionView = [[YTMUCaptionView alloc] init];
        captionView.userInteractionEnabled = NO;
        captionView.alpha = 0;
        // On covers of any color
        captionView.layer.shadowColor = [UIColor blackColor].CGColor;
        captionView.layer.shadowOffset = CGSizeZero;
        captionView.layer.shadowRadius = 4;
        captionView.layer.shadowOpacity = 0.8;
    }
    if (container.subviews.lastObject != captionView) [container addSubview:captionView];

    CGRect frame = [header.superview convertRect:header.frame toView:container];
    CGFloat height = captionView.rowHeight;
    frame = CGRectMake(CGRectGetMinX(frame), CGRectGetMinY(frame) - kSpacing - height, CGRectGetWidth(frame), height);
    if (!CGRectEqualToRect(captionView.frame, frame)) captionView.frame = frame;
    [captionView refresh];
    if (captionView.alpha == 1) return;
    [UIView animateWithDuration:0.25 animations:^{
        captionView.alpha = 1;
    }];
}

static void updateTimer(void) {
    BOOL isNeeded = [YTMUNowLyrics isOn:YTMULyricsInPlayer] && [UIApplication sharedApplication].applicationState != UIApplicationStateBackground;
    if (isNeeded == (timer != nil)) return;
    [timer invalidate];
    timer = nil;
    if (!isNeeded) return hideCaption();

    [YTMUNowLyrics start];
    timer = [NSTimer timerWithTimeInterval:kInterval repeats:YES block:^(NSTimer *sender) {
        update();
    }];
    timer.tolerance = kInterval / 5;
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes]; // Also while something is scrolled
}

@implementation YTMUOnlineLyrics

+ (CGFloat)height {
    return captionView.alpha > 0 ? CGRectGetHeight(captionView.frame) + kSpacing : 0;
}

@end

%group OnlineLyrics
%hook YTMWatchView
- (void)setNowPlayingView:(UIView *)view {
    %orig;
    watchView = self;
}

- (void)updateColorsBeforeLayoutChangeTo:(NSInteger)layout {
    if (self == watchView) hideCaption();
    %orig;
}
%end
%end

%ctor {
    NSDictionary *settings = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"YTMUltimate"];
    if (![settings[@"YTMUltimateIsEnabled"] boolValue]) return;
    %init(OnlineLyrics);
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    for (NSNotificationName name in @[UIApplicationDidBecomeActiveNotification, UIApplicationDidEnterBackgroundNotification, YTMUNowLyricsDidChange]) {
        [center addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *notification) {
            updateTimer();
        }];
    }
}
