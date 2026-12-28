#import "YTMUSongClip.h"
#import "FFMpegDownloader.h"
#import "YTMUOfflineLibrary.h"
#import "YTMUOfflineMode.h"

static const NSTimeInterval kTimeout = 20;

// Calls the handler on any thread
static void download(NSURL *url, void (^handler)(NSData *data)) {
    NSURLRequest *request = [NSURLRequest requestWithURL:url cachePolicy:NSURLRequestUseProtocolCachePolicy timeoutInterval:kTimeout];
    [[[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        BOOL isOK = ![response isKindOfClass:[NSHTTPURLResponse class]] || ((NSHTTPURLResponse *)response).statusCode / 100 == 2;
        handler(!error && isOK && data.length > 0 ? data : nil);
    }] resume];
}

static NSData *downloadNow(NSURL *url) {
    __block NSData *result;
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    download(url, ^(NSData *data) {
        result = data;
        dispatch_semaphore_signal(semaphore);
    });
    dispatch_semaphore_wait(semaphore, DISPATCH_TIME_FOREVER);
    return result;
}

// The song is a list of files with a few seconds each
@interface YTMUSongSegment : NSObject
@property (nonatomic, strong) NSURL *url;
@property (nonatomic) NSTimeInterval start;
@property (nonatomic) NSTimeInterval duration;
@end

@implementation YTMUSongSegment
@end

@interface YTMUSongClip () <ExecuteDelegate>
@property (nonatomic, strong) NSURL *songURL; // Of a saved song
@property (nonatomic, copy) NSString *manifestURL;
// The others are only used on the queue
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, strong) NSURL *directory;
@property (nonatomic, copy) NSArray<YTMUSongSegment *> *segments;
@property (nonatomic) BOOL hasMap; // Something that all segments have in common
@property (nonatomic, strong) NSMutableSet<NSString *> *files; // That are complete
@property (nonatomic, strong) dispatch_semaphore_t conversion;
@property (nonatomic) int conversionResult;
@end

@implementation YTMUSongClip

+ (instancetype)clipOfSong:(YTMUOfflineSong *)song {
    YTMUSongClip *clip = [[self alloc] init];
    clip.songURL = song.audioURL;
    return clip;
}

+ (instancetype)clipOfManifestURL:(NSString *)manifestURL {
    YTMUSongClip *clip = [[self alloc] init];
    clip.manifestURL = manifestURL;
    clip.queue = dispatch_queue_create("YTMUSongClip", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    clip.files = [NSMutableSet set];
    clip.directory = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:[@"ytmu_clip_" stringByAppendingString:[NSUUID UUID].UUIDString]];
    return clip;
}

- (void)dealloc {
    if (_directory) [[NSFileManager defaultManager] removeItemAtURL:_directory error:nil];
}

- (void)loadFrom:(NSTimeInterval)start to:(NSTimeInterval)end completion:(void (^)(NSURL *, NSTimeInterval))completion {
    if (self.songURL) return completion([self.songURL checkResourceIsReachableAndReturnError:nil] ? self.songURL : nil, 0);
    if (self.manifestURL.length == 0 || YTMUOfflineMode.isOffline) return completion(nil, 0);
    dispatch_async(self.queue, ^{
        NSTimeInterval offset = 0;
        NSURL *url = [self fileFrom:start to:end offset:&offset];
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(url, offset);
        });
    });
}

#pragma mark - Download, on the queue

- (BOOL)loadSegments {
    if (self.segments) return YES;
    [[NSFileManager defaultManager] createDirectoryAtURL:self.directory withIntermediateDirectories:YES attributes:nil error:nil];
    NSURL *manifest = [NSURL URLWithString:self.manifestURL];
    NSString *address = manifest ? [FFMpegDownloader audioURLFromManifest:manifest] : nil;
    NSURL *listURL = address.length > 0 ? [NSURL URLWithString:address] : nil;
    NSData *data = listURL ? downloadNow(listURL) : nil;
    NSString *list = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;

    NSMutableArray<YTMUSongSegment *> *segments = [NSMutableArray array];
    NSTimeInterval time = 0, duration = 0;
    for (NSString *untrimmed in [list componentsSeparatedByString:@"\n"]) {
        NSString *line = [untrimmed stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if ([line hasPrefix:@"#EXTINF:"]) {
            duration = [line substringFromIndex:8].doubleValue;
        } else if ([line hasPrefix:@"#EXT-X-MAP:"]) {
            NSRange from = [line rangeOfString:@"URI=\""];
            NSString *rest = from.location == NSNotFound ? nil : [line substringFromIndex:NSMaxRange(from)];
            NSURL *url = [NSURL URLWithString:[rest componentsSeparatedByString:@"\""].firstObject ?: @"" relativeToURL:listURL];
            NSData *map = url ? downloadNow(url) : nil;
            if (![map writeToURL:[self.directory URLByAppendingPathComponent:@"map.mp4"] atomically:YES]) return NO;
            self.hasMap = YES;
        } else if (line.length > 0 && ![line hasPrefix:@"#"]) {
            YTMUSongSegment *segment = [[YTMUSongSegment alloc] init];
            segment.url = [NSURL URLWithString:line relativeToURL:listURL];
            segment.start = time;
            segment.duration = duration;
            if (!segment.url) return NO;
            [segments addObject:segment];
            time += duration;
            duration = 0;
        }
    }
    if (segments.count > 0) self.segments = segments;
    return self.segments != nil;
}

// All at the same time
- (BOOL)downloadSegments:(NSIndexSet *)indexes {
    NSURL *directory = self.directory;
    NSMutableSet<NSString *> *newFiles = [NSMutableSet set];
    __block NSUInteger missing = 0;
    dispatch_group_t group = dispatch_group_create();
    [indexes enumerateIndexesUsingBlock:^(NSUInteger index, BOOL *stop) {
        NSString *name = [NSString stringWithFormat:@"%lu.ts", (unsigned long)index];
        if ([self.files containsObject:name]) return;
        missing++;
        dispatch_group_enter(group);
        download(self.segments[index].url, ^(NSData *data) {
            if ([data writeToURL:[directory URLByAppendingPathComponent:name] atomically:YES]) {
                @synchronized (newFiles) {
                    [newFiles addObject:name];
                }
            }
            dispatch_group_leave(group);
        });
    }];
    dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
    [self.files unionSet:newFiles];
    return newFiles.count == missing;
}

- (NSURL *)fileFrom:(NSTimeInterval)start to:(NSTimeInterval)end offset:(NSTimeInterval *)offset {
    if (![self loadSegments]) return nil;
    NSIndexSet *indexes = [self.segments indexesOfObjectsPassingTest:^BOOL(YTMUSongSegment *segment, NSUInteger index, BOOL *stop) {
        return segment.start + segment.duration > start && segment.start < end;
    }];
    if (indexes.count == 0) return nil;
    *offset = self.segments[indexes.firstIndex].start;
    NSString *name = [NSString stringWithFormat:@"clip%lu-%lu.m4a", (unsigned long)indexes.firstIndex, (unsigned long)indexes.lastIndex];
    NSURL *url = [self.directory URLByAppendingPathComponent:name];
    if ([self.files containsObject:name]) return url;
    if (![self downloadSegments:indexes]) return nil;

    NSMutableString *list = [NSMutableString stringWithString:@"#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-TARGETDURATION:60\n#EXT-X-PLAYLIST-TYPE:VOD\n"];
    if (self.hasMap) [list appendString:@"#EXT-X-MAP:URI=\"map.mp4\"\n"];
    [indexes enumerateIndexesUsingBlock:^(NSUInteger index, BOOL *stop) {
        [list appendFormat:@"#EXTINF:%f,\n%lu.ts\n", self.segments[index].duration, (unsigned long)index];
    }];
    [list appendString:@"#EXT-X-ENDLIST\n"];
    NSURL *listURL = [self.directory URLByAppendingPathComponent:@"list.m3u8"];
    if (![list writeToURL:listURL atomically:YES encoding:NSUTF8StringEncoding error:nil]) return nil;

    self.conversion = dispatch_semaphore_create(0);
    [MobileFFmpeg executeWithArgumentsAsync:@[@"-y", @"-i", listURL.path, @"-vn", @"-c", @"copy", url.path] withCallback:self];
    dispatch_semaphore_wait(self.conversion, DISPATCH_TIME_FOREVER);
    if (self.conversionResult != RETURN_CODE_SUCCESS) return nil;
    [self.files addObject:name];
    return url;
}

- (void)executeCallback:(long)executionId :(int)returnCode {
    self.conversionResult = returnCode;
    dispatch_semaphore_signal(self.conversion);
}

@end
