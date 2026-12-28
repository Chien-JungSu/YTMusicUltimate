#import "YTMUGlass.h"
#import "YTMUMiniProgressBar.h"
#import "YTMUOfflineBar.h"
#import "YTMUOfflineMode.h"
#import "YTMUTabBar.h"
#import <objc/runtime.h>

static const NSInteger kMinimizedLayout = 1;
// It gets the size of the offline one
static const CGFloat kAppHeight = 64;
static const CGFloat kRadius = kGlassMiniPlayerHeight / 2;
static const CGFloat kAppCoverRadius = 4;
static const CGFloat kAppMargin = 8;
static const void *kGlassKey = &kGlassKey;
static const void *kProgressKey = &kProgressKey;

@interface YTMPlayerPageColorScheme : NSObject
- (UIColor *)miniPlayerColor;
@end

@interface YTMWatchView : UIView
- (NSInteger)currentLayout;
- (BOOL)isTransitioning;
- (YTMPlayerPageColorScheme *)colorScheme;
- (UIView *)containerView;
- (UIView *)containerShadowView;
- (UIView *)miniPlayerScrimView;
- (UIView *)miniPlayerView;
- (UIView *)playerView;
- (BOOL)isLandscape;
@end

@interface YTMPlaylistPanelVideoCell : UICollectionViewCell
- (NSInteger)watchPageLayout;
- (BOOL)shouldUseSlimLeadingPadding; // Only in the mini player
- (UIView *)thumbnailView;
@end

@interface YTMMiniPlayerView : UIView
- (UIView *)playbackButton;
- (UIView *)castButton;
- (UIView *)askMusicButtonView;
- (UIView *)retryButton;
- (UIView *)miniPlayerProgressBar;
- (double)totalTime;
- (double)playbackMediaTime;
@end

// Contains the mini player, as glass only reacts to touches of what is in it
@interface YTMUPlayerGlassView : UIVisualEffectView
@end

@implementation YTMUPlayerGlassView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *view = [super hitTest:point withEvent:event];
    // It also covers the large player, but is not visible there
    return !self.effect && (view == self || view == self.contentView) ? nil : view;
}
@end

static YTMUPlayerGlassView *glassOf(YTMWatchView *watchView) {
    return objc_getAssociatedObject(watchView, kGlassKey);
}

static YTMUMiniProgressBar *progressBarOf(UIView *miniPlayerView) {
    return objc_getAssociatedObject(miniPlayerView, kProgressKey);
}

static void showGlass(YTMWatchView *watchView, BOOL isVisible) {
    YTMUPlayerGlassView *glass = glassOf(watchView);
    if (!glass) return;
    BOOL wasVisible = glass.effect != nil;
    if (!isVisible && !wasVisible) return;

    UIView *container = watchView.containerView;
    UIColor *color = isVisible ? [UIColor clearColor] : watchView.colorScheme.miniPlayerColor;
    container.backgroundColor = color;
    watchView.miniPlayerView.backgroundColor = color;
    // Both are dark and below the glass
    watchView.containerShadowView.hidden = isVisible;
    watchView.miniPlayerScrimView.hidden = isVisible;
    if (isVisible) container.layer.cornerRadius = kRadius;
    if (isVisible == wasVisible) return;

    YTMUMiniProgressBar *progressBar = progressBarOf(watchView.miniPlayerView);
    if (isVisible) {
        [UIView animateWithDuration:0.2 animations:^{
            glass.effect = [YTMUGlass effect];
            progressBar.alpha = 1;
        }];
    } else {
        glass.effect = nil;
        progressBar.alpha = 0;
    }
}

// The bottom stays where it is
static CGRect frameLikeOffline(CGRect frame, NSInteger layout) {
    if (!YTMUGlass.isEnabled || layout != kMinimizedLayout) return frame;
    frame.origin.y += CGRectGetHeight(frame) - kGlassMiniPlayerHeight;
    frame.size.height = kGlassMiniPlayerHeight;
    return frame;
}

static CGRect coverFrame(void) {
    return CGRectMake(kGlassCoverInset, (kGlassMiniPlayerHeight - kGlassCoverSize) / 2, kGlassCoverSize, kGlassCoverSize);
}

static void updateGlass(YTMWatchView *watchView) {
    showGlass(watchView, watchView.currentLayout == kMinimizedLayout && !watchView.isTransitioning);
}

// The app has a floating mini player as well, but it isn't glass
%hook YTColdConfigMusicPlaybackClientConfigImpl
- (BOOL)iosEnableFloatingRoundedMiniplayer {
    return YTMUGlass.isEnabled ? YES : %orig;
}
%end

%hook YTMWatchView
- (void)setMiniPlayerView:(UIView *)miniPlayerView {
    %orig;
    if (!YTMUGlass.isEnabled) return;
    [glassOf(self) removeFromSuperview];
    objc_setAssociatedObject(self, kGlassKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    UIView *container = self.containerView;
    if (!miniPlayerView || miniPlayerView.superview != container) return;

    // As large as the container, so the app's positions remain correct
    YTMUPlayerGlassView *glass = [[YTMUPlayerGlassView alloc] initWithEffect:nil];
    glass.frame = container.bounds;
    glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [YTMUGlass setRadius:0 ofView:glass]; // A capsule
    [container insertSubview:glass belowSubview:miniPlayerView];
    [glass.contentView addSubview:miniPlayerView];
    objc_setAssociatedObject(self, kGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    updateGlass(self);
}

- (void)layoutSubviews {
    %orig;
    updateGlass(self);
}

// For the insets of the pages below it
+ (double)minimizedPlayerHeight {
    double height = %orig;
    return YTMUGlass.isEnabled ? height - kAppHeight + kGlassMiniPlayerHeight : height;
}

- (CGRect)minimizedContainerFrameForLayout:(NSInteger)layout {
    return frameLikeOffline(%orig, layout);
}

- (CGRect)minimizedContainerFrameInLandscapeForLayout:(NSInteger)layout {
    return frameLikeOffline(%orig, layout);
}

- (CGRect)minimizedCenterContentContainerFrameForLayout:(NSInteger)layout {
    return YTMUGlass.isEnabled && layout == kMinimizedLayout ? coverFrame() : %orig;
}

- (void)layoutMiniPlayerFramesForLayout:(NSInteger)layout {
    %orig;
    if (!YTMUGlass.isEnabled || layout != kMinimizedLayout) return;
    CGRect frame = self.miniPlayerView.frame;
    frame.origin.y = 0; // The app aligns the middle of its usual height with the one of the cover
    frame.size.height = kGlassMiniPlayerHeight;
    self.miniPlayerView.frame = frame;
}

// The app's own progress is barely visible at the edge of the glass, so ours is shown instead, with the glass
- (void)layoutMiniPlayerForLayout:(NSInteger)layout {
    %orig;
    YTMUMiniProgressBar *progressBar = progressBarOf(self.miniPlayerView);
    if (!progressBar) return;
    BOOL isVisible = YTMUGlass.isEnabled ? glassOf(self).effect != nil : layout == kMinimizedLayout;
    progressBar.alpha = isVisible ? 1 : 0;
    ((YTMMiniPlayerView *)self.miniPlayerView).miniPlayerProgressBar.alpha = 0;
}

// Also while it shrinks
- (void)layoutContainerForLayout:(NSInteger)layout {
    %orig;
    if (YTMUGlass.isEnabled && layout == kMinimizedLayout) self.containerView.layer.cornerRadius = kRadius;
}

- (void)updatePlayerViewRadiusForAVMode:(NSInteger)mode layout:(NSInteger)layout {
    %orig;
    if (!YTMUGlass.isEnabled || layout != kMinimizedLayout) return;
    self.playerView.clipsToBounds = YES; // Not for videos otherwise
    self.playerView.layer.cornerRadius = kGlassCoverRadius;
}

// Only used for the minimized player, which gets as wide as the tab bar
- (UIEdgeInsets)activePivotBarObstructionInsets {
    UIEdgeInsets insets = %orig;
    if (!YTMUGlass.isEnabled || !YTMUGlass.isTabBarEnabled || self.isLandscape) return insets;
    CGFloat inset = MAX(0, YTMUTabBar.margin - kAppMargin);
    insets.left = MAX(insets.left, inset);
    insets.right = MAX(insets.right, inset);
    return insets;
}

- (void)updateColorsBeforeLayoutChangeTo:(NSInteger)layout {
    if (layout != kMinimizedLayout) showGlass(self, NO);
    %orig;
}

- (void)updateColorsDuringLayoutChangeTo:(NSInteger)layout {
    if (layout != kMinimizedLayout) showGlass(self, NO);
    %orig;
}

- (void)updateColorsAfterLayoutChangeTo:(NSInteger)layout {
    %orig;
    updateGlass(self);
    [self setNeedsLayout]; // The transition may only end after this
}
%end

// The app always centers them in a height of 64
%hook YTMMiniPlayerView
- (void)layoutDefaultSubviews {
    %orig;
    if (YTMUGlass.isEnabled || YTMUOfflineMode.isAvailable) {
        YTMUMiniProgressBar *progressBar = progressBarOf(self);
        if (!progressBar) {
            progressBar = [[YTMUMiniProgressBar alloc] init];
            progressBar.alpha = self.miniPlayerProgressBar.alpha;
            objc_setAssociatedObject(self, kProgressKey, progressBar, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [self insertSubview:progressBar atIndex:0];
            [progressBar setTime:self.playbackMediaTime ofDuration:self.totalTime];
        }
        CGRect bounds = self.bounds;
        UIView *container = self.superview; // As wide as the glass
        if (YTMUGlass.isEnabled && container) {
            CGRect frame = [self convertRect:container.bounds fromView:container];
            bounds.origin.x = CGRectGetMinX(frame);
            bounds.size.width = CGRectGetWidth(frame);
        }
        [progressBar placeInBounds:bounds];
        progressBar.hidden = self.miniPlayerProgressBar.hidden; // While there is an error
        self.miniPlayerProgressBar.alpha = 0;
    }
    if (!YTMUGlass.isEnabled) return;
    CGFloat y = CGRectGetMidY(self.bounds);
    self.playbackButton.center = CGPointMake(self.playbackButton.center.x, y);
    self.castButton.center = CGPointMake(self.castButton.center.x, y);
    self.askMusicButtonView.center = CGPointMake(self.askMusicButtonView.center.x, y);
}

- (void)layoutErrorSubviews {
    %orig;
    if (YTMUGlass.isEnabled) self.retryButton.center = CGPointMake(self.retryButton.center.x, CGRectGetMidY(self.bounds));
}

- (void)setTotalTime:(double)time {
    %orig;
    [progressBarOf(self) setTime:self.playbackMediaTime ofDuration:time];
}

- (void)setPlaybackMediaTime:(double)time {
    %orig;
    [progressBarOf(self) setTime:time ofDuration:self.totalTime];
}
%end

// The songs of the mini player, visible while swiping to another one. The queue has the same cells.
%hook YTMPlaylistPanelVideoCell
// The title follows it
- (void)layoutThumbnailView {
    %orig;
    if (YTMUGlass.isEnabled && self.shouldUseSlimLeadingPadding && self.watchPageLayout == kMinimizedLayout) self.thumbnailView.frame = coverFrame();
}

- (void)layoutSubviews {
    %orig;
    if (!YTMUGlass.isEnabled) return;
    self.thumbnailView.layer.cornerRadius = self.watchPageLayout == kMinimizedLayout ? kGlassCoverRadius : kAppCoverRadius;
}
%end
