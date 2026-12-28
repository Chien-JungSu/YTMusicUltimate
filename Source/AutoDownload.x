#import "YTMUAutoDownloader.h"
#import "YTMUOfflinePlayer.h"

%hook YTPlayerViewController
- (void)playbackController:(id)arg1 didActivateVideo:(id)arg2 withPlaybackData:(id)arg3 {
    %orig;
    [[YTMUAutoDownloader sharedInstance] playerDidUpdate:self];
}

// Gapless song changes may not go through the method above
- (void)singleVideo:(id)video currentVideoTimeDidChange:(id)time {
    %orig;
    [[YTMUAutoDownloader sharedInstance] playerDidUpdate:self];
}

- (void)potentiallyMutatedSingleVideo:(id)video currentVideoTimeDidChange:(id)time {
    %orig;
    [[YTMUAutoDownloader sharedInstance] playerDidUpdate:self];
}
%end

%hook YTMWatchViewController
- (void)loadView {
    %orig;
    [YTMUAutoDownloader sharedInstance].watchController = self;
}
%end

// Mutes the players themselves, so that nothing can be heard before a song is paused
@interface MLHAMQueuePlayer : NSObject
- (BOOL)muted;
@end

@interface MLAVPlayer : NSObject
- (BOOL)muted;
@end

%hook MLHAMQueuePlayer
- (void)play {
    if (![YTMUOfflinePlayer appShouldPlay:self.muted]) return;
    [[YTMUAutoDownloader sharedInstance] playerWillPlay:self];
    %orig;
}

- (void)setMuted:(BOOL)muted {
    %orig([[YTMUAutoDownloader sharedInstance] mutedStateForState:muted]);
}
%end

%hook MLAVPlayer
- (void)play {
    if (![YTMUOfflinePlayer appShouldPlay:self.muted]) return;
    [[YTMUAutoDownloader sharedInstance] playerWillPlay:self];
    %orig;
}

- (void)setMuted:(BOOL)muted {
    %orig([[YTMUAutoDownloader sharedInstance] mutedStateForState:muted]);
}
%end
