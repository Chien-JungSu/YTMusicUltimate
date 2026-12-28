#import <UIKit/UIKit.h>
#import "Headers/YTMWatchViewController.h"

// The app has no design for landscape, so the iPhone stays in portrait however it is held. Only a video that
// was put in full screen with its button or a gesture turns.

@interface YTMWatchViewController (PortraitLock)
- (UIWindow *)ytmu_window;
- (void)ytmu_setLandscapeAllowed:(BOOL)isAllowed;
@end

// Newer versions of the app turn the whole window for a video. In the others the full screen page only
// supports landscape, which is left as it is.
static BOOL isLandscapeAllowed;

// Never empty, that would be a crash
static UIInterfaceOrientationMask lockedMask(UIInterfaceOrientationMask mask) {
    return !isLandscapeAllowed && (mask & UIInterfaceOrientationMaskPortrait) ? UIInterfaceOrientationMaskPortrait : mask;
}

%group PortraitLock
%hook UIViewController
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return lockedMask(%orig);
}
%end

%hook YTMWatchViewController
// Asked when the iPhone is turned
- (BOOL)shouldPresentFullScreen {
    return NO;
}

%new
- (UIWindow *)ytmu_window {
    return self.viewIfLoaded.window ?: self.playerViewController.viewIfLoaded.window;
}

%new
- (void)ytmu_setLandscapeAllowed:(BOOL)isAllowed {
    if (isAllowed == isLandscapeAllowed) return;
    isLandscapeAllowed = isAllowed;
    if (@available(iOS 16.0, *)) {
        UIViewController *page = [self ytmu_window].rootViewController;
        while (page) {
            [page setNeedsUpdateOfSupportedInterfaceOrientations];
            page = page.presentedViewController;
        }
    }
}

// Either one of them for a video, or all once the iPhone is held like the window
- (BOOL)requestWindowOrientations:(UIInterfaceOrientationMask)mask errorHandler:(id)errorHandler {
    if (!(mask & UIInterfaceOrientationMaskPortrait)) [self ytmu_setLandscapeAllowed:YES];
    else if (!(mask & UIInterfaceOrientationMaskLandscape)) [self ytmu_setLandscapeAllowed:NO];
    return %orig;
}

- (void)exitFullScreenPlayer {
    %orig;
    [self ytmu_setLandscapeAllowed:NO];
}
%end
%end

// What UIKit asks, also for pages with their own answer
%group PortraitLockForAll
%hook UIViewController
- (UIInterfaceOrientationMask)__supportedInterfaceOrientations {
    return lockedMask(%orig);
}
%end
%end

%ctor {
    NSDictionary *settings = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"YTMUltimate"];
    if (![settings[@"YTMUltimateIsEnabled"] boolValue]) return;
    if (UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad) return;
    %init(PortraitLock);
    if ([UIViewController instancesRespondToSelector:@selector(__supportedInterfaceOrientations)]) {
        %init(PortraitLockForAll);
    }
}
