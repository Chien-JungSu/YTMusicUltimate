#import "YTMUGlass.h"
#import "YTMUTabBar.h"
#import <objc/runtime.h>

static const NSInteger kMinimizedLayout = 1;
static const CGFloat kRadius = 32; // Half of its height, like the offline one
static const CGFloat kCoverRadius = 14; // Of 48, the offline one has 12 of 40
static const CGFloat kAppCoverRadius = 4;
static const CGFloat kAppMargin = 8;
static const void *kGlassKey = &kGlassKey;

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
- (UIView *)thumbnailView;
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

    if (isVisible) {
        [UIView animateWithDuration:0.2 animations:^{
            glass.effect = [YTMUGlass effect];
        }];
    } else {
        glass.effect = nil;
    }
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
    [YTMUGlass setRadius:kRadius ofView:glass];
    [container insertSubview:glass belowSubview:miniPlayerView];
    [glass.contentView addSubview:miniPlayerView];
    objc_setAssociatedObject(self, kGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    updateGlass(self);
}

- (void)layoutSubviews {
    %orig;
    updateGlass(self);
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
    self.playerView.layer.cornerRadius = kCoverRadius;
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

// The songs of the mini player, visible while swiping to another one. The queue has the same cells.
%hook YTMPlaylistPanelVideoCell
- (void)layoutSubviews {
    %orig;
    if (!YTMUGlass.isEnabled) return;
    self.thumbnailView.layer.cornerRadius = self.watchPageLayout == kMinimizedLayout ? kCoverRadius : kAppCoverRadius;
}
%end
