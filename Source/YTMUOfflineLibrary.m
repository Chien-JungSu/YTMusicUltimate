#import "YTMUOfflineLibrary.h"
#import <AVFoundation/AVFoundation.h>
#import "YTMUOfflinePlayer.h"
#import "Headers/Localization.h"

static NSString *const kDurationsKey = @"YTMUltimateDurations";

static NSString *const kSortKey = @"YTMUltimateOfflineSort";

@interface YTMUOfflineSong ()
@property (nonatomic, copy) NSString *searchableName;
@end

@implementation YTMUOfflineSong

- (void)setPath:(NSString *)path {
    _path = [path copy];
    self.searchableName = nil;
}

// Every word must be somewhere in the artist or title
- (BOOL)matchesSearch:(NSString *)text {
    if (!self.searchableName) self.searchableName = [YTMUOfflineLibrary searchableText:self.name];
    for (NSString *word in [[YTMUOfflineLibrary searchableText:text] componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]) {
        if (word.length > 0 && ![self.searchableName containsString:word]) return NO;
    }
    return YES;
}

- (NSString *)name {
    return self.path.lastPathComponent.stringByDeletingPathExtension;
}

- (NSString *)title {
    NSRange separator = [self.name rangeOfString:@" - "];
    return separator.location == NSNotFound ? self.name : [self.name substringFromIndex:NSMaxRange(separator)];
}

- (NSString *)artist {
    NSRange separator = [self.name rangeOfString:@" - "];
    return separator.location == NSNotFound ? @"" : [self.name substringToIndex:separator.location];
}

- (NSString *)folder {
    return self.path.stringByDeletingLastPathComponent;
}

- (NSURL *)audioURL {
    return [[YTMUOfflineLibrary URLOfFolder:@""] URLByAppendingPathComponent:self.path];
}

- (NSURL *)coverURL {
    return [[YTMUOfflineLibrary URLOfFolder:self.folder] URLByAppendingPathComponent:[self.name stringByAppendingString:@".png"]];
}

- (NSURL *)lyricsURL {
    return [[YTMUOfflineLibrary URLOfFolder:self.folder] URLByAppendingPathComponent:[self.name stringByAppendingString:@".lrc"]];
}

- (UIImage *)loadCover {
    return [UIImage imageWithContentsOfFile:self.coverURL.path];
}

@end

@implementation YTMUOfflineLibrary

+ (YTMUOfflineSort)sort {
    return [[NSUserDefaults standardUserDefaults] integerForKey:kSortKey];
}

+ (void)setSort:(YTMUOfflineSort)sort {
    [[NSUserDefaults standardUserDefaults] setInteger:sort forKey:kSortKey];
}

#pragma mark - Reading

+ (NSURL *)URLOfFolder:(NSString *)folder {
    NSURL *documentsURL = [[[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask] lastObject];
    NSURL *downloadsURL = [documentsURL URLByAppendingPathComponent:@"YTMusicUltimate" isDirectory:YES];
    return folder.length > 0 ? [downloadsURL URLByAppendingPathComponent:folder isDirectory:YES] : downloadsURL;
}

+ (NSArray<NSString *> *)folders {
    NSArray<NSURL *> *files = [[NSFileManager defaultManager] contentsOfDirectoryAtURL:[self URLOfFolder:@""] includingPropertiesForKeys:@[NSURLIsDirectoryKey] options:NSDirectoryEnumerationSkipsHiddenFiles error:nil];
    NSMutableArray<NSString *> *folders = [NSMutableArray array];
    for (NSURL *file in files) {
        NSNumber *isDirectory;
        [file getResourceValue:&isDirectory forKey:NSURLIsDirectoryKey error:nil];
        if (isDirectory.boolValue) [folders addObject:file.lastPathComponent];
    }
    return [folders sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
}

+ (NSArray<NSString *> *)allFolders {
    return [@[@""] arrayByAddingObjectsFromArray:[self folders]];
}

+ (NSString *)displayNameOfFolder:(NSString *)folder {
    return folder.length > 0 ? folder : LOC(@"DEFAULT_FOLDER");
}

+ (NSArray<YTMUOfflineSong *> *)songsInFolder:(NSString *)folder {
    NSMutableArray<YTMUOfflineSong *> *songs = [NSMutableArray array];

    for (NSString *name in folder ? @[folder] : [self allFolders]) {
        NSArray<NSURL *> *files = [[NSFileManager defaultManager] contentsOfDirectoryAtURL:[self URLOfFolder:name] includingPropertiesForKeys:@[NSURLCreationDateKey, NSURLFileSizeKey] options:NSDirectoryEnumerationSkipsHiddenFiles error:nil];

        NSMutableDictionary<NSString *, NSNumber *> *sizes = [NSMutableDictionary dictionary];
        for (NSURL *file in files) {
            NSNumber *size;
            [file getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
            sizes[file.lastPathComponent] = size;
        }

        for (NSURL *file in files) {
            NSString *extension = file.pathExtension.lowercaseString;
            if (![extension isEqualToString:@"m4a"] && ![extension isEqualToString:@"mp3"]) continue;

            NSDate *date;
            [file getResourceValue:&date forKey:NSURLCreationDateKey error:nil];

            YTMUOfflineSong *song = [[YTMUOfflineSong alloc] init];
            song.path = [name stringByAppendingPathComponent:file.lastPathComponent];
            song.date = date ?: [NSDate distantPast];
            for (NSString *part in @[file.lastPathComponent, song.coverURL.lastPathComponent, song.lyricsURL.lastPathComponent]) {
                song.size += sizes[part].longLongValue;
            }
            [songs addObject:song];
        }
    }

    YTMUOfflineSort sort = self.sort;
    [songs sortUsingComparator:^NSComparisonResult(YTMUOfflineSong *a, YTMUOfflineSong *b) {
        NSComparisonResult result = NSOrderedSame;
        if (sort == YTMUOfflineSortNewest) result = [b.date compare:a.date];
        if (sort == YTMUOfflineSortOldest) result = [a.date compare:b.date];
        if (sort == YTMUOfflineSortArtist) result = [a.artist localizedStandardCompare:b.artist];
        if (result == NSOrderedSame) result = [a.title localizedStandardCompare:b.title];
        return result == NSOrderedSame ? [a.path compare:b.path] : result;
    }];
    return songs;
}

static NSString *textOfDuration(NSTimeInterval duration) {
    NSDateComponentsFormatter *formatter = [[NSDateComponentsFormatter alloc] init];
    formatter.unitsStyle = NSDateComponentsFormatterUnitsStyleShort;
    formatter.allowedUnits = duration < 60 ? NSCalendarUnitSecond : NSCalendarUnitHour | NSCalendarUnitMinute;
    return [formatter stringFromTimeInterval:duration];
}

+ (void)durationOfSongs:(NSArray<YTMUOfflineSong *> *)songs completion:(void (^)(NSString *))completion {
    static NSMutableDictionary<NSString *, NSNumber *> *durations;
    static dispatch_queue_t queue;
    if (!durations) {
        durations = [NSMutableDictionary dictionaryWithDictionary:[[NSUserDefaults standardUserDefaults] dictionaryForKey:kDurationsKey]];
        queue = dispatch_queue_create("ytmu.durations", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
    }

    // By their names, so that moving them changes nothing
    NSMutableDictionary<NSString *, NSURL *> *missing = [NSMutableDictionary dictionary];
    for (YTMUOfflineSong *song in songs) {
        if (!durations[song.name]) missing[song.name] = song.audioURL;
    }
    void (^finish)(void) = ^{
        NSTimeInterval total = 0;
        for (YTMUOfflineSong *song in songs) total += durations[song.name].doubleValue;
        completion(textOfDuration(total));
    };
    if (missing.count == 0) {
        finish();
        return;
    }

    dispatch_async(queue, ^{
        NSMutableDictionary<NSString *, NSNumber *> *found = [NSMutableDictionary dictionary];
        for (NSString *name in missing) {
            @autoreleasepool {
                NSTimeInterval duration = CMTimeGetSeconds([AVURLAsset URLAssetWithURL:missing[name] options:nil].duration);
                if (isfinite(duration) && duration > 0) found[name] = @(duration);
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [durations addEntriesFromDictionary:found];
            if (found.count > 0) [[NSUserDefaults standardUserDefaults] setObject:durations forKey:kDurationsKey];
            finish();
        });
    });
}

+ (NSString *)sizeOfSongs:(NSArray<YTMUOfflineSong *> *)songs {
    long long size = 0;
    for (YTMUOfflineSong *song in songs) size += song.size;
    return [NSByteCountFormatter stringFromByteCount:size countStyle:NSByteCountFormatterCountStyleFile];
}

+ (YTMUOfflineSong *)songForName:(NSString *)name {
    for (NSString *folder in [self allFolders]) {
        YTMUOfflineSong *song = [[YTMUOfflineSong alloc] init];
        song.path = [folder stringByAppendingPathComponent:[name stringByAppendingString:@".m4a"]];
        if ([[NSFileManager defaultManager] fileExistsAtPath:song.audioURL.path]) return song;
    }
    return nil;
}

+ (NSURL *)audioURLForName:(NSString *)name {
    return [self songForName:name].audioURL;
}

+ (NSString *)searchableText:(NSString *)text {
    text = text.precomposedStringWithCompatibilityMapping;
    text = [text stringByApplyingTransform:@"Hant-Hans" reverse:NO] ?: text;
    text = [text stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch locale:nil];
    return text.precomposedStringWithCanonicalMapping;
}

#pragma mark - Folder covers

+ (NSURL *)customCoverURLOfFolder:(NSString *)folder {
    return [[self URLOfFolder:folder] URLByAppendingPathComponent:@".cover.jpg"];
}

+ (BOOL)hasCustomCoverOfFolder:(NSString *)folder {
    return [[NSFileManager defaultManager] fileExistsAtPath:[self customCoverURLOfFolder:folder].path];
}

+ (BOOL)setCover:(UIImage *)cover ofFolder:(NSString *)folder {
    NSURL *url = [self customCoverURLOfFolder:folder];
    if (!cover) return [[NSFileManager defaultManager] removeItemAtURL:url error:nil];
    if (cover.size.width <= 0 || cover.size.height <= 0) return NO;

    UIImage *image = [self squareImageOfSize:600 covers:@[cover]];
    [[NSFileManager defaultManager] createDirectoryAtURL:[self URLOfFolder:folder] withIntermediateDirectories:YES attributes:nil error:nil];
    return [UIImageJPEGRepresentation(image, 0.9) writeToURL:url atomically:YES];
}

+ (UIImage *)coverOfFolder:(NSString *)folder songs:(NSArray<YTMUOfflineSong *> *)songs {
    UIImage *customCover = [UIImage imageWithContentsOfFile:[self customCoverURLOfFolder:folder].path];
    if (customCover) return customCover;

    NSMutableArray<UIImage *> *covers = [NSMutableArray array];
    for (YTMUOfflineSong *song in songs) {
        UIImage *cover = [song loadCover];
        if (cover.size.width > 0 && cover.size.height > 0) [covers addObject:cover];
        if (covers.count == 4) break;
    }
    if (covers.count == 0) return nil;
    return [self squareImageOfSize:300 covers:covers.count == 4 ? covers : @[covers.firstObject]];
}

// One that fills it, or four in the corners
+ (UIImage *)squareImageOfSize:(CGFloat)size covers:(NSArray<UIImage *> *)covers {
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.scale = 1;
    format.opaque = YES;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(size, size) format:format];

    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGFloat side = covers.count == 4 ? size / 2 : size;
        [covers enumerateObjectsUsingBlock:^(UIImage *cover, NSUInteger index, BOOL *stop) {
            CGRect square = CGRectMake(index % 2 * side, index / 2 * side, side, side);
            CGFloat scale = side / MIN(cover.size.width, cover.size.height);
            CGSize coverSize = CGSizeMake(cover.size.width * scale, cover.size.height * scale);
            CGContextSaveGState(context.CGContext);
            UIRectClip(square);
            [cover drawInRect:CGRectMake(CGRectGetMidX(square) - coverSize.width / 2, CGRectGetMidY(square) - coverSize.height / 2, coverSize.width, coverSize.height)];
            CGContextRestoreGState(context.CGContext);
        }];
    }];
}

#pragma mark - Folders

+ (NSString *)validName:(NSString *)name {
    name = [[name stringByReplacingOccurrencesOfString:@"/" withString:@""] stringByReplacingOccurrencesOfString:@":" withString:@""];
    name = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    while ([name hasPrefix:@"."]) name = [name substringFromIndex:1]; // Would be hidden
    if (name.length > 60) name = [name substringWithRange:[name rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, 60)]];
    return name.length > 0 ? name : nil;
}

+ (NSString *)existingFolder:(NSString *)name {
    if ([name localizedCaseInsensitiveCompare:LOC(@"DEFAULT_FOLDER")] == NSOrderedSame) return @"";
    for (NSString *folder in [self folders]) {
        if ([name localizedCaseInsensitiveCompare:folder] == NSOrderedSame) return folder;
    }
    return nil;
}

+ (NSString *)createFolder:(NSString *)name {
    name = [self validName:name];
    if (!name) return nil;

    NSString *existing = [self existingFolder:name];
    if (existing) return existing;
    return [[NSFileManager defaultManager] createDirectoryAtURL:[self URLOfFolder:name] withIntermediateDirectories:YES attributes:nil error:nil] ? name : nil;
}

+ (NSString *)renameFolder:(NSString *)folder to:(NSString *)name {
    name = [self validName:name];
    if (!name || folder.length == 0) return nil;
    if ([name isEqualToString:folder]) return folder;

    // Only the case may be changed to something that exists
    NSString *existing = [self existingFolder:name];
    if (existing && ![existing isEqualToString:folder]) return nil;

    NSArray<YTMUOfflineSong *> *songs = [self songsInFolder:folder];
    if (![[NSFileManager defaultManager] moveItemAtURL:[self URLOfFolder:folder] toURL:[self URLOfFolder:name] error:nil]) return nil;

    NSMutableDictionary *paths = [NSMutableDictionary dictionary];
    for (YTMUOfflineSong *song in songs) paths[song.path] = [name stringByAppendingPathComponent:song.path.lastPathComponent];
    [[YTMUOfflinePlayer sharedInstance] didMovePaths:paths];
    return name;
}

+ (BOOL)deleteFolder:(NSString *)folder {
    if (folder.length == 0) return NO;
    if (![self moveSongs:[self songsInFolder:folder] toFolder:@""]) return NO;
    return [[NSFileManager defaultManager] removeItemAtURL:[self URLOfFolder:folder] error:nil];
}

#pragma mark - Songs

// Never replaces another song, that would delete it
+ (NSString *)freeNameFor:(NSString *)name extension:(NSString *)extension inFolder:(NSString *)folder {
    NSString *freeName = name;
    for (NSUInteger number = 2; ; number++) {
        NSURL *url = [[self URLOfFolder:folder] URLByAppendingPathComponent:[freeName stringByAppendingPathExtension:extension]];
        if (![[NSFileManager defaultManager] fileExistsAtPath:url.path]) return freeName;
        freeName = [NSString stringWithFormat:@"%@ (%ld)", name, (long)number];
    }
}

// Returns the new path, or nil if it failed
+ (NSString *)moveSong:(YTMUOfflineSong *)song toFolder:(NSString *)folder name:(NSString *)name {
    NSString *extension = song.path.pathExtension;
    name = [self freeNameFor:name extension:extension inFolder:folder];

    YTMUOfflineSong *movedSong = [[YTMUOfflineSong alloc] init];
    movedSong.path = [folder stringByAppendingPathComponent:[name stringByAppendingPathExtension:extension]];

    NSFileManager *manager = [NSFileManager defaultManager];
    if (![manager moveItemAtURL:song.audioURL toURL:movedSong.audioURL error:nil]) return nil;

    // Not every song has a cover and lyrics. Leftover ones would belong to a song that is gone.
    for (NSString *key in @[@"coverURL", @"lyricsURL"]) {
        [manager removeItemAtURL:[movedSong valueForKey:key] error:nil];
        [manager moveItemAtURL:[song valueForKey:key] toURL:[movedSong valueForKey:key] error:nil];
    }
    return movedSong.path;
}

+ (BOOL)moveSongs:(NSArray<YTMUOfflineSong *> *)songs toFolder:(NSString *)folder {
    [[NSFileManager defaultManager] createDirectoryAtURL:[self URLOfFolder:folder] withIntermediateDirectories:YES attributes:nil error:nil];

    BOOL success = YES;
    NSMutableDictionary *paths = [NSMutableDictionary dictionary];
    for (YTMUOfflineSong *song in songs) {
        if ([song.folder isEqualToString:folder]) continue;
        NSString *path = [self moveSong:song toFolder:folder name:song.name];
        if (path) {
            paths[song.path] = path;
        } else {
            success = NO;
        }
    }
    [[YTMUOfflinePlayer sharedInstance] didMovePaths:paths];
    return success;
}

+ (BOOL)renameSong:(YTMUOfflineSong *)song to:(NSString *)name {
    name = [[name stringByReplacingOccurrencesOfString:@"/" withString:@""] stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    if (name.length == 0) return NO;
    if ([name isEqualToString:song.name]) return YES;

    NSString *path = [self moveSong:song toFolder:song.folder name:name];
    if (path) [[YTMUOfflinePlayer sharedInstance] didMovePaths:@{song.path: path}];
    return path != nil;
}

+ (BOOL)removeSongs:(NSArray<YTMUOfflineSong *> *)songs {
    BOOL success = YES;
    NSMutableSet *paths = [NSMutableSet set];
    for (YTMUOfflineSong *song in songs) {
        if ([[NSFileManager defaultManager] removeItemAtURL:song.audioURL error:nil]) {
            [[NSFileManager defaultManager] removeItemAtURL:song.coverURL error:nil];
            [[NSFileManager defaultManager] removeItemAtURL:song.lyricsURL error:nil];
            [paths addObject:song.path];
        } else {
            success = NO;
        }
    }
    [[YTMUOfflinePlayer sharedInstance] didRemovePaths:paths];
    return success;
}

@end
