#import "YTMULyrics.h"
#import "YTMUJapanese.h"
#import <AVFoundation/AVFoundation.h>

NSString *const YTMULyricsDidSave = @"YTMULyricsDidSave";

// Kana, han and hangul, which are written without spaces
#define CJK @"\\u2e80-\\u9fff\\uac00-\\ud7af\\uf900-\\ufaff"

// Lyrics of a version with another length would be shown at the wrong time
static const NSTimeInterval kMaxDifference = 3;

// Readings are lines like [ytmu-reading:運命=さだめ] in the lyrics, or in the settings for all songs
static NSString *const kReadingTag = @"[ytmu-reading:";
static NSString *const kReadingsKey = @"YTMUltimateLyricsReadings";

static NSMutableArray<YTMUOfflineSong *> *pendingSongs;
static NSUInteger foundCount;
static void (^downloadCompletion)(NSUInteger, BOOL);

@implementation YTMULyricsLine
@end

#pragma mark - Matching

static NSArray<NSString *> *matches(NSString *pattern, NSString *text) {
    NSRegularExpression *expression = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
    NSMutableArray *result = [NSMutableArray array];
    for (NSTextCheckingResult *match in [expression matchesInString:text options:0 range:NSMakeRange(0, text.length)]) {
        NSRange range = [match rangeAtIndex:match.numberOfRanges - 1];
        if (range.location != NSNotFound) [result addObject:[text substringWithRange:range]];
    }
    return result;
}

static NSString *stringWithoutPattern(NSString *pattern, NSString *text) {
    return [text stringByReplacingOccurrencesOfString:pattern withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, text.length)];
}

// Words that say nothing about which song it is
static NSSet<NSString *> *tokens(NSString *text) {
    static NSSet *noise;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        noise = [NSSet setWithArray:[@"official officially music video mv m v lyric lyrics audio hd 4k the and feat ft topic vevo channel live remaster remastered version ver 官方 歌词 动态歌词 完整版 官方完整 官方完整版 高音质" componentsSeparatedByString:@" "]];
    });
    NSMutableSet *result = [NSMutableSet setWithArray:matches(@"[" CJK @"]+|[^\\W_" CJK @"]+", [YTMUOfflineLibrary searchableText:text])];
    [result minusSet:noise];
    return result;
}

static NSString *compact(NSString *text) {
    return [[YTMUOfflineLibrary searchableText:text] stringByReplacingOccurrencesOfString:@" " withString:@""];
}

// Without what is in brackets and "Official Music Video"
static NSString *cleanTitle(NSString *title) {
    title = stringWithoutPattern(@"\\s*[\\(\\[（【「『《].*?[\\)\\]）】」』》]", title);
    title = stringWithoutPattern(@"(?i)\\s*[-|]?\\s*(official\\s*)?((music|lyrics?)\\s*video|\\bmv|\\bm/v|\\baudio)\\s*$", title);
    return [title stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" -|"]];
}

// What may be the actual title, a video is often named "Artist【Title in two languages】Official MV"
static NSArray<NSString *> *possibleTitles(NSString *title) {
    NSMutableArray<NSString *> *parts = [NSMutableArray arrayWithArray:matches(@"[\\[【「『《](.*?)[\\]】」』》]", title)];
    [parts addObjectsFromArray:matches(@"(?:^|\\s)['\"‘“](.+?)['\"’”](?=\\s|$)", title)];
    [parts addObject:cleanTitle(title)];

    NSMutableOrderedSet<NSString *> *titles = [NSMutableOrderedSet orderedSet];
    for (NSString *part in parts) {
        if (tokens(part).count > 0) [titles addObject:part];
        NSString *cjkPart = [matches(@"[" CJK @"]+", part) componentsJoinedByString:@" "];
        if (tokens(cjkPart).count > 0) [titles addObject:cjkPart];
    }
    return titles.count > 0 ? titles.array : @[title];
}

static BOOL isSameArtist(NSString *found, NSString *artist, NSString *title) {
    NSSet *foundTokens = tokens(found);
    NSSet *artistTokens = tokens(artist);
    if (foundTokens.count == 0) return NO;

    if (artistTokens.count > 0) {
        NSMutableSet *common = [foundTokens mutableCopy];
        [common intersectSet:artistTokens];
        if (common.count * 2 > MIN(foundTokens.count, artistTokens.count)) return YES;
    }

    NSString *a = compact(found), *b = compact(artist);
    if (MIN(a.length, b.length) >= 2 && ([a containsString:b] || [b containsString:a])) return YES;

    // The video may be from a label
    return [foundTokens isSubsetOfSet:tokens([NSString stringWithFormat:@"%@ %@", artist, title])];
}

// 2 is the same title, 1 and 0 a part of it, -1 another song
static NSInteger titleRank(NSString *found, NSString *foundArtist, NSString *title, NSArray<NSString *> *titles) {
    NSString *cleanFound = cleanTitle(found);
    if (cleanFound.length == 0) cleanFound = found;
    NSSet *foundTokens = tokens(cleanFound);
    if (foundTokens.count == 0) return -1;

    BOOL isSame = NO;
    for (NSString *possibleTitle in titles) {
        if ([tokens(possibleTitle) isEqualToSet:foundTokens]) isSame = YES;
    }

    // "Artist [ Title ]" is not the song that is named like the artist
    if ([foundTokens isSubsetOfSet:tokens(foundArtist)] && !(isSame && titles.count == 1)) return -1;
    if (isSame) return 2;
    if ([foundTokens isSubsetOfSet:tokens(title)]) return 1;
    NSString *text = compact(cleanFound);
    return text.length >= 2 && [compact(title) containsString:text] ? 0 : -1;
}

#pragma mark - Requests

static NSString *stringValue(NSDictionary *result, NSString *key) {
    return [result[key] isKindOfClass:[NSString class]] ? result[key] : @"";
}

static NSTimeInterval durationOf(NSDictionary *result) {
    return [result[@"duration"] isKindOfClass:[NSNumber class]] ? [result[@"duration"] doubleValue] : 0;
}

// nil without a connection. Must not be called on the main thread.
static NSArray<NSDictionary *> *results(NSDictionary<NSString *, NSString *> *parameters) {
    NSURLComponents *components = [NSURLComponents componentsWithString:@"https://lrclib.net/api/search"];
    NSMutableArray *items = [NSMutableArray array];
    for (NSString *key in parameters) [items addObject:[NSURLQueryItem queryItemWithName:key value:parameters[key]]];
    components.queryItems = items;
    components.percentEncodedQuery = [components.percentEncodedQuery stringByReplacingOccurrencesOfString:@"+" withString:@"%2B"];

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:components.URL];
    request.timeoutInterval = 20;
    [request setValue:@"YTMusicUltimate" forHTTPHeaderField:@"User-Agent"];

    __block NSArray *json;
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    [[[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        BOOL isOK = [response isKindOfClass:[NSHTTPURLResponse class]] && ((NSHTTPURLResponse *)response).statusCode == 200;
        if (!error && isOK && data) json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        dispatch_semaphore_signal(semaphore);
    }] resume];
    dispatch_semaphore_wait(semaphore, DISPATCH_TIME_FOREVER);
    if (![json isKindOfClass:[NSArray class]]) return nil;

    return [json filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *result, NSDictionary *bindings) {
        return [result isKindOfClass:[NSDictionary class]] && (stringValue(result, @"syncedLyrics").length > 0 || stringValue(result, @"plainLyrics").length > 0);
    }]];
}

static NSDictionary *bestResult(NSString *artist, NSString *title, NSTimeInterval duration, BOOL *failed) {
    if ([title hasPrefix:@"Topic - "]) title = [title substringFromIndex:8]; // From "Artist - Topic"
    NSArray<NSString *> *titles = possibleTitles(title);

    NSMutableArray<NSDictionary *> *queries = [NSMutableArray array];
    for (NSString *possibleTitle in [titles subarrayWithRange:NSMakeRange(0, MIN(titles.count, 3))]) {
        if (artist.length > 0) [queries addObject:@{@"track_name": possibleTitle, @"artist_name": artist}];
        [queries addObject:@{@"track_name": possibleTitle}];
    }

    NSDictionary *best;
    double bestScore = 0;
    for (NSDictionary *query in queries) {
        NSArray<NSDictionary *> *found = results(query);
        if (!found) {
            *failed = YES;
            return best;
        }

        for (NSDictionary *result in found) {
            NSString *foundArtist = stringValue(result, @"artistName");
            NSTimeInterval difference = fabs(durationOf(result) - duration);
            NSInteger rank = titleRank(stringValue(result, @"trackName"), foundArtist, title, titles);
            if (rank < 0 || (rank == 0 && difference > kMaxDifference) || !isSameArtist(foundArtist, artist, title)) continue;

            // Synced lyrics that fit, then the better title, then the closer length
            BOOL isSynced = difference <= kMaxDifference && stringValue(result, @"syncedLyrics").length > 0;
            double score = (isSynced ? 10 : 0) + rank + 1 / (1 + difference);
            if (score > bestScore) {
                best = result;
                bestScore = score;
            }
        }
        if (bestScore >= 10) break;
    }
    return best;
}

#pragma mark -

@implementation YTMULyrics

- (instancetype)initWithText:(NSString *)text {
    self = [super init];
    if (!self) return nil;

    NSRegularExpression *timeTag = [NSRegularExpression regularExpressionWithPattern:@"\\G\\s*\\[(\\d+):(\\d+(?:\\.\\d+)?)\\]" options:0 error:nil];
    NSMutableArray<YTMULyricsLine *> *syncedLines = [NSMutableArray array];
    NSMutableArray<YTMULyricsLine *> *plainLines = [NSMutableArray array];
    NSMutableDictionary *readings = [NSMutableDictionary dictionaryWithDictionary:[[NSUserDefaults standardUserDefaults] dictionaryForKey:kReadingsKey]];

    for (NSString *line in [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        if ([line hasPrefix:kReadingTag]) {
            NSString *pair = [line substringFromIndex:kReadingTag.length];
            NSArray<NSString *> *parts = [[pair stringByReplacingOccurrencesOfString:@"]" withString:@""] componentsSeparatedByString:@"="];
            if (parts.count == 2 && parts[0].length > 0 && parts[1].length > 0) readings[parts[0]] = parts[1];
            continue;
        }

        NSArray<NSTextCheckingResult *> *tags = [timeTag matchesInString:line options:0 range:NSMakeRange(0, line.length)];
        NSString *lineText = [line substringFromIndex:tags.count > 0 ? NSMaxRange(tags.lastObject.range) : 0];
        lineText = [lineText stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];

        for (NSTextCheckingResult *tag in tags) {
            YTMULyricsLine *syncedLine = [[YTMULyricsLine alloc] init];
            syncedLine.time = [line substringWithRange:[tag rangeAtIndex:1]].doubleValue * 60 + [line substringWithRange:[tag rangeAtIndex:2]].doubleValue;
            syncedLine.text = lineText;
            [syncedLines addObject:syncedLine];
        }
        if (tags.count == 0) {
            YTMULyricsLine *plainLine = [[YTMULyricsLine alloc] init];
            plainLine.text = lineText;
            [plainLines addObject:plainLine];
        }
    }

    _isSynced = syncedLines.count > 0;
    [syncedLines sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(YTMULyricsLine *a, YTMULyricsLine *b) {
        return a.time < b.time ? NSOrderedAscending : a.time > b.time ? NSOrderedDescending : NSOrderedSame;
    }];
    _lines = [_isSynced ? syncedLines : plainLines copy];
    _isJapanese = [YTMUJapanese isJapanese:[[_lines valueForKey:@"text"] componentsJoinedByString:@"\n"]];
    _readings = [readings copy];
    return self;
}

- (NSInteger)lineIndexAtTime:(NSTimeInterval)time {
    NSInteger index = -1;
    for (YTMULyricsLine *line in self.lines) {
        if (line.time > time) break;
        index++;
    }
    return index;
}

+ (BOOL)isSavedForSong:(YTMUOfflineSong *)song {
    return [[NSFileManager defaultManager] fileExistsAtPath:song.lyricsURL.path];
}

+ (instancetype)savedForSong:(YTMUOfflineSong *)song {
    NSString *text = [NSString stringWithContentsOfURL:song.lyricsURL encoding:NSUTF8StringEncoding error:nil];
    return text.length > 0 ? [[self alloc] initWithText:text] : nil;
}

+ (BOOL)setReading:(NSString *)reading forWord:(NSString *)word ofSong:(YTMUOfflineSong *)song {
    NSString *text = [NSString stringWithContentsOfURL:song.lyricsURL encoding:NSUTF8StringEncoding error:nil];
    if (!text) return NO;

    NSString *tag = [NSString stringWithFormat:@"%@%@=", kReadingTag, word];
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        if (![line hasPrefix:tag]) [lines addObject:line];
    }
    if (reading) {
        [lines addObject:[NSString stringWithFormat:@"%@%@]", tag, reading]];
    } else {
        [self saveReadingInAllSongs:nil forWord:word];
    }
    return [[lines componentsJoinedByString:@"\n"] writeToURL:song.lyricsURL atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

+ (BOOL)setReadingInAllSongs:(NSString *)reading forWord:(NSString *)word ofSong:(YTMUOfflineSong *)song {
    // One of the song would be preferred
    if (![self setReading:nil forWord:word ofSong:song]) return NO;
    [self saveReadingInAllSongs:reading forWord:word];
    return YES;
}

+ (void)saveReadingInAllSongs:(NSString *)reading forWord:(NSString *)word {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary *readings = [NSMutableDictionary dictionaryWithDictionary:[defaults dictionaryForKey:kReadingsKey]];
    readings[word] = reading;
    [defaults setObject:readings forKey:kReadingsKey];
}

+ (BOOL)saveText:(NSString *)text forSong:(YTMUOfflineSong *)song {
    // It may have been moved to another folder in the meantime
    if (![[NSFileManager defaultManager] fileExistsAtPath:song.audioURL.path]) song = [YTMUOfflineLibrary songForName:song.name];
    if (!song || text.length == 0 || ![text writeToURL:song.lyricsURL atomically:YES encoding:NSUTF8StringEncoding error:nil]) return NO;
    [[NSNotificationCenter defaultCenter] postNotificationName:YTMULyricsDidSave object:song.name];
    return YES;
}

+ (dispatch_queue_t)requestQueue {
    static dispatch_queue_t queue;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        queue = dispatch_queue_create("ytmu.lyrics", DISPATCH_QUEUE_SERIAL);
    });
    return queue;
}

static NSString *textOfResult(NSDictionary *result, NSTimeInterval duration) {
    NSString *syncedText = stringValue(result, @"syncedLyrics");
    NSString *plainText = stringValue(result, @"plainLyrics");
    if (syncedText.length > 0 && fabs(durationOf(result) - duration) <= kMaxDifference) return syncedText;
    if (plainText.length > 0) return plainText;
    return stringWithoutPattern(@"(?m)^(\\s*\\[[\\d:.]+\\])+[ \\t]*", syncedText);
}

static NSTimeInterval durationOfFile(NSURL *url) {
    NSTimeInterval duration = CMTimeGetSeconds([AVURLAsset URLAssetWithURL:url options:nil].duration);
    return isfinite(duration) ? duration : 0;
}

+ (void)fetchForSong:(YTMUOfflineSong *)song completion:(void (^)(YTMULyricsResult))completion {
    // The song may be moved while this runs
    NSURL *audioURL = song.audioURL;
    NSString *artist = song.artist, *title = song.title;

    dispatch_async([self requestQueue], ^{
        NSTimeInterval duration = durationOfFile(audioURL);
        BOOL failed = NO;
        NSDictionary *result = bestResult(artist, title, duration, &failed);

        dispatch_async(dispatch_get_main_queue(), ^{
            if (result && [self saveText:textOfResult(result, duration) forSong:song]) {
                completion(YTMULyricsFound);
            } else {
                completion(failed ? YTMULyricsFailed : YTMULyricsNotFound);
            }
        });
    });
}

#pragma mark - By hand

+ (void)search:(NSString *)query completion:(void (^)(NSArray<NSDictionary *> *))completion {
    dispatch_async([self requestQueue], ^{
        NSArray *found = results(@{@"q": query});
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(found);
        });
    });
}

+ (NSString *)descriptionOfResult:(NSDictionary *)result {
    NSInteger duration = durationOf(result);
    NSString *mark = stringValue(result, @"syncedLyrics").length > 0 ? @" ⏱" : @"";
    return [NSString stringWithFormat:@"%@ - %@ (%ld:%02ld)%@", stringValue(result, @"artistName"), stringValue(result, @"trackName"), (long)(duration / 60), (long)(duration % 60), mark];
}

+ (BOOL)saveResult:(NSDictionary *)result forSong:(YTMUOfflineSong *)song {
    return [self saveText:textOfResult(result, durationOfFile(song.audioURL)) forSong:song];
}

#pragma mark - Downloading

+ (BOOL)isDownloading {
    return downloadCompletion != nil;
}

+ (NSUInteger)remainingCount {
    return pendingSongs.count;
}

+ (void)downloadForName:(NSString *)name {
    YTMUOfflineSong *song = [YTMUOfflineLibrary songForName:name];
    if (!song || [self isSavedForSong:song]) return;
    [self fetchForSong:song completion:^(YTMULyricsResult result) {}];
}

+ (void)downloadForSongs:(NSArray<YTMUOfflineSong *> *)songs completion:(void (^)(NSUInteger, BOOL))completion {
    if (self.isDownloading) return;
    pendingSongs = [songs mutableCopy];
    foundCount = 0;
    downloadCompletion = completion;
    [self downloadNext];
}

+ (void)stopDownloading {
    [pendingSongs removeAllObjects]; // Ends after the current song
}

+ (void)downloadNext {
    YTMUOfflineSong *song;
    while (pendingSongs.count > 0 && !song) {
        if (![self isSavedForSong:pendingSongs.firstObject]) song = pendingSongs.firstObject;
        [pendingSongs removeObjectAtIndex:0];
    }
    if (!song) {
        [self finishDownloading:NO];
        return;
    }

    [self fetchForSong:song completion:^(YTMULyricsResult result) {
        if (result == YTMULyricsFound) foundCount++;
        if (result == YTMULyricsFailed) {
            [self finishDownloading:YES];
        } else {
            [self downloadNext];
        }
    }];
}

+ (void)finishDownloading:(BOOL)failed {
    void (^completion)(NSUInteger, BOOL) = downloadCompletion;
    downloadCompletion = nil;
    pendingSongs = nil;
    if (completion) completion(foundCount, failed);
}

@end
