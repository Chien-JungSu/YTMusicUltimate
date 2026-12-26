#import "YTMULyricsActivity.h"
#import "YTMULiveActivity.h"
#import "YTMUNowLyrics.h"
#import "YTMUOfflinePlayer.h"
#import "Headers/Localization.h"

static NSString *const kActiveKey = @"YTMUltimateLyricsActivity";
static const NSTimeInterval kPauseTime = 120; // It disappears after a longer pause
static const int64_t kUnitsPerSong = 1000;

static id<YTMUContinuedTask> task;
static NSString *taskIdentifier;
static BOOL isOwnShown;
static BOOL isStopped; // By the user or the system, until the app is opened again
static NSString *shownText;
static NSTimer *pauseTimer;

@implementation YTMULyricsActivity

+ (void)start {
    // Of an earlier launch
    if ([[NSUserDefaults standardUserDefaults] boolForKey:kActiveKey]) {
        [[NSUserDefaults standardUserDefaults] removeObjectForKey:kActiveKey];
        [[YTMULiveActivity bridge] endLyrics];
    }

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(update) name:YTMUNowLyricsDidChange object:nil];
    [center addObserver:self selector:@selector(update) name:YTMUOfflinePlayerDidChange object:nil];
    [center addObserver:self selector:@selector(updateProgress) name:YTMUOfflinePlayerDidProgress object:nil];
    [center addObserver:self selector:@selector(didBecomeActive) name:UIApplicationDidBecomeActiveNotification object:nil];
}

+ (void)didBecomeActive {
    isStopped = NO;
    [self update];
}

+ (void)update {
    YTMUOfflinePlayer *player = [YTMUOfflinePlayer sharedInstance];
    if (![YTMUNowLyrics isOn:YTMULyricsInLiveActivity] || !player.isActive) {
        [self end];
        return;
    }

    BOOL isShown = taskIdentifier || isOwnShown;
    if (!player.isPlaying) {
        if (isShown && !pauseTimer) pauseTimer = [NSTimer scheduledTimerWithTimeInterval:kPauseTime repeats:NO block:^(NSTimer *timer) {
            [self end];
        }];
    } else {
        [pauseTimer invalidate];
        pauseTimer = nil;
    }

    if (!isShown) {
        // Both can only be started in the foreground
        BOOL canStart = player.isPlaying && YTMUNowLyrics.isAvailable && !isStopped && [UIApplication sharedApplication].applicationState == UIApplicationStateActive;
        if (canStart) [self begin];
        return;
    }
    [self updateText];
}

+ (void)begin {
    shownText = nil;
    taskIdentifier = [YTMULiveActivity submitTaskWithTitle:YTMUNowLyrics.line subtitle:[self subtitle] launchHandler:^(id<YTMUContinuedTask> newTask, NSString *identifier) {
        [self didStartTask:newTask identifier:identifier];
    }];
    if (taskIdentifier) return;
    if (![YTMULiveActivity bridge]) {
        isStopped = YES; // Not again for every line
        return;
    }

    isOwnShown = YES;
    [[NSUserDefaults standardUserDefaults] setBool:YES forKey:kActiveKey];
    [[YTMULiveActivity bridge] startLyricsWithStaleStatus:LOC(@"LYRICS_ACTIVITY_STALE") values:[self values]];
}

+ (void)didStartTask:(id<YTMUContinuedTask>)newTask identifier:(NSString *)identifier {
    if (![identifier isEqualToString:taskIdentifier]) { // Already ended
        [newTask setTaskCompletedWithSuccess:YES];
        return;
    }
    task = newTask;
    task.expirationHandler = ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            if (![identifier isEqualToString:taskIdentifier]) return;
            isStopped = YES;
            [self end];
        });
    };
    [self updateProgress];
    [self updateText];
}

// Of the whole queue, because the system may end a task that goes backwards
+ (void)updateProgress {
    if (!task) return;
    YTMUOfflinePlayer *player = [YTMUOfflinePlayer sharedInstance];
    NSArray *queue = player.queue;
    NSUInteger index = player.currentSong ? [queue indexOfObjectIdenticalTo:player.currentSong] : NSNotFound;
    if (index == NSNotFound) return;
    double part = player.duration > 0 ? MIN(player.currentTime / player.duration, 1) : 0;
    task.progress.totalUnitCount = queue.count * kUnitsPerSong;
    task.progress.completedUnitCount = MIN((index + part) * kUnitsPerSong, queue.count * kUnitsPerSong - 1);
}

// Furigana isn't possible there, but romaji instead of the next line
+ (NSString *)secondLine {
    return YTMUNowLyrics.showsRomaji ? YTMUNowLyrics.romaji ?: @"" : YTMUNowLyrics.nextLine;
}

+ (NSString *)subtitle {
    NSString *line = [self secondLine];
    return line.length > 0 ? line : @" ";
}

+ (NSDictionary *)values {
    // It is marked as outdated if the next line doesn't come
    NSTimeInterval time = YTMUNowLyrics.timeUntilNextLine;
    return @{@"line": YTMUNowLyrics.line, @"next": [self secondLine], @"staleAfter": @(time > 0 ? time + 20 : 600)};
}

+ (void)updateText {
    NSString *text = [NSString stringWithFormat:@"%@\n%@", YTMUNowLyrics.line, [self secondLine]];
    if ([text isEqualToString:shownText]) return;

    if (task) {
        [task updateTitle:YTMUNowLyrics.line subtitle:[self subtitle]];
        shownText = text;
    } else if (isOwnShown) {
        shownText = text;
        // Improves the chance that iOS accepts it in the background
        UIApplication *application = [UIApplication sharedApplication];
        __block UIBackgroundTaskIdentifier backgroundTask = [application beginBackgroundTaskWithExpirationHandler:^{
            [application endBackgroundTask:backgroundTask];
            backgroundTask = UIBackgroundTaskInvalid;
        }];
        [[YTMULiveActivity bridge] updateLyricsWithValues:[self values]];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (backgroundTask == UIBackgroundTaskInvalid) return;
            [application endBackgroundTask:backgroundTask];
            backgroundTask = UIBackgroundTaskInvalid;
        });
    }
}

+ (void)end {
    [pauseTimer invalidate];
    pauseTimer = nil;
    shownText = nil;

    id<YTMUContinuedTask> endedTask = task;
    task = nil;
    taskIdentifier = nil;
    [endedTask setTaskCompletedWithSuccess:YES];

    if (!isOwnShown) return;
    isOwnShown = NO;
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:kActiveKey];
    [[YTMULiveActivity bridge] endLyrics];
}

@end
