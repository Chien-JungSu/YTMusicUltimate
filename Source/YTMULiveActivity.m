#import "YTMULiveActivity.h"
#import "YTMUPlaylistDownloader.h"
#import "YTMUAutoDownloader.h"
#import "Headers/Localization.h"
#import <UIKit/UIKit.h>
#import <dlfcn.h>

static NSString *const kActiveKey = @"YTMUltimateLiveActivity";

// It is marked as outdated after two minutes without an update
static const NSTimeInterval kMaxUpdateInterval = 45;

// In LiveActivity/Bridge.swift
@protocol YTMULiveActivityBridge
+ (void)startWithPlaylist:(NSString *)playlist staleStatus:(NSString *)staleStatus values:(NSDictionary *)values;
+ (void)updateWithValues:(NSDictionary *)values;
+ (void)finishWithValues:(NSDictionary *)values;
+ (void)endAll;
@end

static NSTimer *timer;
static NSDictionary *lastValues;
static NSDate *lastUpdate;

@implementation YTMULiveActivity

+ (Class<YTMULiveActivityBridge>)bridge {
    static Class bridge;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        if (@available(iOS 17.0, *)) {
            NSString *path = [[NSBundle mainBundle].privateFrameworksPath stringByAppendingPathComponent:@"YTMULiveActivity.dylib"];
            if (dlopen(path.fileSystemRepresentation, RTLD_NOW)) bridge = NSClassFromString(@"YTMULiveActivityBridge");
        }
    });
    return bridge;
}

// Removes the one of a download that ended because the app was closed
+ (void)load {
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *notification) {
        if (![[NSUserDefaults standardUserDefaults] boolForKey:kActiveKey]) return;
        [[NSUserDefaults standardUserDefaults] removeObjectForKey:kActiveKey];
        [[self bridge] endAll];
    }];
}

+ (NSDictionary *)values {
    YTMUPlaylistDownloader *playlist = [YTMUPlaylistDownloader sharedInstance];
    YTMUAutoDownloader *downloader = [YTMUAutoDownloader sharedInstance];
    double progress = playlist.totalCount > 0 ? (playlist.finishedCount + downloader.requestProgress) / playlist.totalCount : 0;
    return @{
        @"song": downloader.requestedTitle ?: @"",
        @"artist": downloader.requestedAuthor ?: @"",
        @"status": playlist.statusText,
        @"finished": @((NSInteger)playlist.finishedCount),
        @"total": @((NSInteger)playlist.totalCount),
        @"progress": @(round(progress * 100) / 100),
        @"isDone": @NO
    };
}

+ (void)start {
    if (![self bridge]) return;
    [timer invalidate];

    NSString *title = [YTMUPlaylistDownloader sharedInstance].playlistTitle ?: LOC(@"DOWNLOAD_PLAYLIST");
    lastValues = [self values];
    lastUpdate = [NSDate date];
    [[self bridge] startWithPlaylist:title staleStatus:LOC(@"PLAYLIST_OPEN_APP") values:lastValues];
    [[NSUserDefaults standardUserDefaults] setBool:YES forKey:kActiveKey];

    timer = [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *aTimer) {
        [self update];
    }];
}

+ (void)update {
    NSDictionary *values = [self values];
    if ([values isEqualToDictionary:lastValues] && -lastUpdate.timeIntervalSinceNow < kMaxUpdateInterval) return;

    lastValues = values;
    lastUpdate = [NSDate date];
    [[self bridge] updateWithValues:values];
}

+ (void)endWithResult:(NSString *)result {
    if (!timer) return;
    [timer invalidate];
    timer = nil;
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:kActiveKey];

    if (!result) {
        [[self bridge] endAll];
        return;
    }
    NSMutableDictionary *values = [[self values] mutableCopy];
    values[@"status"] = result;
    values[@"progress"] = @1;
    values[@"isDone"] = @YES;
    [[self bridge] finishWithValues:values];
}

@end
