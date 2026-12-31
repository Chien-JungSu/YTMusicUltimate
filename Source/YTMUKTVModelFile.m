#import "YTMUKTVModelFile.h"
#import "YTMUKTVModel.h"
#import "YTMUKTVCorrection.h"
#import "YTMUKTVModelOffsets.h"
#import "YTMUKTVAnalysis.h"
#import <CommonCrypto/CommonDigest.h>
#import <stdatomic.h>
#import <zlib.h>

static NSString *const kURL = @"https://github.com/openvpi/GAME/releases/download/v1.0.3/GAME-1.0.3-small-onnx.zip";
static const float kSilence = 1e-4;

static BOOL isGenuine(NSData *data) {
    if (data.length != kFileSize) return NO;
    unsigned char sum[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, sum);
    NSMutableString *text = [NSMutableString string];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [text appendFormat:@"%02x", sum[i]];
    return [text isEqualToString:@(kSum)];
}

// A file of the archive, whose places are known
static NSData *unpack(NSData *archive, size_t file) {
    NSMutableData *result = [NSMutableData dataWithLength:kFiles[file].size];
    z_stream stream = {
        .next_in = (Bytef *)archive.bytes + kFiles[file].start, .avail_in = kFiles[file].packed,
        .next_out = result.mutableBytes, .avail_out = kFiles[file].size
    };
    if (inflateInit2(&stream, -MAX_WBITS) != Z_OK) return nil;
    int status = inflate(&stream, Z_FINISH);
    inflateEnd(&stream);
    return status == Z_STREAM_END && stream.total_out == kFiles[file].size ? result : nil;
}

// Only what is needed, in the order in which it is needed
static NSData *weightsOf(NSData *archive) {
    if (!isGenuine(archive)) return nil;
    NSMutableData *weights = [NSMutableData dataWithCapacity:kFloats * sizeof(float)];
    for (size_t file = 0; file < sizeof(kFiles) / sizeof(*kFiles); file++) {
        @autoreleasepool {
            NSData *data = unpack(archive, file);
            if (!data) return nil;
            for (size_t i = 0; i < sizeof(kParts) / sizeof(*kParts); i++) {
                if (kParts[i].file == file) [weights appendBytes:(const char *)data.bytes + kParts[i].start length:kParts[i].count * sizeof(float)];
            }
        }
    }
    return weights.length == YTMUKTVModelSize * sizeof(float) ? weights : nil;
}

@interface YTMUKTVModelFile () <NSURLSessionDownloadDelegate>
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, copy) void (^progress)(float progress);
@property (nonatomic, copy) void (^completion)(BOOL success);
@end

@implementation YTMUKTVModelFile

static YTMUKTVModelFile *currentDownload;

+ (NSURL *)url {
    NSURL *support = [[NSFileManager defaultManager] URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    return [[support URLByAppendingPathComponent:@"YTMUKTVModel"] URLByAppendingPathComponent:@"GAME-1.0.3-small.f32"];
}

+ (NSData *)weights {
    NSData *weights = [NSData dataWithContentsOfURL:[self url] options:NSDataReadingMappedAlways error:nil];
    return weights.length == YTMUKTVModelSize * sizeof(float) ? weights : nil;
}

+ (BOOL)save:(NSData *)weights {
    NSURL *url = [self url], *folder = url.URLByDeletingLastPathComponent;
    [[NSFileManager defaultManager] createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nil];
    [folder setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
    NSError *error;
    if ([weights writeToURL:url options:NSDataWritingAtomic error:&error]) return YES;
    NSLog(@"[YTMusicUltimate] KTV: the model couldn't be saved: %@", error);
    return NO;
}

+ (void)downloadWithProgress:(void (^)(float))progress completion:(void (^)(BOOL))completion {
    YTMUKTVModelFile *download = currentDownload ?: [self new];
    download.progress = progress;
    download.completion = completion;
    if (currentDownload) return;
    NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration ephemeralSessionConfiguration]; // Without the cookies of the app
    configuration.timeoutIntervalForRequest = 30;
    download.session = [NSURLSession sessionWithConfiguration:configuration delegate:download delegateQueue:nil];
    currentDownload = download;
    [[download.session downloadTaskWithURL:[NSURL URLWithString:kURL]] resume];
}

- (void)endWithSuccess:(BOOL)success {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (currentDownload != self) return; // Already ended
        currentDownload = nil;
        [self.session finishTasksAndInvalidate];
        self.completion(success);
    });
}

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task didWriteData:(int64_t)bytes totalBytesWritten:(int64_t)written totalBytesExpectedToWrite:(int64_t)expected {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (currentDownload == self) self.progress(MIN(1, (float)written / kFileSize));
    });
}

// The file is only there until this returns
- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task didFinishDownloadingToURL:(NSURL *)location {
    NSData *weights = weightsOf([NSData dataWithContentsOfURL:location options:NSDataReadingMappedAlways error:nil]);
    if (!weights) NSLog(@"[YTMusicUltimate] KTV: got another file than the model: %@", task.response);
    [self endWithSuccess:weights && [YTMUKTVModelFile save:weights]];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if (!error) return;
    NSLog(@"[YTMusicUltimate] KTV: the model couldn't be downloaded: %@", error);
    [self endWithSuccess:NO];
}

@end

NSData *YTMUKTVModelNotesOf(NSData *weights, const int16_t *samples, const int16_t *without, int64_t frames, BOOL (^isCancelled)(void), void (^progress)(float)) {
    size_t count = MAX(0, frames) / YTMUKTVEnvelopeStep;
    if (count == 0) return nil;
    NSMutableData *voiceData = [NSMutableData dataWithLength:count * YTMUKTVEnvelopeStep * sizeof(float)];
    NSMutableData *loudnessData = [NSMutableData dataWithLength:count * sizeof(float)];
    float *voice = voiceData.mutableBytes, *loudness = loudnessData.mutableBytes;
    for (size_t i = 0; i < count; i++) {
        float sum = 0;
        for (size_t j = i * YTMUKTVEnvelopeStep; j < (i + 1) * YTMUKTVEnvelopeStep; j++) {
            voice[j] = (samples[2 * j] - without[2 * j] + samples[2 * j + 1] - without[2 * j + 1]) / 65536.0f;
            sum += voice[j] * voice[j];
        }
        loudness[i] = sqrtf(sum / YTMUKTVEnvelopeStep);
    }

    NSMutableData *startData = [NSMutableData dataWithLength:(count / 800 + 2) * sizeof(size_t)];
    size_t *starts = startData.mutableBytes, parts = YTMUKTVModelSplit(loudness, count, starts);
    // Each part has the space from where it starts
    NSMutableData *foundData = [NSMutableData dataWithLength:count * sizeof(YTMUKTVModelNote)];
    NSMutableData *countData = [NSMutableData dataWithLength:parts * sizeof(long)];
    YTMUKTVModelNote *found = foundData.mutableBytes;
    long *counts = countData.mutableBytes;
    __block atomic_size_t done = 0;
    dispatch_apply(parts, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t part) {
        size_t first = starts[part], length = starts[part + 1] - first;
        float loudest = 0;
        for (size_t i = first; i < first + length; i++) loudest = MAX(loudest, loudness[i]);
        if (loudest >= kSilence) {
            float *sides = malloc(length * YTMUKTVEnvelopeStep * sizeof(float));
            const int16_t *with = samples + 2 * first * YTMUKTVEnvelopeStep, *music = without + 2 * first * YTMUKTVEnvelopeStep;
            for (size_t i = 0; sides && i < length * YTMUKTVEnvelopeStep; i++) sides[i] = (with[2 * i] - music[2 * i] - with[2 * i + 1] + music[2 * i + 1]) / 65536.0f;
            counts[part] = sides ? YTMUKTVModelRun(weights.bytes, voice + first * YTMUKTVEnvelopeStep, sides, length, isCancelled, found + first) : -1;
            free(sides);
        }
        progress((float)(atomic_fetch_add(&done, 1) + 1) / parts);
    });

    size_t total = 0;
    for (size_t part = 0; part < parts; part++) {
        if (counts[part] < 0) return nil;
        for (long i = 0; i < counts[part]; i++) {
            YTMUKTVModelNote note = found[starts[part] + i];
            note.start += starts[part];
            note.end += starts[part];
            found[total++] = note;
        }
    }
    NSMutableData *notes = [NSMutableData dataWithLength:MAX(1, total) * sizeof(YTMUKTVNote)];
    size_t joined = YTMUKTVModelJoin(found, total, loudness, count, notes.mutableBytes);
    NSMutableData *corrected = [NSMutableData dataWithLength:MAX(1, 3 * joined) * sizeof(YTMUKTVNote)];
    size_t left = YTMUKTVCorrectNotes(voice, count, notes.bytes, joined, corrected.mutableBytes);
    notes.length = joined * sizeof(YTMUKTVNote);
    corrected.length = left * sizeof(YTMUKTVNote);
    return left > 0 ? corrected : notes;
}
