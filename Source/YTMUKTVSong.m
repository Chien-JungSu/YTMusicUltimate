#import "YTMUKTVSong.h"
#import "YTMUKTVKey.h"
#import "YTMUKTVModelFile.h"
#import "YTMUKTVScore.h"
#import "YTMUVocalsStream.h"
#import <AVFoundation/AVFoundation.h>

static NSString *const kSettingsKey = @"YTMUKTVSongs"; // By song
static NSString *const kSingerKey = @"YTMUKTVSinger";
static NSString *const kCountInKey = @"YTMUKTVCountIn";
static const NSUInteger kMaxSettings = 200;

static const NSTimeInterval kMaxDuration = 20 * 60;
static const NSTimeInterval kMinPart = 3;
static const NSTimeInterval kLead = 4, kTail = 4; // Before the first line and after the last one, if they are chosen. Three dots fit before it.
static const NSTimeInterval kMoved = 1; // How much longer than that the part can be made before it has other lines too
static const NSTimeInterval kShortestFade = 1.2, kLongestFade = 2.5; // At the end
static const NSTimeInterval kWarmUp = 1; // Of the model
static const NSTimeInterval kTempoPart = 45; // That the tempo is found in
static const NSTimeInterval kBeatPart = 10; // The tempo may not be exact enough for more
static const float kVocalsThreshold = 0.14; // Of the typical loudness
static const NSInteger kMaxKey = 6;
static const int kFrameSize = 2 * sizeof(int16_t);

@implementation YTMUKTVLine
@end

@interface YTMUKTVSong ()
@property (nonatomic, strong) YTMUSongClip *clip;
@property (nonatomic, strong) NSURL *directory;
@property (nonatomic, strong) NSData *samples;
@property (nonatomic, strong) NSData *loudness;
@property (nonatomic, strong) NSData *onsets;
@property (nonatomic, strong) NSData *music;
@property (nonatomic, strong) NSData *vocals;
@property (nonatomic, strong) NSData *notes;
@property (nonatomic) BOOL hasModelNotes;
@property (nonatomic, strong) NSData *voicedTimes; // How many values of the vocals before each one are voices
@property (nonatomic) NSUInteger separation; // The last one that was started
@property (atomic) NSUInteger cancelledSeparations; // All up to this one
@property (nonatomic) NSInteger firstLine, lastLine; // The chosen ones, -1 if the times of the part decide
@property (nonatomic) NSTimeInterval chosenStart, chosenEnd; // What the part became by that
@property (nonatomic) BOOL isTempoFound;
@property (nonatomic, strong) NSData *musicInKey, *vocalsInKey;
@property (nonatomic) NSUInteger keyChange; // The same as for the separation
@property (atomic) NSUInteger cancelledKeyChanges;
@end

@implementation YTMUKTVSong

- (instancetype)initWithTitle:(NSString *)title artist:(NSString *)artist lines:(NSArray<YTMUKTVLine *> *)lines clip:(YTMUSongClip *)clip {
    self = [super init];
    if (!self) return nil;
    _title = [title copy] ?: @"";
    _artist = [artist copy] ?: @"";
    _lines = [lines copy];
    _clip = clip;
    _firstLine = _lastLine = -1;
    _directory = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:[@"ytmu_ktv_" stringByAppendingString:[NSUUID UUID].UUIDString]];
    NSNumber *countIn = [[NSUserDefaults standardUserDefaults] objectForKey:kCountInKey];
    _countIn = countIn ? countIn.integerValue : 4;
    _tempo = [[self settings][@"tempo"] doubleValue];
    _key = MAX(-kMaxKey, MIN(kMaxKey, [[self settings][@"key"] integerValue]));
    return self;
}

- (void)dealloc {
    // Mapped files stay readable until they are unmapped
    [[NSFileManager defaultManager] removeItemAtURL:_directory error:nil];
}

#pragma mark - Settings

- (NSString *)settingsKey {
    return [NSString stringWithFormat:@"%@\n%@", self.artist, self.title];
}

- (NSDictionary *)settings {
    NSDictionary *settings = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kSettingsKey][[self settingsKey]];
    return [settings isKindOfClass:[NSDictionary class]] ? settings : nil;
}

- (void)remember:(id)value forKey:(NSString *)key {
    NSMutableDictionary *all = [[[NSUserDefaults standardUserDefaults] dictionaryForKey:kSettingsKey] mutableCopy] ?: [NSMutableDictionary dictionary];
    if (all.count >= kMaxSettings && !all[[self settingsKey]]) [all removeObjectForKey:all.allKeys.firstObject];
    NSMutableDictionary *settings = [[self settings] mutableCopy] ?: [NSMutableDictionary dictionary];
    settings[key] = value;
    all[[self settingsKey]] = settings;
    [[NSUserDefaults standardUserDefaults] setObject:all forKey:kSettingsKey];
}

// Older versions also kept one of a part
- (float)bestScore {
    NSDictionary *scores = [self settings][@"scores"];
    if (![scores isKindOfClass:[NSDictionary class]]) return NAN;
    return [self isWholeFrom:[scores[@"start"] doubleValue] to:[scores[@"end"] doubleValue]] ? [scores[@"best"] floatValue] : NAN;
}

- (void)setBestScore:(float)bestScore {
    [self remember:@{@"best": @(bestScore), @"start": @(self.start), @"end": @(self.end)} forKey:@"scores"];
}

+ (NSString *)singer {
    return [[NSUserDefaults standardUserDefaults] stringForKey:kSingerKey] ?: @"";
}

+ (void)setSinger:(NSString *)singer {
    singer = [singer stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    [[NSUserDefaults standardUserDefaults] setObject:singer ?: @"" forKey:kSingerKey];
}

#pragma mark - Loading

- (void)loadWithCompletion:(void (^)(BOOL))completion {
    [self.clip loadFrom:0 to:kMaxDuration completion:^(NSURL *url, NSTimeInterval offset) {
        if (!url) return completion(NO);
        NSURL *file = [self.directory URLByAppendingPathComponent:@"song.pcm"];
        [[NSFileManager defaultManager] createDirectoryAtURL:self.directory withIntermediateDirectories:YES attributes:nil error:nil];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSData *samples = [YTMUKTVSong samplesOfURL:url offset:offset file:file];
            size_t frames = samples.length / kFrameSize, count = frames / YTMUKTVEnvelopeStep;
            NSMutableData *loudness = [NSMutableData dataWithLength:count * sizeof(float)], *onsets = [NSMutableData dataWithLength:count * sizeof(float)];
            if (count > 0) {
                YTMUKTVGetLoudness(samples.bytes, NULL, 2, frames, loudness.mutableBytes);
                YTMUKTVGetOnsets(samples.bytes, frames, onsets.mutableBytes);
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                if (frames < kMinPart * YTMUKTVSampleRate) return completion(NO);
                self.samples = samples;
                self.loudness = loudness;
                self.onsets = onsets;
                [self chooseAll];
                if (self.tempo <= 0) [self findTempo];
                completion(YES);
            });
        });
    }];
}

// Kept in a file instead of the memory, it is about 10 MB per minute
+ (NSData *)samplesOfURL:(NSURL *)url offset:(NSTimeInterval)offset file:(NSURL *)file {
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:@{AVURLAssetPreferPreciseDurationAndTimingKey: @YES}];
    AVAssetTrack *track = [asset tracksWithMediaType:AVMediaTypeAudio].firstObject;
    AVAssetReader *reader = track ? [AVAssetReader assetReaderWithAsset:asset error:nil] : nil;
    if (!reader) return nil;
    AVAssetReaderTrackOutput *output = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:@{
        AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @(YTMUKTVSampleRate), AVNumberOfChannelsKey: @2,
        AVLinearPCMBitDepthKey: @16, AVLinearPCMIsFloatKey: @NO, AVLinearPCMIsBigEndianKey: @NO, AVLinearPCMIsNonInterleaved: @NO
    }];
    output.alwaysCopiesSampleData = NO;
    if (![reader canAddOutput:output]) return nil;
    [reader addOutput:output];
    FILE *stream = [reader startReading] ? fopen(file.fileSystemRepresentation, "wb") : NULL;
    if (!stream) return nil;

    BOOL isOK = YES, isFirst = YES;
    int64_t written = 0;
    while (isOK && written < (int64_t)(kMaxDuration * YTMUKTVSampleRate)) {
        @autoreleasepool {
            CMSampleBufferRef buffer = [output copyNextSampleBuffer];
            if (!buffer) break;
            if (isFirst) {
                // The times of the lyrics are those of the song
                int64_t silence = llround((offset + CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(buffer))) * YTMUKTVSampleRate);
                static const int16_t zero[2] = {0};
                for (; written < silence && written < YTMUKTVSampleRate * 60; written++) fwrite(zero, kFrameSize, 1, stream);
                isFirst = NO;
            }
            CMBlockBufferRef block = CMSampleBufferGetDataBuffer(buffer);
            size_t length = block ? CMBlockBufferGetDataLength(block) : 0;
            NSMutableData *data = [NSMutableData dataWithLength:length];
            if (length > 0 && CMBlockBufferCopyDataBytes(block, 0, length, data.mutableBytes) == kCMBlockBufferNoErr) {
                isOK = fwrite(data.bytes, 1, length, stream) == length;
                written += length / kFrameSize;
            }
            CFRelease(buffer);
        }
    }
    if (reader.status == AVAssetReaderStatusFailed) isOK = NO;
    [reader cancelReading];
    if (fclose(stream) != 0) isOK = NO; // The iPhone may be full
    return isOK ? [NSData dataWithContentsOfURL:file options:NSDataReadingMappedAlways error:nil] : nil;
}

- (NSTimeInterval)duration {
    return (NSTimeInterval)(self.samples.length / kFrameSize) / YTMUKTVSampleRate;
}

#pragma mark - Part

- (void)setStart:(NSTimeInterval)start end:(NSTimeInterval)end {
    // In whole milliseconds, so that the same part is also the same number
    start = round(MAX(0, MIN(self.duration - kMinPart, start)) * 1000) / 1000;
    end = MAX(start + kMinPart, MIN(self.duration, end));
    if (start == _start && end == _end) return;
    if (start != _start && (start < self.chosenStart - kMoved || (self.firstLine >= 0 && start > [self startOfLine:self.firstLine] + 0.05))) self.firstLine = -1;
    if (end != _end && (end > self.chosenEnd + kMoved || (self.lastLine >= 0 && end < [self startOfLine:self.lastLine] + 0.3))) self.lastLine = -1;
    _start = start;
    _end = end;
    [self cancelSeparation];
    [self removeKeyChange];
    self.music = self.vocals = self.voicedTimes = self.notes = nil;
    self.recordedEnd = 0;
}

- (BOOL)isStoppedEarly {
    return self.recordedEnd > 0 && self.recordedEnd < self.end - 1;
}

- (NSTimeInterval)videoEnd {
    return [self isStoppedEarly] ? MIN(self.end, self.recordedEnd + kTail) : self.end;
}

- (NSTimeInterval)videoFadeOut {
    NSRange lines = self.linesInVideo;
    NSTimeInterval sung = [self isStoppedEarly] ? self.recordedEnd : lines.length > 0 ? [self endOfLine:NSMaxRange(lines) - 1] : self.videoEnd;
    return MAX(kShortestFade, MIN(kLongestFade, self.videoEnd - sung));
}

// The lines before and after them may also be in the part then, but they aren't sung
- (void)startAtLine:(NSUInteger)line {
    BOOL isBeforeEnd = line < NSMaxRange(self.linesInPart);
    [self setStart:[self startOfLine:line] - kLead end:isBeforeEnd ? self.end : self.duration];
    self.firstLine = line;
    self.chosenStart = self.start;
    if (self.lastLine < (NSInteger)line) self.lastLine = -1;
}

- (void)endAfterLine:(NSUInteger)line {
    // Not cut off, also if the next one follows at once
    NSTimeInterval next = self.lines[line].endTime > 0 ? self.lines[line].endTime + self.lyricsDelay : self.duration;
    [self setStart:line >= self.linesInPart.location ? self.start : 0 end:MAX(next, [self longestEndOfLine:line] + kTail)];
    self.lastLine = line;
    self.chosenEnd = self.end;
    if (self.firstLine > (NSInteger)line) self.firstLine = -1;
}

- (void)chooseAll {
    self.firstLine = self.lastLine = -1;
    [self setStart:0 end:self.duration];
}

#pragma mark - Vocals

- (void)cancelSeparation {
    self.cancelledSeparations = self.separation;
}

- (void)separateWithProgress:(void (^)(float, BOOL))progress completion:(void (^)(BOOL))completion {
    NSData *weights = YTMUKTVScore.isOn ? YTMUKTVModelFile.weights : nil;
    if (self.music && (!weights || self.hasModelNotes)) return completion(YES);
    [self cancelSeparation];
    NSUInteger separation = ++self.separation;
    NSURL *file = [self.directory URLByAppendingPathComponent:[NSString stringWithFormat:@"music%lu.pcm", (unsigned long)separation]];
    NSData *samples = self.samples;
    int64_t start = llround(self.start * YTMUKTVSampleRate), end = MIN(llround(self.end * YTMUKTVSampleRate), (int64_t)(samples.length / kFrameSize));

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL (^isCancelled)(void) = ^BOOL {
            return self.cancelledSeparations >= separation;
        };
        NSData *music = [self musicFrom:start to:end of:samples file:file isCancelled:isCancelled progress:^(float value) {
            progress(value, NO);
        }];
        size_t frames = music.length / kFrameSize, count = frames / YTMUKTVEnvelopeStep;
        NSMutableData *vocals = [NSMutableData dataWithLength:count * sizeof(float)];
        if (count > 0) YTMUKTVGetLoudness((const int16_t *)samples.bytes + 2 * start, music.bytes, 2, frames, vocals.mutableBytes);
        NSData *notes;
        if (count > 0 && weights) {
            notes = YTMUKTVModelNotesOf(weights, (const int16_t *)samples.bytes + 2 * start, music.bytes, frames, isCancelled, ^(float value) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!isCancelled()) progress(value, YES);
                });
            });
        }
        BOOL hasModelNotes = notes != nil;
        if (count > 0 && !notes && !isCancelled()) notes = YTMUKTVNotesOf((const int16_t *)samples.bytes + 2 * start, music.bytes, frames, isCancelled);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.cancelledSeparations >= separation) return;
            if (count == 0) return completion(NO);
            self.music = music;
            self.vocals = vocals;
            self.notes = notes;
            self.hasModelNotes = hasModelNotes;
            [self findVoices];
            completion(YES);
        });
    });
}

- (NSData *)musicFrom:(int64_t)start to:(int64_t)end of:(NSData *)samples file:(NSURL *)file isCancelled:(BOOL (^)(void))isCancelled progress:(void (^)(float))progress {
    enum { kFrames = 4096 };
    YTMUVocalsError error;
    YTMUVocalsUnit *unit = YTMUVocalsUnitCreate(YTMUKTVSampleRate, YTMUVocalsModelDirectory(), &error);
    AudioStreamBasicDescription format = {
        .mSampleRate = YTMUKTVSampleRate, .mFormatID = kAudioFormatLinearPCM,
        .mFormatFlags = kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved,
        .mBytesPerPacket = sizeof(float), .mFramesPerPacket = 1, .mBytesPerFrame = sizeof(float), .mChannelsPerFrame = 2, .mBitsPerChannel = 32
    };
    YTMUVocalsMixer *mixer = unit ? YTMUVocalsMixerCreate(&format, YTMUVocalsUnitGetLatency(unit)) : NULL;
    FILE *stream = mixer ? fopen(file.fileSystemRepresentation, "wb") : NULL;
    BOOL isOK = stream != NULL;
    if (!unit) NSLog(@"[YTMusicUltimate] KTV: %s %d", error.step, (int)error.status);

    float left[kFrames], right[kFrames];
    int16_t result[2 * kFrames];
    struct { AudioBufferList list; AudioBuffer second; } buffers = {.list.mNumberBuffers = 2};
    const int16_t *input = samples.bytes;
    int64_t count = samples.length / kFrameSize;
    int64_t position = MAX(0, start - (int64_t)(kWarmUp * YTMUKTVSampleRate));
    int64_t latency = unit ? YTMUVocalsUnitGetLatency(unit) : 0;
    int lastPercent = -1;
    // What comes out is earlier than what goes in
    while (isOK && position - latency < end && !isCancelled()) {
        @autoreleasepool {
            for (int i = 0; i < kFrames; i++) {
                BOOL isInside = position + i < count;
                left[i] = isInside ? input[2 * (position + i)] / 32768.0f : 0;
                right[i] = isInside ? input[2 * (position + i) + 1] / 32768.0f : 0;
            }
            buffers.list.mBuffers[0] = (AudioBuffer){1, sizeof(left), left};
            buffers.list.mBuffers[1] = (AudioBuffer){1, sizeof(right), right};
            isOK = YTMUVocalsMixerProcess(mixer, unit, &buffers.list, kFrames, 0) == noErr;

            int64_t first = MAX(start, position - latency), last = MIN(end, position - latency + kFrames);
            for (int64_t frame = first; frame < last; frame++) {
                int i = (int)(frame - (position - latency));
                result[2 * (frame - first)] = (int16_t)lrintf(fmaxf(-1, fminf(1, left[i])) * 32767);
                result[2 * (frame - first) + 1] = (int16_t)lrintf(fmaxf(-1, fminf(1, right[i])) * 32767);
            }
            if (isOK && last > first) isOK = fwrite(result, kFrameSize, last - first, stream) == (size_t)(last - first);
            position += kFrames;

            int percent = (int)(100 * MAX(0, position - latency - start) / MAX(1, end - start));
            if (percent != lastPercent) {
                lastPercent = percent;
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!isCancelled()) progress(MIN(1, percent / 100.0f));
                });
            }
        }
    }
    if (stream && fclose(stream) != 0) isOK = NO;
    YTMUVocalsMixerFree(mixer);
    YTMUVocalsUnitFree(unit);
    NSData *music = isOK && !isCancelled() ? [NSData dataWithContentsOfURL:file options:NSDataReadingMappedAlways error:nil] : nil;
    if ((int64_t)(music.length / kFrameSize) != end - start) return nil;
    return [self music:music at:YTMUKTVFindMusicDelay(input + 2 * start, music.bytes, end - start) file:file];
}

// The unit may be later than it says. Even a few frames would leave much of the music in the vocals.
- (NSData *)music:(NSData *)music at:(int)delay file:(NSURL *)file {
    if (delay == 0) return music;
    NSLog(@"[YTMusicUltimate] KTV: the music is %d frames late", delay);
    size_t distance = abs(delay) * kFrameSize, length = music.length - distance;
    NSData *silence = [NSMutableData dataWithLength:distance];
    NSURL *moved = [file URLByAppendingPathExtension:@"moved"];
    FILE *stream = fopen(moved.fileSystemRepresentation, "wb");
    if (!stream) return music;
    BOOL isOK = delay > 0 || fwrite(silence.bytes, 1, distance, stream) == distance;
    isOK = isOK && fwrite((const char *)music.bytes + (delay > 0 ? distance : 0), 1, length, stream) == length;
    isOK = isOK && (delay < 0 || fwrite(silence.bytes, 1, distance, stream) == distance);
    if (fclose(stream) != 0) isOK = NO;
    NSData *result = isOK ? [NSData dataWithContentsOfURL:moved options:NSDataReadingMappedAlways error:nil] : nil;
    [[NSFileManager defaultManager] removeItemAtURL:result ? file : moved error:nil]; // Not both
    return result.length == music.length ? result : music;
}

#pragma mark - Key

- (void)setKey:(NSInteger)key {
    key = MAX(-kMaxKey, MIN(kMaxKey, key));
    if (key == _key) return;
    _key = key;
    [self remember:key != 0 ? @(key) : nil forKey:@"key"];
    [self removeKeyChange];
}

- (void)cancelKeyChange {
    self.cancelledKeyChanges = self.keyChange;
}

- (void)removeKeyChange {
    [self cancelKeyChange];
    self.musicInKey = self.vocalsInKey = nil;
}

- (void)changeKeyWithProgress:(void (^)(float))progress completion:(void (^)(BOOL))completion {
    if (self.key == 0 || self.musicInKey) return completion(YES);
    if (!self.music) return completion(NO);
    [self cancelKeyChange];
    NSUInteger change = ++self.keyChange;
    NSInteger key = self.key;
    NSData *samples = self.samples, *music = self.music;
    int64_t start = llround(self.start * YTMUKTVSampleRate), frames = music.length / kFrameSize;
    BOOL (^isCancelled)(void) = ^BOOL {
        return self.cancelledKeyChanges >= change;
    };

    // The music and the vocals by themselves, so that both can still be mixed. At the same time.
    __block NSData *musicInKey, *vocalsInKey;
    __block float musicProgress = 0, vocalsProgress = 0;
    void (^update)(void) = ^{
        if (!isCancelled()) progress(MIN(musicProgress, vocalsProgress));
    };
    dispatch_group_t group = dispatch_group_create();
    dispatch_queue_t queue = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
    dispatch_group_async(group, queue, ^{
        NSURL *file = [self.directory URLByAppendingPathComponent:[NSString stringWithFormat:@"key%lu.pcm", (unsigned long)change]];
        musicInKey = YTMUKTVChangeKey(key, NO, music.bytes, NULL, frames, file, isCancelled, ^(float value) {
            dispatch_async(dispatch_get_main_queue(), ^{
                musicProgress = value;
                update();
            });
        });
        [[NSFileManager defaultManager] removeItemAtURL:file error:nil]; // Stays readable, and isn't kept for each key
    });
    dispatch_group_async(group, queue, ^{
        NSURL *file = [self.directory URLByAppendingPathComponent:[NSString stringWithFormat:@"vocals%lu.pcm", (unsigned long)change]];
        vocalsInKey = YTMUKTVChangeKey(key, YES, (const int16_t *)samples.bytes + 2 * start, music.bytes, frames, file, isCancelled, ^(float value) {
            dispatch_async(dispatch_get_main_queue(), ^{
                vocalsProgress = value;
                update();
            });
        });
        [[NSFileManager defaultManager] removeItemAtURL:file error:nil];
    });
    dispatch_group_notify(group, dispatch_get_main_queue(), ^{
        if (isCancelled()) return;
        if (!musicInKey || !vocalsInKey) return completion(NO);
        self.musicInKey = musicInKey;
        self.vocalsInKey = vocalsInKey;
        completion(YES);
    });
}

- (void)findVoices {
    size_t count = self.vocals.length / sizeof(float);
    const float *vocals = self.vocals.bytes;
    float threshold = MAX(0.004f, kVocalsThreshold * YTMUKTVTypicalLoudness(vocals, count));
    NSMutableData *times = [NSMutableData dataWithLength:(count + 1) * sizeof(uint32_t)];
    uint32_t *values = times.mutableBytes;
    int hold = 0; // Words aren't cut into syllables
    for (size_t i = 0; i < count; i++) {
        if (vocals[i] >= threshold) hold = 8;
        values[i + 1] = values[i] + (hold > 0 ? 1 : 0);
        if (hold > 0) hold--;
    }
    self.voicedTimes = times;
}

#pragma mark - Lyrics

- (void)setLyricsDelay:(NSTimeInterval)lyricsDelay {
    _lyricsDelay = round(lyricsDelay * 100) / 100;
    if (self.didMoveLyrics) self.didMoveLyrics(_lyricsDelay);
}

- (NSTimeInterval)startOfLine:(NSUInteger)line {
    return self.lines[line].time + self.lyricsDelay;
}

// The time until the next line isn't always sung
- (NSTimeInterval)longestEndOfLine:(NSUInteger)index {
    YTMUKTVLine *line = self.lines[index];
    CGFloat syllables = 0;
    for (NSUInteger i = 0; i < line.text.length; i++) syllables += [line.text characterAtIndex:i] < 0x2e80 ? 0.35 : 1;
    NSTimeInterval end = line.time + 1.5 + 0.5 * syllables;
    return (line.endTime > line.time ? MIN(line.endTime, end) : end) + self.lyricsDelay;
}

// In voicedTimes, NO if it isn't there
- (BOOL)getVoicesFrom:(NSTimeInterval)start to:(NSTimeInterval)end first:(NSInteger *)first last:(NSInteger *)last {
    NSInteger count = (NSInteger)(self.voicedTimes.length / sizeof(uint32_t)) - 1;
    if (count <= 0 || start < self.start || end > self.end + 0.05) return NO;
    *first = MAX(0, MIN(count, lround((start - self.start) * YTMUKTVEnvelopeRate)));
    *last = MAX(*first, MIN(count, lround((end - self.start) * YTMUKTVEnvelopeRate)));
    const uint32_t *times = self.voicedTimes.bytes;
    return times[*last] - times[*first] >= 0.3 * YTMUKTVEnvelopeRate;
}

- (NSTimeInterval)endOfLine:(NSUInteger)line {
    NSTimeInterval start = [self startOfLine:line], end = [self longestEndOfLine:line];
    NSInteger first, last;
    if (![self getVoicesFrom:start to:end first:&first last:&last]) return end;
    const uint32_t *times = self.voicedTimes.bytes;
    while (last > first && times[last - 1] == times[last]) last--;
    return self.start + (NSTimeInterval)last / YTMUKTVEnvelopeRate;
}

// Waits during breaks
- (CGFloat)progressOfLine:(NSUInteger)line atTime:(NSTimeInterval)time {
    NSTimeInterval start = [self startOfLine:line], end = [self longestEndOfLine:line];
    if (time <= start) return 0;
    if (time >= end) return 1;
    NSInteger first, last;
    if (![self getVoicesFrom:start to:end first:&first last:&last]) return (time - start) / MAX(0.1, end - start);
    const uint32_t *times = self.voicedTimes.bytes;
    double position = MIN(last, MAX(first, (time - self.start) * YTMUKTVEnvelopeRate));
    NSInteger index = position;
    double voiced = times[index] + (index < last ? (times[index + 1] - times[index]) * (position - index) : 0);
    return MAX(0, MIN(1, (voiced - times[first]) / (times[last] - times[first])));
}

- (NSInteger)lineAtTime:(NSTimeInterval)time {
    NSInteger line = -1;
    while (line + 1 < (NSInteger)self.lines.count && [self startOfLine:line + 1] <= time) line++;
    return line;
}

- (NSRange)linesInPart {
    NSUInteger first = MAX(0, self.firstLine), next = self.lastLine + 1;
    // The lyrics may have been moved since then
    if (self.firstLine < 0 || [self startOfLine:first] < self.start - 0.05) for (first = 0; first < self.lines.count && [self startOfLine:first] < self.start - 0.05;) first++;
    if (self.lastLine < (NSInteger)first || [self startOfLine:self.lastLine] >= self.end - 0.3) for (next = first; next < self.lines.count && [self startOfLine:next] < self.end - 0.3;) next++;
    return NSMakeRange(first, next - first);
}

- (NSRange)linesInVideo {
    NSRange lines = self.linesInPart;
    while ([self isStoppedEarly] && lines.length > 0 && [self startOfLine:NSMaxRange(lines) - 1] >= self.recordedEnd - 0.3) lines.length--;
    return lines;
}

// It may be without the music before and after them
- (BOOL)isWholeFrom:(NSTimeInterval)start to:(NSTimeInterval)end {
    NSUInteger last = self.lines.count - 1;
    return MAX(0, [self startOfLine:0]) >= start - 0.05 && MIN(self.duration - 0.1, [self startOfLine:last] + 1.5) <= end;
}

- (BOOL)isWhole {
    return self.linesInPart.length == self.lines.count && [self isWholeFrom:self.start to:self.end];
}

#pragma mark - Metronome

- (void)setCountIn:(NSInteger)countIn {
    _countIn = countIn;
    [[NSUserDefaults standardUserDefaults] setInteger:countIn forKey:kCountInKey];
}

- (void)setTempo:(double)tempo {
    _tempo = round(MAX(30, MIN(300, tempo)) * 10) / 10;
    self.isTempoFound = NO;
    [self remember:@(_tempo) forKey:@"tempo"];
}

- (NSRange)onsetsFrom:(NSTimeInterval)start duration:(NSTimeInterval)duration {
    NSUInteger count = self.onsets.length / sizeof(float);
    NSUInteger first = MIN(count, (NSUInteger)lround(start * YTMUKTVEnvelopeRate));
    return NSMakeRange(first, MIN(count - first, (NSUInteger)(duration * YTMUKTVEnvelopeRate)));
}

- (void)findTempo {
    NSTimeInterval start = MAX(0, MIN(self.start, self.duration - kTempoPart));
    NSRange range = [self onsetsFrom:start duration:kTempoPart];
    double tempo = YTMUKTVFindTempo((const float *)self.onsets.bytes + range.location, range.length);
    _tempo = tempo > 0 ? tempo : 120;
    self.isTempoFound = tempo > 0;
    [self remember:nil forKey:@"tempo"];
}

- (NSTimeInterval)beat {
    return 60 / MAX(30, self.tempo);
}

// One that is just before the start counts as being at the start
- (NSTimeInterval)firstBeat {
    NSRange range = [self onsetsFrom:self.start duration:kBeatPart];
    if (range.length < 2 * YTMUKTVEnvelopeRate) return 0;
    NSTimeInterval beat = YTMUKTVFindBeat((const float *)self.onsets.bytes + range.location, range.length, self.tempo);
    return beat > 0.85 * [self beat] ? beat - [self beat] : beat;
}

// When the first line is really sung, the times of lyrics are often a bit late
- (NSTimeInterval)firstEntry {
    NSRange lines = self.linesInPart;
    if (lines.length == 0) return self.start;
    NSTimeInterval entry = [self startOfLine:lines.location];
    const YTMUKTVNote *notes = self.notes.bytes;
    for (NSUInteger i = 0; i < self.notes.length / sizeof(YTMUKTVNote); i++) {
        NSTimeInterval start = self.start + (NSTimeInterval)notes[i].start / YTMUKTVEnvelopeRate;
        if (start >= entry) break;
        if (start >= entry - 0.5) return start;
    }
    return entry;
}

- (NSData *)counts {
    NSMutableData *counts = [NSMutableData dataWithLength:2 * MAX(0, self.countIn) * sizeof(YTMUKTVCount)];
    int count = YTMUKTVGetCounts([self beat], self.start + self.firstBeat, [self firstEntry], (int)self.countIn, counts.mutableBytes);
    counts.length = count * sizeof(YTMUKTVCount);
    return counts;
}

+ (NSData *)clicksOfCounts:(NSData *)counts {
    NSMutableData *clicks = [NSMutableData data];
    const YTMUKTVCount *values = counts.bytes;
    for (NSUInteger i = 0; i < counts.length / sizeof(YTMUKTVCount); i++) {
        YTMUKTVClick click = {llround(values[i].time * YTMUKTVSampleRate), values[i].left % 4 == 0};
        [clicks appendBytes:&click length:sizeof(click)];
    }
    return clicks;
}

- (NSData *)clicksForAll {
    NSMutableData *clicks = [NSMutableData data];
    NSTimeInterval first = self.start + self.firstBeat;
    for (NSInteger beat = 0; first + beat * [self beat] < self.end; beat++) {
        YTMUKTVClick click = {llround((first + beat * [self beat]) * YTMUKTVSampleRate), beat % 4 == 0};
        [clicks appendBytes:&click length:sizeof(click)];
    }
    return clicks;
}

@end
