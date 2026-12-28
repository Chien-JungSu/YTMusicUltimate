#import "YTMUSongClip.h"
#import "FFMpegDownloader.h"
#import "YTMUOfflineLibrary.h"
#import "YTMUOfflineMode.h"

static const NSTimeInterval kTimeout = 20;

static NSMutableSet<YTMUSongClip *> *converting; // Kept until FFmpeg calls them

static NSData *download(NSURL *url) {
    __block NSData *result;
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    NSURLRequest *request = [NSURLRequest requestWithURL:url cachePolicy:NSURLRequestUseProtocolCachePolicy timeoutInterval:kTimeout];
    [[[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        BOOL isOK = ![response isKindOfClass:[NSHTTPURLResponse class]] || ((NSHTTPURLResponse *)response).statusCode / 100 == 2;
        if (!error && isOK && data.length > 0) result = data;
        dispatch_semaphore_signal(semaphore);
    }] resume];
    dispatch_semaphore_wait(semaphore, DISPATCH_TIME_FOREVER);
    return result;
}

@interface YTMUSongClip () <ExecuteDelegate>
@property (nonatomic, copy) NSString *manifestURL;
@property (nonatomic, readwrite, strong) NSURL *url;
@property (nonatomic, readwrite) NSTimeInterval offset;
@property (nonatomic, strong) NSURL *directory; // Of a download
@property (nonatomic, copy) void (^didConvert)(BOOL success);
@end

@implementation YTMUSongClip

+ (instancetype)clipOfSong:(YTMUOfflineSong *)song {
    YTMUSongClip *clip = [[self alloc] init];
    clip.url = song.audioURL;
    return clip;
}

+ (instancetype)clipOfManifestURL:(NSString *)manifestURL {
    YTMUSongClip *clip = [[self alloc] init];
    clip.manifestURL = manifestURL;
    return clip;
}

- (void)dealloc {
    if (_directory) [[NSFileManager defaultManager] removeItemAtURL:_directory error:nil];
}

- (void)loadFrom:(NSTimeInterval)start to:(NSTimeInterval)end completion:(void (^)(BOOL))completion {
    if (self.url) return completion([self.url checkResourceIsReachableAndReturnError:nil]);
    NSURL *manifest = self.manifestURL.length > 0 ? [NSURL URLWithString:self.manifestURL] : nil;
    if (!manifest || YTMUOfflineMode.isOffline) return completion(NO);

    if (!self.directory) {
        self.directory = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:[@"ytmu_clip_" stringByAppendingString:[NSUUID UUID].UUIDString]];
        [[NSFileManager defaultManager] createDirectoryAtURL:self.directory withIntermediateDirectories:YES attributes:nil error:nil];
    }
    NSURL *directory = self.directory;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSTimeInterval offset = [YTMUSongClip downloadFrom:start to:end manifest:manifest directory:directory];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (offset < 0) return completion(NO);
            NSURL *url = [directory URLByAppendingPathComponent:@"clip.m4a"];
            __weak YTMUSongClip *weakSelf = self;
            self.didConvert = ^(BOOL success) {
                if (success) {
                    weakSelf.offset = offset;
                    weakSelf.url = url;
                }
                completion(success);
            };
            if (!converting) converting = [NSMutableSet set];
            [converting addObject:self];
            [MobileFFmpeg executeWithArgumentsAsync:@[@"-y", @"-i", [directory URLByAppendingPathComponent:@"list.m3u8"].path, @"-vn", @"-c", @"copy", url.path] withCallback:self];
        });
    });
}

- (void)executeCallback:(long)executionId :(int)returnCode {
    dispatch_async(dispatch_get_main_queue(), ^{
        void (^didConvert)(BOOL) = self.didConvert;
        self.didConvert = nil;
        if (didConvert) didConvert(returnCode == RETURN_CODE_SUCCESS);
        [converting removeObject:self];
    });
}

// The song is a list of files with a few seconds each. Saves those that are needed and a list of them, and
// returns where the first one starts, or -1 if it failed.
+ (NSTimeInterval)downloadFrom:(NSTimeInterval)start to:(NSTimeInterval)end manifest:(NSURL *)manifest directory:(NSURL *)directory {
    NSString *address = [FFMpegDownloader audioURLFromManifest:manifest];
    NSURL *listURL = address.length > 0 ? [NSURL URLWithString:address] : nil;
    NSData *data = listURL ? download(listURL) : nil;
    NSString *list = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
    if (list.length == 0) return -1;

    NSMutableString *newList = [NSMutableString stringWithString:@"#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-TARGETDURATION:60\n#EXT-X-PLAYLIST-TYPE:VOD\n"];
    NSTimeInterval time = 0, duration = 0, offset = -1;
    NSUInteger count = 0;
    for (NSString *untrimmed in [list componentsSeparatedByString:@"\n"]) {
        NSString *line = [untrimmed stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if ([line hasPrefix:@"#EXTINF:"]) {
            duration = [line substringFromIndex:8].doubleValue;
        } else if ([line hasPrefix:@"#EXT-X-MAP:"]) {
            // What all files have in common
            NSRange from = [line rangeOfString:@"URI=\""];
            NSString *rest = from.location == NSNotFound ? nil : [line substringFromIndex:NSMaxRange(from)];
            NSURL *url = [NSURL URLWithString:[rest componentsSeparatedByString:@"\""].firstObject ?: @"" relativeToURL:listURL];
            NSData *map = url ? download(url) : nil;
            if (![map writeToURL:[directory URLByAppendingPathComponent:@"map.mp4"] atomically:YES]) return -1;
            [newList appendString:@"#EXT-X-MAP:URI=\"map.mp4\"\n"];
        } else if (line.length > 0 && ![line hasPrefix:@"#"]) {
            if (time + duration > start && time < end) {
                NSURL *url = [NSURL URLWithString:line relativeToURL:listURL];
                NSString *name = [NSString stringWithFormat:@"%lu.ts", (unsigned long)count++];
                NSData *part = url ? download(url) : nil;
                if (![part writeToURL:[directory URLByAppendingPathComponent:name] atomically:YES]) return -1;
                [newList appendFormat:@"#EXTINF:%f,\n%@\n", duration, name];
                if (offset < 0) offset = time;
            }
            time += duration;
            duration = 0;
        }
    }
    [newList appendString:@"#EXT-X-ENDLIST\n"];
    if (![newList writeToURL:[directory URLByAppendingPathComponent:@"list.m3u8"] atomically:YES encoding:NSUTF8StringEncoding error:nil]) return -1;
    return offset;
}

@end
