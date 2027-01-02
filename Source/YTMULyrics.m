#import "YTMULyrics.h"
#import "YTMUJapanese.h"
#import "YTMUAutoDownloader.h"
#import "Headers/Localization.h"
#import <AVFoundation/AVFoundation.h>

NSString *const YTMULyricsDidSave = @"YTMULyricsDidSave";
NSString *const YTMULyricsDidMove = @"YTMULyricsDidMove";

// Kana, han and hangul, which are written without spaces
#define CJK @"\\u2e80-\\u9fff\\uac00-\\ud7af\\uf900-\\ufaff"

// The times of a version with about the same length fit. Those of others may be wrong, for example if a video
// has an intro, but the user can move them.
static const NSTimeInterval kFittingDifference = 3;
static const NSTimeInterval kMaxDifference = 30;
static const NSTimeInterval kMaxDifferenceOfPart = 10; // If only a part of the title is the same
static const NSTimeInterval kMaxOffset = 600;

// Readings are lines like [ytmu-reading:運命=さだめ] in the lyrics, or in the settings for all songs
static NSString *const kReadingTag = @"[ytmu-reading:";
// Only of one word, [ytmu-reading-here:0:2:運命=さだめ:line], with the number of lines before it that are the same
// and the place in the line. So it stays right if other lines are changed.
static NSString *const kSingleReadingTag = @"[ytmu-reading-here:";
static NSString *const kReadingsKey = @"YTMUltimateLyricsReadings";

static NSString *const kOffsetTag = @"[ytmu-offset:"; // In seconds

// In romanized lyrics that stay, because they were chosen by hand or there are no others
static NSString *const kKeepTag = @"[ytmu-keep]";

static NSMutableArray<YTMUOfflineSong *> *pendingSongs;
static NSUInteger foundCount;
static void (^downloadCompletion)(NSUInteger, BOOL);

@interface YTMULyricsLine ()
@property (nonatomic, copy) NSArray<YTMUJapaneseWord *> *words; // nil until they were needed
@property (nonatomic, copy) NSString *romaji;
@property (nonatomic) BOOL hasRomaji; // Was needed, even if there is none
@end

@implementation YTMULyricsLine
@end

@interface YTMULyrics ()
@property (nonatomic) BOOL isPrepared;
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *readings; // For this song or for all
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

// "タイトル - Title" for "Title"
static BOOL containsTitle(NSString *found, NSArray<NSString *> *titles) {
    NSSet *foundTokens = tokens(found);
    for (NSString *title in titles) {
        NSSet *titleTokens = tokens(title);
        if (titleTokens.count > 0 && [titleTokens isSubsetOfSet:foundTokens]) return YES;
    }
    return NO;
}

#pragma mark - Requests

static NSString *stringValue(NSDictionary *result, NSString *key) {
    return [result[key] isKindOfClass:[NSString class]] ? result[key] : @"";
}

static NSTimeInterval durationOf(NSDictionary *result) {
    return [result[@"duration"] isKindOfClass:[NSNumber class]] ? [result[@"duration"] doubleValue] : 0;
}

// 2 if it has times that fit, 1 if they may have to be moved, 0 if it has none for this length
static NSInteger timesRank(NSDictionary *result, NSTimeInterval duration) {
    if (stringValue(result, @"syncedLyrics").length == 0) return 0;
    NSTimeInterval difference = fabs(durationOf(result) - duration);
    return difference <= kFittingDifference ? 2 : difference <= kMaxDifference ? 1 : 0;
}

// nil without a connection. Must not be called on the main thread.
static id responseOf(NSURLRequest *request) {
    static NSURLSession *session; // Without the cookies of the app
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        session = [NSURLSession sessionWithConfiguration:[NSURLSessionConfiguration ephemeralSessionConfiguration]];
    });

    __block id json;
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    [[session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        BOOL isOK = [response isKindOfClass:[NSHTTPURLResponse class]] && ((NSHTTPURLResponse *)response).statusCode == 200;
        if (!error && isOK && data) json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        dispatch_semaphore_signal(semaphore);
    }] resume];
    dispatch_semaphore_wait(semaphore, DISPATCH_TIME_FOREVER);
    return json;
}

static NSArray<NSDictionary *> *results(NSDictionary<NSString *, NSString *> *parameters) {
    NSURLComponents *components = [NSURLComponents componentsWithString:@"https://lrclib.net/api/search"];
    NSMutableArray *items = [NSMutableArray array];
    for (NSString *key in parameters) [items addObject:[NSURLQueryItem queryItemWithName:key value:parameters[key]]];
    components.queryItems = items;
    components.percentEncodedQuery = [components.percentEncodedQuery stringByReplacingOccurrencesOfString:@"+" withString:@"%2B"];

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:components.URL];
    request.timeoutInterval = 20;
    [request setValue:@"YTMusicUltimate" forHTTPHeaderField:@"User-Agent"];

    NSArray *json = responseOf(request);
    if (![json isKindOfClass:[NSArray class]]) return nil;

    return [json filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *result, NSDictionary *bindings) {
        return [result isKindOfClass:[NSDictionary class]] && (stringValue(result, @"syncedLyrics").length > 0 || stringValue(result, @"plainLyrics").length > 0);
    }]];
}

static NSString *anyText(NSDictionary *result) {
    NSString *text = stringValue(result, @"plainLyrics");
    return text.length > 0 ? text : stringValue(result, @"syncedLyrics");
}

static BOOL isRomanized(NSDictionary *result) {
    return [YTMUJapanese isRomanized:anyText(result)];
}

// otherArtist is the same one in another language
static NSDictionary *bestResult(NSString *artist, NSString *otherArtist, NSString *title, NSTimeInterval duration, BOOL *isSyncedResult, BOOL *failed) {
    if ([title hasPrefix:@"Topic - "]) title = [title substringFromIndex:8]; // From "Artist - Topic"
    NSArray<NSString *> *titles = possibleTitles(title);

    NSMutableArray<NSDictionary *> *queries = [NSMutableArray array];
    for (NSString *possibleTitle in [titles subarrayWithRange:NSMakeRange(0, MIN(titles.count, 3))]) {
        if (artist.length > 0) [queries addObject:@{@"track_name": possibleTitle, @"artist_name": artist}];
        [queries addObject:@{@"track_name": possibleTitle}];
    }

    NSDictionary *best, *bestJapanese;
    double bestScore = 0, bestJapaneseScore = 0;
    BOOL isEnglish = [title rangeOfString:@"english" options:NSCaseInsensitiveSearch].location != NSNotFound;
    BOOL skippedRomanized = NO;
    for (NSUInteger i = 0; i < queries.count; i++) {
        NSDictionary *query = queries[i];
        NSArray<NSDictionary *> *found = results(query);
        if (!found) {
            *failed = YES;
            return best;
        }

        for (NSDictionary *result in found) {
            NSString *foundArtist = stringValue(result, @"artistName");
            NSTimeInterval difference = fabs(durationOf(result) - duration);
            NSInteger rank = titleRank(stringValue(result, @"trackName"), foundArtist, title, titles);
            // Those with the original text often have the Japanese title too
            if (rank < 0 && skippedRomanized && containsTitle(stringValue(result, @"trackName"), titles)) rank = 0;
            if (rank < 0 || (rank == 0 && difference > kMaxDifferenceOfPart) || !(isSameArtist(foundArtist, artist, title) || (otherArtist.length > 0 && isSameArtist(foundArtist, otherArtist, title)))) continue;
            if (isRomanized(result)) {
                if (!skippedRomanized) [queries addObject:@{@"q": [NSString stringWithFormat:@"%@ %@", artist, titles.lastObject]}];
                skippedRomanized = YES;
                continue;
            }

            // Synced lyrics that fit, then those that may have to be moved, then the better title, then the closer length
            NSInteger times = timesRank(result, duration);
            double score = (times == 2 ? 10 : times == 1 && rank > 0 ? 5 : 0) + rank + 1 / (1 + difference);
            if (score > bestScore) {
                best = result;
                bestScore = score;
            }
            if (score > bestJapaneseScore && [YTMUJapanese isJapanese:anyText(result)]) {
                bestJapanese = result;
                bestJapaneseScore = score;
            }
        }
        // Romaji means that the song is Japanese, but there may be a version in English with the same title
        if (!skippedRomanized || isEnglish) {
            if (bestScore >= 10) break;
        } else if (bestJapaneseScore >= 10) {
            *isSyncedResult = YES;
            return bestJapanese;
        }
    }
    *isSyncedResult = bestScore >= 10;
    return skippedRomanized && !isEnglish && bestJapanese && bestScore < 10 ? bestJapanese : best;
}

#pragma mark - YouTube Music

static NSString *textOfRuns(id column) {
    NSArray *runs = [column valueForKeyPath:@"musicResponsiveListItemFlexColumnRenderer.text.runs"];
    if (![runs isKindOfClass:[NSArray class]]) return @"";
    NSMutableString *text = [NSMutableString string];
    for (NSDictionary *run in runs) {
        if ([run isKindOfClass:[NSDictionary class]]) [text appendString:stringValue(run, @"text")];
    }
    return text;
}

static void collectItems(id json, NSMutableArray<NSDictionary *> *items) {
    if ([json isKindOfClass:[NSDictionary class]]) {
        NSDictionary *item = json[@"musicResponsiveListItemRenderer"];
        if ([item isKindOfClass:[NSDictionary class]]) {
            [items addObject:item];
        } else {
            for (id value in [json allValues]) collectItems(value, items);
        }
    } else if ([json isKindOfClass:[NSArray class]]) {
        for (id value in json) collectItems(value, items);
    }
}

// Without an account and in Japanese, which gives the original titles, also for songs in other languages
static id youTubeResponse(NSString *endpoint, NSString *client, NSString *version, NSDictionary *parameters) {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:[NSString stringWithFormat:@"https://music.youtube.com/youtubei/v1/%@?prettyPrint=false", endpoint]]];
    request.HTTPMethod = @"POST";
    request.timeoutInterval = 20;
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];

    NSMutableDictionary *body = [parameters mutableCopy];
    body[@"context"] = @{@"client": @{@"clientName": client, @"clientVersion": version, @"hl": @"ja", @"gl": @"JP"}};
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    return responseOf(request);
}

static id youTubeWebResponse(NSString *endpoint, NSDictionary *parameters) {
    return youTubeResponse(endpoint, @"WEB_REMIX", @"1.20250101.01.00", parameters);
}

// The app translates titles to its language, but the search of YouTube Music understands them.
// nil if unknown, otherwise with "id", "artist", "title" and "duration". One with the same length is preferred.
static NSDictionary *youTubeSong(NSString *artist, NSString *title, NSTimeInterval duration) {
    NSMutableArray<NSDictionary *> *items = [NSMutableArray array];
    collectItems(youTubeWebResponse(@"search", @{
        @"query": [NSString stringWithFormat:@"%@ %@", artist, title],
        @"params": @"EgWKAQIIAWoKEAMQBBAJEAoQBQ%3D%3D" // Only songs
    }), items);

    NSDictionary *other;
    for (NSUInteger i = 0; i < MIN(items.count, 5); i++) {
        NSArray *columns = items[i][@"flexColumns"];
        if (![columns isKindOfClass:[NSArray class]] || columns.count < 2) continue;

        // "Artist • Album • 4:22"
        NSArray<NSString *> *details = [textOfRuns(columns[1]) componentsSeparatedByString:@" • "];
        NSArray<NSString *> *time = [details.lastObject componentsSeparatedByString:@":"];
        if (details.count < 2 || time.count != 2) continue;
        NSTimeInterval foundDuration = time[0].doubleValue * 60 + time[1].doubleValue, difference = fabs(foundDuration - duration);
        NSString *foundTitle = textOfRuns(columns[0]);
        if (difference > kMaxDifference || foundTitle.length == 0) continue;

        // The title may be in another language, but then only the first one is likely the right song
        BOOL hasTitle = containsTitle(foundTitle, possibleTitles(title)), hasDuration = difference <= 2;
        if (!hasTitle && (i > 0 || !hasDuration)) continue;
        if (!hasDuration && (other || !isSameArtist(details[0], artist, title))) continue;
        id videoID = [items[i] valueForKeyPath:@"playlistItemData.videoId"];
        NSDictionary *song = @{@"id": [videoID isKindOfClass:[NSString class]] ? videoID : @"", @"artist": details[0], @"title": foundTitle, @"duration": hasDuration ? @(duration) : @(foundDuration)};
        if (hasDuration) return song;
        other = song;
    }
    return other;
}

static id firstValue(id json, NSString *key, BOOL (^test)(id value)) {
    if ([json isKindOfClass:[NSDictionary class]]) {
        id value = json[key];
        if (value && test(value)) return value;
        for (id child in [json allValues]) {
            id found = firstValue(child, key, test);
            if (found) return found;
        }
    } else if ([json isKindOfClass:[NSArray class]]) {
        for (id child in json) {
            id found = firstValue(child, key, test);
            if (found) return found;
        }
    }
    return nil;
}

// What the app shows for the video, like a result of lrclib.net. nil if there are none.
static NSDictionary *youTubeResult(NSString *videoID, NSString *artist, NSString *title, NSTimeInterval duration) {
    if (videoID.length == 0) return nil;
    NSString *lyricsID = firstValue(youTubeWebResponse(@"next", @{@"videoId": videoID}), @"browseId", ^BOOL(id value) {
        return [value isKindOfClass:[NSString class]] && [value hasPrefix:@"MPLYt"];
    });
    if (!lyricsID) return nil;

    // Only the apps get the times
    NSArray *lines = firstValue(youTubeResponse(@"browse", @"ANDROID_MUSIC", @"7.21.50", @{@"browseId": lyricsID}), @"timedLyricsData", ^BOOL(id value) {
        return [value isKindOfClass:[NSArray class]] && [value count] > 0;
    });
    NSMutableArray<NSString *> *plainLines = [NSMutableArray array], *syncedLines = [NSMutableArray array];
    for (NSDictionary *line in lines) {
        if (![line isKindOfClass:[NSDictionary class]]) continue;
        NSString *text = [stringValue(line, @"lyricLine") stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
        [plainLines addObject:text];

        id start = [line valueForKeyPath:@"cueRange.startTimeMilliseconds"];
        if (![start respondsToSelector:@selector(integerValue)]) continue;
        NSInteger time = [start integerValue] / 10;
        [syncedLines addObject:[NSString stringWithFormat:@"[%02ld:%02ld.%02ld] %@", (long)(time / 6000), (long)(time / 100 % 60), (long)(time % 100), text]];
    }

    // Others have only the text
    if (plainLines.count == 0) {
        NSDictionary *shelf = firstValue(youTubeWebResponse(@"browse", @{@"browseId": lyricsID}), @"musicDescriptionShelfRenderer", ^BOOL(id value) {
            return [value isKindOfClass:[NSDictionary class]];
        });
        NSArray *runs = [shelf valueForKeyPath:@"description.runs"];
        if (![runs isKindOfClass:[NSArray class]]) return nil;
        for (NSDictionary *run in runs) {
            if ([run isKindOfClass:[NSDictionary class]]) [plainLines addObject:[stringValue(run, @"text") stringByReplacingOccurrencesOfString:@"\r" withString:@""]];
        }
    }

    NSString *plainText = [plainLines componentsJoinedByString:@"\n"];
    if ([plainText stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length == 0) return nil;
    BOOL isSynced = syncedLines.count > 0 && syncedLines.count == plainLines.count;
    return @{
        @"artistName": artist, @"trackName": title, @"duration": @(duration), @"plainLyrics": plainText,
        @"syncedLyrics": isSynced ? [syncedLines componentsJoinedByString:@"\n"] : @"", @"isFromYouTube": @YES
    };
}

#pragma mark - Covers

#define COVER @"(?i)\\bcover(ed)?\\b|翻唱|歌ってみた|カバー|커버"

static NSString *withoutPunctuation(NSString *text) {
    return stringWithoutPattern(@"[\\W_]", [YTMUOfflineLibrary searchableText:text]);
}

// "【Singer】 Title - Original artist COVER", the title may be on either side
static NSArray<NSString *> *possibleTitlesOfCover(NSString *title) {
    title = stringWithoutPattern(@"(?i)\\s*[\\(\\[（【][^\\)\\]）】]*(cover|翻唱|歌ってみた|カバー|커버)[^\\)\\]）】]*[\\)\\]）】]", title);
    NSRange range = [title rangeOfString:COVER options:NSRegularExpressionSearch];
    if (range.location != NSNotFound && range.location > 0) title = [title substringToIndex:range.location];

    NSString *separated = [title stringByReplacingOccurrencesOfString:@"\\s+[-–]\\s+|[／｜/|]" withString:@"\n" options:NSRegularExpressionSearch range:NSMakeRange(0, title.length)];
    NSMutableOrderedSet<NSString *> *titles = [NSMutableOrderedSet orderedSet];
    for (NSString *part in [[separated componentsSeparatedByString:@"\n"] arrayByAddingObject:title]) {
        for (NSString *possibleTitle in possibleTitles(part)) {
            if (tokens(possibleTitle).count > 0) [titles addObject:possibleTitle];
        }
    }
    return [titles.array subarrayWithRange:NSMakeRange(0, MIN(titles.count, 4))];
}

// To recognize the same lyrics
static NSSet<NSString *> *longLines(NSDictionary *result) {
    NSMutableSet *lines = [NSMutableSet set];
    for (NSString *line in [stringWithoutPattern(@"\\[[^\\]\\n]*\\]", anyText(result)) componentsSeparatedByString:@"\n"]) {
        NSString *text = withoutPunctuation(line);
        if (text.length >= 4) [lines addObject:text];
    }
    return lines;
}

// Lyrics of the song by any artist. They must be by one that is in the title, or most results for
// the title must have the same lyrics, because other songs may have the same name.
static NSDictionary *bestResultForCover(NSString *title, NSTimeInterval duration, BOOL *failed) {
    NSArray<NSString *> *titles = possibleTitlesOfCover(title);
    if (titles.count == 0) return nil;
    BOOL isCover = [title rangeOfString:COVER options:NSRegularExpressionSearch].location != NSNotFound;

    NSMutableArray<NSDictionary *> *queries = [NSMutableArray array];
    for (NSString *possibleTitle in titles) [queries addObject:@{@"track_name": possibleTitle}];
    if (isCover) {
        NSString *words = [title stringByReplacingOccurrencesOfString:COVER @"|[\\[\\]()（）【】「」『』/|]" withString:@" " options:NSRegularExpressionSearch range:NSMakeRange(0, title.length)];
        [queries addObject:@{@"q": words}];
    }

    NSMutableArray<NSDictionary *> *all = [NSMutableArray array], *named = [NSMutableArray array];
    NSMutableSet *ids = [NSMutableSet set];
    for (NSDictionary *query in queries) {
        NSArray<NSDictionary *> *found = results(query);
        if (!found) {
            *failed = YES;
            return nil;
        }
        for (NSDictionary *result in found) {
            NSString *foundTitle = cleanTitle(stringValue(result, @"trackName"));
            if (foundTitle.length == 0) foundTitle = stringValue(result, @"trackName");
            foundTitle = withoutPunctuation(foundTitle);
            NSUInteger index = [titles indexOfObjectPassingTest:^BOOL(NSString *possibleTitle, NSUInteger i, BOOL *stop) {
                return [withoutPunctuation(possibleTitle) isEqualToString:foundTitle];
            }];
            id resultID = result[@"id"] ?: @0;
            if (index == NSNotFound || [ids containsObject:resultID] || isRomanized(result) || longLines(result).count < 4) continue;
            [ids addObject:resultID];
            [all addObject:result];

            NSMutableSet *artistTokens = [tokens(stringValue(result, @"artistName")) mutableCopy];
            NSMutableSet *otherTokens = [tokens(title) mutableCopy];
            [artistTokens minusSet:tokens(titles[index])];
            [otherTokens minusSet:tokens(titles[index])];
            if (artistTokens.count > 0 && [artistTokens isSubsetOfSet:otherTokens]) [named addObject:result];
        }
    }

    NSArray<NSDictionary *> *candidates = named.count > 0 ? named : all;
    NSMutableArray<NSSet *> *lines = [NSMutableArray array];
    for (NSDictionary *result in candidates) [lines addObject:longLines(result)];

    NSArray<NSDictionary *> *group = @[];
    for (NSSet *a in lines) {
        NSMutableArray *same = [NSMutableArray array];
        [lines enumerateObjectsUsingBlock:^(NSSet *b, NSUInteger i, BOOL *stop) {
            NSMutableSet *common = [a mutableCopy];
            [common intersectSet:b];
            if (common.count * 2 >= MIN(a.count, b.count)) [same addObject:candidates[i]];
        }];
        if (same.count > group.count) group = same;
    }

    NSDictionary *best;
    double bestScore = -1;
    BOOL hasSimilarDuration = NO;
    for (NSDictionary *result in group) {
        double difference = fabs(durationOf(result) - duration);
        if (difference <= duration * 0.15) hasSimilarDuration = YES;
        double score = (stringValue(result, @"syncedLyrics").length > 0 ? 1 : 0) + 1 / (1 + difference);
        if (score > bestScore) {
            best = result;
            bestScore = score;
        }
    }

    if (named.count > 0) return best;
    if (isCover) return group.count >= 2 && group.count * 2 >= all.count ? best : nil;

    // Many songs are named "Hello"
    BOOL isUsualWord = matches(@"[" CJK @"]", titles[0]).count < 2 && matches(@"\\w+", titles[0]).count < 2;
    return !isUsualWord && hasSimilarDuration && group.count >= 3 && group.count >= all.count * 0.7 ? best : nil;
}

#pragma mark -

static NSTimeInterval durationOfFile(NSURL *url) {
    NSTimeInterval duration = CMTimeGetSeconds([AVURLAsset URLAssetWithURL:url options:nil].duration);
    return isfinite(duration) ? duration : 0;
}

@interface YTMULyricsSource ()
@property (nonatomic, strong) YTMUOfflineSong *song; // nil if it isn't saved
@property (nonatomic, copy) NSString *videoID; // nil if it isn't known
@property (nonatomic, copy, readwrite) NSString *artist;
@property (nonatomic, copy, readwrite) NSString *title;
@property (nonatomic) NSTimeInterval videoDuration;
@property (nonatomic, readonly) NSTimeInterval duration; // Reads the file of a saved song
@end

@implementation YTMULyricsSource

+ (instancetype)sourceForSong:(YTMUOfflineSong *)song {
    YTMULyricsSource *source = [self sourceForVideoID:[YTMUAutoDownloader videoIDForName:song.name] artist:song.artist title:song.title duration:0];
    source.song = song;
    return source;
}

+ (instancetype)sourceForVideoID:(NSString *)videoID artist:(NSString *)artist title:(NSString *)title duration:(NSTimeInterval)duration {
    YTMULyricsSource *source = [[self alloc] init];
    source.videoID = videoID;
    source.artist = artist ?: @"";
    source.title = title ?: @"";
    source.videoDuration = duration;
    return source;
}

- (NSURL *)coverURL {
    return self.song.coverURL;
}

- (NSTimeInterval)duration {
    return self.song ? durationOfFile(self.song.audioURL) : self.videoDuration;
}

@end

@interface YTMULyrics ()
@property (nonatomic, strong) NSURL *url; // Where they are saved
@end

@implementation YTMULyrics

+ (instancetype)lyricsAtURL:(NSURL *)url {
    NSString *text = [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:nil];
    YTMULyrics *lyrics = text.length > 0 ? [[self alloc] initWithText:text] : nil;
    lyrics.url = url;
    return lyrics;
}

- (instancetype)reloaded {
    return [YTMULyrics lyricsAtURL:self.url] ?: self;
}

// Instead of the lines that start with the tag, nil only removes them
- (BOOL)saveLine:(NSString *)newLine forTag:(NSString *)tag {
    return [self saveLine:newLine insteadOf:^BOOL(NSString *line) {
        return [line hasPrefix:tag];
    }];
}

- (BOOL)saveLine:(NSString *)newLine insteadOf:(BOOL (^)(NSString *line))isReplaced {
    NSString *text = [NSString stringWithContentsOfURL:self.url encoding:NSUTF8StringEncoding error:nil];
    if (!text) return NO;
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        if (!isReplaced(line)) [lines addObject:line];
    }
    if (newLine) [lines addObject:newLine];
    return [[lines componentsJoinedByString:@"\n"] writeToURL:self.url atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

// Number, location, word, reading and text of the line, or nil
static NSArray<NSString *> *singleReading(NSString *line) {
    if (![line hasPrefix:kSingleReadingTag]) return nil;
    static NSRegularExpression *expression;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        expression = [NSRegularExpression regularExpressionWithPattern:@"^(\\d+):(\\d+):([^=]+)=([^:]+):(.+)\\]\\s*$" options:0 error:nil];
    });
    line = [line substringFromIndex:kSingleReadingTag.length];
    NSTextCheckingResult *match = [expression firstMatchInString:line options:0 range:NSMakeRange(0, line.length)];
    if (!match) return nil;
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSUInteger i = 1; i <= 5; i++) [parts addObject:[line substringWithRange:[match rangeAtIndex:i]]];
    return parts;
}

- (void)addSingleReadings:(NSArray<NSArray<NSString *> *> *)readings {
    if (readings.count == 0) return;
    NSMutableDictionary<NSString *, NSNumber *> *counts = [NSMutableDictionary dictionary];
    for (YTMULyricsLine *line in self.lines) {
        NSInteger number = counts[line.text].integerValue;
        counts[line.text] = @(number + 1);
        NSMutableArray<NSArray *> *found = [NSMutableArray array];
        for (NSArray<NSString *> *reading in readings) {
            if (reading[0].integerValue == number && [reading[4] isEqualToString:line.text]) [found addObject:@[@(reading[1].integerValue), reading[2], reading[3]]];
        }
        if (found.count > 0) line.readings = found;
    }
}

- (NSArray<YTMUJapaneseWord *> *)wordsOfLine:(NSInteger)index {
    YTMULyricsLine *line = self.lines[index];
    if (!line.words) line.words = [YTMUJapanese wordsOfLine:line.text readings:self.readings single:line.readings];
    return line.words;
}

- (NSString *)romajiOfLine:(NSInteger)index {
    YTMULyricsLine *line = self.lines[index];
    if (!line.hasRomaji) {
        line.romaji = [YTMUJapanese romajiOfWords:[self wordsOfLine:index] line:line.text];
        line.hasRomaji = YES;
    }
    return line.romaji;
}

- (void)prepare:(void (^)(void))completion {
    if (self.isPrepared || !self.isJapanese || !(YTMUJapanese.showsFurigana || YTMUJapanese.showsRomaji)) return completion();

    static dispatch_queue_t queue;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        queue = dispatch_queue_create("YTMULyrics", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    });
    // What is read here doesn't change any more
    NSArray<YTMULyricsLine *> *lines = self.lines;
    NSDictionary<NSString *, NSString *> *readings = self.readings;
    dispatch_async(queue, ^{
        NSMutableArray<NSArray<YTMUJapaneseWord *> *> *words = [NSMutableArray array];
        NSMutableArray *romaji = [NSMutableArray array];
        for (YTMULyricsLine *line in lines) {
            @autoreleasepool {
                NSArray<YTMUJapaneseWord *> *wordsOfLine = [YTMUJapanese wordsOfLine:line.text readings:readings single:line.readings];
                [words addObject:wordsOfLine];
                [romaji addObject:[YTMUJapanese romajiOfWords:wordsOfLine line:line.text] ?: [NSNull null]];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [lines enumerateObjectsUsingBlock:^(YTMULyricsLine *line, NSUInteger index, BOOL *stop) {
                line.words = words[index];
                line.romaji = romaji[index] == [NSNull null] ? nil : romaji[index];
                line.hasRomaji = YES;
            }];
            self.isPrepared = YES;
            completion();
        });
    });
}

- (instancetype)initWithText:(NSString *)text {
    self = [super init];
    if (!self) return nil;
    text = [YTMUJapanese withUsualKanji:text];

    NSRegularExpression *timeTag = [NSRegularExpression regularExpressionWithPattern:@"\\G\\s*\\[(\\d+):(\\d+(?:\\.\\d+)?)\\]" options:0 error:nil];
    NSMutableArray<YTMULyricsLine *> *syncedLines = [NSMutableArray array];
    NSMutableArray<YTMULyricsLine *> *plainLines = [NSMutableArray array];
    NSMutableDictionary *readings = [NSMutableDictionary dictionaryWithDictionary:[[NSUserDefaults standardUserDefaults] dictionaryForKey:kReadingsKey]];

    NSMutableArray<NSArray<NSString *> *> *singleReadings = [NSMutableArray array];

    for (NSString *line in [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        if ([line isEqualToString:kKeepTag]) continue;
        if ([line hasPrefix:kOffsetTag]) {
            _offset = [line substringFromIndex:kOffsetTag.length].doubleValue;
            continue;
        }
        if ([line hasPrefix:kSingleReadingTag]) {
            NSArray<NSString *> *reading = singleReading(line);
            if (reading) [singleReadings addObject:reading];
            continue;
        }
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
            syncedLine.savedTime = [line substringWithRange:[tag rangeAtIndex:1]].doubleValue * 60 + [line substringWithRange:[tag rangeAtIndex:2]].doubleValue;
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
        return a.savedTime < b.savedTime ? NSOrderedAscending : a.savedTime > b.savedTime ? NSOrderedDescending : NSOrderedSame;
    }];
    for (YTMULyricsLine *line in syncedLines) line.time = line.savedTime + _offset;
    _lines = [_isSynced ? syncedLines : plainLines copy];
    _isJapanese = [YTMUJapanese isJapanese:[[_lines valueForKey:@"text"] componentsJoinedByString:@"\n"]];
    _readings = [readings copy];
    [self addSingleReadings:singleReadings];
    return self;
}

- (void)setOffset:(NSTimeInterval)offset {
    offset = round(MAX(-kMaxOffset, MIN(kMaxOffset, offset)) * 100) / 100;
    if (offset == _offset || !self.isSynced) return;
    _offset = offset;
    for (YTMULyricsLine *line in self.lines) line.time = line.savedTime + offset;
    [self saveLine:offset != 0 ? [NSString stringWithFormat:@"%@%.2f]", kOffsetTag, offset] : nil forTag:kOffsetTag];
    [[NSNotificationCenter defaultCenter] postNotificationName:YTMULyricsDidMove object:self];
}

- (NSInteger)lineIndexAtTime:(NSTimeInterval)time {
    NSInteger index = -1;
    for (YTMULyricsLine *line in self.lines) {
        if (line.time > time) break;
        index++;
    }
    return index;
}

// By name of the song, whether its saved lyrics are romaji that should be replaced
+ (NSMutableDictionary<NSString *, NSNumber *> *)romanizedNames {
    static NSMutableDictionary *names;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        names = [NSMutableDictionary dictionary];
    });
    return names;
}

+ (BOOL)shouldFetchForSong:(YTMUOfflineSong *)song {
    if (![[NSFileManager defaultManager] fileExistsAtPath:song.lyricsURL.path]) return YES;

    NSNumber *isRomanized = [self romanizedNames][song.name];
    if (!isRomanized) {
        NSString *text = [NSString stringWithContentsOfURL:song.lyricsURL encoding:NSUTF8StringEncoding error:nil];
        isRomanized = @(text && ![text containsString:kKeepTag] && [YTMUJapanese isRomanized:text]);
        [self romanizedNames][song.name] = isRomanized;
    }
    return isRomanized.boolValue;
}

// Not searched again
+ (void)keepLyricsOfSong:(YTMUOfflineSong *)song {
    NSString *text = [NSString stringWithContentsOfURL:song.lyricsURL encoding:NSUTF8StringEncoding error:nil];
    if (!text) return;
    [[text stringByAppendingFormat:@"\n%@", kKeepTag] writeToURL:song.lyricsURL atomically:YES encoding:NSUTF8StringEncoding error:nil];
    [[self romanizedNames] removeObjectForKey:song.name];
}

+ (instancetype)savedForSong:(YTMUOfflineSong *)song {
    return [self lyricsAtURL:song.lyricsURL];
}

- (BOOL)setReading:(NSString *)reading forWord:(NSString *)word {
    NSString *tag = [NSString stringWithFormat:@"%@%@=", kReadingTag, word];
    if (![self saveLine:reading ? [NSString stringWithFormat:@"%@%@]", tag, reading] : nil forTag:tag]) return NO;
    if (!reading) [YTMULyrics saveReadingInAllSongs:nil forWord:word];
    return YES;
}

- (BOOL)setReading:(NSString *)reading forWord:(NSString *)word at:(NSUInteger)location ofLine:(NSInteger)index {
    NSString *text = self.lines[index].text;
    NSInteger number = 0;
    for (NSInteger i = 0; i < index; i++) if ([self.lines[i].text isEqualToString:text]) number++;
    NSString *newLine = reading ? [NSString stringWithFormat:@"%@%ld:%lu:%@=%@:%@]", kSingleReadingTag, (long)number, (unsigned long)location, word, reading, text] : nil;
    return [self saveLine:newLine insteadOf:^BOOL(NSString *line) {
        NSArray<NSString *> *other = singleReading(line);
        if (!other || other[0].integerValue != number || ![other[4] isEqualToString:text]) return NO;
        return NSIntersectionRange(NSMakeRange(location, word.length), NSMakeRange(other[1].integerValue, other[2].length)).length > 0;
    }];
}

- (BOOL)setReadingInAllSongs:(NSString *)reading forWord:(NSString *)word {
    // One of the song would be preferred
    if (![self setReading:nil forWord:word]) return NO;
    [YTMULyrics saveReadingInAllSongs:reading forWord:word];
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
    [[self romanizedNames] removeObjectForKey:song.name];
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

static NSString *textOfResult(NSDictionary *result, BOOL hasTimes) {
    NSString *syncedText = stringValue(result, @"syncedLyrics");
    NSString *plainText = stringValue(result, @"plainLyrics");
    if (syncedText.length > 0 && hasTimes) return syncedText;
    if (plainText.length > 0) return plainText;
    return stringWithoutPattern(@"(?m)^(\\s*\\[[\\d:.]+\\])+[ \\t]*", syncedText);
}

// The best of all sources. Without a videoID, a video of the song is searched.
static NSDictionary *bestOfAll(NSString *videoID, NSString *artist, NSString *title, NSTimeInterval duration, BOOL *failed) {
    NSDictionary *original;
    if (!videoID) original = youTubeSong(artist, title, duration);
    NSDictionary *youTube = youTubeResult(videoID ?: original[@"id"], artist, title, videoID ? duration : durationOf(original));
    if (youTube && isRomanized(youTube)) youTube = nil;
    if (timesRank(youTube, duration) == 2) return youTube;

    BOOL isSynced = NO;
    NSDictionary *otherResult = bestResult(artist, nil, title, duration, &isSynced, failed);
    if (!*failed && !isSynced) {
        if (videoID) original = youTubeSong(artist, title, duration);
        if (original && ![tokens(original[@"title"]) isEqualToSet:tokens(title)]) {
            NSDictionary *originalResult = bestResult(original[@"artist"], artist, original[@"title"], duration, &isSynced, failed);
            if (originalResult && (isSynced || !otherResult || timesRank(originalResult, duration) > timesRank(otherResult, duration))) otherResult = originalResult;
        }
        if (!youTube && !otherResult && !*failed) otherResult = bestResultForCover(title, duration, failed);
        if (!youTube && !otherResult && !*failed && original) otherResult = bestResultForCover(original[@"title"], duration, failed);
    }
    return !youTube || timesRank(otherResult, duration) > timesRank(youTube, duration) ? otherResult : youTube;
}

+ (void)fetchForSong:(YTMUOfflineSong *)song completion:(void (^)(YTMULyricsResult))completion {
    // The song may be moved while this runs
    NSURL *audioURL = song.audioURL;
    NSString *artist = song.artist, *title = song.title;
    NSString *videoID = [YTMUAutoDownloader videoIDForName:song.name];

    dispatch_async([self requestQueue], ^{
        NSTimeInterval duration = durationOfFile(audioURL);
        BOOL failed = NO;
        NSDictionary *result = bestOfAll(videoID, artist, title, duration, &failed);

        dispatch_async(dispatch_get_main_queue(), ^{
            if (![self shouldFetchForSong:song]) { // Chosen by hand in the meantime
                completion(YTMULyricsFound);
            } else if (result && [self saveText:textOfResult(result, timesRank(result, duration) > 0) forSong:song]) {
                completion(YTMULyricsFound);
            } else {
                if (!failed && !result) [self keepLyricsOfSong:song];
                completion(failed ? YTMULyricsFailed : YTMULyricsNotFound);
            }
        });
    });
}

#pragma mark - Without a saved song

+ (NSURL *)cacheURLForVideoID:(NSString *)videoID {
    NSURL *caches = [[NSFileManager defaultManager] URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    return [[caches URLByAppendingPathComponent:@"YTMULyrics"] URLByAppendingPathComponent:[videoID stringByAppendingPathExtension:@"lrc"]];
}

// Written ones can't be found again
+ (NSURL *)writtenURLForVideoID:(NSString *)videoID {
    NSURL *support = [[NSFileManager defaultManager] URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    return [[support URLByAppendingPathComponent:@"YTMULyrics"] URLByAppendingPathComponent:[videoID stringByAppendingPathExtension:@"lrc"]];
}

+ (NSURL *)currentURLForVideoID:(NSString *)videoID {
    NSURL *url = [self writtenURLForVideoID:videoID];
    return [url checkResourceIsReachableAndReturnError:nil] ? url : [self cacheURLForVideoID:videoID];
}

+ (instancetype)cachedForVideoID:(NSString *)videoID {
    return [self lyricsAtURL:[self currentURLForVideoID:videoID]];
}

+ (BOOL)saveText:(NSString *)text forVideoID:(NSString *)videoID {
    if (![self saveText:text atURL:[self cacheURLForVideoID:videoID]]) return NO;
    [[NSFileManager defaultManager] removeItemAtURL:[self writtenURLForVideoID:videoID] error:nil]; // Others were chosen
    [[NSNotificationCenter defaultCenter] postNotificationName:YTMULyricsDidSave object:videoID];
    return YES;
}

+ (BOOL)saveText:(NSString *)text atURL:(NSURL *)url {
    [[NSFileManager defaultManager] createDirectoryAtURL:url.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    return text.length > 0 && [text writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

+ (void)fetchForAppSource:(YTMULyricsSource *)source completion:(void (^)(YTMULyricsResult))completion {
    static YTMULyricsSource *lastSource;
    @synchronized (self) {
        lastSource = source;
    }
    dispatch_async([self requestQueue], ^{
        @synchronized (self) {
            if (lastSource != source) return; // Skipped while others were requested
        }
        BOOL failed = NO;
        NSDictionary *result = bestOfAll(source.videoID, source.artist, source.title, source.duration, &failed);
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL isChosen = [self cachedForVideoID:source.videoID] != nil; // By hand in the meantime
            BOOL isFound = isChosen || (result && [self saveText:textOfResult(result, timesRank(result, source.duration) > 0) forVideoID:source.videoID]);
            completion(isFound ? YTMULyricsFound : failed ? YTMULyricsFailed : YTMULyricsNotFound);
        });
    });
}

#pragma mark - By hand

+ (void)search:(NSString *)query forSource:(YTMULyricsSource *)source completion:(void (^)(NSArray<NSDictionary *> *))completion {
    NSString *artist = source.artist, *title = source.title, *videoID = source.videoID;

    dispatch_async([self requestQueue], ^{
        NSTimeInterval duration = source.duration;
        NSDictionary *original;
        if (!videoID) original = youTubeSong(artist, title, duration);
        NSDictionary *youTube = youTubeResult(videoID ?: original[@"id"], artist, title, videoID ? duration : durationOf(original));

        NSArray *found = results(@{@"q": query});
        if (found && found.count == 0) {
            if (videoID) original = youTubeSong(artist, title, duration);
            if (original) found = results(@{@"q": [NSString stringWithFormat:@"%@ %@", original[@"artist"], original[@"title"]]});
            if (found && found.count == 0) found = results(@{@"track_name": possibleTitlesOfCover(original[@"title"] ?: title).firstObject ?: title});
        }
        if (youTube) found = [@[youTube] arrayByAddingObjectsFromArray:found ?: @[]];
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(found);
        });
    });
}

+ (NSString *)descriptionOfResult:(NSDictionary *)result {
    NSInteger duration = durationOf(result);
    NSString *mark = stringValue(result, @"syncedLyrics").length > 0 ? @" ⏱" : @"";
    if (isRomanized(result)) mark = [mark stringByAppendingFormat:@" [%@]", LOC(@"ROMAJI")];
    if (result[@"isFromYouTube"]) mark = [mark stringByAppendingString:@" [YouTube Music]"];
    return [NSString stringWithFormat:@"%@ - %@ (%ld:%02ld)%@", stringValue(result, @"artistName"), stringValue(result, @"trackName"), (long)(duration / 60), (long)(duration % 60), mark];
}

+ (BOOL)saveResult:(NSDictionary *)result forSource:(YTMULyricsSource *)source {
    NSString *text = textOfResult(result, YES); // The user sees the length, and can move them
    if (isRomanized(result)) text = [text stringByAppendingFormat:@"\n%@", kKeepTag];
    return source.song ? [self saveText:text forSong:source.song] : [self saveText:text forVideoID:source.videoID];
}

+ (BOOL)saveWrittenText:(NSString *)text forSource:(YTMULyricsSource *)source {
    if (text.length == 0 || (!source.song && !source.videoID)) return NO;
    NSURL *formerURL = source.song ? source.song.lyricsURL : [self currentURLForVideoID:source.videoID];
    NSString *formerText = [NSString stringWithContentsOfURL:formerURL encoding:NSUTF8StringEncoding error:nil];
    NSMutableArray<NSString *> *lines = [NSMutableArray arrayWithObject:text];
    for (NSString *line in [formerText componentsSeparatedByString:@"\n"]) if ([line hasPrefix:kReadingTag] || [line hasPrefix:kSingleReadingTag]) [lines addObject:line];
    [lines addObject:kKeepTag];
    text = [lines componentsJoinedByString:@"\n"];
    if (source.song) return [self saveText:text forSong:source.song];
    if (![self saveText:text atURL:[self writtenURLForVideoID:source.videoID]]) return NO;
    [[NSNotificationCenter defaultCenter] postNotificationName:YTMULyricsDidSave object:source.videoID];
    return YES;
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
    if (!song || ![self shouldFetchForSong:song]) return;
    // Those that were already shown online, with what the user changed
    NSString *videoID = [YTMUAutoDownloader videoIDForName:name];
    NSString *text = videoID ? [NSString stringWithContentsOfURL:[self currentURLForVideoID:videoID] encoding:NSUTF8StringEncoding error:nil] : nil;
    if (text && [self saveText:text forSong:song] && ![self shouldFetchForSong:song]) return;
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
        if ([self shouldFetchForSong:pendingSongs.firstObject]) song = pendingSongs.firstObject;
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
