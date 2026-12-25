#import <AVFoundation/AVFoundation.h>
#import "YTMUKeepAlive.h"

// The app deactivates the audio session once its song is paused, which would stop the silence too.
// So while it plays, the app's changes to the session are only remembered and applied afterwards.
static BOOL isActive;
static __thread BOOL isOwnCall;
static void (^pendingCategory)(AVAudioSession *session);
static NSNumber *pendingActive;
static AVAudioPlayer *silencePlayer;
static NSTimer *watchdog;

static BOOL shouldPostpone() {
    return isActive && !isOwnCall;
}

static void postponeCategory(void (^change)(AVAudioSession *session)) {
    @synchronized ([YTMUKeepAlive class]) {
        pendingCategory = [change copy];
    }
}

static void postponeActive(BOOL active) {
    @synchronized ([YTMUKeepAlive class]) {
        pendingActive = @(active);
    }
}

// One second of 16 bit mono samples at 8 kHz, all zero
static NSData *silentWAV() {
    const uint32_t sampleRate = 8000, dataSize = sampleRate * 2;
    struct __attribute__((packed)) {
        char riff[4]; uint32_t riffSize; char wave[4];
        char fmt[4]; uint32_t fmtSize; uint16_t format, channels; uint32_t rate, byteRate; uint16_t blockAlign, bits;
        char data[4]; uint32_t dataSize;
    } header = {
        {'R', 'I', 'F', 'F'}, 36 + dataSize, {'W', 'A', 'V', 'E'},
        {'f', 'm', 't', ' '}, 16, 1, 1, sampleRate, sampleRate * 2, 2, 16,
        {'d', 'a', 't', 'a'}, dataSize
    };

    NSMutableData *wav = [NSMutableData dataWithBytes:&header length:sizeof(header)];
    [wav increaseLengthBy:dataSize];
    return wav;
}

@implementation YTMUKeepAlive

+ (void)start {
    if (isActive) return;

    AVAudioSession *session = [AVAudioSession sharedInstance];
    AVAudioSessionCategory category = session.category;
    AVAudioSessionMode mode = session.mode;
    AVAudioSessionRouteSharingPolicy policy = session.routeSharingPolicy;
    AVAudioSessionCategoryOptions options = session.categoryOptions;

    postponeCategory(^(AVAudioSession *audioSession) {
        [audioSession setCategory:category mode:mode routeSharingPolicy:policy options:options error:nil];
    });
    isActive = YES;

    if (!silencePlayer) {
        silencePlayer = [[AVAudioPlayer alloc] initWithData:silentWAV() error:nil];
        silencePlayer.numberOfLoops = -1;
    }
    [self play];

    // Phone calls and media service resets stop it
    watchdog = [NSTimer scheduledTimerWithTimeInterval:5 repeats:YES block:^(NSTimer *timer) {
        if (!silencePlayer.isPlaying) [self play];
    }];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(didInterrupt:) name:AVAudioSessionInterruptionNotification object:nil];
}

+ (void)play {
    isOwnCall = YES;
    AVAudioSession *session = [AVAudioSession sharedInstance];
    [session setCategory:AVAudioSessionCategoryPlayback mode:AVAudioSessionModeDefault options:AVAudioSessionCategoryOptionMixWithOthers error:nil];
    [session setActive:YES error:nil];
    [silencePlayer play];
    isOwnCall = NO;
}

+ (void)didInterrupt:(NSNotification *)notification {
    if ([notification.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue] != AVAudioSessionInterruptionTypeEnded) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (isActive) [self play];
    });
}

+ (void)stop {
    if (!isActive) return;

    [[NSNotificationCenter defaultCenter] removeObserver:self name:AVAudioSessionInterruptionNotification object:nil];
    [watchdog invalidate];
    watchdog = nil;
    [silencePlayer stop];
    isActive = NO;

    void (^change)(AVAudioSession *);
    NSNumber *active;
    @synchronized ([YTMUKeepAlive class]) {
        change = pendingCategory;
        active = pendingActive;
        pendingCategory = nil;
        pendingActive = nil;
    }

    AVAudioSession *session = [AVAudioSession sharedInstance];
    if (active && !active.boolValue) [session setActive:NO error:nil];
    if (change) change(session);
}

@end

%hook AVAudioSession
- (BOOL)setActive:(BOOL)active error:(NSError **)error {
    if (!shouldPostpone()) return %orig;
    postponeActive(active);
    return YES;
}

- (BOOL)setActive:(BOOL)active withOptions:(AVAudioSessionSetActiveOptions)options error:(NSError **)error {
    if (!shouldPostpone()) return %orig;
    postponeActive(active);
    return YES;
}

- (BOOL)setCategory:(AVAudioSessionCategory)category error:(NSError **)error {
    if (!shouldPostpone()) return %orig;
    postponeCategory(^(AVAudioSession *session) {
        [session setCategory:category error:nil];
    });
    return YES;
}

- (BOOL)setCategory:(AVAudioSessionCategory)category withOptions:(AVAudioSessionCategoryOptions)options error:(NSError **)error {
    if (!shouldPostpone()) return %orig;
    postponeCategory(^(AVAudioSession *session) {
        [session setCategory:category withOptions:options error:nil];
    });
    return YES;
}

- (BOOL)setCategory:(AVAudioSessionCategory)category mode:(AVAudioSessionMode)mode options:(AVAudioSessionCategoryOptions)options error:(NSError **)error {
    if (!shouldPostpone()) return %orig;
    postponeCategory(^(AVAudioSession *session) {
        [session setCategory:category mode:mode options:options error:nil];
    });
    return YES;
}

- (BOOL)setCategory:(AVAudioSessionCategory)category mode:(AVAudioSessionMode)mode routeSharingPolicy:(AVAudioSessionRouteSharingPolicy)policy options:(AVAudioSessionCategoryOptions)options error:(NSError **)error {
    if (!shouldPostpone()) return %orig;
    postponeCategory(^(AVAudioSession *session) {
        [session setCategory:category mode:mode routeSharingPolicy:policy options:options error:nil];
    });
    return YES;
}
%end
