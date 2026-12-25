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

// Mutes the players themselves, so that nothing can be heard before a song is paused
@interface MLHAMQueuePlayer : NSObject
@end

@interface MLAVPlayer : NSObject
@end

%hook MLHAMQueuePlayer
- (void)play {
    [YTMUOfflinePlayer appWillPlay];
    [[YTMUAutoDownloader sharedInstance] playerWillPlay:self];
    %orig;
}

- (void)setMuted:(BOOL)muted {
    %orig([[YTMUAutoDownloader sharedInstance] mutedStateForState:muted]);
}
%end

%hook MLAVPlayer
- (void)play {
    [YTMUOfflinePlayer appWillPlay];
    [[YTMUAutoDownloader sharedInstance] playerWillPlay:self];
    %orig;
}

- (void)setMuted:(BOOL)muted {
    %orig([[YTMUAutoDownloader sharedInstance] mutedStateForState:muted]);
}
%end
