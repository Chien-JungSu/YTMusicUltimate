#import "YTMUAutoDownloader.h"
#import "Headers/YTICommand.h"
#import "Headers/YTMWatchViewController.h"

// After a launch, the app only continues podcasts where they were stopped, songs start from the beginning.
// This lets it do the same for songs, with its own file and timer.
static const NSTimeInterval kSaveInterval = 5; // 20 in the app
static const NSTimeInterval kMinimumTime = 3; // Of the position, and of what is left of the song
static const NSInteger kPlaying = 3;

@interface YTIWatchEndpoint : NSObject
@property (nonatomic, copy, readwrite) NSString *videoId;
@property (nonatomic, readwrite) float startTimeSeconds;
@property (nonatomic, readwrite) BOOL hasStartTimeSeconds;
@end

@interface YTMPlaybackPositionState : NSObject
@property (nonatomic, copy) NSString *videoID;
@property (nonatomic) double playbackPosition;
@end

@interface YTMPersistentPlayerState : NSObject
- (YTMPlaybackPositionState *)playbackPositionState;
@end

@interface YTMPlaybackPositionPersistenceController : NSObject
- (void)persistCurrentPlaybackPositionState;
@end

@interface YTMQueuePersistenceController : NSObject
- (YTMPersistentPlayerState *)mostRecentlyRestoredQueueState;
- (void)startPeriodicallySavingPlaybackPosition;
@end

static NSMutableArray<YTIWatchEndpoint *> *resumedEndpoints; // Which got the position, until they are played
static __weak YTMPlaybackPositionPersistenceController *positionController;

%group ResumeSong
%hook YTMPlaybackPositionPersistenceController
- (id)initWithPlaybackPositionStateProvider:(id)provider {
    id controller = %orig;
    [controller setValue:@(kSaveInterval) forKey:@"_periodicSyncInterval"];
    positionController = controller;
    return controller;
}
%end

%hook YTMQueuePersistenceController
// If so, the app sets the position as the start time of the endpoint
- (BOOL)shouldRestorePlaybackPositionForWatchEndpoint:(YTIWatchEndpoint *)endpoint {
    if (%orig) return YES;
    YTMPlaybackPositionState *state = [self mostRecentlyRestoredQueueState].playbackPositionState;
    if (state.playbackPosition < kMinimumTime || ![state.videoID isEqualToString:endpoint.videoId]) return NO;
    [resumedEndpoints addObject:endpoint];
    return YES;
}
%end

%hook YTMWatchViewController
// What gets saved, nil keeps the last one
- (id)playbackPositionState {
    YTMPlaybackPositionState *state = %orig;
    YTPlayerViewController *player = [self valueForKey:@"_playerViewController"];
    if (state.playbackPosition < 1 || ![state.videoID isEqualToString:player.contentVideoID]) return nil; // Not started, or an ad
    if ([[YTMUAutoDownloader sharedInstance] mutedStateForState:NO]) return nil;
    YTIVideoDetails *details = YTMUPlayerResponse(player).playerData.videoDetails;
    if ([details respondsToSelector:@selector(isLive)] && details.isLive) return nil;

    CGFloat duration = player.currentVideoTotalMediaTime;
    if (duration > 0 && duration - state.playbackPosition < kMinimumTime) state.playbackPosition = 0;
    return state;
}

- (void)playbackControllerPlayerStateDidChangeWithStoppageReason:(NSInteger)reason {
    %orig;
    YTPlayerViewController *player = [self valueForKey:@"_playerViewController"];
    if (player.playerState != kPlaying) return [positionController persistCurrentPlaybackPositionState];

    [(YTMQueuePersistenceController *)[self valueForKey:@"_queuePersistenceController"] startPeriodicallySavingPlaybackPosition];
    // Playing the song again later starts it from the beginning
    for (YTIWatchEndpoint *endpoint in resumedEndpoints) {
        if ([endpoint respondsToSelector:@selector(setHasStartTimeSeconds:)]) {
            endpoint.hasStartTimeSeconds = NO;
        } else {
            endpoint.startTimeSeconds = 0;
        }
    }
    [resumedEndpoints removeAllObjects];
}
%end
%end

%ctor {
    NSDictionary *settings = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"YTMUltimate"];
    if (![settings[@"YTMUltimateIsEnabled"] boolValue]) return;
    resumedEndpoints = [NSMutableArray array];
    %init(ResumeSong);
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:nil usingBlock:^(NSNotification *notification) {
        [positionController persistCurrentPlaybackPositionState];
    }];
}
