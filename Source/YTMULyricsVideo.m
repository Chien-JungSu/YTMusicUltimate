#import "YTMULyricsVideo.h"
#import "YTMUAutoDownloader.h"
#import "YTMUMediaControl.h"
#import "YTMUOfflinePlayer.h"
#import "Headers/Localization.h"
#import <AVFoundation/AVFoundation.h>
#import <unistd.h>

static const CGFloat kHeight = 360; // A square
static const CGFloat kScale = 3;
static const int32_t kFrameRate = 30;
static const CGFloat kFontSize = 23; // Of the current line
static const CGFloat kOtherScale = 0.94;
static const CGFloat kOtherAlpha = 0.4;
static const CGFloat kMarkerAlpha = 0.22;
static const CGFloat kTopMargin = 14;
static const CGFloat kLineSpacing = 13;
static const CGFloat kTopFade = 10;
static const CGFloat kBottomFade = 30;
static const CGFloat kFooterMargin = 4; // Stays free above it
static const CGFloat kBarHeight = 2;
static const NSUInteger kMaxImages = 24;

static const NSTimeInterval kDuration = 30;
static const NSTimeInterval kLead = 0.25; // Before the first line
static const NSTimeInterval kFadeIn = 0.2;
static const NSTimeInterval kFadeOut = 1;
static const NSTimeInterval kMove = 0.5; // To the next line

static const CGFloat kButtonSize = 44;
static const CGFloat kMaxSize = 330; // On the page
static const CGFloat kLabelHeight = 44;

static CGFloat clamp(CGFloat value) {
    return MAX(0, MIN(1, value));
}

#pragma mark - Layout

// Draws the video at any position. A position is the index of the current line, and in between while the next
// one takes its place at the top: the line gets larger, and a marker is drawn over it from left to right.
@interface YTMULyricsVideoLayout : NSObject
@property (nonatomic, copy) NSArray<YTMULyricsLineView *> *lines; // nil if all images are there
@property (nonatomic, copy) NSArray<NSNumber *> *tops; // Of the lines, below each other
@property (nonatomic, copy) NSArray<NSNumber *> *heights;
@property (nonatomic, copy) NSArray<NSArray<NSValue *> *> *rows; // What is marked of each line
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, UIImage *> *images; // Only made when they are needed
@property (nonatomic, strong) UIColor *color;
@property (nonatomic, strong) UIImage *background;
@property (nonatomic, strong) UIImage *topFade;
@property (nonatomic, strong) UIImage *bottomFade;
@end

@implementation YTMULyricsVideoLayout

// Over the line below the title
+ (CGRect)barFrame {
    return CGRectMake(YTMULyricsDesignPadding, YTMULyricsDesignHeaderHeight - 0.5 - kBarHeight / 2, YTMULyricsDesignWidth - 2 * YTMULyricsDesignPadding, kBarHeight);
}

+ (CGRect)linesFrame {
    CGFloat top = YTMULyricsDesignHeaderHeight + 1;
    return CGRectMake(0, top, YTMULyricsDesignWidth, kHeight - YTMULyricsDesignFooterHeight - kFooterMargin - top);
}

+ (UIImage *)imageOfSize:(CGSize)size isOpaque:(BOOL)isOpaque drawing:(void (^)(CGContextRef context))drawing {
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = kScale;
    format.opaque = isOpaque;
    format.preferredRange = UIGraphicsImageRendererFormatRangeStandard; // Faster to put together
    return [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        drawing(context.CGContext);
    }];
}

+ (UIImage *)fadeOfColor:(UIColor *)color height:(CGFloat)height isTop:(BOOL)isTop {
    return [self imageOfSize:CGSizeMake(YTMULyricsDesignWidth, height) isOpaque:NO drawing:^(CGContextRef context) {
        NSArray *colors = @[(id)color.CGColor, (id)[color colorWithAlphaComponent:0].CGColor];
        CGGradientRef gradient = CGGradientCreateWithColors(NULL, (CFArrayRef)colors, NULL);
        CGContextDrawLinearGradient(context, gradient, CGPointMake(0, isTop ? 0 : height), CGPointMake(0, isTop ? height : 0), 0);
        CGGradientRelease(gradient);
    }];
}

- (instancetype)initWithLines:(NSArray<YTMULyricsLineView *> *)lines {
    self = [super init];
    if (!self) return nil;
    CGFloat width = YTMULyricsDesignWidth - 2 * YTMULyricsDesignPadding;
    NSMutableArray<NSNumber *> *tops = [NSMutableArray array], *heights = [NSMutableArray array];
    NSMutableArray<NSArray<NSValue *> *> *rows = [NSMutableArray array];
    CGFloat y = 0;
    for (YTMULyricsLineView *line in lines) {
        line.fontSize = kFontSize;
        CGFloat height = ceil([line heightForWidth:width]);
        [tops addObject:@(y)];
        [heights addObject:@(height)];
        [rows addObject:[line rowFramesForWidth:width]];
        y += height + kLineSpacing;
    }
    self.lines = lines;
    self.tops = tops;
    self.heights = heights;
    self.rows = rows;
    self.images = [NSMutableDictionary dictionary];
    return self;
}

- (void)setDesign:(YTMULyricsDesign *)design {
    self.images = [NSMutableDictionary dictionary];
    self.color = design.color;
    self.background = [YTMULyricsVideoLayout imageOfSize:CGSizeMake(YTMULyricsDesignWidth, kHeight) isOpaque:YES drawing:^(CGContextRef context) {
        [design.background setFill];
        UIRectFill(CGRectMake(0, 0, YTMULyricsDesignWidth, kHeight));
        [design drawHeader];
        [design drawFooterAtY:kHeight - YTMULyricsDesignFooterHeight];
    }];
    self.topFade = [YTMULyricsVideoLayout fadeOfColor:design.background height:kTopFade isTop:YES];
    self.bottomFade = [YTMULyricsVideoLayout fadeOfColor:design.background height:kBottomFade isTop:NO];
}

// Views are only drawn on the main thread, this one can be used on any. It has the lines from the first
// position to the last one.
- (YTMULyricsVideoLayout *)layoutFrom:(NSUInteger)first to:(NSUInteger)last {
    YTMULyricsVideoLayout *layout = [[YTMULyricsVideoLayout alloc] init];
    layout.tops = self.tops;
    layout.heights = self.heights;
    layout.rows = self.rows;
    layout.color = self.color;
    layout.background = self.background;
    layout.topFade = self.topFade;
    layout.bottomFade = self.bottomFade;
    layout.images = [NSMutableDictionary dictionary];
    CGFloat end = self.tops[last].doubleValue + CGRectGetHeight(YTMULyricsVideoLayout.linesFrame);
    for (NSUInteger line = first; line < self.tops.count && self.tops[line].doubleValue < end; line++) {
        layout.images[@(line)] = self.images[@(line)] ?: [self newImageOfLine:line];
    }
    return layout;
}

- (UIImage *)newImageOfLine:(NSUInteger)index {
    YTMULyricsLineView *line = self.lines[index];
    line.color = self.color;
    line.frame = CGRectMake(0, 0, YTMULyricsDesignWidth - 2 * YTMULyricsDesignPadding, self.heights[index].doubleValue);
    return [YTMULyricsVideoLayout imageOfSize:line.bounds.size isOpaque:NO drawing:^(CGContextRef context) {
        [line drawRect:line.bounds];
    }];
}

- (UIImage *)imageOfLine:(NSUInteger)line {
    UIImage *image = self.images[@(line)];
    if (image || !self.lines) return image;
    if (self.images.count >= kMaxImages) [self.images removeAllObjects];
    return self.images[@(line)] = [self newImageOfLine:line];
}

- (CGFloat)offsetAtPosition:(CGFloat)position {
    if (self.tops.count == 0) return 0;
    position = MAX(0, MIN(self.tops.count - 1, position));
    NSUInteger line = position;
    CGFloat top = self.tops[line].doubleValue;
    return line + 1 < self.tops.count ? top + (self.tops[line + 1].doubleValue - top) * (position - line) : top;
}

- (CGFloat)positionAtOffset:(CGFloat)offset {
    if (offset <= 0) return 0;
    for (NSUInteger line = 0; line + 1 < self.tops.count; line++) {
        CGFloat top = self.tops[line].doubleValue, next = self.tops[line + 1].doubleValue;
        if (offset < next) return line + (offset - top) / (next - top);
    }
    return self.tops.count > 0 ? self.tops.count - 1 : 0;
}

// Not quite straight, like drawn by hand
static UIBezierPath *markerOf(CGRect row) {
    CGFloat left = CGRectGetMinX(row), right = CGRectGetMaxX(row), top = CGRectGetMinY(row), bottom = CGRectGetMaxY(row);
    CGPoint points[] = {{left - 2, top + 1.5}, {right + 8, top + 0.5}, {right + 4, bottom - 1}, {left - 6, bottom - 0.5}};
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathMoveToPoint(path, NULL, (points[3].x + points[0].x) / 2, (points[3].y + points[0].y) / 2);
    for (int i = 0; i < 4; i++) CGPathAddArcToPoint(path, NULL, points[i].x, points[i].y, points[(i + 1) % 4].x, points[(i + 1) % 4].y, 4);
    CGPathCloseSubpath(path);
    UIBezierPath *marker = [UIBezierPath bezierPathWithCGPath:path];
    CGPathRelease(path);
    return marker;
}

- (void)drawMarkerOfLine:(NSUInteger)line progress:(CGFloat)progress alpha:(CGFloat)alpha {
    CGContextRef context = UIGraphicsGetCurrentContext();
    NSArray<NSValue *> *rows = self.rows[line];
    for (NSUInteger i = 0; i < rows.count; i++) {
        // One row after the other
        CGFloat rowProgress = clamp(progress * (1 + 0.5 * (rows.count - 1)) - 0.5 * i);
        if (rowProgress <= 0) continue;
        CGRect row = rows[i].CGRectValue;
        CGContextSaveGState(context);
        CGContextClipToRect(context, CGRectMake(CGRectGetMinX(row) - 8, CGRectGetMinY(row) - 2, (CGRectGetWidth(row) + 18) * rowProgress, CGRectGetHeight(row) + 4));
        [[self.color colorWithAlphaComponent:kMarkerAlpha * alpha] setFill];
        [markerOf(row) fill];
        CGContextRestoreGState(context);
    }
}

// Into the current context
- (void)drawLinesAtPosition:(CGFloat)position {
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGRect area = YTMULyricsVideoLayout.linesFrame;
    CGContextSaveGState(context);
    CGContextClipToRect(context, area);
    CGFloat offset = [self offsetAtPosition:position] - kTopMargin;
    for (NSUInteger line = 0; line < self.tops.count; line++) {
        CGFloat top = self.tops[line].doubleValue - offset, height = self.heights[line].doubleValue;
        if (top + height < 0) continue;
        if (top > CGRectGetHeight(area)) break;
        CGFloat current = MAX(0, 1 - fabs(position - line));
        CGFloat scale = kOtherScale + (1 - kOtherScale) * current;
        CGContextSaveGState(context);
        CGContextTranslateCTM(context, YTMULyricsDesignPadding, CGRectGetMinY(area) + top + height * (1 - scale) / 2);
        CGContextScaleCTM(context, scale, scale);
        if (current > 0) [self drawMarkerOfLine:line progress:clamp(position - line + 1) alpha:position > line ? current : 1];
        [[self imageOfLine:line] drawAtPoint:CGPointZero blendMode:kCGBlendModeNormal alpha:kOtherAlpha + (1 - kOtherAlpha) * current];
        CGContextRestoreGState(context);
    }
    [self.topFade drawAtPoint:area.origin];
    [self.bottomFade drawAtPoint:CGPointMake(0, CGRectGetMaxY(area) - kBottomFade)];
    CGContextRestoreGState(context);
}

- (void)drawAtPosition:(CGFloat)position progress:(CGFloat)progress {
    [self.background drawAtPoint:CGPointZero blendMode:kCGBlendModeCopy alpha:1.0];
    // Nothing else changes while a line is sung
    CGRect clip = CGContextGetClipBoundingBox(UIGraphicsGetCurrentContext());
    if (CGRectIntersectsRect(clip, YTMULyricsVideoLayout.linesFrame)) [self drawLinesAtPosition:position];
    if (progress <= 0) return;
    CGRect bar = YTMULyricsVideoLayout.barFrame;
    bar.size.width = MAX(kBarHeight, CGRectGetWidth(bar) * progress);
    [self.color setFill];
    [[UIBezierPath bezierPathWithRoundedRect:bar cornerRadius:kBarHeight / 2] fill];
}

@end

#pragma mark - Part

// The seconds of the song that belong to a line
@interface YTMULyricsVideoPart : NSObject
@property (nonatomic) NSUInteger line;
@property (nonatomic) NSTimeInterval start; // In the song
@property (nonatomic) NSTimeInterval duration;
@property (nonatomic, strong) AVAsset *asset;
@property (nonatomic) NSTimeInterval offset; // Of the asset in the song
@property (nonatomic, readonly) CMTimeRange range; // In the asset
@property (nonatomic, readonly) AVAudioMix *audioMix;
@end

@implementation YTMULyricsVideoPart

- (CMTimeRange)range {
    return CMTimeRangeMake(CMTimeMakeWithSeconds(self.start - self.offset, 600), CMTimeMakeWithSeconds(self.duration, 600));
}

- (AVAudioMix *)audioMix {
    CMTimeRange range = self.range;
    CMTime fadeIn = CMTimeMakeWithSeconds(kFadeIn, 600), fadeOut = CMTimeMakeWithSeconds(MIN(kFadeOut, self.duration / 2), 600);
    AVMutableAudioMixInputParameters *parameters = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:[self.asset tracksWithMediaType:AVMediaTypeAudio].firstObject];
    [parameters setVolumeRampFromStartVolume:0 toEndVolume:1 timeRange:CMTimeRangeMake(range.start, fadeIn)];
    [parameters setVolumeRampFromStartVolume:1 toEndVolume:0 timeRange:CMTimeRangeMake(CMTimeSubtract(CMTimeRangeGetEnd(range), fadeOut), fadeOut)];
    AVMutableAudioMix *mix = [AVMutableAudioMix audioMix];
    mix.inputParameters = @[parameters];
    return mix;
}

@end

#pragma mark - Export

@interface YTMULyricsVideoExport : NSObject
@property (nonatomic, strong) YTMULyricsVideoLayout *layout;
@property (nonatomic, strong) YTMULyricsVideoPart *part;
@property (nonatomic, copy) CGFloat (^position)(NSTimeInterval time); // In the video
@property (nonatomic, strong) NSURL *url;
@property (nonatomic, copy) void (^progress)(float progress);
@property (atomic) BOOL isCancelled;
@end

@implementation YTMULyricsVideoExport

- (BOOL)canAppendTo:(AVAssetWriterInput *)input of:(AVAssetWriter *)writer {
    while (!self.isCancelled && writer.status == AVAssetWriterStatusWriting) {
        if (input.isReadyForMoreMediaData) return YES;
        usleep(4000);
    }
    return NO;
}

- (CVPixelBufferRef)newPictureFromPool:(CVPixelBufferPoolRef)pool atTime:(NSTimeInterval)time {
    CVPixelBufferRef buffer = NULL;
    if (!pool || CVPixelBufferPoolCreatePixelBuffer(NULL, pool, &buffer) != kCVReturnSuccess) return NULL;
    CVPixelBufferLockBaseAddress(buffer, 0);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(CVPixelBufferGetBaseAddress(buffer), CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer), 8, CVPixelBufferGetBytesPerRow(buffer), space, (CGBitmapInfo)kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    if (context) {
        CGContextTranslateCTM(context, 0, CVPixelBufferGetHeight(buffer));
        CGContextScaleCTM(context, kScale, -kScale);
        UIGraphicsPushContext(context);
        [self.layout drawAtPosition:self.position(time) progress:time / self.part.duration];
        UIGraphicsPopContext();
        CGContextRelease(context);
    }
    CVPixelBufferUnlockBaseAddress(buffer, 0);
    return buffer;
}

// Takes a while
- (BOOL)run {
    AVAssetTrack *track = [self.part.asset tracksWithMediaType:AVMediaTypeAudio].firstObject;
    AVAssetReader *reader = track ? [AVAssetReader assetReaderWithAsset:self.part.asset error:nil] : nil;
    AVAssetWriter *writer = [AVAssetWriter assetWriterWithURL:self.url fileType:AVFileTypeMPEG4 error:nil];
    if (!reader || !writer) return NO;
    writer.shouldOptimizeForNetworkUse = YES;

    AVAssetReaderAudioMixOutput *output = [AVAssetReaderAudioMixOutput assetReaderAudioMixOutputWithAudioTracks:@[track] audioSettings:@{
        AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @44100, AVNumberOfChannelsKey: @2,
        AVLinearPCMBitDepthKey: @16, AVLinearPCMIsFloatKey: @NO, AVLinearPCMIsBigEndianKey: @NO, AVLinearPCMIsNonInterleaved: @NO
    }];
    output.audioMix = self.part.audioMix;
    output.alwaysCopiesSampleData = NO;
    AVAssetWriterInput *audio = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio outputSettings:@{
        AVFormatIDKey: @(kAudioFormatMPEG4AAC), AVSampleRateKey: @44100, AVNumberOfChannelsKey: @2, AVEncoderBitRateKey: @192000
    }];

    NSInteger width = YTMULyricsDesignWidth * kScale, height = kHeight * kScale;
    AVAssetWriterInput *video = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:@{
        AVVideoCodecKey: AVVideoCodecTypeH264, AVVideoWidthKey: @(width), AVVideoHeightKey: @(height),
        AVVideoColorPropertiesKey: @{
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
            AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
        },
        AVVideoCompressionPropertiesKey: @{AVVideoAverageBitRateKey: @5000000, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel, AVVideoExpectedSourceFrameRateKey: @(kFrameRate)}
    }];
    AVAssetWriterInputPixelBufferAdaptor *adaptor = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:video sourcePixelBufferAttributes:@{
        (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA), (id)kCVPixelBufferWidthKey: @(width), (id)kCVPixelBufferHeightKey: @(height),
        (id)kCVPixelBufferCGBitmapContextCompatibilityKey: @YES, (id)kCVPixelBufferIOSurfacePropertiesKey: @{}
    }];
    if (![reader canAddOutput:output] || ![writer canAddInput:audio] || ![writer canAddInput:video]) return NO;
    reader.timeRange = self.part.range;
    [reader addOutput:output];
    [writer addInput:video];
    [writer addInput:audio];
    if (![reader startReading] || ![writer startWriting]) return NO;
    [writer startSessionAtSourceTime:self.part.range.start];

    // At the same time, the writer wants both
    __block BOOL hasAudio = NO;
    dispatch_group_t group = dispatch_group_create();
    dispatch_group_async(group, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL isDone = NO;
        while (!isDone && [self canAppendTo:audio of:writer]) {
            @autoreleasepool {
                CMSampleBufferRef buffer = [output copyNextSampleBuffer];
                isDone = !buffer;
                if (!buffer) hasAudio = reader.status == AVAssetReaderStatusCompleted;
                else if (![audio appendSampleBuffer:buffer]) isDone = YES;
                if (buffer) CFRelease(buffer);
            }
        }
        [audio markAsFinished];
    });

    NSInteger frameCount = ceil(self.part.duration * kFrameRate);
    NSInteger frame = 0;
    while (frame < frameCount && [self canAppendTo:video of:writer]) {
        @autoreleasepool {
            CVPixelBufferRef buffer = [self newPictureFromPool:adaptor.pixelBufferPool atTime:(NSTimeInterval)frame / kFrameRate];
            if (!buffer) break;
            BOOL isAppended = [adaptor appendPixelBuffer:buffer withPresentationTime:CMTimeAdd(self.part.range.start, CMTimeMake(frame, kFrameRate))];
            CVPixelBufferRelease(buffer);
            if (!isAppended) break;
        }
        frame++;
        if (frame % 10 == 0) {
            float progress = (float)frame / frameCount;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!self.isCancelled) self.progress(progress);
            });
        }
    }
    [video markAsFinished];
    dispatch_group_wait(group, DISPATCH_TIME_FOREVER);

    if (frame < frameCount || !hasAudio || writer.status != AVAssetWriterStatusWriting) {
        [reader cancelReading];
        if (writer.status == AVAssetWriterStatusWriting) [writer cancelWriting];
        return NO;
    }
    [writer endSessionAtSourceTime:CMTimeRangeGetEnd(self.part.range)];
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    [writer finishWritingWithCompletionHandler:^{
        dispatch_semaphore_signal(semaphore);
    }];
    dispatch_semaphore_wait(semaphore, DISPATCH_TIME_FOREVER);
    return writer.status == AVAssetWriterStatusCompleted;
}

@end

#pragma mark - Video

@interface YTMULyricsVideo ()
@property (nonatomic, copy) NSArray<NSNumber *> *times;
@property (nonatomic, strong) YTMUSongClip *clip;
@property (nonatomic, copy) NSArray<YTMULyricsLineView *> *lines;
@property (nonatomic, strong) YTMULyricsDesign *currentDesign;
@property (nonatomic, strong) YTMULyricsVideoLayout *layout;
@property (nonatomic, strong) YTMULyricsVideoPart *part; // The last one that was loaded
@property (nonatomic, copy) NSString *name;
@property (nonatomic, strong) YTMULyricsVideoExport *export;
@property (nonatomic, strong) NSURL *directory;
@property (nonatomic, strong) NSURL *exportedURL;
@property (nonatomic, readonly) NSTimeInterval start;
- (void)loadWithCompletion:(void (^)(YTMULyricsVideoPart *part))completion; // nil if it failed
@end

// Out of the last line, the next one comes in
static CGFloat positionAtTime(NSArray<NSNumber *> *times, NSUInteger startLine, NSTimeInterval time) {
    CGFloat position = startLine;
    for (NSUInteger line = startLine + 1; line < times.count; line++) {
        CGFloat progress = clamp((time - times[line].doubleValue + 0.15) / kMove);
        if (progress <= 0) break;
        position += 1 - pow(1 - progress, 3);
    }
    return position;
}

@implementation YTMULyricsVideo

- (instancetype)initWithLines:(NSArray<YTMULyricsLineView *> *)lines times:(NSArray<NSNumber *> *)times startLine:(NSUInteger)startLine clip:(YTMUSongClip *)clip {
    self = [super init];
    if (!self) return nil;
    self.lines = lines;
    self.times = times;
    self.clip = clip;
    _startLine = startLine;
    return self;
}

- (void)dealloc {
    _export.isCancelled = YES;
    NSURL *directory = _directory;
    if (!directory) return;
    // Other apps may still be reading it
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        [[NSFileManager defaultManager] removeItemAtURL:directory error:nil];
    });
}

- (void)setStartLine:(NSUInteger)startLine {
    if (startLine == _startLine) return;
    _startLine = startLine;
    [self cancelExport];
    self.exportedURL = nil;
}

- (NSTimeInterval)start {
    return MAX(0, self.times[self.startLine].doubleValue - kLead);
}

- (void)setDesign:(YTMULyricsDesign *)design {
    [self cancelExport];
    self.exportedURL = nil;
    design.trailingSpace = kButtonSize + 10;
    self.currentDesign = design;
    [_layout setDesign:design];

    NSString *name = design.artist.length > 0 ? [NSString stringWithFormat:@"%@ - %@", design.artist, design.title] : design.title;
    name = [[name componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/:\\\n"]] componentsJoinedByString:@" "];
    // File names have a limit in bytes
    while ([name lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 200) name = [name substringToIndex:[name rangeOfComposedCharacterSequenceAtIndex:name.length - 1].location];
    self.name = name.length > 0 ? name : @"YouTube Music";
}

// All lines are measured for it
- (YTMULyricsVideoLayout *)layout {
    if (!_layout) {
        _layout = [[YTMULyricsVideoLayout alloc] initWithLines:self.lines];
        [_layout setDesign:self.currentDesign];
    }
    return _layout;
}

- (void)loadWithCompletion:(void (^)(YTMULyricsVideoPart *))completion {
    NSUInteger line = self.startLine;
    if (self.part && self.part.line == line) return completion(self.part);
    NSTimeInterval start = self.start;
    [self.clip loadFrom:start to:start + kDuration completion:^(NSURL *url, NSTimeInterval offset) {
        AVURLAsset *asset = url ? [AVURLAsset URLAssetWithURL:url options:@{AVURLAssetPreferPreciseDurationAndTimingKey: @YES}] : nil;
        AVAssetTrack *track = [asset tracksWithMediaType:AVMediaTypeAudio].firstObject;
        if (!track) return completion(nil);
        YTMULyricsVideoPart *part = [[YTMULyricsVideoPart alloc] init];
        part.line = line;
        part.start = start;
        part.duration = MIN(kDuration, offset + CMTimeGetSeconds(CMTimeRangeGetEnd(track.timeRange)) - start);
        part.asset = asset;
        part.offset = offset;
        if (part.duration < 1) return completion(nil); // They are the lyrics of a longer version
        if (line == self.startLine) self.part = part;
        completion(part);
    }];
}

- (void)exportWithProgress:(void (^)(float))progress completion:(void (^)(NSURL *, BOOL))completion {
    if (self.exportedURL) return completion(self.exportedURL, NO);
    [self cancelExport];
    YTMULyricsVideoExport *export = [[YTMULyricsVideoExport alloc] init];
    export.progress = progress;
    self.export = export;

    [self loadWithCompletion:^(YTMULyricsVideoPart *part) {
        if (export.isCancelled) return completion(nil, YES);
        if (!part) {
            self.export = nil;
            return completion(nil, NO);
        }

        if (!self.directory) self.directory = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:[@"ytmu_video_" stringByAppendingString:[NSUUID UUID].UUIDString]];
        // Each in its own, the last one may still be read
        NSURL *directory = [self.directory URLByAppendingPathComponent:[NSUUID UUID].UUIDString];
        [[NSFileManager defaultManager] createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:nil];
        export.url = [directory URLByAppendingPathComponent:[self.name stringByAppendingString:@".mp4"]];
        export.part = part;
        NSArray<NSNumber *> *times = self.times;
        export.position = ^CGFloat(NSTimeInterval time) {
            return positionAtTime(times, part.line, part.start + time);
        };
        export.layout = [self.layout layoutFrom:part.line to:(NSUInteger)ceil(export.position(part.duration))];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            BOOL isExported = [export run];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (export.isCancelled) return completion(nil, YES);
                self.export = nil;
                if (isExported) self.exportedURL = export.url;
                completion(self.exportedURL, NO);
            });
        });
    }];
}

- (void)cancelExport {
    self.export.isCancelled = YES;
    self.export = nil;
}

@end

#pragma mark - Preview

@interface YTMULyricsVideoCanvas : UIView
@property (nonatomic, strong) YTMULyricsVideoLayout *layout;
@property (nonatomic) CGFloat position;
@property (nonatomic) CGFloat progress;
@end

@implementation YTMULyricsVideoCanvas

- (void)setPosition:(CGFloat)position {
    if (fabs(position - _position) < 0.0005) return;
    _position = position;
    [self setNeedsDisplay];
}

- (void)setProgress:(CGFloat)progress {
    if (fabs(progress - _progress) < 0.001 && (progress > 0) == (_progress > 0)) return;
    _progress = progress;
    [self setNeedsDisplayInRect:CGRectInset(YTMULyricsVideoLayout.barFrame, -1, -1)];
}

- (void)drawRect:(CGRect)rect {
    [self.layout drawAtPosition:self.position progress:self.progress];
}

@end

@interface YTMULyricsVideoTicker : NSObject // A display link would keep the view
@property (nonatomic, weak) YTMULyricsVideoView *view;
@end

@interface YTMULyricsVideoView () <UIScrollViewDelegate>
@property (nonatomic, strong) YTMULyricsVideo *video;
@property (nonatomic, strong) UIView *content; // In the size of the design
@property (nonatomic, strong) YTMULyricsVideoCanvas *canvas;
@property (nonatomic, strong) UIScrollView *scroller; // Over the lines, but empty
@property (nonatomic, strong) UIButton *button;
@property (nonatomic, copy) NSString *buttonIcon;
@property (nonatomic, strong) UIActivityIndicatorView *indicator;
@property (nonatomic, strong) UILabel *label;
@property (nonatomic, strong) AVPlayer *player;
@property (nonatomic, strong) YTMULyricsVideoPart *part; // In the player
@property (nonatomic, strong) CADisplayLink *displayLink;
@property (nonatomic) BOOL shouldPlay; // Once it is loaded
@property (nonatomic) BOOL isPlaying;
@property (nonatomic) BOOL isLoading;
@property (nonatomic) BOOL hasFailed;
@property (nonatomic) BOOL isChoosing; // Another start
@property (nonatomic) BOOL shouldResume; // After it was chosen
@property (nonatomic) BOOL didTakeOver;
@property (nonatomic) BOOL didTakeSession;
@property (nonatomic) BOOL wasAppPlaying;
@property (nonatomic) BOOL wasOfflinePlaying;
@property (nonatomic) BOOL areOthersPaused;
- (void)tick;
@end

@implementation YTMULyricsVideoTicker
- (void)tick {
    [self.view tick];
}
@end

@implementation YTMULyricsVideoView

- (instancetype)initWithVideo:(YTMULyricsVideo *)video {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.video = video;

    self.content = [[UIView alloc] initWithFrame:CGRectMake(0, 0, YTMULyricsDesignWidth, kHeight)];
    self.content.layer.cornerRadius = 20;
    self.content.layer.masksToBounds = YES;
    [self addSubview:self.content];

    self.canvas = [[YTMULyricsVideoCanvas alloc] initWithFrame:self.content.bounds];
    self.canvas.contentScaleFactor = kScale;
    self.canvas.opaque = YES;
    self.canvas.userInteractionEnabled = NO;
    [self.content addSubview:self.canvas];

    self.scroller = [[UIScrollView alloc] initWithFrame:YTMULyricsVideoLayout.linesFrame];
    self.scroller.showsVerticalScrollIndicator = NO;
    self.scroller.alwaysBounceVertical = YES;
    self.scroller.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    self.scroller.decelerationRate = UIScrollViewDecelerationRateFast;
    self.scroller.scrollsToTop = NO;
    self.scroller.delegate = self;
    [self.scroller addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(didTapLine:)]];
    [self.content addSubview:self.scroller];

    self.button = [UIButton buttonWithType:UIButtonTypeSystem];
    self.button.frame = CGRectMake(YTMULyricsDesignWidth - YTMULyricsDesignPadding - kButtonSize, 30, kButtonSize, kButtonSize);
    self.button.layer.cornerRadius = kButtonSize / 2;
    [self.button addTarget:self action:@selector(toggle) forControlEvents:UIControlEventTouchUpInside];
    [self.content addSubview:self.button];
    self.indicator = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.indicator.center = self.button.center;
    [self.content addSubview:self.indicator];

    self.label = [[UILabel alloc] init];
    self.label.textColor = [UIColor colorWithWhite:1.0 alpha:0.7];
    self.label.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    self.label.textAlignment = NSTextAlignmentCenter;
    self.label.numberOfLines = 2;
    [self addSubview:self.label];

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(pause) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [center addObserver:self selector:@selector(sessionDidChange:) name:AVAudioSessionInterruptionNotification object:nil];
    [center addObserver:self selector:@selector(sessionDidChange:) name:AVAudioSessionRouteChangeNotification object:nil];
    return self;
}

- (void)dealloc {
    [_displayLink invalidate];
}

// The card with the label below it
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = CGRectGetWidth(self.bounds), height = CGRectGetHeight(self.bounds);
    CGFloat size = MAX(1, MIN(kMaxSize, MIN(width, height - kLabelHeight - 10)));
    self.content.transform = CGAffineTransformMakeScale(size / YTMULyricsDesignWidth, size / kHeight);
    CGFloat top = MAX(0, (height - size - 10 - kLabelHeight) / 2);
    self.content.center = CGPointMake(width / 2, top + size / 2);
    self.label.frame = CGRectMake(0, top + size + 10, width, kLabelHeight);
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self.displayLink invalidate];
    self.displayLink = nil;
    if (!self.window) return;
    YTMULyricsVideoTicker *ticker = [[YTMULyricsVideoTicker alloc] init];
    ticker.view = self;
    self.displayLink = [CADisplayLink displayLinkWithTarget:ticker selector:@selector(tick)];
    [self.displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}

- (void)refresh {
    YTMULyricsVideoLayout *layout = self.video.layout;
    if (!self.canvas.layout) {
        CGFloat height = layout.tops.lastObject.doubleValue + CGRectGetHeight(self.scroller.bounds);
        self.scroller.contentSize = CGSizeMake(CGRectGetWidth(self.scroller.bounds), height);
        self.canvas.position = self.video.startLine;
        [self scrollToPosition];
    }
    self.canvas.layout = layout;
    [self.canvas setNeedsDisplay];
    self.button.backgroundColor = [layout.color colorWithAlphaComponent:0.12];
    self.button.tintColor = layout.color;
    self.indicator.color = layout.color;
    [self updateLabel];
    [self tick];
}

- (void)scrollToPosition {
    self.scroller.contentOffset = CGPointMake(0, [self.video.layout offsetAtPosition:self.canvas.position]);
}

- (void)tick {
    if (!self.canvas.layout) return;
    if (self.isPlaying) {
        // Such as from the lock screen
        BOOL isOtherPlaying = [YTMUOfflinePlayer sharedInstance].isPlaying || [YTMUAutoDownloader sharedInstance].isAppPlaying;
        if (!isOtherPlaying) self.areOthersPaused = YES;
        else if (self.areOthersPaused) [self pause];
    }

    if (!self.isChoosing) {
        YTMULyricsVideoPart *part = self.part.line == self.video.startLine ? self.part : nil;
        NSTimeInterval time = part ? CMTimeGetSeconds(CMTimeSubtract(self.player.currentTime, part.range.start)) : 0;
        time = isfinite(time) ? MAX(0, MIN(part.duration, time)) : 0;
        self.canvas.position = positionAtTime(self.video.times, self.video.startLine, self.video.start + time);
        self.canvas.progress = part ? time / part.duration : 0;
        if (!self.scroller.isTracking) [self scrollToPosition];
    }

    if (self.isLoading != self.indicator.isAnimating) self.isLoading ? [self.indicator startAnimating] : [self.indicator stopAnimating];
    BOOL isPlaying = self.isPlaying || (self.isChoosing && self.shouldResume);
    NSString *icon = self.isLoading ? @"" : self.hasFailed ? @"arrow.clockwise" : isPlaying ? @"pause.fill" : @"play.fill";
    if ([icon isEqualToString:self.buttonIcon]) return;
    self.buttonIcon = icon;
    UIImageSymbolConfiguration *configuration = [UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightBold];
    [self.button setImage:icon.length > 0 ? [UIImage systemImageNamed:icon withConfiguration:configuration] : nil forState:UIControlStateNormal];
    self.button.accessibilityLabel = LOC(isPlaying ? @"PAUSE" : @"PLAY");
}

static NSString *timeText(NSTimeInterval time) {
    NSInteger seconds = time;
    return [NSString stringWithFormat:@"%ld:%02ld", (long)(seconds / 60), (long)(seconds % 60)];
}

- (void)updateLabel {
    if (self.hasFailed) {
        self.label.text = LOC(@"VIDEO_SONG_FAILED");
        return;
    }
    NSUInteger line = self.isChoosing ? (NSUInteger)lround(self.canvas.position) : self.video.startLine;
    YTMULyricsVideoPart *part = self.part.line == line ? self.part : nil;
    NSTimeInterval start = MAX(0, self.video.times[line].doubleValue - kLead);
    NSString *time = [NSString stringWithFormat:@"%@ – %@", timeText(start), timeText(start + (part ? part.duration : kDuration))];
    self.label.text = [NSString stringWithFormat:@"%@\n%@", time, LOC(@"VIDEO_HINT")];
}

#pragma mark - Choosing the start

- (void)beginChoosing {
    if (self.isChoosing) return;
    BOOL shouldResume = self.isPlaying || self.shouldPlay;
    [self pause];
    self.shouldResume = shouldResume;
    self.isChoosing = YES;
    self.canvas.progress = 0;
}

- (void)endChoosing {
    if (!self.isChoosing) return;
    NSUInteger line = lround([self.video.layout positionAtOffset:self.scroller.contentOffset.y]);
    self.isChoosing = NO;
    self.canvas.position = line;
    self.hasFailed = NO;
    BOOL isChanged = line != self.video.startLine;
    self.video.startLine = line;
    if (isChanged) {
        self.isLoading = NO; // That was the last one
        [[[UISelectionFeedbackGenerator alloc] init] selectionChanged];
        if (self.didChooseStart) self.didChooseStart();
    } else if (self.part) {
        [self.player seekToTime:self.part.range.start toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
    }
    [self updateLabel];
    BOOL shouldResume = self.shouldResume;
    self.shouldResume = NO;
    if (shouldResume) [self play];
}

- (void)didTapLine:(UITapGestureRecognizer *)recognizer {
    YTMULyricsVideoLayout *layout = self.video.layout;
    CGFloat y = [recognizer locationInView:self.scroller].y - kTopMargin;
    for (NSUInteger line = 0; line < layout.tops.count; line++) {
        CGFloat top = layout.tops[line].doubleValue - kLineSpacing / 2;
        if (y < top || y >= top + layout.heights[line].doubleValue + kLineSpacing) continue;
        [self beginChoosing];
        CGPoint offset = CGPointMake(0, layout.tops[line].doubleValue);
        if (fabs(offset.y - self.scroller.contentOffset.y) < 1) [self endChoosing];
        else [self.scroller setContentOffset:offset animated:YES];
        return;
    }
}

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    [self beginChoosing];
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (!self.isChoosing) return;
    self.canvas.position = [self.video.layout positionAtOffset:scrollView.contentOffset.y];
    [self updateLabel];
}

- (void)scrollViewWillEndDragging:(UIScrollView *)scrollView withVelocity:(CGPoint)velocity targetContentOffset:(inout CGPoint *)targetContentOffset {
    YTMULyricsVideoLayout *layout = self.video.layout;
    targetContentOffset->y = [layout offsetAtPosition:round([layout positionAtOffset:targetContentOffset->y])];
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)willDecelerate {
    if (!willDecelerate) [self endChoosing];
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    [self endChoosing];
}

- (void)scrollViewDidEndScrollingAnimation:(UIScrollView *)scrollView {
    if (!scrollView.isDragging) [self endChoosing];
}

#pragma mark - Playing

- (void)toggle {
    self.isPlaying || self.shouldPlay || self.shouldResume ? [self pause] : [self play];
}

- (void)play {
    if (self.isChoosing) {
        self.shouldResume = YES;
        return;
    }
    self.shouldPlay = YES;
    NSUInteger line = self.video.startLine;
    if (self.part && self.part.line == line) return [self start];

    self.isLoading = YES;
    self.hasFailed = NO;
    [self updateLabel];
    __weak YTMULyricsVideoView *weakSelf = self;
    [self.video loadWithCompletion:^(YTMULyricsVideoPart *part) {
        if (weakSelf.video.startLine == line) [weakSelf didLoad:part];
    }];
}

- (void)didLoad:(YTMULyricsVideoPart *)part {
    self.isLoading = NO;
    if (!part) {
        self.shouldPlay = NO;
        self.hasFailed = YES;
        return [self updateLabel];
    }
    if (part != self.part) {
        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        [center removeObserver:self name:AVPlayerItemDidPlayToEndTimeNotification object:nil];
        AVPlayerItem *item = [AVPlayerItem playerItemWithAsset:part.asset];
        item.audioMix = part.audioMix;
        item.forwardPlaybackEndTime = CMTimeRangeGetEnd(part.range);
        [center addObserver:self selector:@selector(didReachEnd) name:AVPlayerItemDidPlayToEndTimeNotification object:item];
        if (!self.player) self.player = [[AVPlayer alloc] init];
        [self.player replaceCurrentItemWithPlayerItem:item];
        [self.player seekToTime:part.range.start toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
        self.part = part;
    }
    [self updateLabel];
    if (self.shouldPlay && !self.isChoosing) [self start];
}

- (void)start {
    self.shouldPlay = NO;
    [self takeOver];
    self.isPlaying = YES;
    [self.player play];
}

- (void)didReachEnd {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.isChoosing || self.part.line != self.video.startLine) return;
        AVPlayer *player = self.player;
        __weak YTMULyricsVideoView *weakSelf = self;
        [player seekToTime:self.part.range.start toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL finished) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (finished && weakSelf.isPlaying) [player play];
            });
        }];
    });
}

- (void)pause {
    self.shouldPlay = NO;
    self.shouldResume = NO;
    self.isPlaying = NO;
    [self.player pause];
}

// A phone call or unplugged headphones, iOS has already paused it
- (void)sessionDidChange:(NSNotification *)notification {
    BOOL isInterruption = [notification.name isEqualToString:AVAudioSessionInterruptionNotification];
    NSUInteger value = [notification.userInfo[isInterruption ? AVAudioSessionInterruptionTypeKey : AVAudioSessionRouteChangeReasonKey] unsignedIntegerValue];
    if (value != (isInterruption ? AVAudioSessionInterruptionTypeBegan : AVAudioSessionRouteChangeReasonOldDeviceUnavailable)) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [self pause];
    });
}

- (void)takeOver {
    YTMUOfflinePlayer *offlinePlayer = [YTMUOfflinePlayer sharedInstance];
    YTMUAutoDownloader *app = [YTMUAutoDownloader sharedInstance];
    if (offlinePlayer.isPlaying) self.wasOfflinePlaying = YES;
    if (app.isAppPlaying) self.wasAppPlaying = YES;
    self.didTakeOver = YES;
    self.areOthersPaused = NO;

    // First, so that pausing the app's player doesn't deactivate the session
    if (!YTMUMediaControl.isSessionTaken) {
        [YTMUMediaControl takeSessionWithOptions:0];
        self.didTakeSession = YES;
    }
    if (offlinePlayer.isPlaying) [offlinePlayer pause];
    if (app.isAppPlaying) [app pauseApp];
}

- (void)stop {
    [self pause];
    self.shouldResume = NO;
    if (!self.didTakeOver) return;

    YTMUOfflinePlayer *offlinePlayer = [YTMUOfflinePlayer sharedInstance];
    YTMUAutoDownloader *app = [YTMUAutoDownloader sharedInstance];
    if (self.didTakeSession && !offlinePlayer.isPlaying) [YTMUMediaControl returnSession];
    if (!offlinePlayer.isPlaying && !app.isAppPlaying) {
        if (self.wasOfflinePlaying) [offlinePlayer play];
        else if (self.wasAppPlaying) [app resumeApp];
    }
    self.didTakeOver = self.didTakeSession = self.wasOfflinePlaying = self.wasAppPlaying = NO;
}

@end
