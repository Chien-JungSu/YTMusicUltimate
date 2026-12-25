#import "YTMUPlaylistDownloader.h"
#import "YTMUAutoDownloader.h"
#import "YTMUPlaylistProgressPage.h"
#import "YTMUKeepAlive.h"
#import "YTMUFolderPicker.h"
#import "YTMULiveActivity.h"
#import "YTMUOfflinePlayer.h"
#import "Headers/YTAlertView.h"
#import "Headers/YTMToastController.h"
#import "Headers/Localization.h"

static const NSUInteger kMaxPages = 100;
static const NSUInteger kMaxFailuresInARow = 5;
static const NSUInteger kMaxBackgroundFailuresInARow = 3;

static BOOL isValidID(id string) {
    if (![string isKindOfClass:[NSString class]] || [string length] == 0) return NO;
    NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"] invertedSet];
    return [string rangeOfCharacterFromSet:invalid].location == NSNotFound;
}

// Collects every value stored under the key, at any depth and in order
static void collectValues(id object, NSString *key, NSMutableArray *values) {
    if ([object isKindOfClass:[NSDictionary class]]) {
        if (object[key]) [values addObject:object[key]];
        for (id value in [object allValues]) collectValues(value, key, values);
    } else if ([object isKindOfClass:[NSArray class]]) {
        for (id value in object) collectValues(value, key, values);
    }
}

static NSString *titleOfPage(id json) {
    NSMutableArray *headers = [NSMutableArray array];
    collectValues(json, @"musicResponsiveHeaderRenderer", headers);
    if (![headers.firstObject isKindOfClass:[NSDictionary class]]) return nil;

    NSMutableArray *texts = [NSMutableArray array];
    collectValues(headers.firstObject[@"title"], @"text", texts);
    return [texts.firstObject isKindOfClass:[NSString class]] ? texts.firstObject : nil;
}

@interface YTMUPlaylistDownloader ()
@property (nonatomic, readwrite) BOOL isRunning;
@property (nonatomic, readwrite) NSUInteger finishedCount;
@property (nonatomic, readwrite) NSUInteger totalCount;
@property (nonatomic) NSUInteger failedCount;
@property (nonatomic) NSUInteger failuresInARow;
@property (nonatomic) BOOL isLoading;
@property (nonatomic, copy) NSString *playlistTitle;
@property (nonatomic, copy) NSString *folder;
@property (nonatomic) BOOL isWaitingForForeground;
@property (nonatomic) BOOL wasInBackground;
@property (nonatomic) NSUInteger backgroundFailuresInARow;
@property (nonatomic) UIBackgroundTaskIdentifier backgroundTask;
@property (nonatomic, strong) NSMutableArray<NSString *> *pendingIDs;
@end

@implementation YTMUPlaylistDownloader

+ (instancetype)sharedInstance {
    static YTMUPlaylistDownloader *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
        instance.backgroundTask = UIBackgroundTaskInvalid;
        [[NSNotificationCenter defaultCenter] addObserver:instance selector:@selector(didBecomeActive) name:UIApplicationDidBecomeActiveNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:instance selector:@selector(didEnterBackground) name:UIApplicationDidEnterBackgroundNotification object:nil];
    });
    return instance;
}

#pragma mark - Reading the playlist

- (NSString *)playlistIDFromLink:(NSString *)link {
    link = [link stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *playlistID = link;

    NSURLComponents *components = [NSURLComponents componentsWithString:link];
    if (components.scheme) {
        playlistID = nil;
        for (NSURLQueryItem *item in components.queryItems) {
            if ([item.name isEqualToString:@"list"]) playlistID = item.value;
        }
        if (!playlistID && [components.path hasPrefix:@"/browse/VL"]) playlistID = components.path.lastPathComponent;
    }

    if ([playlistID hasPrefix:@"VL"]) playlistID = [playlistID substringFromIndex:2];
    return isValidID(playlistID) ? playlistID : nil;
}

- (void)startWithLink:(NSString *)link {
    if (self.isRunning || self.isLoading) return;

    NSString *playlistID = [self playlistIDFromLink:link];
    if (!playlistID) {
        [self showMessage:LOC(@"PLAYLIST_NOT_FOUND")];
        return;
    }

    [self startWithBrowseID:[@"VL" stringByAppendingString:playlistID]];
}

- (void)toggleWithBrowseID:(NSString *)browseID {
    if (!self.isRunning) {
        [self startWithBrowseID:browseID];
        return;
    }

    YTAlertView *alertView = [NSClassFromString(@"YTAlertView") confirmationDialogWithAction:^{
        [self stop];
    } actionTitle:LOC(@"YES")];
    alertView.title = LOC(@"DOWNLOAD_PLAYLIST");
    alertView.subtitle = [NSString stringWithFormat:LOC(@"PLAYLIST_STOP"), (long)self.finishedCount, (long)self.totalCount];
    [alertView show];
}

- (void)startWithBrowseID:(NSString *)browseID {
    if (self.isRunning || self.isLoading) return;

    // Starts watching the network, so the connection type is known once the playlist is loaded
    [YTMUAutoDownloader sharedInstance];

    self.isLoading = YES;
    self.playlistTitle = nil;
    [[[NSClassFromString(@"YTMToastController") alloc] init] showMessage:LOC(@"PLAYLIST_LOADING")];

    if (![browseID hasPrefix:@"MPRE"]) {
        [self loadPage:@{@"browseId": browseID} number:1 videoIDs:[NSMutableOrderedSet orderedSet]];
        return;
    }

    // The canonical link of an album page is a playlist with its songs
    [self browse:@{@"browseId": browseID} completion:^(id json) {
        NSMutableArray *links = [NSMutableArray array];
        collectValues(json, @"urlCanonical", links);
        NSString *playlistID = [links.firstObject isKindOfClass:[NSString class]] ? [self playlistIDFromLink:links.firstObject] : nil;

        NSString *title = titleOfPage(json);

        dispatch_async(dispatch_get_main_queue(), ^{
            self.playlistTitle = title;
            if (playlistID) {
                [self loadPage:@{@"browseId": [@"VL" stringByAppendingString:playlistID]} number:1 videoIDs:[NSMutableOrderedSet orderedSet]];
            } else {
                [self didLoadVideoIDs:@[]];
            }
        });
    }];
}

// Calls back on a background queue, with nil if it failed
- (void)browse:(NSDictionary *)parameters completion:(void (^)(id json))completion {
    NSMutableDictionary *body = [parameters mutableCopy];
    body[@"context"] = @{@"client": @{@"clientName": @"WEB_REMIX", @"clientVersion": @"1.20261215.01.00", @"hl": @"en"}};

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://youtubei.googleapis.com/youtubei/v1/browse?prettyPrint=false"]];
    request.HTTPMethod = @"POST";
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];

    [[[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        completion(data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil);
    }] resume];
}

- (void)loadPage:(NSDictionary *)parameters number:(NSUInteger)number videoIDs:(NSMutableOrderedSet<NSString *> *)videoIDs {
    [self browse:parameters completion:^(id json) {
        // Only look at the playlist itself, the page also contains suggestions
        NSMutableArray *songLists = [NSMutableArray array];
        collectValues(json, number == 1 ? @"musicPlaylistShelfRenderer" : @"onResponseReceivedActions", songLists);

        NSMutableArray *songs = [NSMutableArray array];
        NSMutableArray *continuations = [NSMutableArray array];
        collectValues(songLists.firstObject, @"playlistItemData", songs);
        collectValues(songLists.firstObject, @"continuationCommand", continuations);

        id nextCommand = continuations.firstObject;
        id nextToken = [nextCommand isKindOfClass:[NSDictionary class]] ? nextCommand[@"token"] : nil;

        NSString *title = titleOfPage(json);

        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self.playlistTitle) self.playlistTitle = title;
            for (id song in songs) {
                id videoID = [song isKindOfClass:[NSDictionary class]] ? song[@"videoId"] : nil;
                if (isValidID(videoID)) [videoIDs addObject:videoID];
            }

            if ([nextToken isKindOfClass:[NSString class]] && songs.count > 0 && number < kMaxPages) {
                [self loadPage:@{@"continuation": nextToken} number:number + 1 videoIDs:videoIDs];
            } else {
                [self didLoadVideoIDs:videoIDs.array];
            }
        });
    }];
}

- (void)didLoadVideoIDs:(NSArray<NSString *> *)videoIDs {
    self.isLoading = NO;

    if (videoIDs.count == 0) {
        [self showMessage:LOC(@"PLAYLIST_NOT_FOUND")];
        return;
    }

    NSMutableArray *pendingIDs = [NSMutableArray array];
    for (NSString *videoID in videoIDs) {
        if (![[YTMUAutoDownloader sharedInstance] isVideoDownloaded:videoID]) [pendingIDs addObject:videoID];
    }

    if (pendingIDs.count == 0) {
        [self showMessage:LOC(@"PLAYLIST_ALREADY_SAVED")];
        return;
    }

    [YTMUFolderPicker chooseFolderWithTitle:LOC(@"SAVE_TO_FOLDER") suggestedName:self.playlistTitle excluding:nil completion:^(NSString *folder) {
        self.folder = folder;
        [self confirmVideoIDs:pendingIDs total:videoIDs.count];
    }];
}

- (void)confirmVideoIDs:(NSArray<NSString *> *)pendingIDs total:(NSUInteger)total {
    if ([YTMUAutoDownloader sharedInstance].isBlockedByCellular) {
        YTAlertView *alertView = [NSClassFromString(@"YTAlertView") confirmationDialogWithAction:^{
            [self allowCellular];
            dispatch_async(dispatch_get_main_queue(), ^{
                [self confirmVideoIDs:pendingIDs total:total];
            });
        } actionTitle:LOC(@"YES")];
        alertView.title = LOC(@"CELLULAR_DOWNLOAD");
        alertView.subtitle = LOC(@"CELLULAR_BLOCKED");
        [alertView show];
        return;
    }

    YTAlertView *alertView = [NSClassFromString(@"YTAlertView") confirmationDialogWithAction:^{
        [self startWithVideoIDs:pendingIDs];
    } actionTitle:LOC(@"PLAYLIST_START")];
    alertView.title = LOC(@"DOWNLOAD_PLAYLIST");
    alertView.subtitle = [NSString stringWithFormat:LOC(@"PLAYLIST_CONFIRM"), (long)total, (long)pendingIDs.count];
    [alertView show];
}

- (void)allowCellular {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary *settings = [NSMutableDictionary dictionaryWithDictionary:[defaults dictionaryForKey:@"YTMUltimate"]];
    settings[@"cellularDownload"] = @YES;
    [defaults setObject:settings forKey:@"YTMUltimate"];
    [[YTMUAutoDownloader sharedInstance] settingsDidChange];
}

#pragma mark - Downloading

- (void)startWithVideoIDs:(NSArray<NSString *> *)videoIDs {
    if (self.isRunning) return;

    self.isRunning = YES;
    self.pendingIDs = [videoIDs mutableCopy];
    self.totalCount = videoIDs.count;
    self.finishedCount = 0;
    self.failedCount = 0;
    self.failuresInARow = 0;
    self.backgroundFailuresInARow = 0;
    [[YTMUOfflinePlayer sharedInstance] deactivate];
    [YTMUKeepAlive start];
    [UIApplication sharedApplication].idleTimerDisabled = YES;
    [YTMUAutoDownloader sharedInstance].isSilent = YES;
    [YTMUPlaylistProgressPage show];
    [YTMULiveActivity start];
    [self progressDidChange];
    [self downloadNext];
}

- (void)stop {
    if (!self.isRunning) return;

    [YTMULiveActivity endWithResult:nil];
    self.isRunning = NO;
    self.isWaitingForForeground = NO;
    self.pendingIDs = nil;
    [UIApplication sharedApplication].idleTimerDisabled = NO;
    [[YTMUAutoDownloader sharedInstance] cancelRequest];
    [YTMUAutoDownloader sharedInstance].isSilent = NO;
    [YTMUKeepAlive stop];
    [self endBackgroundTask];
    [self progressDidChange];
}

- (NSString *)statusText {
    YTMUAutoDownloader *downloader = [YTMUAutoDownloader sharedInstance];
    if (self.isWaitingForForeground) return LOC(@"PLAYLIST_OPEN_APP");
    if (downloader.isWaitingForNetwork) return LOC(@"PLAYLIST_WAITING_NETWORK");
    if (downloader.requestProgress <= 0) return LOC(@"PLAYLIST_PREPARING");
    return [NSString stringWithFormat:@"%@ %ld%%", LOC(@"DOWNLOADING"), (long)(downloader.requestProgress * 100)];
}

- (void)downloadNext {
    if (!self.isRunning) return;

    NSString *videoID = self.pendingIDs.firstObject;
    if (!videoID || self.failuresInARow >= kMaxFailuresInARow) {
        NSUInteger saved = self.finishedCount - self.failedCount;
        NSUInteger notSaved = self.totalCount - saved;
        NSString *result = [NSString stringWithFormat:LOC(videoID ? @"PLAYLIST_ABORTED" : @"PLAYLIST_FINISHED"), (long)saved, (long)notSaved];
        [YTMULiveActivity endWithResult:result];
        [self stop];
        [YTMUPlaylistProgressPage showResult:result];
        return;
    }

    BOOL isInBackground = [UIApplication sharedApplication].applicationState == UIApplicationStateBackground;
    if (isInBackground && self.backgroundFailuresInARow >= kMaxBackgroundFailuresInARow) {
        self.isWaitingForForeground = YES;
        [YTMUKeepAlive stop];
        [self endBackgroundTask];
        return;
    }

    [self.pendingIDs removeObjectAtIndex:0];
    self.wasInBackground = isInBackground;

    NSMutableArray *run = self.pendingIDs;
    [[YTMUAutoDownloader sharedInstance] requestVideoID:videoID folder:self.folder completion:^(BOOL success) {
        if (!self.isRunning || self.pendingIDs != run) return;

        // May not be the song's fault, so try it again after the others
        if (!success && self.wasInBackground) {
            self.backgroundFailuresInARow++;
            [self.pendingIDs addObject:videoID];
            [self downloadNext];
            return;
        }
        self.backgroundFailuresInARow = 0;

        self.finishedCount++;
        if (success) {
            self.failuresInARow = 0;
        } else {
            self.failedCount++;
            self.failuresInARow++;
        }
        [self progressDidChange];

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (self.pendingIDs == run) [self downloadNext];
        });
    }];
    [self openVideoID:videoID];
}

// Goes through the app delegate first: with the original app also installed,
// iOS could hand the link to that one instead.
- (void)openVideoID:(NSString *)videoID {
    UIApplication *application = [UIApplication sharedApplication];
    NSURL *url = [NSURL URLWithString:[@"youtubemusic://watch?v=" stringByAppendingString:videoID]];
    id<UIApplicationDelegate> delegate = application.delegate;

    if ([delegate respondsToSelector:@selector(application:openURL:options:)] && [delegate application:application openURL:url options:@{}]) return;
    [application openURL:url options:@{} completionHandler:nil];
}

// Gives the current song some time to finish, in case the silence can't be played
- (void)didEnterBackground {
    if (!self.isRunning || self.isWaitingForForeground) return;

    self.wasInBackground = YES;
    [self endBackgroundTask];
    self.backgroundTask = [[UIApplication sharedApplication] beginBackgroundTaskWithExpirationHandler:^{
        [self endBackgroundTask];
    }];
}

- (void)endBackgroundTask {
    if (self.backgroundTask == UIBackgroundTaskInvalid) return;
    [[UIApplication sharedApplication] endBackgroundTask:self.backgroundTask];
    self.backgroundTask = UIBackgroundTaskInvalid;
}

- (void)didBecomeActive {
    [self endBackgroundTask];
    self.backgroundFailuresInARow = 0;
    if (!self.isWaitingForForeground) return;
    self.isWaitingForForeground = NO;
    [YTMUKeepAlive start];
    [self downloadNext];
}

- (void)progressDidChange {
    [[NSNotificationCenter defaultCenter] postNotificationName:@"ReloadDataNotification" object:nil];
}

- (void)showMessage:(NSString *)message {
    YTAlertView *alertView = [NSClassFromString(@"YTAlertView") infoDialog];
    alertView.title = LOC(@"DOWNLOAD_PLAYLIST");
    alertView.subtitle = message;
    [alertView show];
}

@end
