#import "YTMUOfflinePlayer.h"
#import "YTMUMediaControl.h"
#import "YTMUAutoDownloader.h"
#import "YTMUPlaylistDownloader.h"
#import "YTMUOfflineMode.h"
#import "YTMUVocals.h"

NSString *const YTMUOfflinePlayerDidChange = @"YTMUOfflinePlayerDidChange";
NSString *const YTMUOfflinePlayerDidProgress = @"YTMUOfflinePlayerDidProgress";

static NSString *const kSettingsKey = @"YTMUltimateOfflinePlayer";
static NSString *const kQueueKey = @"YTMUltimateOfflineQueue";
static NSString *const kLastKey = @"YTMUltimateOfflineLast";
static const NSTimeInterval kSaveInterval = 5;
static const void *kStatusContext = &kStatusContext;
static BOOL isOfflineActive;
static BOOL isStandby; // Shown with a song, but the app still has the audio session and the buttons of iOS

static NSInteger setting(NSString *key) {
    return [[[NSUserDefaults standardUserDefaults] dictionaryForKey:kSettingsKey][key] integerValue];
}

static void saveSetting(NSString *key, NSInteger value) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary *settings = [NSMutableDictionary dictionaryWithDictionary:[defaults dictionaryForKey:kSettingsKey]];
    settings[key] = @(value);
    [defaults setObject:settings forKey:kSettingsKey];
}

@interface YTMUOfflinePlayer ()
@property (nonatomic, strong) AVPlayer *player;
@property (nonatomic, readwrite) BOOL isPlaying;
@property (nonatomic, readwrite, strong) YTMUOfflineSong *currentSong;
@property (nonatomic, strong) NSMutableArray<YTMUOfflineSong *> *songs; // In playing order
@property (nonatomic, copy) NSArray<YTMUOfflineSong *> *unshuffledSongs;
@property (nonatomic) NSUInteger failuresInARow;
@property (nonatomic) BOOL shouldResume;
@property (nonatomic, strong) MPMediaItemArtwork *artwork;
@property (nonatomic) NSTimeInterval pendingTime; // A file can't seek until it is loaded
@property (nonatomic) BOOL isReplacement; // Only shown because there is no connection
@property (nonatomic, copy) NSArray *savedQueue;
@property (nonatomic, copy) NSDictionary *savedLast;
@end

@implementation YTMUOfflinePlayer

+ (instancetype)sharedInstance {
    static YTMUOfflinePlayer *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
        [instance setUp];
    });
    return instance;
}

+ (BOOL)appShouldPlay:(BOOL)isMuted {
    // Playlist downloads open songs as well, but nothing gets played
    if (!isOfflineActive && !isStandby) return YES;
    if (isMuted || [[YTMUAutoDownloader sharedInstance] mutedStateForState:NO]) return YES;
    if (YTMUOfflineMode.isOffline) return NO;

    if ([NSThread isMainThread]) {
        [[self sharedInstance] deactivate];
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            [[self sharedInstance] deactivate];
        });
    }
    return YES;
}

- (void)setUp {
    self.songs = [NSMutableArray array];
    self.player = [[AVPlayer alloc] init];
    self.player.actionAtItemEnd = AVPlayerActionAtItemEndPause;
    self.player.allowsExternalPlayback = NO; // With AirPlay, the vocals can only be lowered on the phone

    __weak YTMUOfflinePlayer *weakSelf = self;
    [self.player addPeriodicTimeObserverForInterval:CMTimeMakeWithSeconds(0.25, 600) queue:dispatch_get_main_queue() usingBlock:^(CMTime time) {
        [weakSelf didProgress];
    }];

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(didFinishItem:) name:AVPlayerItemDidPlayToEndTimeNotification object:nil];
    [center addObserver:self selector:@selector(didFailItem:) name:AVPlayerItemFailedToPlayToEndTimeNotification object:nil];
    [center addObserver:self selector:@selector(didInterrupt:) name:AVAudioSessionInterruptionNotification object:nil];
    [center addObserver:self selector:@selector(didChangeRoute:) name:AVAudioSessionRouteChangeNotification object:nil];
    [center addObserver:self selector:@selector(saveLast) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [center addObserver:self selector:@selector(saveLast) name:UIApplicationWillTerminateNotification object:nil];
    [self.player addObserver:self forKeyPath:@"currentItem.status" options:0 context:(void *)kStatusContext];
    [self loadLast];
}

#pragma mark - Last song

- (void)saveQueue {
    if (!self.currentSong) return;
    NSArray *queue = @[[self.songs valueForKey:@"path"], [self.unshuffledSongs valueForKey:@"path"] ?: @[]];
    if ([queue isEqualToArray:self.savedQueue]) return;
    self.savedQueue = queue;
    [[NSUserDefaults standardUserDefaults] setObject:queue forKey:kQueueKey];
}

- (void)saveLast {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if (!self.currentSong) {
        self.savedLast = nil;
        [defaults removeObjectForKey:kLastKey];
        return;
    }
    BOOL isLast = isOfflineActive || (isStandby && !self.isReplacement);
    NSDictionary *last = @{@"path": self.currentSong.path, @"time": @(self.currentTime), @"isLast": @(isLast)};
    if ([last isEqualToDictionary:self.savedLast]) return;
    self.savedLast = last;
    [defaults setObject:last forKey:kLastKey];
}

- (void)loadLast {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSDictionary *last = [defaults dictionaryForKey:kLastKey];
    NSArray *queue = [defaults arrayForKey:kQueueKey];
    if (![last[@"path"] isKindOfClass:[NSString class]]) return;

    // Both queues need the same objects
    NSMutableDictionary<NSString *, YTMUOfflineSong *> *songs = [NSMutableDictionary dictionary];
    NSMutableArray<NSMutableArray<YTMUOfflineSong *> *> *queues = [NSMutableArray array];
    for (NSArray<NSString *> *paths in queue.count == 2 ? queue : @[@[last[@"path"]], @[last[@"path"]]]) {
        NSMutableArray<YTMUOfflineSong *> *queueSongs = [NSMutableArray array];
        for (NSString *path in paths) {
            YTMUOfflineSong *song = songs[path];
            if (!song) {
                song = [[YTMUOfflineSong alloc] init];
                song.path = path;
                if (![[NSFileManager defaultManager] fileExistsAtPath:song.audioURL.path]) continue;
                songs[path] = song;
            }
            [queueSongs addObject:song];
        }
        [queues addObject:queueSongs];
    }

    YTMUOfflineSong *song = songs[last[@"path"]];
    if (!song || ![queues[0] containsObject:song]) return;
    self.savedQueue = queue;
    self.savedLast = last;
    self.songs = queues[0];
    self.unshuffledSongs = queues[1];
    self.currentSong = song;
    [self loadCurrentSong];
    [self seekToTime:[last[@"time"] doubleValue]];
}

- (void)showWithoutPlaying:(BOOL)isReplacement {
    if (!self.currentSong || isOfflineActive || isStandby) return;
    isStandby = YES;
    self.isReplacement = isReplacement;
    [self didChange];
}

- (void)restore {
    BOOL isLast = [self.savedLast[@"isLast"] boolValue];
    if (isLast || YTMUOfflineMode.isOffline) [self showWithoutPlaying:!isLast];
}

- (BOOL)takeOverFromApp {
    YTMUAutoDownloader *app = [YTMUAutoDownloader sharedInstance];
    // Nothing of a playlist download is meant to be heard
    if (self.isActive || [YTMUPlaylistDownloader sharedInstance].isRunning || [app mutedStateForState:NO]) return NO;

    BOOL wasPlaying = app.isAppPlaying;
    NSTimeInterval time = app.appTime;
    YTMUOfflineSong *savedSong = [app savedSongOfApp];
    if (!savedSong) {
        [app pauseApp];
        [self showWithoutPlaying:YES];
        return NO;
    }

    // Followed by the rest of its folder, as if it was opened there
    NSArray<YTMUOfflineSong *> *songs = [YTMUOfflineLibrary songsInFolder:savedSong.folder];
    NSUInteger index = [songs indexOfObjectPassingTest:^BOOL(YTMUOfflineSong *song, NSUInteger i, BOOL *stop) {
        return [song.path isEqualToString:savedSong.path];
    }];
    [self setSongs:index == NSNotFound ? @[savedSong] : songs current:index == NSNotFound ? 0 : index];
    [self seekToTime:time];
    if (wasPlaying) {
        [self play]; // Also pauses the app
    } else {
        [app pauseApp];
        [self showWithoutPlaying:NO];
    }
    return YES;
}

- (void)returnToApp {
    if (isStandby && self.isReplacement) [self deactivate];
}

#pragma mark - Queue

- (NSArray<YTMUOfflineSong *> *)queue {
    return [self.songs copy];
}

- (NSUInteger)currentIndex {
    return self.currentSong ? [self.songs indexOfObjectIdenticalTo:self.currentSong] : NSNotFound;
}

- (void)playSongs:(NSArray<YTMUOfflineSong *> *)songs startingAt:(NSUInteger)index {
    if (index >= songs.count) return;
    [self setSongs:songs current:index];
    [self play];
}

- (void)setSongs:(NSArray<YTMUOfflineSong *> *)songs current:(NSUInteger)index {
    self.unshuffledSongs = songs;
    self.songs = [songs mutableCopy];
    self.currentSong = songs[index];
    if (self.isShuffled) [self shuffle];
    self.failuresInARow = 0;
    [self loadCurrentSong];
}

- (void)playQueueIndex:(NSUInteger)index {
    if (index >= self.songs.count) return;
    self.currentSong = self.songs[index];
    [self loadCurrentSong];
    [self play];
}

- (void)moveSongFromIndex:(NSUInteger)from toIndex:(NSUInteger)to {
    if (from >= self.songs.count || to >= self.songs.count) return;
    YTMUOfflineSong *song = self.songs[from];
    [self.songs removeObjectAtIndex:from];
    [self.songs insertObject:song atIndex:to];
    if (!self.isShuffled) self.unshuffledSongs = self.songs;
    [self didChange];
}

// The current song comes first, followed by all others in random order
- (void)shuffle {
    if (!self.currentSong) return;
    [self.songs removeObjectIdenticalTo:self.currentSong];
    for (NSUInteger i = self.songs.count; i > 1; i--) {
        [self.songs exchangeObjectAtIndex:i - 1 withObjectAtIndex:arc4random_uniform((uint32_t)i)];
    }
    [self.songs insertObject:self.currentSong atIndex:0];
}

- (BOOL)isShuffled {
    return setting(@"shuffle") != 0;
}

- (void)setIsShuffled:(BOOL)isShuffled {
    if (self.isShuffled == isShuffled) return;
    saveSetting(@"shuffle", isShuffled);

    if (isShuffled) {
        [self shuffle];
    } else if (self.unshuffledSongs) {
        self.songs = [self.unshuffledSongs mutableCopy];
    }
    [self didChange];
}

- (YTMUOfflineRepeat)repeatMode {
    return setting(@"repeat");
}

- (void)setRepeatMode:(YTMUOfflineRepeat)repeatMode {
    saveSetting(@"repeat", repeatMode);
    [self didChange];
}

- (void)didMovePaths:(NSDictionary<NSString *, NSString *> *)paths {
    if (paths.count == 0) return;
    BOOL isCurrentMoved = self.currentSong && paths[self.currentSong.path];

    // The queues may have different objects for the same song
    NSMutableSet<YTMUOfflineSong *> *songs = [NSMutableSet setWithArray:self.songs];
    [songs addObjectsFromArray:self.unshuffledSongs ?: @[]];
    for (YTMUOfflineSong *song in songs) {
        NSString *path = paths[song.path];
        if (path) song.path = path;
    }

    // The player would keep reading the old file
    if (isCurrentMoved) {
        NSTimeInterval time = self.currentTime;
        [self loadCurrentSong];
        [self seekToTime:time];
        [self startPlayer];
    }
    [self didChange];
}

- (void)didRemovePaths:(NSSet<NSString *> *)paths {
    if (paths.count == 0) return;
    NSPredicate *isKept = [NSPredicate predicateWithBlock:^BOOL(YTMUOfflineSong *song, NSDictionary *bindings) {
        return ![paths containsObject:song.path];
    }];
    BOOL isCurrent = self.currentSong && ![isKept evaluateWithObject:self.currentSong];
    NSUInteger index = 0; // Number of kept songs before the current one
    for (YTMUOfflineSong *song in self.songs) {
        if (song == self.currentSong) break;
        if ([isKept evaluateWithObject:song]) index++;
    }

    [self.songs filterUsingPredicate:isKept];
    self.unshuffledSongs = [self.unshuffledSongs filteredArrayUsingPredicate:isKept];

    if (isCurrent) {
        BOOL wasPlaying = self.isPlaying;
        self.currentSong = self.songs.count > 0 ? self.songs[index % self.songs.count] : nil;
        if (!self.currentSong) {
            [self deactivate];
            [self.player replaceCurrentItemWithPlayerItem:nil];
        } else {
            [self loadCurrentSong];
            if (wasPlaying) [self play];
        }
    }
    [self didChange];
}

#pragma mark - Playing

- (BOOL)isActive {
    return (isOfflineActive || isStandby) && self.currentSong;
}

- (void)loadCurrentSong {
    self.pendingTime = 0;
    AVPlayerItem *item = [AVPlayerItem playerItemWithURL:self.currentSong.audioURL];
    [YTMUVocals setItem:item];
    [self.player replaceCurrentItemWithPlayerItem:item];

    UIImage *cover = [self.currentSong loadCover];
    self.artwork = nil;
    if (cover.size.width > 0 && cover.size.height > 0) {
        self.artwork = [[MPMediaItemArtwork alloc] initWithBoundsSize:cover.size requestHandler:^UIImage *(CGSize size) {
            return cover;
        }];
    }
}

- (void)play {
    // A playlist download needs the audio session, and is meant to be silent
    if (!self.currentSong || [YTMUPlaylistDownloader sharedInstance].isRunning) return;

    // First, so that pausing the app's player doesn't deactivate the session
    [YTMUMediaControl takeSessionWithOptions:0];

    isStandby = NO;
    if (!isOfflineActive) {
        isOfflineActive = YES;
        [[YTMUAutoDownloader sharedInstance] pauseApp];

        __weak YTMUOfflinePlayer *weakSelf = self;
        [YTMUMediaControl takeRemoteCommands:@{
            @"playCommand": ^(MPRemoteCommandEvent *event) { [weakSelf play]; },
            @"pauseCommand": ^(MPRemoteCommandEvent *event) { [weakSelf pause]; },
            @"togglePlayPauseCommand": ^(MPRemoteCommandEvent *event) { [weakSelf togglePlaying]; },
            @"nextTrackCommand": ^(MPRemoteCommandEvent *event) { [weakSelf playNext]; },
            @"previousTrackCommand": ^(MPRemoteCommandEvent *event) { [weakSelf playPrevious]; },
            @"changePlaybackPositionCommand": ^(MPRemoteCommandEvent *event) {
                [weakSelf seekToTime:((MPChangePlaybackPositionCommandEvent *)event).positionTime];
            }
        }];
    }

    self.shouldResume = NO;
    self.isPlaying = YES;
    [self startPlayer];
    [self didChange];
}

// Not from the beginning if it is meant to go on from somewhere else
- (void)startPlayer {
    if (self.isPlaying && self.pendingTime <= 0) [self.player play];
}

- (void)pause {
    self.shouldResume = NO;
    self.isPlaying = NO;
    [self.player pause];
    [self didChange];
}

- (void)togglePlaying {
    self.isPlaying ? [self pause] : [self play];
}

- (void)deactivate {
    if (isStandby) {
        isStandby = NO;
        [self didChange];
    }
    if (!isOfflineActive) return;
    isOfflineActive = NO;
    [self pause];
    [YTMUMediaControl returnRemoteCommands];
    [YTMUMediaControl returnSession];
}

- (void)playNext {
    [self advanceAutomatically:NO];
}

- (void)advanceAutomatically:(BOOL)isAutomatic {
    NSUInteger index = [self currentIndex];
    if (index == NSNotFound) return;

    BOOL isLast = index + 1 >= self.songs.count;
    if (!isLast) {
        [self playQueueIndex:index + 1];
    } else if (!isAutomatic || self.repeatMode == YTMUOfflineRepeatAll) {
        [self playQueueIndex:0];
    } else {
        [self pause];
        [self seekToTime:0];
    }
}

- (void)playPrevious {
    NSUInteger index = [self currentIndex];
    if (index == NSNotFound) return;

    if (self.currentTime > 3 || index == 0) {
        [self seekToTime:0];
    } else {
        [self playQueueIndex:index - 1];
    }
}

- (void)playPreviousSong {
    NSUInteger index = [self currentIndex];
    if (index == NSNotFound) return;
    if (index == 0) {
        [self seekToTime:0];
    } else {
        [self playQueueIndex:index - 1];
    }
}

- (YTMUOfflineSong *)nextSong {
    NSUInteger index = [self currentIndex];
    return index == NSNotFound ? nil : self.songs[(index + 1) % self.songs.count];
}

- (YTMUOfflineSong *)previousSong {
    NSUInteger index = [self currentIndex];
    return index == NSNotFound || index == 0 ? nil : self.songs[index - 1];
}

- (void)seekToTime:(NSTimeInterval)time {
    if (self.player.currentItem && self.player.currentItem.status != AVPlayerItemStatusReadyToPlay) {
        self.pendingTime = MAX(0, time); // See didLoadItem
        [self startPlayer];
        return;
    }
    [self.player seekToTime:CMTimeMakeWithSeconds(MAX(0, time), 600) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL finished) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self updateNowPlayingInfo];
            [self didProgress];
        });
    }];
}

- (NSTimeInterval)currentTime {
    if (self.pendingTime > 0) return self.pendingTime;
    NSTimeInterval time = CMTimeGetSeconds(self.player.currentTime);
    return isfinite(time) && time > 0 ? time : 0;
}

- (NSTimeInterval)duration {
    AVPlayerItem *item = self.player.currentItem;
    if (item.status != AVPlayerItemStatusReadyToPlay) return 0;
    NSTimeInterval duration = CMTimeGetSeconds(item.duration);
    return isfinite(duration) && duration > 0 ? duration : 0;
}

#pragma mark - Events

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (context != kStatusContext) return [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
    dispatch_async(dispatch_get_main_queue(), ^{
        [self didLoadItem];
    });
}

- (void)didLoadItem {
    AVPlayerItem *item = self.player.currentItem;
    if (item.status != AVPlayerItemStatusReadyToPlay || self.pendingTime <= 0) return;
    NSTimeInterval duration = self.duration;
    NSTimeInterval time = duration > 0 && self.pendingTime > duration - 1 ? 0 : self.pendingTime;
    [self.player seekToTime:CMTimeMakeWithSeconds(time, 600) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL finished) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (item != self.player.currentItem) return;
            self.pendingTime = 0;
            [self startPlayer];
            [self updateNowPlayingInfo];
            [self didProgress];
        });
    }];
}

- (void)didFinishItem:(NSNotification *)notification {
    AVPlayerItem *item = notification.object;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!isOfflineActive || item != self.player.currentItem) return;

        if (self.repeatMode == YTMUOfflineRepeatOne) {
            [self seekToTime:0];
            [self play];
        } else {
            [self advanceAutomatically:YES];
        }
    });
}

- (void)didFailItem:(NSNotification *)notification {
    AVPlayerItem *item = notification.object;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (item == self.player.currentItem) [self skipFailedSong];
    });
}

- (void)skipFailedSong {
    if (!self.isPlaying) return;
    self.failuresInARow++;
    if (self.failuresInARow >= self.songs.count) {
        [self pause];
    } else {
        [self playNext];
    }
}

- (void)didProgress {
    AVPlayerItem *item = self.player.currentItem;
    if (item.status == AVPlayerItemStatusReadyToPlay && self.currentTime > 0) self.failuresInARow = 0;

    // The duration is not known yet when a song starts
    NSNumber *shownDuration = [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo[MPMediaItemPropertyPlaybackDuration];
    if (isOfflineActive && self.duration > 0 && fabs(shownDuration.doubleValue - self.duration) > 0.5) [self updateNowPlayingInfo];

    if (self.isActive && fabs(self.currentTime - [self.savedLast[@"time"] doubleValue]) >= kSaveInterval) [self saveLast];
    [[NSNotificationCenter defaultCenter] postNotificationName:YTMUOfflinePlayerDidProgress object:self];
}

- (void)didChange {
    [self saveQueue];
    [self saveLast];
    [self updateNowPlayingInfo];
    [[NSNotificationCenter defaultCenter] postNotificationName:YTMUOfflinePlayerDidChange object:self];

    // A damaged file never starts, so nothing else would notice
    AVPlayerItem *item = self.player.currentItem;
    if (!self.isPlaying || !item) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (item == self.player.currentItem && item.status == AVPlayerItemStatusFailed) [self skipFailedSong];
    });
}

- (void)updateNowPlayingInfo {
    if (!isOfflineActive || !self.currentSong) return;

    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    info[MPMediaItemPropertyTitle] = self.currentSong.title;
    info[MPMediaItemPropertyArtist] = self.currentSong.artist;
    info[MPMediaItemPropertyArtwork] = self.artwork;
    info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = @(self.currentTime);
    info[MPNowPlayingInfoPropertyPlaybackRate] = @(self.isPlaying ? 1.0 : 0.0);
    if (self.duration > 0) info[MPMediaItemPropertyPlaybackDuration] = @(self.duration);
    [YTMUMediaControl setNowPlayingInfo:info];
}

- (void)didInterrupt:(NSNotification *)notification {
    NSUInteger type = [notification.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue];
    NSUInteger options = [notification.userInfo[AVAudioSessionInterruptionOptionKey] unsignedIntegerValue];

    dispatch_async(dispatch_get_main_queue(), ^{
        if (!isOfflineActive) return;

        if (type == AVAudioSessionInterruptionTypeBegan) {
            BOOL wasPlaying = self.isPlaying;
            [self pause];
            self.shouldResume = wasPlaying;
        } else if (self.shouldResume && (options & AVAudioSessionInterruptionOptionShouldResume)) {
            [self play];
        }
    });
}

// Unplugged headphones
- (void)didChangeRoute:(NSNotification *)notification {
    if ([notification.userInfo[AVAudioSessionRouteChangeReasonKey] unsignedIntegerValue] != AVAudioSessionRouteChangeReasonOldDeviceUnavailable) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (isOfflineActive && self.isPlaying) [self pause];
    });
}

@end
