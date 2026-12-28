#import "YTMUKTV.h"
#import "YTMUKTVPages.h"
#import "YTMUAutoDownloader.h"
#import "YTMUMediaControl.h"
#import "YTMUOfflinePlayer.h"
#import "YTMUVocals.h"
#import <AVFoundation/AVFoundation.h>

@interface YTMUKTV ()
@property (nonatomic, strong) YTMUKTVEngine *engine;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic) BOOL didTakeSession;
@property (nonatomic) BOOL wasOfflinePlaying;
@property (nonatomic) BOOL wasAppPlaying;
@end

@implementation YTMUKTV

+ (BOOL)isAvailable {
    return YTMUVocals.isAvailable;
}

- (instancetype)initWithSong:(YTMUKTVSong *)song {
    YTMUKTVEngine *engine = [[YTMUKTVEngine alloc] initWithSong:song];
    self = [super initWithRootViewController:[[YTMUKTVPreparePage alloc] initWithSong:song engine:engine]];
    if (!self) return nil;
    self.engine = engine;
    self.modalPresentationStyle = UIModalPresentationFullScreen;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.navigationBarHidden = YES;
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor blackColor];
    self.interactivePopGestureRecognizer.enabled = NO; // The sliders are near the edge

    // First, so that pausing the app's player doesn't deactivate the session
    self.wasOfflinePlaying = [YTMUOfflinePlayer sharedInstance].isPlaying;
    self.wasAppPlaying = [YTMUAutoDownloader sharedInstance].isAppPlaying;
    self.didTakeSession = !YTMUMediaControl.isSessionTaken;
    [YTMUMediaControl takeSessionWithOptions:0];
    [self pauseOthers];

    // The lock screen and headphones still belong to them
    __weak YTMUKTV *weakSelf = self;
    self.timer = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *timer) {
        if (!weakSelf) return [timer invalidate];
        [weakSelf pauseOthers];
    }];
}

- (void)pauseOthers {
    YTMUOfflinePlayer *offlinePlayer = [YTMUOfflinePlayer sharedInstance];
    YTMUAutoDownloader *app = [YTMUAutoDownloader sharedInstance];
    if (offlinePlayer.isPlaying) [offlinePlayer pause];
    if (app.isAppPlaying) [app pauseApp];
}

- (void)close {
    [self.timer invalidate];
    self.timer = nil;
    [self.engine pause];
    [UIApplication sharedApplication].idleTimerDisabled = NO;
    AVAudioSession *session = [AVAudioSession sharedInstance];
    [session setPreferredInput:nil error:nil];
    [session setPreferredIOBufferDuration:0.02 error:nil];
    if (self.didTakeSession) [YTMUMediaControl returnSession];
    else [YTMUMediaControl takeSessionWithOptions:0]; // Of the offline player, not for recording anymore
    [self dismissViewControllerAnimated:YES completion:nil];
    if (self.wasOfflinePlaying) [[YTMUOfflinePlayer sharedInstance] play];
    else if (self.wasAppPlaying) [[YTMUAutoDownloader sharedInstance] resumeApp];
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    return UIStatusBarStyleLightContent;
}

@end
