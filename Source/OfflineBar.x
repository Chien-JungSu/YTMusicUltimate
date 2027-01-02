#import "YTMUOfflineBar.h"
#import "YTMUGlass.h"
#import "YTMUNowLyrics.h"
#import "YTMUOfflineMode.h"
#import "YTMUOfflinePlayer.h"
#import "YTMUOfflinePlayerPage.h"
#import "YTMUTabBar.h"
#import "YTMUTV.h"

static const NSInteger kMinimizedLayout = 1;

@interface YTMContentView : UIView
- (UIView *)pivotBarView;
@end

@interface YTFloatingPivotBarView : UIView
- (UIView *)contentView;
@end

@interface YTMWatchView : UIView
- (NSInteger)currentLayout;
- (BOOL)isExpanded;
- (BOOL)isTransitioning;
@end

@protocol YTMUCollapsible
- (void)collapse;
@end

static __weak YTMContentView *contentView; // The app's pages, its player and the tab bar
static __weak YTMWatchView *watchView; // The app's player page, which is also its mini player
static YTMUOfflineMiniPlayer *bar;
static BOOL isAppPlayerHidden;
static BOOL isAppPlayerExpanding;
static BOOL isBarCovered;

static BOOL isExpandedLayout(NSInteger layout) {
    return (layout >= 2 && layout <= 5) || layout == 8; // Same as isExpanded
}

static UIViewController *controllerOfView(UIView *view) {
    for (UIResponder *responder = view; responder; responder = responder.nextResponder) {
        if ([responder isKindOfClass:[UIViewController class]]) return (UIViewController *)responder;
    }
    return nil;
}

@implementation YTMUOfflineBar

+ (void)setUp {
    if (!contentView || !watchView || !YTMUOfflineMode.isAvailable) return;
    if (!bar) bar = [[YTMUOfflineMiniPlayer alloc] initWithFrame:CGRectMake(0, 0, 320, kMiniPlayerHeight)];
    [contentView insertSubview:bar belowSubview:watchView]; // The large player covers it
    [[YTMUOfflinePlayer sharedInstance] restore];
    [YTMUNowLyrics start];
    [YTMUTV start];
    [self update];
}

+ (UIView *)view {
    return bar;
}

+ (BOOL)isCovered {
    return isBarCovered;
}

+ (void)setIsCovered:(BOOL)isCovered {
    isBarCovered = isCovered;
    bar.alpha = isCovered ? 0 : 1;
}

// As wide as the floating tab bar
+ (CGFloat)margin {
    if (!YTMUGlass.isEnabled) return 0;
    return YTMUGlass.isTabBarEnabled ? YTMUTabBar.margin : kGlassMargin;
}

+ (void)update {
    if (!bar || !contentView) return;
    [self updateAppPlayer];

    CGRect bounds = contentView.bounds;
    CGFloat bottom = [self topOfTabBar];
    CGFloat height = kMiniPlayerHeight;
    if (YTMUGlass.isEnabled) {
        // Above the home indicator if there is no tab bar
        bottom = MIN(bottom, CGRectGetMaxY(bounds) - contentView.safeAreaInsets.bottom) - kGlassSpacing;
        height = kGlassMiniPlayerHeight;
    }
    CGRect frame = CGRectMake(self.margin, bottom - height, CGRectGetWidth(bounds) - 2 * self.margin, height);
    if (!CGRectEqualToRect(bar.frame, frame)) bar.frame = frame;
}

+ (CGFloat)topOfTabBar {
    CGFloat bottom = CGRectGetMaxY(contentView.bounds);
    UIView *view = contentView.pivotBarView;
    if (!view || view.hidden || view.alpha < 0.01) return bottom;

    // The floating one is larger than what is visible of it
    if ([view isKindOfClass:%c(YTFloatingPivotBarView)] && [view respondsToSelector:@selector(contentView)]) {
        UIView *visibleView = [(YTFloatingPivotBarView *)view contentView];
        if (CGRectGetHeight(visibleView.bounds) > 0) view = visibleView;
    }
    CGRect frame = [view convertRect:view.bounds toView:contentView];
    BOOL isAtBottom = CGRectGetMinY(frame) > CGRectGetMidY(contentView.bounds) && CGRectGetMinY(frame) < bottom;
    return isAtBottom && CGRectGetHeight(frame) > 0 ? CGRectGetMinY(frame) : bottom;
}

// The large one is visible in any case, it opens before its song starts
+ (void)updateAppPlayer {
    BOOL isLarge = watchView.isExpanded || watchView.isTransitioning || isAppPlayerExpanding;
    BOOL hides = [YTMUOfflinePlayer sharedInstance].isActive && !isLarge;
    if (hides) {
        watchView.alpha = 0;
    } else if (isAppPlayerHidden) {
        watchView.alpha = 1;
    }
    isAppPlayerHidden = hides;
}

+ (void)takeOverFromApp {
    if (!YTMUOfflineMode.isAvailable) return;
    BOOL hasSong = [[YTMUOfflinePlayer sharedInstance] takeOverFromApp];

    if ([YTMUOfflinePlayer sharedInstance].isActive && watchView.isExpanded) {
        for (UIResponder *responder = watchView.nextResponder; responder; responder = responder.nextResponder) {
            if (![responder isKindOfClass:%c(YTMWatchViewController)] || ![responder respondsToSelector:@selector(collapse)]) continue;
            [(id<YTMUCollapsible>)responder collapse];
            break;
        }

        // The same song goes on on the same kind of page
        UIViewController *controller = controllerOfView(contentView);
        if (hasSong && controller && [UIApplication sharedApplication].applicationState == UIApplicationStateActive) {
            [YTMUOfflinePlayerPage presentFrom:controller];
        }
    }
    [self update];
}

+ (void)returnToApp {
    if (!YTMUOfflineMode.isAvailable) return;
    [[YTMUOfflinePlayer sharedInstance] returnToApp];
    [self update];
}

@end

#pragma mark - Hooks

%hook YTMContentView
- (id)initWithFrame:(CGRect)frame watchView:(id)newWatchView browseView:(id)browseView pivotBarView:(id)pivotBarView parentResponder:(id)responder {
    YTMContentView *view = %orig;
    if (view && [newWatchView isKindOfClass:%c(YTMWatchView)] && ((UIView *)newWatchView).superview == view) {
        contentView = view;
        watchView = newWatchView;
        [YTMUOfflineBar setUp];
    }
    return view;
}

- (void)layoutSubviews {
    %orig;
    if (self == contentView) [YTMUOfflineBar update];
}
%end

%hook YTFloatingPivotBarView
- (void)layoutSubviews {
    %orig;
    [YTMUOfflineBar update];
}
%end

%hook YTMWatchView
- (void)layoutSubviews {
    %orig;
    if (self == watchView && bar) [YTMUOfflineBar updateAppPlayer];
}

- (void)updateColorsBeforeLayoutChangeTo:(NSInteger)layout {
    if (self == watchView && bar) {
        isAppPlayerExpanding = isExpandedLayout(layout);
        [YTMUOfflineBar updateAppPlayer];
    }
    %orig;
}

- (void)updateColorsAfterLayoutChangeTo:(NSInteger)layout {
    %orig;
    if (self != watchView || !bar) return;
    isAppPlayerExpanding = NO;
    [YTMUOfflineBar updateAppPlayer];
}
%end

// The last rows of the pages have to be visible above it, like above the app's own mini player
%hook YTMPageInsetsProviderImpl
- (double)contentBottomInsetForCollectionViewController:(id)controller {
    double inset = %orig;
    BOOL hasOwnInset = !watchView || watchView.currentLayout == kMinimizedLayout;
    if (hasOwnInset || !bar || bar.hidden) return inset;
    return inset + (YTMUGlass.isEnabled ? kGlassMiniPlayerHeight + kGlassSpacing : kMiniPlayerHeight);
}
%end

%ctor {
    %init;
    [[NSNotificationCenter defaultCenter] addObserverForName:YTMUOfflinePlayerDidChange object:nil queue:nil usingBlock:^(NSNotification *notification) {
        [YTMUOfflineBar update];
    }];
}
