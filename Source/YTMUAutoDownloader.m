#import "YTMUAutoDownloader.h"
#import <Network/Network.h>
#import "FFMpegDownloader.h"
#import "YTMUAudioRoute.h"
#import "YTMUOfflineLibrary.h"
#import "YTMUOfflineMode.h"
#import "YTMULyrics.h"
#import "YTMUSoundLog.h"
#import "Headers/YTAlertView.h"
#import "Headers/YTMToastController.h"
#import "Headers/YTIThumbnailDetails_Thumbnail.h"

static const NSInteger kMaxAttempts = 15;
static const int64_t kAirPlayDelay = 20 * NSEC_PER_SEC;
static const int64_t kOpenTimeout = 20 * NSEC_PER_SEC;
static const int64_t kDownloadTimeout = 15 * 60 * NSEC_PER_SEC;

static NSString *const kSavedNamesKey = @"YTMUltimateSavedVideos";

@interface YTIFormattedString : NSObject
- (NSString *)stringWithFormattingRemoved;
@end

@interface YTIPlaylistPanelVideoRenderer : NSObject
@property (nonatomic, strong, readwrite) YTIFormattedString *title;
@property (nonatomic, strong, readwrite) YTIFormattedString *shortBylineText;
@property (nonatomic, strong, readwrite) YTIFormattedString *lengthText;
@property (nonatomic, strong, readwrite) YTIThumbnailDetails *thumbnail;
- (NSString *)yt_videoID;
@end

@interface YTQueueController : NSObject
- (YTIPlaylistPanelVideoRenderer *)nowPlayingVideo;
@end

@interface YTIWatchEndpoint : NSObject
@property (nonatomic, readwrite) float startTimeSeconds;
@end

@interface YTIQueuedCommand : NSObject // YTICommand
@property (nonatomic, strong, readwrite) YTIWatchEndpoint *watchEndpoint;
@end

@interface YTMWatchViewController ()
- (YTQueueController *)queueController;
- (YTIQueuedCommand *)navigationEndpoint;
@end

@class YTMUAutoDownloadItem;

@protocol YTMUMediaPlayer
- (void)setMuted:(BOOL)muted;
@end

@interface YTMUDownloadRequest : NSObject
@property (nonatomic, copy) NSString *videoID;
@property (nonatomic, copy) NSString *previousVideoID;
@property (nonatomic, copy) NSString *folder;
@property (nonatomic) BOOL isMatched;
@property (nonatomic) BOOL isCollected;
@property (nonatomic, strong) YTMUAutoDownloadItem *item;
@property (nonatomic, copy) void (^completion)(BOOL success);
@end

@implementation YTMUDownloadRequest
@end

@interface YTMUAutoDownloadItem : NSObject
@property (nonatomic, strong) YTMUDownloadRequest *request;
@property (nonatomic) BOOL isChosen; // By the user, see saveVideoID
@property (nonatomic, copy) NSString *videoID;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *author;
@property (nonatomic) CGFloat duration;
@property (nonatomic, copy) NSString *mediaName;
@property (nonatomic, copy) NSString *folder;
@property (nonatomic, copy) NSString *manifestURL;
@property (nonatomic, copy) NSString *coverURL;
@end

@implementation YTMUAutoDownloadItem
@end

@interface YTMUAutoDownloader () <ExecuteDelegate>
@property (nonatomic, strong) nw_path_monitor_t pathMonitor;
@property (nonatomic) BOOL isOnline;
@property (nonatomic) BOOL isOnCellular;
@property (nonatomic) long executionId;
@property (nonatomic, copy) NSString *playingVideoID;
@property (nonatomic, weak) YTPlayerViewController *playerVC;
@property (atomic) BOOL isMuting;
@property (nonatomic, strong) NSHashTable *mutedPlayers;
@property (nonatomic, copy) NSString *lastVideoID;
@property (nonatomic, strong) YTMUDownloadRequest *request;
@property (nonatomic, strong) NSMutableArray<YTMUAutoDownloadItem *> *queue;
@property (nonatomic, strong) YTMUAutoDownloadItem *currentItem;
@end

@implementation YTMUAutoDownloader

+ (instancetype)sharedInstance {
    static YTMUAutoDownloader *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
        instance.queue = [NSMutableArray array];
        instance.mutedPlayers = [NSHashTable weakObjectsHashTable];
        [instance startMonitoringNetwork];
    });
    return instance;
}

- (BOOL)isEnabled {
    NSDictionary *settings = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"YTMUltimate"];
    return [settings[@"YTMUltimateIsEnabled"] boolValue] && [settings[@"autoDownload"] boolValue];
}

#pragma mark - Network

- (void)startMonitoringNetwork {
    self.pathMonitor = nw_path_monitor_create();
    nw_path_monitor_set_queue(self.pathMonitor, dispatch_get_main_queue());
    nw_path_monitor_set_update_handler(self.pathMonitor, ^(nw_path_t path) {
        nw_path_status_t status = nw_path_get_status(path);
        self.isOnline = status == nw_path_status_satisfied || status == nw_path_status_satisfiable;
        self.isOnCellular = nw_path_uses_interface_type(path, nw_interface_type_cellular);
        [self settingsDidChange];
    });
    nw_path_monitor_start(self.pathMonitor);
}

- (BOOL)isBlockedByCellular {
    NSDictionary *settings = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"YTMUltimate"];
    return self.isOnCellular && ![settings[@"cellularDownload"] boolValue];
}

- (void)askForCellular:(void (^)(void))completion {
    if (!self.isBlockedByCellular) return completion();

    YTAlertView *alertView = [NSClassFromString(@"YTAlertView") confirmationDialogWithAction:^{
        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
        NSMutableDictionary *settings = [NSMutableDictionary dictionaryWithDictionary:[defaults dictionaryForKey:@"YTMUltimate"]];
        settings[@"cellularDownload"] = @YES;
        [defaults setObject:settings forKey:@"YTMUltimate"];
        [self settingsDidChange];
        dispatch_async(dispatch_get_main_queue(), completion);
    } actionTitle:LOC(@"YES")];
    alertView.title = LOC(@"CELLULAR_DOWNLOAD");
    alertView.subtitle = LOC(@"CELLULAR_BLOCKED");
    [alertView show];
}

- (BOOL)canDownload {
    return self.isOnline && !YTMUOfflineMode.isOn && !self.isBlockedByCellular;
}

- (void)settingsDidChange {
    if (self.currentItem && self.executionId != 0 && ![self canDownload]) {
        [MobileFFmpeg cancel:self.executionId]; // Goes back to the queue, see finishItem
    }
    [self startNext];
}

- (BOOL)isWaitingForNetwork {
    return ![self canDownload];
}

#pragma mark - Silence

- (void)setIsSilent:(BOOL)isSilent {
    if (_isSilent == isSilent) return;
    _isSilent = isSilent;
    [self.playerVC pause];

    if (isSilent) {
        self.isMuting = YES;
        return;
    }

    // A song that was just opened may still start to play
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (self.isSilent || !self.isMuting) return;
        [self.playerVC pause];
        self.isMuting = NO;

        NSArray *players;
        @synchronized (self.mutedPlayers) {
            players = self.mutedPlayers.allObjects;
            [self.mutedPlayers removeAllObjects];
        }
        for (id<YTMUMediaPlayer> player in players) [player setMuted:NO];
    });
}

- (void)playerWillPlay:(id)mediaPlayer {
    if (!self.isMuting) return;
    @synchronized (self.mutedPlayers) {
        [self.mutedPlayers addObject:mediaPlayer];
    }
    [(id<YTMUMediaPlayer>)mediaPlayer setMuted:YES];
}

- (void)pauseApp {
    [self.playerVC pause];
}

- (void)resumeApp {
    if ([self.playerVC respondsToSelector:@selector(play)]) [self.playerVC play];
}

- (BOOL)isAppPlaying {
    if (![self.playerVC respondsToSelector:@selector(playerState)]) return NO;
    NSInteger state = self.playerVC.playerState;
    return state == 3 || state == 5; // Playing or waiting for data
}

- (NSTimeInterval)appTime {
    // Not the time of an ad
    if (![self.playerVC.currentVideoID isEqualToString:self.playerVC.contentVideoID]) return 0;
    NSTimeInterval time = self.playerVC.currentVideoMediaTime;
    return isfinite(time) && time > 0 ? time : 0;
}

- (YTMUOfflineSong *)savedSongOfApp {
    NSString *videoID = self.playerVC.contentVideoID;
    if (videoID.length == 0) return nil;
    YTIVideoDetails *details = YTMUPlayerResponse(self.playerVC).playerData.videoDetails;
    if ([details respondsToSelector:@selector(videoId)] && details.videoId.length > 0 && ![details.videoId isEqualToString:videoID]) details = nil;
    return [self savedSongForVideoID:videoID title:details.title artist:details.author];
}

- (YTMUOfflineSong *)savedSongForVideoID:(NSString *)videoID title:(NSString *)title artist:(NSString *)artist {
    NSString *name = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kSavedNamesKey][videoID];
    YTMUOfflineSong *song = name ? [YTMUOfflineLibrary songForName:name] : nil;
    if (song) return song;

    // Songs that were renamed or saved by older versions
    if (title.length == 0) return nil;
    name = [NSString stringWithFormat:@"%@ - %@", artist ?: @"", title];
    return [YTMUOfflineLibrary songForName:[name stringByReplacingOccurrencesOfString:@"/" withString:@""]];
}

- (void)seekAppToTime:(NSTimeInterval)time {
    if ([self.playerVC.currentVideoID isEqualToString:self.playerVC.contentVideoID]) [self.playerVC seekToTime:time];
}

// nil once something was played
- (YTIPlaylistPanelVideoRenderer *)queuedVideo {
    if (self.playerVC.contentVideoID.length > 0 || ![self.watchController respondsToSelector:@selector(queueController)]) return nil;
    YTQueueController *queue = self.watchController.queueController;
    YTIPlaylistPanelVideoRenderer *video = [queue respondsToSelector:@selector(nowPlayingVideo)] ? queue.nowPlayingVideo : nil;
    for (NSString *name in @[@"yt_videoID", @"title", @"shortBylineText", @"lengthText", @"thumbnail"]) {
        if (![video respondsToSelector:NSSelectorFromString(name)]) return nil;
    }
    return video;
}

- (NSString *)openVideoID {
    NSString *videoID = self.playerVC.contentVideoID;
    return videoID.length > 0 ? videoID : [self queuedVideo].yt_videoID;
}

- (NSString *)manifestURLOfOpenVideo {
    NSString *videoID = self.playerVC.contentVideoID;
    YTIPlayerResponse *playerData = videoID.length > 0 ? YTMUPlayerResponse(self.playerVC).playerData : nil;
    YTIVideoDetails *details = playerData.videoDetails;
    if ([details respondsToSelector:@selector(videoId)] && details.videoId.length > 0 && ![details.videoId isEqualToString:videoID]) return nil;
    return playerData.streamingData.hlsManifestURL;
}

- (NSTimeInterval)openTime {
    if (self.playerVC.contentVideoID.length > 0) return self.appTime;
    // Where the song will be continued
    if (![self.watchController respondsToSelector:@selector(navigationEndpoint)]) return 0;
    YTIQueuedCommand *command = self.watchController.navigationEndpoint;
    YTIWatchEndpoint *endpoint = [command respondsToSelector:@selector(watchEndpoint)] ? command.watchEndpoint : nil;
    return [endpoint respondsToSelector:@selector(startTimeSeconds)] ? endpoint.startTimeSeconds : 0;
}

- (void)getQueuedSong:(void (^)(NSString *, NSString *, NSString *, NSTimeInterval, NSTimeInterval))handler {
    YTIPlaylistPanelVideoRenderer *video = [self queuedVideo];
    NSString *title = video.title.stringWithFormattingRemoved;
    if (title.length == 0) return;
    NSTimeInterval duration = 0; // Such as 4:36
    for (NSString *part in [video.lengthText.stringWithFormattingRemoved componentsSeparatedByString:@":"]) {
        duration = duration * 60 + part.integerValue;
    }
    NSString *coverURL = [(YTIThumbnailDetails_Thumbnail *)video.thumbnail.thumbnailsArray.lastObject URL];
    handler(title, video.shortBylineText.stringWithFormattingRemoved, coverURL, self.openTime, duration);
}

- (void)getPlayingSong:(void (^)(NSString *, NSString *, NSString *, NSTimeInterval, NSTimeInterval))handler {
    if (self.isAppPlaying) [self getOpenSong:handler];
}

- (void)getOpenSong:(void (^)(NSString *, NSString *, NSString *, NSTimeInterval, NSTimeInterval))handler {
    NSString *videoID = self.playerVC.contentVideoID;
    if (videoID.length == 0 && !self.isMuting) return [self getQueuedSong:handler];
    if (self.isMuting || ![self.playerVC.currentVideoID isEqualToString:videoID]) return;

    YTIVideoDetails *details = YTMUPlayerResponse(self.playerVC).playerData.videoDetails;
    if ([details respondsToSelector:@selector(videoId)] && details.videoId.length > 0 && ![details.videoId isEqualToString:videoID]) return;
    if (details.title.length == 0) return;
    BOOL isLive = [details respondsToSelector:@selector(isLive)] && details.isLive;
    NSString *coverURL = [(YTIThumbnailDetails_Thumbnail *)details.thumbnail.thumbnailsArray.lastObject URL];
    handler(details.title, details.author, coverURL, self.appTime, isLive ? 0 : self.playerVC.currentVideoTotalMediaTime);
}

- (BOOL)mutedStateForState:(BOOL)muted {
    return self.isMuting ? YES : muted;
}

#pragma mark - Requests

- (NSString *)requestedTitle {
    return self.request.item.title;
}

- (NSString *)requestedAuthor {
    return self.request.item.author;
}

- (NSString *)requestedCoverURL {
    return self.request.item.coverURL;
}

- (float)requestProgress {
    YTMUAutoDownloadItem *item = self.currentItem;
    if (!item.request || item.request != self.request || self.executionId == 0 || item.duration <= 0) return 0;

    Statistics *statistics = [MobileFFmpegConfig getLastReceivedStatistics];
    if ([statistics getExecutionId] != self.executionId) return 0;
    return MAX(0, MIN(1, [statistics getTime] / 1000.0 / item.duration));
}

- (void)requestVideoID:(NSString *)videoID folder:(NSString *)folder completion:(void (^)(BOOL))completion {
    [self cancelRequest];

    YTMUDownloadRequest *request = [[YTMUDownloadRequest alloc] init];
    request.videoID = videoID;
    request.folder = folder;
    request.previousVideoID = self.playingVideoID;
    request.completion = completion;
    self.request = request;

    // Opening the song that is already open doesn't have to change anything in the player
    if ([self.playerVC.contentVideoID isEqualToString:videoID]) [self playerDidUpdate:self.playerVC];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kOpenTimeout), dispatch_get_main_queue(), ^{
        if (!request.isMatched) [self finishRequest:request success:NO];
    });
}

- (void)cancelRequest {
    self.request.item = nil;
    self.request = nil;
    self.currentItem.request = nil;
    for (YTMUAutoDownloadItem *item in self.queue) item.request = nil;
    [self startNext];
}

- (void)finishRequest:(YTMUDownloadRequest *)request success:(BOOL)success {
    if (!request || self.request != request) return;
    self.request = nil;
    request.item = nil;
    request.completion(success);
}

#pragma mark - Collecting songs

- (void)playerDidUpdate:(YTPlayerViewController *)playerVC {
    NSString *videoID = playerVC.contentVideoID;
    if (videoID.length == 0) return;

    self.playingVideoID = videoID;
    self.playerVC = playerVC;

    // Only called while playing. A song has to play until its player response is there.
    if (self.isMuting && (!self.request || self.request.isCollected)) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.isMuting && (!self.request || self.request.isCollected)) [playerVC pause];
        });
    }

    // The app may open the audio version of a music video, which has another id.
    // So any song counts, except the one that was playing before.
    YTMUDownloadRequest *request = self.request;
    if (request.isMatched || (![videoID isEqualToString:request.videoID] && [videoID isEqualToString:request.previousVideoID])) request = nil;

    if (request) {
        request.isMatched = YES;
    } else if ([videoID isEqualToString:self.lastVideoID] || ![self isEnabled]) {
        return;
    }

    self.lastVideoID = videoID;
    [self collectVideoID:videoID fromPlayer:playerVC request:request attempt:1];
}

// The player response can arrive later than the song change, so keep checking for a while.
- (void)collectVideoID:(NSString *)videoID fromPlayer:(YTPlayerViewController *)playerVC request:(YTMUDownloadRequest *)request attempt:(NSInteger)attempt {
    __weak YTPlayerViewController *weakPlayerVC = playerVC;

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        YTPlayerViewController *player = weakPlayerVC;
        NSString *currentVideoID = player.contentVideoID;
        if (![currentVideoID isEqualToString:videoID]) {
            // A requested song can still switch from the video to the audio version after it was opened
            if (request && self.request == request && currentVideoID.length > 0 && attempt < kMaxAttempts) {
                [self collectVideoID:currentVideoID fromPlayer:player request:request attempt:attempt + 1];
            } else {
                [self finishRequest:request success:NO];
            }
            return;
        }

        YTIPlayerResponse *playerData = YTMUPlayerResponse(player).playerData;
        YTIVideoDetails *details = playerData.videoDetails;

        // Right after a song change this may still be the previous song's response
        BOOL isStale = [details respondsToSelector:@selector(videoId)] && details.videoId.length > 0 && ![details.videoId isEqualToString:videoID];
        BOOL isReady = !isStale && details.title.length > 0 && playerData.streamingData.hlsManifestURL.length > 0;

        if (isReady) {
            if (request && self.request == request) {
                request.isCollected = YES;
                if (self.isMuting) [player pause];
            }
            [self enqueueVideoID:videoID playerData:playerData duration:player.currentVideoTotalMediaTime request:request];
        } else if (attempt < kMaxAttempts) {
            [self collectVideoID:videoID fromPlayer:player request:request attempt:attempt + 1];
        } else {
            [self finishRequest:request success:NO];
        }
    });
}

- (void)enqueueVideoID:(NSString *)videoID playerData:(YTIPlayerResponse *)playerData duration:(CGFloat)duration request:(YTMUDownloadRequest *)request {
    YTIVideoDetails *details = playerData.videoDetails;

    // A live stream never ends, so it would block the queue
    if ([details respondsToSelector:@selector(isLive)] && details.isLive) {
        [self finishRequest:request success:NO];
        return;
    }

    YTMUAutoDownloadItem *item = [self itemForVideoID:videoID playerData:playerData];
    item.request = self.request == request ? request : nil;
    item.folder = item.request.folder ?: @"";
    item.duration = duration;
    item.request.item = item;

    if ([self isDownloaded:item]) {
        [self rememberItem:item];
        [self finishRequest:request success:YES];
        return;
    }

    YTMUAutoDownloadItem *unfinished = [self unfinishedItemForVideoID:videoID];
    if (!unfinished) {
        [self.queue addObject:item];
        // The song has only just started. Over AirPlay, it needs the Wi-Fi itself.
        BOOL canWait = !item.request && YTMUAudioRoute.isAirPlay;
        if (!canWait) return [self startNext];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kAirPlayDelay), dispatch_get_main_queue(), ^{
            [self startNext];
        });
    } else if (item.request) {
        unfinished.request = item.request;
        unfinished.folder = item.folder;
    }
}

- (void)saveVideoID:(NSString *)videoID playerData:(YTIPlayerResponse *)playerData folder:(NSString *)folder {
    YTIVideoDetails *details = playerData.videoDetails;
    if ([details respondsToSelector:@selector(isLive)] && details.isLive) {
        [self showMessage:LOC(@"SONG_DOWNLOAD_FAILED") title:details.title];
        return;
    }

    YTMUAutoDownloadItem *item = [self itemForVideoID:videoID playerData:playerData];
    if ([self isDownloaded:item]) {
        [self rememberItem:item];
        [self showMessage:LOC(@"SONG_ALREADY_SAVED") title:nil];
        return;
    }

    [self showMessage:LOC(@"SONG_DOWNLOADING") title:item.title];
    YTMUAutoDownloadItem *unfinished = [self unfinishedItemForVideoID:videoID];
    if (!unfinished) [self.queue addObject:item];
    item = unfinished ?: item;
    item.isChosen = YES;
    item.folder = folder ?: @"";
    [self startNext];
}

- (void)showMessage:(NSString *)message title:(NSString *)title {
    if (title.length > 0) message = [NSString stringWithFormat:@"%@: %@", message, title];
    [[[NSClassFromString(@"YTMToastController") alloc] init] showMessage:message];
}

- (YTMUAutoDownloadItem *)unfinishedItemForVideoID:(NSString *)videoID {
    if ([self.currentItem.videoID isEqualToString:videoID]) return self.currentItem;
    for (YTMUAutoDownloadItem *item in self.queue) {
        if ([item.videoID isEqualToString:videoID]) return item;
    }
    return nil;
}

- (YTMUAutoDownloadItem *)itemForVideoID:(NSString *)videoID playerData:(YTIPlayerResponse *)playerData {
    YTIVideoDetails *details = playerData.videoDetails;

    // Same naming as manual downloads, so a song saved either way is recognized
    NSString *title = [details.title stringByReplacingOccurrencesOfString:@"/" withString:@""];
    NSString *author = [details.author ?: @"" stringByReplacingOccurrencesOfString:@"/" withString:@""];

    YTMUAutoDownloadItem *item = [[YTMUAutoDownloadItem alloc] init];
    item.videoID = videoID;
    item.title = title;
    item.author = author;
    item.mediaName = [NSString stringWithFormat:@"%@ - %@", author, title];
    item.manifestURL = playerData.streamingData.hlsManifestURL;
    item.coverURL = [(YTIThumbnailDetails_Thumbnail *)details.thumbnail.thumbnailsArray.lastObject URL];
    return item;
}

#pragma mark - Downloading

- (void)startNext {
    if (self.currentItem) return;

    if (![self isEnabled]) {
        [self.queue filterUsingPredicate:[NSPredicate predicateWithFormat:@"request != nil OR isChosen == YES"]];
    }

    // Continues from settingsDidChange once the network allows it
    if (![self canDownload]) return;

    YTMUAutoDownloadItem *item = self.queue.firstObject;
    if (!item) return;

    [self.queue removeObjectAtIndex:0];
    if ([self isDownloaded:item]) {
        [self rememberItem:item];
        [self finishRequest:item.request success:YES];
        [self startNext];
        return;
    }

    self.currentItem = item;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSString *audioURL = [FFMpegDownloader audioURLFromManifest:[NSURL URLWithString:item.manifestURL]];

        dispatch_async(dispatch_get_main_queue(), ^{
            if (audioURL.length == 0) {
                [self finishItem:item success:NO];
                return;
            }

            NSArray *arguments = @[@"-y", @"-i", audioURL, @"-c", @"copy", [self temporaryURLForItem:item].path];
            if (item.request) [MobileFFmpegConfig resetStatistics]; // They keep the time of the last song otherwise
            YTMUSoundNote("download", 0);
            long executionId = [MobileFFmpeg executeWithArgumentsAsync:arguments withCallback:self];
            self.executionId = executionId;

            // Never let one stuck download hold up the rest
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kDownloadTimeout), dispatch_get_main_queue(), ^{
                if (self.currentItem == item) [MobileFFmpeg cancel:executionId];
            });
        });
    });
}

- (void)executeCallback:(long)executionId :(int)returnCode {
    dispatch_async(dispatch_get_main_queue(), ^{
        YTMUAutoDownloadItem *item = self.currentItem;
        self.executionId = 0;
        if (!item) return;

        BOOL success = returnCode == RETURN_CODE_SUCCESS;
        if (success && ![self isDownloaded:item]) {
            [[NSFileManager defaultManager] createDirectoryAtURL:[YTMUOfflineLibrary URLOfFolder:item.folder] withIntermediateDirectories:YES attributes:nil error:nil];
            success = [[NSFileManager defaultManager] moveItemAtURL:[self temporaryURLForItem:item] toURL:[self fileURLForItem:item extension:@"m4a"] error:nil];
        }

        [self finishItem:item success:success];
    });
}

- (void)finishItem:(YTMUAutoDownloadItem *)item success:(BOOL)success {
    [[NSFileManager defaultManager] removeItemAtURL:[self temporaryURLForItem:item] error:nil];

    // Not the song's fault, try again when the network is back
    if (!success && ![self canDownload]) {
        self.currentItem = nil;
        [self.queue insertObject:item atIndex:0];
        return;
    }

    if (success) {
        [self rememberItem:item];
        [[NSNotificationCenter defaultCenter] postNotificationName:@"ReloadDataNotification" object:nil];
        [self downloadCoverForItem:item];
        [YTMULyrics downloadForName:item.mediaName];
    }

    // Requested songs are shown on the progress page
    if (!item.request && [UIApplication sharedApplication].applicationState == UIApplicationStateActive) {
        NSString *done = item.isChosen ? LOC(@"SONG_DOWNLOADED") : LOC(@"AUTO_DOWNLOAD_DONE");
        NSString *failed = item.isChosen ? LOC(@"SONG_DOWNLOAD_FAILED") : LOC(@"AUTO_DOWNLOAD_FAILED");
        [self showMessage:success ? done : failed title:item.title];
    }

    YTMUSoundNote("downloaded", success);
    self.currentItem = nil;
    [self finishRequest:item.request success:success];
    [self startNext];
}

- (void)downloadCoverForItem:(YTMUAutoDownloadItem *)item {
    NSURL *url = item.coverURL.length > 0 ? [NSURL URLWithString:item.coverURL] : nil;
    if (!url) return;

    [[[NSURLSession sharedSession] dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error || data.length == 0) return;

        dispatch_async(dispatch_get_main_queue(), ^{
            // The song may have been moved to another folder already
            NSURL *audioURL = [YTMUOfflineLibrary audioURLForName:item.mediaName];
            if (!audioURL || ![data writeToURL:[audioURL.URLByDeletingPathExtension URLByAppendingPathExtension:@"png"] atomically:YES]) return;
            [[NSNotificationCenter defaultCenter] postNotificationName:@"ReloadDataNotification" object:nil];
        });
    }] resume];
}

#pragma mark - Files

- (NSURL *)fileURLForItem:(YTMUAutoDownloadItem *)item extension:(NSString *)extension {
    return [[YTMUOfflineLibrary URLOfFolder:item.folder] URLByAppendingPathComponent:[NSString stringWithFormat:@"%@.%@", item.mediaName, extension]];
}

- (NSURL *)temporaryURLForItem:(YTMUAutoDownloadItem *)item {
    return [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"ytmu_auto_%@.m4a", item.videoID]]];
}

// Lets a playlist skip songs that were saved before without opening them
- (void)rememberItem:(YTMUAutoDownloadItem *)item {
    if (item.request) [YTMUAutoDownloader rememberName:item.mediaName ofVideoID:item.request.videoID];
    [YTMUAutoDownloader rememberName:item.mediaName ofVideoID:item.videoID];
}

+ (void)rememberName:(NSString *)name ofVideoID:(NSString *)videoID {
    if (name.length == 0 || videoID.length == 0) return;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary *names = [NSMutableDictionary dictionaryWithDictionary:[defaults dictionaryForKey:kSavedNamesKey]];
    names[videoID] = name;
    [defaults setObject:names forKey:kSavedNamesKey];
}

+ (NSString *)videoIDForName:(NSString *)name {
    return [[[NSUserDefaults standardUserDefaults] dictionaryForKey:kSavedNamesKey] allKeysForObject:name].firstObject;
}

- (BOOL)isVideoDownloaded:(NSString *)videoID {
    YTMUAutoDownloadItem *item = [[YTMUAutoDownloadItem alloc] init];
    item.mediaName = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kSavedNamesKey][videoID];
    return item.mediaName && [self isDownloaded:item];
}

- (BOOL)isDownloaded:(YTMUAutoDownloadItem *)item {
    return [YTMUOfflineLibrary audioURLForName:item.mediaName] != nil;
}

@end
