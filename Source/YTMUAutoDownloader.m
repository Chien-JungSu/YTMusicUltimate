#import "YTMUAutoDownloader.h"
#import "FFMpegDownloader.h"
#import "Headers/YTMToastController.h"
#import "Headers/YTIThumbnailDetails_Thumbnail.h"

static const NSInteger kMaxAttempts = 15;
static const int64_t kDownloadTimeout = 15 * 60 * NSEC_PER_SEC;

@interface YTMUAutoDownloadItem : NSObject
@property (nonatomic, copy) NSString *videoID;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *mediaName;
@property (nonatomic, copy) NSString *manifestURL;
@property (nonatomic, copy) NSString *coverURL;
@end

@implementation YTMUAutoDownloadItem
@end

@interface YTMUAutoDownloader () <ExecuteDelegate>
@property (nonatomic, copy) NSString *lastVideoID;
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
    });
    return instance;
}

- (BOOL)isEnabled {
    NSDictionary *settings = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"YTMUltimate"];
    return [settings[@"YTMUltimateIsEnabled"] boolValue] && [settings[@"autoDownload"] boolValue];
}

#pragma mark - Collecting songs

- (void)playerDidUpdate:(YTPlayerViewController *)playerVC {
    if (![self isEnabled]) return;

    NSString *videoID = playerVC.contentVideoID;
    if (videoID.length == 0 || [videoID isEqualToString:self.lastVideoID]) return;

    self.lastVideoID = videoID;
    [self collectVideoID:videoID fromPlayer:playerVC attempt:1];
}

// The player response can arrive later than the song change, so keep checking for a while.
- (void)collectVideoID:(NSString *)videoID fromPlayer:(YTPlayerViewController *)playerVC attempt:(NSInteger)attempt {
    __weak YTPlayerViewController *weakPlayerVC = playerVC;

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        YTPlayerViewController *player = weakPlayerVC;
        if (!player || ![player.contentVideoID isEqualToString:videoID]) return;

        YTIPlayerResponse *playerData = YTMUPlayerResponse(player).playerData;
        YTIVideoDetails *details = playerData.videoDetails;

        // Right after a song change this may still be the previous song's response
        BOOL isStale = [details respondsToSelector:@selector(videoId)] && details.videoId.length > 0 && ![details.videoId isEqualToString:videoID];
        BOOL isReady = !isStale && details.title.length > 0 && playerData.streamingData.hlsManifestURL.length > 0;

        if (isReady) {
            [self enqueueVideoID:videoID playerData:playerData];
        } else if (attempt < kMaxAttempts) {
            [self collectVideoID:videoID fromPlayer:player attempt:attempt + 1];
        }
    });
}

- (void)enqueueVideoID:(NSString *)videoID playerData:(YTIPlayerResponse *)playerData {
    YTIVideoDetails *details = playerData.videoDetails;

    // A live stream never ends, so it would block the queue
    if ([details respondsToSelector:@selector(isLive)] && details.isLive) return;

    // Same naming as manual downloads, so a song saved either way is recognized
    NSString *title = [details.title stringByReplacingOccurrencesOfString:@"/" withString:@""];
    NSString *author = [details.author ?: @"" stringByReplacingOccurrencesOfString:@"/" withString:@""];

    YTMUAutoDownloadItem *item = [[YTMUAutoDownloadItem alloc] init];
    item.videoID = videoID;
    item.title = title;
    item.mediaName = [NSString stringWithFormat:@"%@ - %@", author, title];
    item.manifestURL = playerData.streamingData.hlsManifestURL;
    item.coverURL = [(YTIThumbnailDetails_Thumbnail *)details.thumbnail.thumbnailsArray.lastObject URL];

    if ([self isDownloaded:item] || [self.currentItem.videoID isEqualToString:videoID]) return;
    for (YTMUAutoDownloadItem *queued in self.queue) {
        if ([queued.videoID isEqualToString:videoID]) return;
    }

    [self.queue addObject:item];
    [self startNext];
}

#pragma mark - Downloading

- (void)startNext {
    if (self.currentItem) return;

    if (![self isEnabled]) {
        [self.queue removeAllObjects];
        return;
    }

    YTMUAutoDownloadItem *item = self.queue.firstObject;
    if (!item) return;

    [self.queue removeObjectAtIndex:0];
    if ([self isDownloaded:item]) {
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

            [[NSFileManager defaultManager] createDirectoryAtURL:[self downloadsURL] withIntermediateDirectories:YES attributes:nil error:nil];
            NSArray *arguments = @[@"-y", @"-i", audioURL, @"-c", @"copy", [self temporaryURLForItem:item].path];
            long executionId = [MobileFFmpeg executeWithArgumentsAsync:arguments withCallback:self];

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
        if (!item) return;

        BOOL success = returnCode == RETURN_CODE_SUCCESS;
        if (success && ![self isDownloaded:item]) {
            success = [[NSFileManager defaultManager] moveItemAtURL:[self temporaryURLForItem:item] toURL:[self fileURLForItem:item extension:@"m4a"] error:nil];
        }

        [self finishItem:item success:success];
    });
}

- (void)finishItem:(YTMUAutoDownloadItem *)item success:(BOOL)success {
    [[NSFileManager defaultManager] removeItemAtURL:[self temporaryURLForItem:item] error:nil];

    if (success) {
        [[NSNotificationCenter defaultCenter] postNotificationName:@"ReloadDataNotification" object:nil];
        [self downloadCoverForItem:item];
    }

    if ([UIApplication sharedApplication].applicationState == UIApplicationStateActive) {
        NSString *status = success ? LOC(@"AUTO_DOWNLOAD_DONE") : LOC(@"AUTO_DOWNLOAD_FAILED");
        [[NSClassFromString(@"YTMToastController") alloc] showMessage:[NSString stringWithFormat:@"%@: %@", status, item.title]];
    }

    self.currentItem = nil;
    [self startNext];
}

- (void)downloadCoverForItem:(YTMUAutoDownloadItem *)item {
    NSURL *url = item.coverURL.length > 0 ? [NSURL URLWithString:item.coverURL] : nil;
    if (!url) return;

    NSURL *destinationURL = [self fileURLForItem:item extension:@"png"];
    [[[NSURLSession sharedSession] dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error || data.length == 0 || ![data writeToURL:destinationURL atomically:YES]) return;

        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:@"ReloadDataNotification" object:nil];
        });
    }] resume];
}

#pragma mark - Files

- (NSURL *)downloadsURL {
    NSURL *documentsURL = [[[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask] lastObject];
    return [documentsURL URLByAppendingPathComponent:@"YTMusicUltimate"];
}

- (NSURL *)fileURLForItem:(YTMUAutoDownloadItem *)item extension:(NSString *)extension {
    return [[self downloadsURL] URLByAppendingPathComponent:[NSString stringWithFormat:@"%@.%@", item.mediaName, extension]];
}

- (NSURL *)temporaryURLForItem:(YTMUAutoDownloadItem *)item {
    return [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"ytmu_auto_%@.m4a", item.videoID]]];
}

- (BOOL)isDownloaded:(YTMUAutoDownloadItem *)item {
    return [[NSFileManager defaultManager] fileExistsAtPath:[self fileURLForItem:item extension:@"m4a"].path];
}

@end
