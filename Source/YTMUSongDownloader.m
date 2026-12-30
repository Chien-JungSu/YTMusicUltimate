#import "YTMUSongDownloader.h"
#import "YTMUAutoDownloader.h"
#import "YTMUPlaylistDownloader.h"
#import "YTMUFolderPicker.h"
#import "Headers/YTAlertView.h"
#import "Headers/YTMToastController.h"
#import "Headers/Localization.h"

static const int64_t kTimeout = 20 * NSEC_PER_SEC;

@protocol YTMUPromise
- (id)withMainQueueOnSuccess:(id (^)(id result))success onFailure:(id (^)(NSError *error))failure;
@end

// Of the app. It uses the services that its player also uses.
@protocol YTMUPlayerResponseSource
- (id<YTMUPromise>)fetchPlayerResponseWithVideoID:(NSString *)videoID playerParams:(NSString *)params;
@end

static void showMessage(NSString *message) {
    [[[NSClassFromString(@"YTMToastController") alloc] init] showMessage:message];
}

@implementation YTMUSongDownloader

+ (void)downloadVideoID:(NSString *)videoID {
    YTMUAutoDownloader *downloader = [YTMUAutoDownloader sharedInstance];
    if ([downloader isVideoDownloaded:videoID]) {
        showMessage(LOC(@"SONG_ALREADY_SAVED"));
        return;
    }

    [downloader askForCellular:^{
        [YTMUFolderPicker chooseFolderWithTitle:LOC(@"SAVE_TO_FOLDER") suggestedName:nil excluding:nil completion:^(NSString *folder) {
            showMessage(LOC(@"PLAYLIST_PREPARING"));
            [self loadVideoID:videoID completion:^(YTIPlayerResponse *playerData) {
                if (playerData) {
                    [downloader saveVideoID:videoID playerData:playerData folder:folder];
                } else {
                    [self offerPlayerForVideoID:videoID folder:folder];
                }
            }];
        }];
    }];
}

// Calls back once, with nil if it can't be downloaded this way
+ (void)loadVideoID:(NSString *)videoID completion:(void (^)(YTIPlayerResponse *playerData))completion {
    __block BOOL isFinished = NO;
    void (^finish)(id) = ^(id response) {
        if (isFinished) return;
        isFinished = YES;
        YTIPlayerResponse *playerData = [response respondsToSelector:@selector(playerData)] ? [(YTPlayerResponse *)response playerData] : nil;
        BOOL isReady = playerData.videoDetails.title.length > 0 && playerData.streamingData.hlsManifestURL.length > 0;
        completion(isReady ? playerData : nil);
    };

    id source = [[NSClassFromString(@"YTShortsPlayerResponseSourceImpl") alloc] init];
    id promise = nil;
    if ([source respondsToSelector:@selector(fetchPlayerResponseWithVideoID:playerParams:)]) {
        promise = [(id<YTMUPlayerResponseSource>)source fetchPlayerResponseWithVideoID:videoID playerParams:nil];
    }
    if (![promise respondsToSelector:@selector(withMainQueueOnSuccess:onFailure:)]) return finish(nil);

    [(id<YTMUPromise>)promise withMainQueueOnSuccess:^id(id result) {
        finish(result);
        return nil;
    } onFailure:^id(NSError *error) {
        finish(nil);
        return nil;
    }];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kTimeout), dispatch_get_main_queue(), ^{
        finish(nil);
    });
}

// The way of playlists, which replaces the song that is open
+ (void)offerPlayerForVideoID:(NSString *)videoID folder:(NSString *)folder {
    if ([YTMUPlaylistDownloader sharedInstance].isRunning) {
        showMessage(LOC(@"SONG_DOWNLOAD_FAILED"));
        return;
    }
    YTAlertView *alertView = [NSClassFromString(@"YTAlertView") confirmationDialogWithAction:^{
        [[YTMUPlaylistDownloader sharedInstance] startWithVideoID:videoID folder:folder];
    } actionTitle:LOC(@"YES")];
    alertView.title = LOC(@"DOWNLOAD_AUDIO");
    alertView.subtitle = LOC(@"SONG_NEEDS_PLAYER");
    [alertView show];
}

@end
