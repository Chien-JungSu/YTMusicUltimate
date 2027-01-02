#import "YTMUTV.h"
#import "YTMUTVPage.h"
#import "YTMUAutoDownloader.h"
#import "YTMUNowLyrics.h"
#import "YTMUOfflinePlayer.h"
#import "YTMUKTV.h"
#import "YTMUSoundLog.h"

static NSString *const kOffKey = @"YTMUltimateTVIsOff";
static const NSTimeInterval kInterval = 0.1;

// New in iOS 27, so the SDK doesn't have them
@protocol YTMUSceneAccessory
+ (id)externalNonInteractiveSceneAccessoryWithConfiguration:(UISceneConfiguration *)configuration;
@end

@protocol YTMUSceneAccessoryRegistration
- (void)setEnabled:(BOOL)isEnabled;
@end

@interface UIViewController (YTMUSceneAccessory)
- (id)registerSceneAccessory:(id)accessory;
- (void)unregisterSceneAccessory:(id)registration;
@end

enum {
    kMaxMissingCount = 10 // There may be no song for a moment before the next one
};

static __weak UIViewController *owner; // Of the registration
static id registration;
static BOOL isEnabled;
static UIWindow *window; // On the TV
static YTMUTVPage *page;
static NSTimer *timer;
static BOOL showsQueue;
static BOOL keepsScreenOn;

@interface YTMUTV ()
+ (void)showIn:(UIWindowScene *)scene;
+ (void)hide;
@end

@interface YTMUTVSceneDelegate : UIResponder <UIWindowSceneDelegate>
@end

@implementation YTMUTVSceneDelegate

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    if ([scene isKindOfClass:[UIWindowScene class]]) [YTMUTV showIn:(UIWindowScene *)scene];
}

- (void)sceneDidDisconnect:(UIScene *)scene {
    if (window.windowScene == scene || !window.windowScene) [YTMUTV hide];
}

@end

@implementation YTMUTV

+ (BOOL)isAvailable {
    Class accessory = NSClassFromString(@"UISceneAccessory");
    return [accessory respondsToSelector:@selector(externalNonInteractiveSceneAccessoryWithConfiguration:)] && [UIViewController instancesRespondToSelector:@selector(registerSceneAccessory:)];
}

+ (BOOL)isOn {
    return ![[NSUserDefaults standardUserDefaults] boolForKey:kOffKey];
}

+ (void)setIsOn:(BOOL)isOn {
    [[NSUserDefaults standardUserDefaults] setBool:!isOn forKey:kOffKey];
    [self update];
}

+ (BOOL)isShown {
    return window != nil;
}

+ (BOOL)showsQueue {
    return showsQueue;
}

+ (void)setShowsQueue:(BOOL)newValue {
    showsQueue = newValue;
    page.showsQueue = newValue;
}

+ (void)start {
    static BOOL isStarted;
    if (isStarted || !self.isAvailable) return;
    isStarted = YES;
    // Looks whether there is a song
    NSTimer *updateTimer = [NSTimer timerWithTimeInterval:1 repeats:YES block:^(NSTimer *sender) {
        if ([UIApplication sharedApplication].applicationState != UIApplicationStateBackground) [self update];
    }];
    updateTimer.tolerance = 0.3;
    [[NSRunLoop mainRunLoop] addTimer:updateTimer forMode:NSRunLoopCommonModes];
}

#pragma mark - Registration

+ (UIViewController *)rootController {
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]] || ![scene.session.role isEqualToString:UIWindowSceneSessionRoleApplication]) continue;
        // The first one is the app's, others are only there for a while
        for (UIWindow *candidate in ((UIWindowScene *)scene).windows) {
            if (!candidate.hidden && candidate.windowLevel == UIWindowLevelNormal && candidate.rootViewController) return candidate.rootViewController;
        }
    }
    return nil;
}

+ (BOOL)isSinging {
    for (UIViewController *controller = owner; controller; controller = controller.presentedViewController) {
        if ([controller isKindOfClass:[YTMUKTV class]]) return YES;
    }
    return NO;
}

+ (BOOL)hasSong {
    YTMUAutoDownloader *app = [YTMUAutoDownloader sharedInstance];
    return [YTMUOfflinePlayer sharedInstance].isActive || (app.openVideoID.length > 0 && !app.isSilent);
}

+ (void)registerOn:(UIViewController *)controller {
    if (registration && [owner respondsToSelector:@selector(unregisterSceneAccessory:)]) [owner unregisterSceneAccessory:registration];
    owner = nil;
    registration = nil;
    if (@available(iOS 16.0, *)) {
        UISceneConfiguration *configuration = [[UISceneConfiguration alloc] initWithName:nil sessionRole:UIWindowSceneSessionRoleExternalDisplayNonInteractive];
        configuration.sceneClass = [UIWindowScene class];
        configuration.delegateClass = [YTMUTVSceneDelegate class];
        id accessory = [(Class<YTMUSceneAccessory>)NSClassFromString(@"UISceneAccessory") externalNonInteractiveSceneAccessoryWithConfiguration:configuration];
        if (!accessory) return;
        registration = [controller registerSceneAccessory:accessory];
        owner = controller;
        isEnabled = NO; // Set below
    }
}

// Each time the TV changes between this and the screen of the phone, the connection may be interrupted
+ (BOOL)shouldShow {
    static NSInteger missingCount = kMaxMissingCount; // Called about once a second while the app is open
    missingCount = [self hasSong] ? 0 : MIN(missingCount + 1, kMaxMissingCount);
    return self.isOn && missingCount < kMaxMissingCount && ![self isSinging];
}

+ (void)update {
    BOOL shouldShow = [self shouldShow];
    UIWindow *ownerWindow = owner.viewIfLoaded.window;
    if (shouldShow && (!owner || ownerWindow.hidden || ownerWindow.rootViewController != owner)) {
        UIViewController *controller = [self rootController];
        if (controller && controller != owner) [self registerOn:controller];
    }
    if (registration && shouldShow != isEnabled && [registration respondsToSelector:@selector(setEnabled:)]) {
        isEnabled = shouldShow;
        [(id<YTMUSceneAccessoryRegistration>)registration setEnabled:shouldShow];
    }
    [self updateScreen];
}

// A locked phone doesn't mirror anything
+ (void)updateScreen {
    YTMUOfflinePlayer *player = [YTMUOfflinePlayer sharedInstance];
    BOOL isPlaying = player.isActive ? player.isPlaying : [YTMUAutoDownloader sharedInstance].isAppPlaying;
    BOOL shouldStayOn = window && isPlaying;
    UIApplication *application = [UIApplication sharedApplication];
    if (shouldStayOn && !application.idleTimerDisabled) {
        application.idleTimerDisabled = YES;
        keepsScreenOn = YES;
    } else if (!shouldStayOn && keepsScreenOn) {
        application.idleTimerDisabled = NO;
        keepsScreenOn = NO;
    }
}

#pragma mark - TV

+ (void)showIn:(UIWindowScene *)scene {
    [self hide];
    YTMUSoundNote("tv", CGRectGetHeight(scene.screen.nativeBounds));
    [YTMUNowLyrics start];
    [YTMUNowLyrics setIsNeededForTV:YES];
    page = [[YTMUTVPage alloc] init];
    page.showsQueue = showsQueue;
    window = [[UIWindow alloc] initWithWindowScene:scene];
    window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    window.rootViewController = page;
    window.hidden = NO; // Not the key window, that stays on the phone

    timer = [NSTimer timerWithTimeInterval:kInterval repeats:YES block:^(NSTimer *sender) {
        if ([UIApplication sharedApplication].applicationState != UIApplicationStateBackground) [page refresh];
    }];
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    [self updateScreen];
}

+ (void)hide {
    if (window) YTMUSoundNote("no tv", 0);
    [timer invalidate];
    timer = nil;
    window.hidden = YES;
    window = nil;
    page = nil;
    [YTMUNowLyrics setIsNeededForTV:NO];
    [self updateScreen];
}

@end
