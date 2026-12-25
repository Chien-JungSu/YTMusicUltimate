#import "YTMUOfflineLibrary.h"
#import "YTMUOfflinePlayer.h"
#import "Headers/Localization.h"

static NSString *const kSortKey = @"YTMUltimateOfflineSort";

@implementation YTMUOfflineSong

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
        NSArray<NSURL *> *files = [[NSFileManager defaultManager] contentsOfDirectoryAtURL:[self URLOfFolder:name] includingPropertiesForKeys:@[NSURLCreationDateKey] options:NSDirectoryEnumerationSkipsHiddenFiles error:nil];

        for (NSURL *file in files) {
            NSString *extension = file.pathExtension.lowercaseString;
            if (![extension isEqualToString:@"m4a"] && ![extension isEqualToString:@"mp3"]) continue;

            NSDate *date;
            [file getResourceValue:&date forKey:NSURLCreationDateKey error:nil];

            YTMUOfflineSong *song = [[YTMUOfflineSong alloc] init];
            song.path = [name stringByAppendingPathComponent:file.lastPathComponent];
            song.date = date ?: [NSDate distantPast];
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

+ (NSURL *)audioURLForName:(NSString *)name {
    for (NSString *folder in [self allFolders]) {
        NSURL *url = [[self URLOfFolder:folder] URLByAppendingPathComponent:[name stringByAppendingString:@".m4a"]];
        if ([[NSFileManager defaultManager] fileExistsAtPath:url.path]) return url;
    }
    return nil;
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

    // Not every song has a cover. A leftover one would belong to a song that is gone.
    if ([manager fileExistsAtPath:song.coverURL.path]) {
        [manager removeItemAtURL:movedSong.coverURL error:nil];
        [manager moveItemAtURL:song.coverURL toURL:movedSong.coverURL error:nil];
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
            [paths addObject:song.path];
        } else {
            success = NO;
        }
    }
    [[YTMUOfflinePlayer sharedInstance] didRemovePaths:paths];
    return success;
}

@end
