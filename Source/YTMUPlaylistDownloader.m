#import "YTMUPlaylistDownloader.h"
#import "YTMUAutoDownloader.h"
#import "Headers/YTAlertView.h"
#import "Headers/YTMToastController.h"
#import "Headers/Localization.h"

static const NSUInteger kMaxPages = 100;
static const NSUInteger kMaxFailuresInARow = 5;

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

@interface YTMUPlaylistDownloader ()
@property (nonatomic, readwrite) BOOL isRunning;
@property (nonatomic, readwrite) NSUInteger finishedCount;
@property (nonatomic, readwrite) NSUInteger totalCount;
@property (nonatomic) NSUInteger failedCount;
@property (nonatomic) NSUInteger failuresInARow;
@property (nonatomic) BOOL isLoading;
@property (nonatomic) BOOL isWaitingForForeground;
@property (nonatomic, strong) NSMutableArray<NSString *> *pendingIDs;
@end

@implementation YTMUPlaylistDownloader

+ (instancetype)sharedInstance {
    static YTMUPlaylistDownloader *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
        [[NSNotificationCenter defaultCenter] addObserver:instance selector:@selector(didBecomeActive) name:UIApplicationDidBecomeActiveNotification object:nil];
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

    // Starts watching the network, so the connection type is known once the playlist is loaded
    [YTMUAutoDownloader sharedInstance];

    self.isLoading = YES;
    [[NSClassFromString(@"YTMToastController") alloc] showMessage:LOC(@"PLAYLIST_LOADING")];
    [self loadPage:@{@"browseId": [@"VL" stringByAppendingString:playlistID]} number:1 videoIDs:[NSMutableOrderedSet orderedSet]];
}

- (void)loadPage:(NSDictionary *)parameters number:(NSUInteger)number videoIDs:(NSMutableOrderedSet<NSString *> *)videoIDs {
    NSMutableDictionary *body = [parameters mutableCopy];
    body[@"context"] = @{@"client": @{@"clientName": @"WEB_REMIX", @"clientVersion": @"1.20261215.01.00", @"hl": @"en"}};

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://youtubei.googleapis.com/youtubei/v1/browse?prettyPrint=false"]];
    request.HTTPMethod = @"POST";
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];

    [[[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;

        // Only look at the playlist itself, the page also contains suggestions
        NSMutableArray *songLists = [NSMutableArray array];
        collectValues(json, number == 1 ? @"musicPlaylistShelfRenderer" : @"onResponseReceivedActions", songLists);

        NSMutableArray *songs = [NSMutableArray array];
        NSMutableArray *continuations = [NSMutableArray array];
        collectValues(songLists.firstObject, @"playlistItemData", songs);
        collectValues(songLists.firstObject, @"continuationCommand", continuations);

        id nextCommand = continuations.firstObject;
        id nextToken = [nextCommand isKindOfClass:[NSDictionary class]] ? nextCommand[@"token"] : nil;

        dispatch_async(dispatch_get_main_queue(), ^{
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
    }] resume];
}

- (void)didLoadVideoIDs:(NSArray<NSString *> *)videoIDs {
    self.isLoading = NO;

    if (videoIDs.count == 0) {
        [self showMessage:LOC(@"PLAYLIST_NOT_FOUND")];
        return;
    }

    if ([YTMUAutoDownloader sharedInstance].isBlockedByCellular) {
        [self showMessage:LOC(@"CELLULAR_BLOCKED")];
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

    YTAlertView *alertView = [NSClassFromString(@"YTAlertView") confirmationDialogWithAction:^{
        [self startWithVideoIDs:pendingIDs];
    } actionTitle:LOC(@"PLAYLIST_START")];
    alertView.title = LOC(@"DOWNLOAD_PLAYLIST");
    alertView.subtitle = [NSString stringWithFormat:LOC(@"PLAYLIST_CONFIRM"), (long)videoIDs.count, (long)pendingIDs.count];
    [alertView show];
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
    [UIApplication sharedApplication].idleTimerDisabled = YES;
    [self progressDidChange];
    [self downloadNext];
}

- (void)stop {
    if (!self.isRunning) return;

    self.isRunning = NO;
    self.isWaitingForForeground = NO;
    self.pendingIDs = nil;
    [UIApplication sharedApplication].idleTimerDisabled = NO;
    [[YTMUAutoDownloader sharedInstance] cancelRequest];
    [self progressDidChange];
}

- (void)downloadNext {
    if (!self.isRunning) return;

    NSString *videoID = self.pendingIDs.firstObject;
    if (!videoID || self.failuresInARow >= kMaxFailuresInARow) {
        NSUInteger saved = self.finishedCount - self.failedCount;
        NSUInteger notSaved = self.totalCount - saved;
        [self stop];
        [self showMessage:[NSString stringWithFormat:LOC(videoID ? @"PLAYLIST_ABORTED" : @"PLAYLIST_FINISHED"), (long)saved, (long)notSaved]];
        return;
    }

    // Songs can't be opened reliably in the background
    if ([UIApplication sharedApplication].applicationState != UIApplicationStateActive) {
        self.isWaitingForForeground = YES;
        return;
    }

    [self.pendingIDs removeObjectAtIndex:0];

    NSMutableArray *run = self.pendingIDs;
    [[YTMUAutoDownloader sharedInstance] requestVideoID:videoID completion:^(BOOL success) {
        if (!self.isRunning || self.pendingIDs != run) return;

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

- (void)didBecomeActive {
    if (!self.isWaitingForForeground) return;
    self.isWaitingForForeground = NO;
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
