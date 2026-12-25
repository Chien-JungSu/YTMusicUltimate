#import "YTMULiveActivity.h"
#import "YTMUPlaylistDownloader.h"
#import "YTMUAutoDownloader.h"
#import "YTMUPlaylistProgressPage.h"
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

// From BackgroundTasks in iOS 26, the SDK is older
@protocol YTMUContinuedTask <NSProgressReporting>
@property (copy) void (^expirationHandler)(void);
- (void)updateTitle:(NSString *)title subtitle:(NSString *)subtitle;
- (void)setTaskCompletedWithSuccess:(BOOL)success;
@end

@protocol YTMUContinuedTaskRequest
- (instancetype)initWithIdentifier:(NSString *)identifier title:(NSString *)title subtitle:(NSString *)subtitle;
@property (nonatomic) NSInteger strategy;
@end

@protocol YTMUTaskScheduler
+ (id<YTMUTaskScheduler>)sharedScheduler;
- (BOOL)registerForTaskWithIdentifier:(NSString *)identifier usingQueue:(dispatch_queue_t)queue launchHandler:(void (^)(id<YTMUContinuedTask> task))launchHandler;
- (BOOL)submitTaskRequest:(id)request error:(NSError **)error;
@end

static id<YTMUContinuedTask> task;
static NSString *taskIdentifier; // Of the current download
static NSString *lastSubtitle;
static double lastProgress;
static NSDate *lastProgressDate;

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

#pragma mark - System task

+ (NSString *)taskTitle {
    YTMUPlaylistDownloader *playlist = [YTMUPlaylistDownloader sharedInstance];
    return [NSString stringWithFormat:@"%@ (%ld/%ld)", playlist.playlistTitle ?: LOC(@"DOWNLOAD_PLAYLIST"), (long)playlist.finishedCount, (long)playlist.totalCount];
}

+ (NSString *)taskSubtitle {
    YTMUPlaylistDownloader *playlist = [YTMUPlaylistDownloader sharedInstance];
    YTMUAutoDownloader *downloader = [YTMUAutoDownloader sharedInstance];
    BOOL isWaiting = playlist.isWaitingForForeground || downloader.isWaitingForNetwork;
    return !isWaiting && downloader.requestedTitle.length > 0 ? downloader.requestedTitle : playlist.statusText;
}

// Must match one of LiveActivity/build.sh. The bundle ID may be another one after signing.
+ (NSArray<NSString *> *)possibleTaskIdentifiers {
    NSMutableOrderedSet *identifiers = [NSMutableOrderedSet orderedSet];
    NSString *name = [@"ytmu." stringByAppendingString:[NSUUID UUID].UUIDString];
    [identifiers addObject:[NSString stringWithFormat:@"%@.%@", [NSBundle mainBundle].bundleIdentifier, name]];

    NSArray *permitted = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"BGTaskSchedulerPermittedIdentifiers"];
    if (![permitted isKindOfClass:[NSArray class]]) return @[];
    for (NSString *identifier in permitted) {
        if ([identifier hasSuffix:@".ytmu.*"]) [identifiers addObject:[[identifier substringToIndex:identifier.length - 6] stringByAppendingString:name]];
    }
    return identifiers.array;
}

+ (void)startTask {
    if (@available(iOS 26.0, *)) {
        Class<YTMUTaskScheduler> schedulerClass = NSClassFromString(@"BGTaskScheduler");
        Class requestClass = NSClassFromString(@"BGContinuedProcessingTaskRequest");
        if (!schedulerClass || !requestClass) return;

        for (NSString *identifier in [self possibleTaskIdentifiers]) {
            @try { // It throws for some mistakes
                id<YTMUTaskScheduler> scheduler = [schedulerClass sharedScheduler];
                BOOL isRegistered = [scheduler registerForTaskWithIdentifier:identifier usingQueue:dispatch_get_main_queue() launchHandler:^(id<YTMUContinuedTask> newTask) {
                    [self didStartTask:newTask identifier:identifier];
                }];
                if (!isRegistered) continue;

                id<YTMUContinuedTaskRequest> request = [(id<YTMUContinuedTaskRequest>)[requestClass alloc] initWithIdentifier:identifier title:[self taskTitle] subtitle:[self taskSubtitle]];
                request.strategy = 0; // Fails if it can't start now
                NSError *error;
                taskIdentifier = identifier;
                if ([scheduler submitTaskRequest:request error:&error]) return;
                NSLog(@"[YTMusicUltimate] Continued task: %@", error);
            } @catch (NSException *exception) {
                NSLog(@"[YTMusicUltimate] Continued task: %@", exception);
            }
            taskIdentifier = nil;
        }
    }
}

+ (void)didStartTask:(id<YTMUContinuedTask>)newTask identifier:(NSString *)identifier {
    if (!timer || ![identifier isEqualToString:taskIdentifier]) { // Already ended
        [newTask setTaskCompletedWithSuccess:YES];
        return;
    }

    task = newTask;
    task.progress.totalUnitCount = MAX([YTMUPlaylistDownloader sharedInstance].totalCount, 1) * 100;
    lastSubtitle = nil;
    lastProgress = 0;
    lastProgressDate = [NSDate date];
    task.expirationHandler = ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([identifier isEqualToString:taskIdentifier]) [self didExpireTask];
        });
    };
    [self updateTask];

    // The system shows it now
    [[self bridge] endAll];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:kActiveKey];
}

// The user stopped it, or the system did because nothing happened for a while. The download can
// continue without the task then.
+ (void)didExpireTask {
    BOOL isStuck = [YTMUPlaylistDownloader sharedInstance].isWaitingForForeground || -lastProgressDate.timeIntervalSinceNow > 60;
    if (isStuck) {
        [self endTaskWithSuccess:NO];
    } else {
        [[YTMUPlaylistDownloader sharedInstance] stop];
        [YTMUPlaylistProgressPage close];
    }
}

+ (void)updateTask {
    if (!task) return;
    double progress = [[self values][@"progress"] doubleValue];
    if (progress > lastProgress) {
        lastProgress = progress;
        lastProgressDate = [NSDate date];
        task.progress.completedUnitCount = progress * task.progress.totalUnitCount;
    }

    NSString *title = [self taskTitle], *subtitle = [self taskSubtitle];
    NSString *text = [NSString stringWithFormat:@"%@\n%@", title, subtitle];
    if ([text isEqualToString:lastSubtitle]) return;
    lastSubtitle = text;
    [task updateTitle:title subtitle:subtitle];
}

+ (void)endTaskWithSuccess:(BOOL)success {
    id<YTMUContinuedTask> endedTask = task;
    task = nil;
    taskIdentifier = nil;
    [endedTask setTaskCompletedWithSuccess:success];
}

#pragma mark -

+ (void)start {
    [timer invalidate];

    NSString *title = [YTMUPlaylistDownloader sharedInstance].playlistTitle ?: LOC(@"DOWNLOAD_PLAYLIST");
    lastValues = [self values];
    lastUpdate = [NSDate date];
    [[self bridge] startWithPlaylist:title staleStatus:LOC(@"PLAYLIST_PROGRESS_STALE") values:lastValues];
    if ([self bridge]) [[NSUserDefaults standardUserDefaults] setBool:YES forKey:kActiveKey];

    timer = [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *aTimer) {
        [self update];
    }];
    [self startTask];
}

+ (void)update {
    if (task) {
        [self updateTask];
        return;
    }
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

    if (task) {
        if (result) {
            task.progress.completedUnitCount = task.progress.totalUnitCount;
            [task updateTitle:[self taskTitle] subtitle:result];
        }
        [self endTaskWithSuccess:result != nil];
        return;
    }
    taskIdentifier = nil;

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
