#import "YTMUConnectionNotice.h"
#import "YTMUOfflineMode.h"
#import "Headers/YTPivotBarItemView.h"
#import "Headers/YTPivotBarViewController.h"
#import "Headers/YTIPivotBarRenderer.h"

static NSString *const kDownloads = @"FEytmu_downloads";
static const CGFloat kDisabledAlpha = 0.3;

#pragma mark - Network

%hook YTReachabilityController
- (id)initWithReachability:(id)reachability {
    id controller = %orig;
    if (controller) [YTMUOfflineMode addReachabilityController:controller];
    return controller;
}
%end

%hook NSURLSession
+ (NSURLSession *)sessionWithConfiguration:(NSURLSessionConfiguration *)configuration {
    NSURLSession *session = %orig;
    [YTMUOfflineMode addSession:session];
    return session;
}

+ (NSURLSession *)sessionWithConfiguration:(NSURLSessionConfiguration *)configuration delegate:(id)delegate delegateQueue:(NSOperationQueue *)queue {
    NSURLSession *session = %orig;
    [YTMUOfflineMode addSession:session];
    return session;
}
%end

#pragma mark - Status

// The bar below the tabs. The app moves everything up for it, so it never gets to know about it.
%hook YTMContentViewController
- (void)slimNetworkStatusController:(id)controller statusBarVisible:(BOOL)isVisible animated:(BOOL)isAnimated {
    if (!YTMUConnectionNotice.isEnabled) %orig;
}
%end

#pragma mark - Tabs

@interface YTPivotBarItemView (YTMUOfflineMode)
- (NSString *)pivotIdentifier;
@end

@interface YTPivotBarViewController (YTMUOfflineMode)
- (NSString *)selectedPivotIdentifier;
@end

static NSHashTable<YTPivotBarItemView *> *itemViews;
static __weak YTPivotBarViewController *pivotBarViewController;
static BOOL opensDownloads = YES; // Until the first tab was chosen after the launch

static BOOL isDisabled(YTPivotBarItemView *itemView) {
    NSString *identifier = [itemView respondsToSelector:@selector(pivotIdentifier)] ? [itemView pivotIdentifier] : nil;
    return [YTMUOfflineMode isTabDisabled:identifier];
}

static void updateItemView(YTPivotBarItemView *itemView) {
    BOOL disabled = isDisabled(itemView);
    BOOL wasDisabled = fabs(itemView.alpha - kDisabledAlpha) < 0.01;
    if (disabled != wasDisabled) itemView.alpha = disabled ? kDisabledAlpha : 1;
}

// The other tabs have nothing to show, so the app doesn't start with them
static void openDownloadsIfNeeded(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        YTPivotBarViewController *controller = pivotBarViewController;
        if (!opensDownloads || !controller.viewIfLoaded.window) return;
        if (![YTMUOfflineMode isTabDisabled:nil]) return;
        if (![controller respondsToSelector:@selector(selectedPivotIdentifier)]) return;
        if ([[controller selectedPivotIdentifier] isEqualToString:kDownloads]) return;
        [controller selectItemWithPivotIdentifier:kDownloads];
    });
}

%hook YTPivotBarItemView
- (void)setRenderer:(id)renderer {
    %orig;
    [itemViews addObject:self];
    updateItemView(self);
}

- (void)doTap {
    if (isDisabled(self)) return;
    opensDownloads = NO;
    %orig;
}

- (void)doLongPress {
    if (!isDisabled(self)) %orig;
}
%end

%hook YTPivotBarViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    pivotBarViewController = self;
    openDownloadsIfNeeded();
}
%end

%hook YTPivotBarView
- (void)setRenderer:(id)renderer {
    %orig;
    openDownloadsIfNeeded();
}
%end

%hook YTFloatingPivotBarView
- (void)setRenderer:(id)renderer {
    %orig;
    openDownloadsIfNeeded();
}
%end

%ctor {
    %init;
    itemViews = [NSHashTable weakObjectsHashTable];
    [YTMUOfflineMode start];
    [YTMUConnectionNotice start];

    [[NSNotificationCenter defaultCenter] addObserverForName:YTMUOfflineModeDidChange object:nil queue:nil usingBlock:^(NSNotification *notification) {
        for (YTPivotBarItemView *itemView in itemViews) {
            updateItemView(itemView);
            // Up to the bar, whose glass has its own items
            for (UIView *view = itemView; view && ![view isKindOfClass:[UIWindow class]]; view = view.superview) {
                [view setNeedsLayout];
                if ([view isKindOfClass:%c(YTFloatingPivotBarView)] || [view isKindOfClass:%c(YTPivotBarView)]) break;
            }
        }
        openDownloadsIfNeeded();
    }];
    // Later the user stays on the page that is open, even if the connection is lost
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        opensDownloads = NO;
    });
}
