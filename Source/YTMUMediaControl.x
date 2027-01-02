#import "YTMUMediaControl.h"

static __thread BOOL isOwnCall;

static void performOwnCall(void (^call)(void)) {
    BOOL wasOwnCall = isOwnCall;
    isOwnCall = YES;
    call();
    isOwnCall = wasOwnCall;
}

#pragma mark - State

static BOOL isSessionTaken;
static void (^pendingCategory)(AVAudioSession *session);
static NSNumber *pendingActive;

@interface YTMUCommandTarget : NSObject
@property (nonatomic, strong) MPRemoteCommand *command;
@property (nonatomic, weak) id target;
@property (nonatomic) SEL action;
@end

@implementation YTMUCommandTarget
@end

static BOOL areCommandsTaken;
static NSMutableArray<YTMUCommandTarget *> *appTargets;
static NSMapTable<MPRemoteCommand *, NSNumber *> *appEnabledStates;
static NSMutableArray<NSArray *> *ownTargets;
static NSDictionary *appNowPlayingInfo;

static BOOL shouldPostponeSession() {
    return isSessionTaken && !isOwnCall;
}

static void postponeCategory(void (^change)(AVAudioSession *session)) {
    @synchronized ([YTMUMediaControl class]) {
        pendingCategory = [change copy];
    }
}

static void postponeActive(BOOL active) {
    @synchronized ([YTMUMediaControl class]) {
        pendingActive = @(active);
    }
}

static NSString *airPlayDevice(void) {
    for (AVAudioSessionPortDescription *port in [AVAudioSession sharedInstance].currentRoute.outputs) {
        if ([port.portType isEqualToString:AVAudioSessionPortAirPlay]) return port.UID;
    }
    return nil;
}

@implementation YTMUMediaControl

#pragma mark - Audio session

+ (void)takeSessionWithOptions:(AVAudioSessionCategoryOptions)options {
    [self takeSessionWithCategory:AVAudioSessionCategoryPlayback options:options];
}

+ (void)takeSessionForRecordingWithOptions:(AVAudioSessionCategoryOptions)options {
    [self takeSessionWithCategory:AVAudioSessionCategoryPlayAndRecord options:options];
}

+ (void)takeSessionWithCategory:(AVAudioSessionCategory)newCategory options:(AVAudioSessionCategoryOptions)options {
    AVAudioSession *session = [AVAudioSession sharedInstance];

    if (!isSessionTaken) {
        AVAudioSessionCategory category = session.category;
        AVAudioSessionMode mode = session.mode;
        AVAudioSessionRouteSharingPolicy policy = session.routeSharingPolicy;
        AVAudioSessionCategoryOptions oldOptions = session.categoryOptions;

        postponeCategory(^(AVAudioSession *audioSession) {
            [audioSession setCategory:category mode:mode routeSharingPolicy:policy options:oldOptions error:nil];
        });
        isSessionTaken = YES;
    }

    performOwnCall(^{
        // The app plays as a music app, see AirPlay.x. If only those use the TV, the sound would come out of the phone.
        static BOOL isOnlyForMusic;
        BOOL isMusic = options == 0 && [newCategory isEqualToString:AVAudioSessionCategoryPlayback];
        NSString *device = airPlayDevice();
        if (!device) isOnlyForMusic = NO;
        if (!isMusic || !isOnlyForMusic) {
            [session setCategory:newCategory mode:AVAudioSessionModeDefault options:options error:nil];
            [session setActive:YES error:nil];
            if (!isMusic || !device || [device isEqualToString:airPlayDevice()]) return;
            isOnlyForMusic = YES; // So that it doesn't change each time
        }
        [session setCategory:newCategory mode:AVAudioSessionModeDefault routeSharingPolicy:AVAudioSessionRouteSharingPolicyLongFormAudio options:0 error:nil];
        [session setActive:YES error:nil];
    });
}

+ (BOOL)isSessionTaken {
    return isSessionTaken;
}

+ (void)returnSession {
    if (!isSessionTaken) return;
    isSessionTaken = NO;

    void (^change)(AVAudioSession *);
    NSNumber *active;
    @synchronized (self) {
        change = pendingCategory;
        active = pendingActive;
        pendingCategory = nil;
        pendingActive = nil;
    }

    AVAudioSession *session = [AVAudioSession sharedInstance];
    if (active && !active.boolValue) [session setActive:NO error:nil];
    if (change) change(session);
    if (active.boolValue) [session setActive:YES error:nil];
}

#pragma mark - Remote commands

+ (NSArray<MPRemoteCommand *> *)allCommands {
    MPRemoteCommandCenter *center = [MPRemoteCommandCenter sharedCommandCenter];
    return @[
        center.playCommand, center.pauseCommand, center.togglePlayPauseCommand, center.stopCommand,
        center.nextTrackCommand, center.previousTrackCommand, center.changePlaybackPositionCommand,
        center.skipForwardCommand, center.skipBackwardCommand, center.seekForwardCommand, center.seekBackwardCommand,
        center.changePlaybackRateCommand, center.changeRepeatModeCommand, center.changeShuffleModeCommand,
        center.likeCommand, center.dislikeCommand, center.bookmarkCommand, center.ratingCommand
    ];
}

+ (void)takeRemoteCommands:(NSDictionary<NSString *, void (^)(MPRemoteCommandEvent *)> *)handlers {
    if (areCommandsTaken) return;

    @synchronized (self) {
        areCommandsTaken = YES;
        appNowPlayingInfo = [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo;
        appEnabledStates = [NSMapTable strongToStrongObjectsMapTable];
        ownTargets = [NSMutableArray array];

        performOwnCall(^{
            for (YTMUCommandTarget *appTarget in appTargets) {
                if (appTarget.target) [appTarget.command removeTarget:appTarget.target action:appTarget.action];
            }

            for (MPRemoteCommand *command in [self allCommands]) {
                [appEnabledStates setObject:@(command.isEnabled) forKey:command];
                command.enabled = NO;
            }

            for (NSString *name in handlers) {
                MPRemoteCommand *command = [[MPRemoteCommandCenter sharedCommandCenter] valueForKey:name];
                void (^handler)(MPRemoteCommandEvent *) = handlers[name];
                id target = [command addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *event) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        handler(event);
                    });
                    return MPRemoteCommandHandlerStatusSuccess;
                }];
                command.enabled = YES;
                [ownTargets addObject:@[command, target]];
            }
        });
    }
}

+ (void)setNowPlayingInfo:(NSDictionary<NSString *, id> *)info {
    if (!areCommandsTaken) return;
    performOwnCall(^{
        [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo = info;
    });
}

+ (void)returnRemoteCommands {
    if (!areCommandsTaken) return;

    @synchronized (self) {
        performOwnCall(^{
            for (NSArray *own in ownTargets) [own[0] removeTarget:own[1]];
            for (MPRemoteCommand *command in appEnabledStates) command.enabled = [[appEnabledStates objectForKey:command] boolValue];
            for (YTMUCommandTarget *appTarget in appTargets) {
                if (appTarget.target) [appTarget.command addTarget:appTarget.target action:appTarget.action];
            }
            [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo = appNowPlayingInfo;
        });

        areCommandsTaken = NO;
        ownTargets = nil;
        appEnabledStates = nil;
        appNowPlayingInfo = nil;
    }
}

@end

#pragma mark - Hooks

%hook AVAudioSession
- (BOOL)setActive:(BOOL)active error:(NSError **)error {
    if (!shouldPostponeSession()) return %orig;
    postponeActive(active);
    return YES;
}

- (BOOL)setActive:(BOOL)active withOptions:(AVAudioSessionSetActiveOptions)options error:(NSError **)error {
    if (!shouldPostponeSession()) return %orig;
    postponeActive(active);
    return YES;
}

- (BOOL)setCategory:(AVAudioSessionCategory)category error:(NSError **)error {
    if (!shouldPostponeSession()) return %orig;
    postponeCategory(^(AVAudioSession *session) {
        [session setCategory:category error:nil];
    });
    return YES;
}

- (BOOL)setCategory:(AVAudioSessionCategory)category withOptions:(AVAudioSessionCategoryOptions)options error:(NSError **)error {
    if (!shouldPostponeSession()) return %orig;
    postponeCategory(^(AVAudioSession *session) {
        [session setCategory:category withOptions:options error:nil];
    });
    return YES;
}

- (BOOL)setCategory:(AVAudioSessionCategory)category mode:(AVAudioSessionMode)mode options:(AVAudioSessionCategoryOptions)options error:(NSError **)error {
    if (!shouldPostponeSession()) return %orig;
    postponeCategory(^(AVAudioSession *session) {
        [session setCategory:category mode:mode options:options error:nil];
    });
    return YES;
}

- (BOOL)setCategory:(AVAudioSessionCategory)category mode:(AVAudioSessionMode)mode routeSharingPolicy:(AVAudioSessionRouteSharingPolicy)policy options:(AVAudioSessionCategoryOptions)options error:(NSError **)error {
    if (!shouldPostponeSession()) return %orig;
    postponeCategory(^(AVAudioSession *session) {
        [session setCategory:category mode:mode routeSharingPolicy:policy options:options error:nil];
    });
    return YES;
}
%end

%hook MPRemoteCommand
- (void)addTarget:(id)target action:(SEL)action {
    if (isOwnCall) return %orig;

    @synchronized ([YTMUMediaControl class]) {
        if (!appTargets) appTargets = [NSMutableArray array];
        [appTargets filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(YTMUCommandTarget *old, NSDictionary *bindings) {
            id oldTarget = old.target;
            return oldTarget && !(old.command == self && oldTarget == target && old.action == action);
        }]];

        YTMUCommandTarget *appTarget = [[YTMUCommandTarget alloc] init];
        appTarget.command = self;
        appTarget.target = target;
        appTarget.action = action;
        [appTargets addObject:appTarget];

        if (areCommandsTaken) return;
    }
    %orig;
}

- (void)removeTarget:(id)target action:(SEL)action {
    if (isOwnCall) return %orig;

    @synchronized ([YTMUMediaControl class]) {
        [appTargets filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(YTMUCommandTarget *old, NSDictionary *bindings) {
            return !(old.command == self && (!target || old.target == target) && (!action || old.action == action));
        }]];
        if (areCommandsTaken) return;
    }
    %orig;
}

- (void)removeTarget:(id)target {
    if (isOwnCall) return %orig;

    @synchronized ([YTMUMediaControl class]) {
        [appTargets filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(YTMUCommandTarget *old, NSDictionary *bindings) {
            return !(old.command == self && (!target || old.target == target));
        }]];
        if (areCommandsTaken) return;
    }
    %orig;
}

- (void)setEnabled:(BOOL)enabled {
    if (isOwnCall) return %orig;

    @synchronized ([YTMUMediaControl class]) {
        if (areCommandsTaken) {
            [appEnabledStates setObject:@(enabled) forKey:self];
            return;
        }
    }
    %orig;
}
%end

%hook MPNowPlayingInfoCenter
- (void)setNowPlayingInfo:(NSDictionary *)info {
    if (isOwnCall) return %orig;

    @synchronized ([YTMUMediaControl class]) {
        if (areCommandsTaken) {
            appNowPlayingInfo = [info copy];
            return;
        }
    }
    %orig;
}
%end

// The app also gets the buttons as events
%hook YTPlayerViewController
- (void)remoteControlReceivedWithEvent:(UIEvent *)event {
    if (!areCommandsTaken) %orig;
}
%end

%hook YTMWatchViewController
- (void)remoteControlReceivedWithEvent:(UIEvent *)event {
    if (!areCommandsTaken) %orig;
}
%end

// The pages of the app don't get touches where its player is, even while YTMUOfflineBar hides it
%hook YTMWatchView
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if (((UIView *)self).alpha < 0.01) return NO;
    return %orig;
}
%end
