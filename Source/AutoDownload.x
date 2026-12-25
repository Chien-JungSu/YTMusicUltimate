#import "YTMUAutoDownloader.h"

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
