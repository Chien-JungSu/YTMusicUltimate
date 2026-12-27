#import "YTMUNowLyrics.h"
#import "YTMULyrics.h"
#import "YTMULyricsLineView.h"
#import "YTMULyricsPicture.h"
#import "YTMUOfflinePlayer.h"
#import "YTMUAutoDownloader.h"

NSNotificationName const YTMUNowLyricsDidChange = @"YTMUNowLyricsDidChange";

static NSString *const kSettingsKey = @"YTMUltimateNowLyrics";
static NSString *const kPause = @"♪";

static YTMUOfflineSong *currentSong; // Also of the app, if it is saved
static NSString *appVideoID; // nil while the offline player is active
static BOOL isAppVideoKnown; // Its lyrics were loaded or requested
static NSTimeInterval appTime;
static YTMULyrics *lyrics;
static NSInteger currentIndex = -1;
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
    return [self isOn:YTMULyricsInPlayer] || [self isOn:YTMULyricsInPictureInPicture];
}

+ (void)didChange {
    [[NSNotificationCenter defaultCenter] postNotificationName:YTMUNowLyricsDidChange object:nil];
}

+ (void)playerDidChange {
    YTMUOfflinePlayer *player = [YTMUOfflinePlayer sharedInstance];
    if (appVideoID && !player.isActive && [self isOn:YTMULyricsInPlayer]) return;
    YTMUOfflineSong *song = player.isActive && [self isNeeded] ? player.currentSong : nil;
    if (song == currentSong && !appVideoID) return;
    appVideoID = nil;
    [self setSong:song];
}

+ (void)setSong:(YTMUOfflineSong *)song {
    currentSong = song;
    [self setLyrics:song ? [YTMULyrics savedForSong:song] : nil];
    // They are shown once they are saved
    if (song && [YTMULyrics shouldFetchForSong:song]) [YTMULyrics fetchForSong:song completion:^(YTMULyricsResult result) {}];
}

+ (void)updateForApp {
    YTMUAutoDownloader *app = [YTMUAutoDownloader sharedInstance];
    NSString *videoID = app.appVideoID;
    if (videoID.length == 0 || [YTMUOfflinePlayer sharedInstance].isActive || ![self isOn:YTMULyricsInPlayer]) return;

    if (![videoID isEqualToString:appVideoID]) {
        appVideoID = [videoID copy];
        isAppVideoKnown = NO;
        appTime = 0;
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
    YTMUOfflineSong *savedSong = [[YTMUAutoDownloader sharedInstance] savedSongOfApp];
    if (savedSong) return [self setSong:savedSong];

    YTMULyrics *cachedLyrics = [YTMULyrics cachedForVideoID:videoID];
    if (cachedLyrics) return [self setLyrics:cachedLyrics];
    [YTMULyrics fetchForVideoID:videoID artist:artist title:title duration:duration completion:^(YTMULyricsResult result) {
        if (result == YTMULyricsFound && !currentSong && [videoID isEqualToString:appVideoID]) [self setLyrics:[YTMULyrics cachedForVideoID:videoID]];
    }];
}

+ (void)didSaveLyrics:(NSNotification *)notification {
    if (currentSong && [notification.object isEqual:currentSong.name]) [self setLyrics:[YTMULyrics savedForSong:currentSong]];
}

// The readings are part of the lyrics
+ (void)japaneseDidChange {
    if (currentSong) {
        [self setLyrics:[YTMULyrics savedForSong:currentSong]];
    } else if (appVideoID) {
        [self setLyrics:[YTMULyrics cachedForVideoID:appVideoID]];
    }
}

+ (void)setLyrics:(YTMULyrics *)newLyrics {
    currentWords = nil;
    lyrics = newLyrics.isSynced && newLyrics.lines.count > 0 ? newLyrics : nil;
    currentIndex = [self indexNow];
    [self didChange];
}

+ (NSInteger)indexNow {
    // Early looks better than late, same as in YTMULyricsView
    return lyrics ? [lyrics lineIndexAtTime:(appVideoID ? appTime : [YTMUOfflinePlayer sharedInstance].currentTime) + 0.25] : -1;
}

+ (void)updateLine {
    if (!lyrics) return;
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

+ (NSArray<YTMUJapaneseWord *> *)words {
    if (!currentWords) currentWords = [YTMUJapanese wordsOfLine:self.line readings:lyrics.readings];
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

@end
