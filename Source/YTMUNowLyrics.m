#import "YTMUNowLyrics.h"
#import "YTMUDelay.h"
#import "YTMULyrics.h"
#import "YTMULyricsLineView.h"
#import "YTMULyricsPicture.h"
#import "YTMUOfflinePlayer.h"
#import "YTMUAutoDownloader.h"
#import "Headers/Localization.h"

NSNotificationName const YTMUNowLyricsDidChange = @"YTMUNowLyricsDidChange";

static NSString *const kSettingsKey = @"YTMUltimateNowLyrics";
static NSString *const kPause = @"♪";

static YTMUOfflineSong *currentSong; // Also of the app, if it is saved
static NSString *appVideoID; // nil while the offline player is active
static BOOL isAppVideoKnown; // Its lyrics were loaded or requested
static NSTimeInterval appTime;
static YTMULyricsSource *appSource;
static YTMULyricsResult appResult; // Of the last search
static BOOL isSearchingForApp;
static YTMULyrics *allLyrics; // Also without times
static YTMULyrics *nextLyrics; // While they are prepared
static YTMULyrics *lyrics;
static NSInteger currentIndex = -1;
static BOOL isNeededForTV;
static NSArray<YTMUJapaneseWord *> *currentWords; // Only read once they are needed

@implementation YTMUNowLyrics

+ (void)start {
    static BOOL isStarted; // Not dispatch_once, the notification of the first song may lead here again
    if (isStarted) return;
    isStarted = YES;
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(playerDidChange) name:YTMUOfflinePlayerDidChange object:nil];
    [center addObserver:self selector:@selector(updateLine) name:YTMUOfflinePlayerDidProgress object:nil];
    [center addObserver:self selector:@selector(didSaveLyrics:) name:YTMULyricsDidSave object:nil];
    [center addObserver:self selector:@selector(lyricsDidMove:) name:YTMULyricsDidMove object:nil];
    [center addObserver:self selector:@selector(japaneseDidChange) name:YTMUJapaneseDidChange object:nil];
    [YTMULyricsPicture start];
    [self playerDidChange];
}

+ (NSString *)keyOfOption:(YTMULyricsOption)option {
    return @[@"player", @"pictureInPicture"][option];
}

+ (BOOL)isOn:(YTMULyricsOption)option {
    return [[[NSUserDefaults standardUserDefaults] dictionaryForKey:kSettingsKey][[self keyOfOption:option]] boolValue];
}

+ (void)setOption:(YTMULyricsOption)option isOn:(BOOL)isOn {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary *settings = [NSMutableDictionary dictionaryWithDictionary:[defaults dictionaryForKey:kSettingsKey]];
    settings[[self keyOfOption:option]] = @(isOn);
    [defaults setObject:settings forKey:kSettingsKey];
    [self playerDidChange];
    [self didChange];
}

+ (BOOL)isNeeded {
    return isNeededForTV || [self isOn:YTMULyricsInPlayer] || [self isOn:YTMULyricsInPictureInPicture];
}

+ (void)setIsNeededForTV:(BOOL)isNeeded {
    if (isNeeded == isNeededForTV) return;
    isNeededForTV = isNeeded;
    [self playerDidChange];
}

+ (void)didChange {
    [[NSNotificationCenter defaultCenter] postNotificationName:YTMUNowLyricsDidChange object:nil];
}

+ (void)playerDidChange {
    YTMUOfflinePlayer *player = [YTMUOfflinePlayer sharedInstance];
    if (appVideoID && !player.isActive) return;
    YTMUOfflineSong *song = player.isActive && [self isNeeded] ? player.currentSong : nil;
    if (song == currentSong && !appVideoID) return;
    appVideoID = nil;
    [self setSong:song];
}

+ (void)setSong:(YTMUOfflineSong *)song {
    currentSong = song;
    [self setLyrics:song ? [YTMULyrics savedForSong:song] : nil];
    // They are shown once they are saved
    if (!song || ![YTMULyrics shouldFetchForSong:song]) return;
    isSearchingForApp = YES;
    [YTMULyrics fetchForSong:song completion:^(YTMULyricsResult result) {
        if (song == currentSong) [self didSearchForApp:result];
    }];
}

+ (void)updateForApp {
    YTMUAutoDownloader *app = [YTMUAutoDownloader sharedInstance];
    NSString *videoID = app.openVideoID;
    if (videoID.length == 0 || [YTMUOfflinePlayer sharedInstance].isActive) return;

    if (![videoID isEqualToString:appVideoID]) {
        appVideoID = [videoID copy];
        isAppVideoKnown = NO;
        appTime = 0;
        appSource = nil;
        isSearchingForApp = YES;
        [self setSong:nil];
    }
    [app getOpenSong:^(NSString *title, NSString *artist, NSString *coverURL, NSTimeInterval time, NSTimeInterval duration) {
        appTime = time;
        if (!isAppVideoKnown && duration > 0) {
            isAppVideoKnown = YES;
            [self loadVideoID:videoID title:title artist:artist duration:duration];
        }
        [self updateLine];
    }];
}

+ (void)loadVideoID:(NSString *)videoID title:(NSString *)title artist:(NSString *)artist duration:(NSTimeInterval)duration {
    YTMUOfflineSong *savedSong = [[YTMUAutoDownloader sharedInstance] savedSongForVideoID:videoID title:title artist:artist];
    isSearchingForApp = NO;
    appResult = YTMULyricsNotFound; // Also if they were searched before
    if (savedSong) {
        appSource = [YTMULyricsSource sourceForSong:savedSong];
        return [self setSong:savedSong];
    }

    appSource = [YTMULyricsSource sourceForVideoID:videoID artist:artist title:title duration:duration];
    YTMULyrics *cachedLyrics = [YTMULyrics cachedForVideoID:videoID];
    if (cachedLyrics) return [self setLyrics:cachedLyrics];
    isSearchingForApp = YES;
    [YTMULyrics fetchForAppSource:appSource completion:^(YTMULyricsResult result) { // They are shown once they are saved
        if ([videoID isEqualToString:appVideoID] && !currentSong) [self didSearchForApp:result];
    }];
}

+ (void)didSearchForApp:(YTMULyricsResult)result {
    isSearchingForApp = NO;
    appResult = result;
}

+ (void)retryForApp {
    if (!isSearchingForApp && !allLyrics && !nextLyrics && appResult == YTMULyricsFailed) isAppVideoKnown = NO;
}

+ (NSString *)statusOfApp {
    if (allLyrics) return nil;
    return LOC(isSearchingForApp || nextLyrics || !appVideoID ? @"LYRICS_SEARCHING" : appResult == YTMULyricsFailed ? @"LYRICS_FAILED" : @"LYRICS_NOT_FOUND");
}

+ (YTMULyricsSource *)sourceOfApp {
    return appVideoID ? appSource : nil;
}

+ (void)didSaveLyrics:(NSNotification *)notification {
    if (currentSong) {
        if ([notification.object isEqual:currentSong.name]) [self setLyrics:[YTMULyrics savedForSong:currentSong]];
    } else if ([notification.object isEqual:appVideoID]) {
        [self setLyrics:[YTMULyrics cachedForVideoID:appVideoID]];
    }
}

+ (void)lyricsDidMove:(NSNotification *)notification {
    if (allLyrics) [self setLyrics:notification.object == allLyrics ? allLyrics : [allLyrics reloaded]];
}

// The readings are part of the lyrics
+ (void)japaneseDidChange {
    if (allLyrics) [self setLyrics:[allLyrics reloaded]];
}

+ (YTMULyrics *)lyricsOfApp {
    return appVideoID ? allLyrics : nil;
}

// The ones before stay until they are prepared
+ (void)setLyrics:(YTMULyrics *)newLyrics {
    nextLyrics = newLyrics;
    if (!newLyrics) return [self showLyrics:nil];
    [newLyrics prepare:^{
        if (nextLyrics == newLyrics) [self showLyrics:newLyrics];
    }];
}

+ (void)showLyrics:(YTMULyrics *)newLyrics {
    nextLyrics = nil;
    currentWords = nil;
    allLyrics = newLyrics.lines.count > 0 ? newLyrics : nil;
    lyrics = newLyrics.isSynced && newLyrics.lines.count > 0 ? newLyrics : nil;
    currentIndex = [self indexNow];
    [self didChange];
}

+ (NSInteger)indexWithDelay:(NSTimeInterval)delay {
    // Early looks better than late, same as in YTMULyricsView
    return lyrics ? [lyrics lineIndexAtTime:(appVideoID ? appTime : [YTMUOfflinePlayer sharedInstance].currentTime) - delay + 0.25] : -1;
}

+ (NSInteger)indexNow {
    return [self indexWithDelay:YTMUDelay.delay];
}

// Its picture is as late as its sound
+ (NSInteger)lineOnTV {
    return [self indexWithDelay:0];
}

+ (YTMULyrics *)syncedLyrics {
    return lyrics;
}

+ (void)updateLine {
    if (!lyrics || nextLyrics) return;
    NSInteger index = [self indexNow];
    if (index == currentIndex) return;
    currentIndex = index;
    currentWords = nil;
    [self didChange];
}

+ (BOOL)isAvailable {
    return lyrics != nil;
}

+ (NSString *)textAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)lyrics.lines.count) return @"";
    return [lyrics.lines[index].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
}

+ (NSString *)line {
    NSString *line = [self textAtIndex:currentIndex];
    return line.length > 0 ? line : kPause;
}

+ (BOOL)showsFurigana {
    return lyrics.isJapanese && YTMUJapanese.showsFurigana;
}

+ (BOOL)showsRomaji {
    return lyrics.isJapanese && YTMUJapanese.showsRomaji;
}

+ (BOOL)isPauseAtLine:(NSInteger)line {
    return [self textAtIndex:line].length == 0;
}

+ (NSArray<YTMUJapaneseWord *> *)wordsOfLine:(NSInteger)line {
    return [self isPauseAtLine:line] ? [YTMUJapanese wordsOfLine:kPause readings:nil single:nil] : [lyrics wordsOfLine:line];
}

+ (NSArray<YTMUJapaneseWord *> *)words {
    if (!currentWords) currentWords = [self wordsOfLine:currentIndex];
    return currentWords;
}

+ (NSString *)romaji {
    return self.showsRomaji ? [YTMUJapanese romajiOfWords:[self words] line:self.line] : nil;
}

+ (void)setUpLineView:(YTMULyricsLineView *)view {
    if (self.showsFurigana || self.showsRomaji) {
        view.words = [self words];
        view.romaji = self.romaji;
    } else {
        [view setText:self.line];
    }
    view.showsFurigana = self.showsFurigana;
    [view setNeedsDisplay];
}

+ (void)setUpLineView:(YTMULyricsLineView *)view line:(NSInteger)line {
    NSString *text = [self isPauseAtLine:line] ? kPause : [self textAtIndex:line];
    if (self.showsFurigana || self.showsRomaji) {
        NSArray<YTMUJapaneseWord *> *words = [self wordsOfLine:line];
        view.words = words;
        view.romaji = self.showsRomaji && ![self isPauseAtLine:line] ? [lyrics romajiOfLine:line] : nil;
    } else {
        [view setText:text];
    }
    view.showsFurigana = self.showsFurigana;
}

@end
