#import "YTMUOfflinePlayer.h"
#import "YTMUMediaControl.h"
#import "YTMUAutoDownloader.h"
#import "YTMUPlaylistDownloader.h"

NSString *const YTMUOfflinePlayerDidChange = @"YTMUOfflinePlayerDidChange";
NSString *const YTMUOfflinePlayerDidProgress = @"YTMUOfflinePlayerDidProgress";

static NSString *const kSettingsKey = @"YTMUltimateOfflinePlayer";
static BOOL isOfflineActive;

static NSInteger setting(NSString *key) {
    return [[[NSUserDefaults standardUserDefaults] dictionaryForKey:kSettingsKey][key] integerValue];
}

static void saveSetting(NSString *key, NSInteger value) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary *settings = [NSMutableDictionary dictionaryWithDictionary:[defaults dictionaryForKey:kSettingsKey]];
    settings[key] = @(value);
    [defaults setObject:settings forKey:kSettingsKey];
}

static NSURL *downloadsURL() {
    NSURL *documentsURL = [[[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask] lastObject];
    return [documentsURL URLByAppendingPathComponent:@"YTMusicUltimate"];
}

@implementation YTMUOfflineSong

- (NSString *)name {
    return self.fileName.stringByDeletingPathExtension;
}

- (NSString *)title {
    NSRange separator = [self.name rangeOfString:@" - "];
    return separator.location == NSNotFound ? self.name : [self.name substringFromIndex:NSMaxRange(separator)];
}

- (NSString *)artist {
    NSRange separator = [self.name rangeOfString:@" - "];
    return separator.location == NSNotFound ? @"" : [self.name substringToIndex:separator.location];
}

- (NSURL *)audioURL {
    return [downloadsURL() URLByAppendingPathComponent:self.fileName];
}

- (NSURL *)coverURL {
    return [downloadsURL() URLByAppendingPathComponent:[self.name stringByAppendingString:@".png"]];
}

- (UIImage *)loadCover {
    return [UIImage imageWithContentsOfFile:self.coverURL.path];
}

@end

@interface YTMUOfflinePlayer ()
@property (nonatomic, strong) AVPlayer *player;
@property (nonatomic, readwrite) BOOL isPlaying;
@property (nonatomic, readwrite, strong) YTMUOfflineSong *currentSong;
@property (nonatomic, strong) NSMutableArray<YTMUOfflineSong *> *songs; // In playing order
@property (nonatomic, copy) NSArray<YTMUOfflineSong *> *unshuffledSongs;
@property (nonatomic) NSUInteger failuresInARow;
@property (nonatomic) BOOL shouldResume;
@property (nonatomic, strong) MPMediaItemArtwork *artwork;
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

+ (void)appWillPlay {
    // Playlist downloads open songs as well, but nothing gets played
    if (!isOfflineActive || [[YTMUAutoDownloader sharedInstance] mutedStateForState:NO]) return;

    if ([NSThread isMainThread]) {
        [[self sharedInstance] deactivate];
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            [[self sharedInstance] deactivate];
        });
    }
}

- (void)setUp {
    self.songs = [NSMutableArray array];
    self.player = [[AVPlayer alloc] init];
    self.player.actionAtItemEnd = AVPlayerActionAtItemEndPause;

    __weak YTMUOfflinePlayer *weakSelf = self;
    [self.player addPeriodicTimeObserverForInterval:CMTimeMakeWithSeconds(0.5, 600) queue:dispatch_get_main_queue() usingBlock:^(CMTime time) {
        [weakSelf didProgress];
    }];

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(didFinishItem:) name:AVPlayerItemDidPlayToEndTimeNotification object:nil];
    [center addObserver:self selector:@selector(didFailItem:) name:AVPlayerItemFailedToPlayToEndTimeNotification object:nil];
    [center addObserver:self selector:@selector(didInterrupt:) name:AVAudioSessionInterruptionNotification object:nil];
    [center addObserver:self selector:@selector(didChangeRoute:) name:AVAudioSessionRouteChangeNotification object:nil];
}

#pragma mark - Saved songs

+ (NSArray<YTMUOfflineSong *> *)savedSongs {
    NSArray<NSURL *> *files = [[NSFileManager defaultManager] contentsOfDirectoryAtURL:downloadsURL() includingPropertiesForKeys:@[NSURLCreationDateKey] options:0 error:nil];
    NSMutableArray<YTMUOfflineSong *> *songs = [NSMutableArray array];

    for (NSURL *file in files) {
        NSString *extension = file.pathExtension.lowercaseString;
        if (![extension isEqualToString:@"m4a"] && ![extension isEqualToString:@"mp3"]) continue;

        NSDate *date;
        [file getResourceValue:&date forKey:NSURLCreationDateKey error:nil];

        YTMUOfflineSong *song = [[YTMUOfflineSong alloc] init];
        song.fileName = file.lastPathComponent;
        song.date = date ?: [NSDate distantPast];
        [songs addObject:song];
    }

    YTMUOfflineSort sort = [self sharedInstance].sort;
    [songs sortUsingComparator:^NSComparisonResult(YTMUOfflineSong *a, YTMUOfflineSong *b) {
        NSComparisonResult result = NSOrderedSame;
        if (sort == YTMUOfflineSortNewest) result = [b.date compare:a.date];
        if (sort == YTMUOfflineSortOldest) result = [a.date compare:b.date];
        if (sort == YTMUOfflineSortArtist) result = [a.artist localizedStandardCompare:b.artist];
        if (result == NSOrderedSame) result = [a.title localizedStandardCompare:b.title];
        return result == NSOrderedSame ? [a.fileName compare:b.fileName] : result;
    }];
    return songs;
}

- (YTMUOfflineSort)sort {
    return setting(@"sort");
}

- (void)setSort:(YTMUOfflineSort)sort {
    saveSetting(@"sort", sort);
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

    self.unshuffledSongs = songs;
    self.songs = [songs mutableCopy];
    self.currentSong = songs[index];
    if (self.isShuffled) [self shuffle];
    self.failuresInARow = 0;
    [self loadCurrentSong];
    [self play];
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

- (void)didRenameFile:(NSString *)fileName to:(NSString *)newFileName {
    for (YTMUOfflineSong *song in self.songs) {
        if ([song.fileName isEqualToString:fileName]) song.fileName = newFileName;
    }
    [self didChange];
}

- (void)didRemoveFile:(NSString *)fileName {
    NSPredicate *isKept = [NSPredicate predicateWithBlock:^BOOL(YTMUOfflineSong *song, NSDictionary *bindings) {
        return fileName && ![song.fileName isEqualToString:fileName];
    }];
    BOOL isCurrent = self.currentSong && ![isKept evaluateWithObject:self.currentSong];
    NSUInteger index = [self currentIndex];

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
    return isOfflineActive;
}

- (void)loadCurrentSong {
    [self.player replaceCurrentItemWithPlayerItem:[AVPlayerItem playerItemWithURL:self.currentSong.audioURL]];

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
    [self.player play];
    [self didChange];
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

- (void)seekToTime:(NSTimeInterval)time {
    [self.player seekToTime:CMTimeMakeWithSeconds(MAX(0, time), 600) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL finished) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self updateNowPlayingInfo];
            [self didProgress];
        });
    }];
}

- (NSTimeInterval)currentTime {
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

    [[NSNotificationCenter defaultCenter] postNotificationName:YTMUOfflinePlayerDidProgress object:self];
}

- (void)didChange {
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
