#import "YTMULyricsVideo.h"
#import "YTMUAutoDownloader.h"
#import "YTMUMediaControl.h"
#import "YTMUOfflinePlayer.h"
#import "Headers/Localization.h"
#import <AVFoundation/AVFoundation.h>
#import <unistd.h>

static const CGFloat kMaxHeight = 640; // 9:16, the lines are scrolled if they need more
static const CGFloat kScale = 3;
static const int32_t kFrameRate = 30;
static const CGFloat kFadeHeight = 20;
static const CGFloat kFooterMargin = 6; // Stays free above it
static const CGFloat kBarHeight = 2;

static const NSTimeInterval kLead = 0.4; // Before the first line
static const NSTimeInterval kLongestLastLine = 12; // Instead of the music after it
static const NSTimeInterval kLastLine = 6; // Of a song, nothing says when it ends
static const NSTimeInterval kFadeIn = 0.3;
static const NSTimeInterval kFadeOut = 0.5;

static const CGFloat kNextAlpha = 0.35;
static const CGFloat kPreviousAlpha = 0.6;

static CGFloat progressOf(NSTimeInterval time, NSTimeInterval start, NSTimeInterval duration) {
    CGFloat progress = MAX(0, MIN(1, (time - start) / duration));
    return progress * progress * (3 - 2 * progress);
}

#pragma mark - Layout

// Everything that is needed for a picture at any time. The background, the lines and two gradients are only
// put together for it. It looks like the shared picture, only the line below the title shows the progress.
@interface YTMULyricsVideoLayout : NSObject
@property (nonatomic) CGFloat height;
@property (nonatomic, strong) UIImage *background;
@property (nonatomic, strong) UIColor *color;
@property (nonatomic, copy) NSArray<NSNumber *> *times;
@property (nonatomic, copy) NSArray<UIImage *> *lines;
@property (nonatomic, copy) NSArray<NSValue *> *frames; // Of the lines in the area, before it is scrolled
@property (nonatomic, copy) NSArray<NSNumber *> *offsets; // Where it is scrolled to for each line
@property (nonatomic, strong) UIImage *topFade; // nil if it isn't scrolled
@property (nonatomic, strong) UIImage *bottomFade;
@end

@implementation YTMULyricsVideoLayout

+ (CGRect)barFrame {
    return CGRectMake(YTMULyricsDesignPadding, YTMULyricsDesignHeaderHeight - 0.5 - kBarHeight / 2, YTMULyricsDesignWidth - 2 * YTMULyricsDesignPadding, kBarHeight);
}

- (CGRect)linesFrame {
    CGFloat top = YTMULyricsDesignHeaderHeight + 1;
    return CGRectMake(0, top, YTMULyricsDesignWidth, self.height - YTMULyricsDesignFooterHeight - kFooterMargin - top);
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

+ (UIImage *)fadeOfColor:(UIColor *)color isTop:(BOOL)isTop {
    return [self imageOfSize:CGSizeMake(YTMULyricsDesignWidth, kFadeHeight) isOpaque:NO drawing:^(CGContextRef context) {
        NSArray *colors = @[(id)color.CGColor, (id)[color colorWithAlphaComponent:0].CGColor];
        CGGradientRef gradient = CGGradientCreateWithColors(NULL, (CFArrayRef)colors, NULL);
        CGContextDrawLinearGradient(context, gradient, CGPointMake(0, isTop ? 0 : kFadeHeight), CGPointMake(0, isTop ? kFadeHeight : 0), 0);
        CGGradientRelease(gradient);
    }];
}

- (instancetype)initWithDesign:(YTMULyricsDesign *)design lines:(NSArray<YTMULyricsLineView *> *)lines times:(NSArray<NSNumber *> *)times {
    self = [super init];
    if (!self) return nil;
    self.times = times;
    self.color = design.color;

    CGFloat width = YTMULyricsDesignWidth - 2 * YTMULyricsDesignPadding;
    NSMutableArray<UIImage *> *images = [NSMutableArray array];
    NSMutableArray<NSValue *> *frames = [NSMutableArray array];
    CGFloat y = YTMULyricsDesignTopMargin - 1;
    for (YTMULyricsLineView *line in lines) {
        line.color = design.color;
        line.frame = CGRectMake(0, 0, width, ceil([line heightForWidth:width]));
        [images addObject:[YTMULyricsVideoLayout imageOfSize:line.bounds.size isOpaque:NO drawing:^(CGContextRef context) {
            [line drawRect:line.bounds];
        }]];
        [frames addObject:[NSValue valueWithCGRect:CGRectOffset(line.bounds, YTMULyricsDesignPadding, y)]];
        y += CGRectGetHeight(line.bounds) + YTMULyricsDesignLineSpacing;
    }
    CGFloat contentHeight = y - YTMULyricsDesignLineSpacing + YTMULyricsDesignBottomMargin - kFooterMargin;
    CGFloat fullHeight = CGRectGetMinY(self.linesFrame) + contentHeight + kFooterMargin + YTMULyricsDesignFooterHeight;
    self.height = MIN(kMaxHeight, 2 * ceil(fullHeight / 2)); // Videos need an even number of pixels

    CGSize size = CGSizeMake(YTMULyricsDesignWidth, self.height);
    self.background = [YTMULyricsVideoLayout imageOfSize:size isOpaque:YES drawing:^(CGContextRef context) {
        [design.background setFill];
        UIRectFill(CGRectMake(0, 0, size.width, size.height));
        [design drawHeader];
        [design drawFooterAtY:size.height - YTMULyricsDesignFooterHeight];
    }];

    CGFloat height = CGRectGetHeight(self.linesFrame);
    NSMutableArray<NSNumber *> *offsets = [NSMutableArray array];
    for (NSValue *frame in frames) {
        [offsets addObject:@(MAX(0, MIN(contentHeight - height, CGRectGetMidY(frame.CGRectValue) - height * 0.45)))];
    }
    self.lines = images;
    self.frames = frames;
    self.offsets = offsets;
    if (contentHeight > height) {
        self.topFade = [YTMULyricsVideoLayout fadeOfColor:design.background isTop:YES];
        self.bottomFade = [YTMULyricsVideoLayout fadeOfColor:design.background isTop:NO];
    }
    return self;
}

// The first line is there from the beginning, also because this is the picture of the video in most apps
- (CGFloat)alphaOfLine:(NSUInteger)line atTime:(NSTimeInterval)time {
    CGFloat current = line == 0 ? 1 : progressOf(time, self.times[line].doubleValue - 0.1, 0.3);
    CGFloat next = line + 1 < self.times.count ? progressOf(time, self.times[line + 1].doubleValue - 0.1, 0.3) : 0;
    return kNextAlpha + (1 - kNextAlpha) * current - (1 - kPreviousAlpha) * next;
}

- (CGFloat)offsetAtTime:(NSTimeInterval)time {
    CGFloat offset = self.offsets.firstObject.doubleValue;
    for (NSUInteger i = 1; i < self.offsets.count; i++) {
        offset += (self.offsets[i].doubleValue - self.offsets[i - 1].doubleValue) * progressOf(time, self.times[i].doubleValue - 0.2, 0.5);
    }
    return offset;
}

// Into the current context. Also used in the background.
- (void)drawAtTime:(NSTimeInterval)time progress:(CGFloat)progress {
    CGContextRef context = UIGraphicsGetCurrentContext();
    [self.background drawAtPoint:CGPointZero blendMode:kCGBlendModeCopy alpha:1.0];

    CGRect area = self.linesFrame;
    CGContextSaveGState(context);
    CGContextClipToRect(context, area);
    CGFloat offset = [self offsetAtTime:time];
    for (NSUInteger i = 0; i < self.lines.count; i++) {
        CGRect frame = CGRectOffset(self.frames[i].CGRectValue, 0, CGRectGetMinY(area) - offset);
        if (CGRectIntersectsRect(frame, area)) [self.lines[i] drawInRect:frame blendMode:kCGBlendModeNormal alpha:[self alphaOfLine:i atTime:time]];
    }
    [self.topFade drawAtPoint:area.origin];
    [self.bottomFade drawAtPoint:CGPointMake(0, CGRectGetMaxY(area) - kFadeHeight)];
    CGContextRestoreGState(context);

    CGRect bar = YTMULyricsVideoLayout.barFrame;
    bar.size.width = MAX(kBarHeight, CGRectGetWidth(bar) * progress);
    [self.color setFill];
    [[UIBezierPath bezierPathWithRoundedRect:bar cornerRadius:kBarHeight / 2] fill];
}

@end

#pragma mark - Export

@interface YTMULyricsVideoExport : NSObject
@property (nonatomic, strong) YTMULyricsVideoLayout *layout;
@property (nonatomic, strong) AVAsset *asset;
@property (nonatomic, strong) AVAudioMix *audioMix;
@property (nonatomic) CMTimeRange range; // In the asset
@property (nonatomic) NSTimeInterval start; // In the song
@property (nonatomic) NSTimeInterval duration;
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
        [self.layout drawAtTime:self.start + time progress:time / self.duration];
        UIGraphicsPopContext();
        CGContextRelease(context);
    }
    CVPixelBufferUnlockBaseAddress(buffer, 0);
    return buffer;
}

// Takes a while
- (BOOL)run {
    AVAssetTrack *track = [self.asset tracksWithMediaType:AVMediaTypeAudio].firstObject;
    AVAssetReader *reader = track ? [AVAssetReader assetReaderWithAsset:self.asset error:nil] : nil;
    AVAssetWriter *writer = [AVAssetWriter assetWriterWithURL:self.url fileType:AVFileTypeMPEG4 error:nil];
    if (!reader || !writer) return NO;
    writer.shouldOptimizeForNetworkUse = YES;

    AVAssetReaderAudioMixOutput *output = [AVAssetReaderAudioMixOutput assetReaderAudioMixOutputWithAudioTracks:@[track] audioSettings:@{
        AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @44100, AVNumberOfChannelsKey: @2,
        AVLinearPCMBitDepthKey: @16, AVLinearPCMIsFloatKey: @NO, AVLinearPCMIsBigEndianKey: @NO, AVLinearPCMIsNonInterleaved: @NO
    }];
    output.audioMix = self.audioMix;
    output.alwaysCopiesSampleData = NO;
    AVAssetWriterInput *audio = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio outputSettings:@{
        AVFormatIDKey: @(kAudioFormatMPEG4AAC), AVSampleRateKey: @44100, AVNumberOfChannelsKey: @2, AVEncoderBitRateKey: @192000
    }];

    NSInteger width = YTMULyricsDesignWidth * kScale, height = self.layout.height * kScale;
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
    reader.timeRange = self.range;
    [reader addOutput:output];
    [writer addInput:video];
    [writer addInput:audio];
    if (![reader startReading] || ![writer startWriting]) return NO;
    [writer startSessionAtSourceTime:self.range.start];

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

    NSInteger frameCount = ceil(self.duration * kFrameRate);
    NSInteger frame = 0;
    while (frame < frameCount && [self canAppendTo:video of:writer]) {
        @autoreleasepool {
            CVPixelBufferRef buffer = [self newPictureFromPool:adaptor.pixelBufferPool atTime:(NSTimeInterval)frame / kFrameRate];
            if (!buffer) break;
            BOOL isAppended = [adaptor appendPixelBuffer:buffer withPresentationTime:CMTimeAdd(self.range.start, CMTimeMake(frame, kFrameRate))];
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
    [writer endSessionAtSourceTime:CMTimeRangeGetEnd(self.range)];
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
@property (nonatomic) NSTimeInterval start;
@property (nonatomic) NSTimeInterval end;
@property (nonatomic, strong) YTMUSongClip *clip;
@property (nonatomic, strong) NSMutableArray<void (^)(BOOL)> *loadCompletions; // While it is loading
@property (nonatomic, strong) AVAsset *asset; // Once it is loaded
@property (nonatomic, copy) NSString *name;
@property (nonatomic, strong) YTMULyricsVideoLayout *layout;
@property (nonatomic, strong) YTMULyricsVideoExport *export;
@property (nonatomic, strong) NSURL *directory;
@property (nonatomic, strong) NSURL *exportedURL;
@property (nonatomic, readonly) NSTimeInterval duration;
@property (nonatomic, readonly) CMTimeRange range; // Where it is in the asset
@property (nonatomic, readonly) AVAudioMix *audioMix;
- (void)loadWithCompletion:(void (^)(BOOL success))completion;
@end

@implementation YTMULyricsVideo

- (instancetype)initWithTimes:(NSArray<NSNumber *> *)times end:(NSTimeInterval)end clip:(YTMUSongClip *)clip {
    self = [super init];
    if (!self) return nil;
    NSTimeInterval last = times.lastObject.doubleValue;
    self.times = times;
    self.start = MAX(0, times.firstObject.doubleValue - kLead);
    self.end = end > last ? MIN(end + 0.15, last + kLongestLastLine) : last + kLastLine;
    self.clip = clip;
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

- (void)setDesign:(YTMULyricsDesign *)design {
    [self cancelExport];
    self.exportedURL = nil;
    self.layout = [[YTMULyricsVideoLayout alloc] initWithDesign:design lines:self.lines times:self.times];
    NSString *name = design.artist.length > 0 ? [NSString stringWithFormat:@"%@ - %@", design.artist, design.title] : design.title;
    name = [[name componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/:\\\n"]] componentsJoinedByString:@" "];
    // File names have a limit in bytes
    while ([name lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 200) name = [name substringToIndex:[name rangeOfComposedCharacterSequenceAtIndex:name.length - 1].location];
    self.name = name.length > 0 ? name : @"YouTube Music";
}

- (void)loadWithCompletion:(void (^)(BOOL success))completion {
    if (self.asset) return completion(YES);
    if (self.loadCompletions) return [self.loadCompletions addObject:completion];
    self.loadCompletions = [NSMutableArray arrayWithObject:completion];
    [self.clip loadFrom:self.start to:self.end completion:^(BOOL success) {
        AVURLAsset *asset = success ? [AVURLAsset URLAssetWithURL:self.clip.url options:@{AVURLAssetPreferPreciseDurationAndTimingKey: @YES}] : nil;
        AVAssetTrack *track = [asset tracksWithMediaType:AVMediaTypeAudio].firstObject;
        if (track) {
            NSTimeInterval end = MIN(self.end, self.clip.offset + CMTimeGetSeconds(CMTimeRangeGetEnd(track.timeRange)));
            if (end - self.start > 1) { // Otherwise they are the lyrics of a longer version
                self.end = end;
                self.asset = asset;
            }
        }
        NSArray<void (^)(BOOL)> *completions = self.loadCompletions;
        self.loadCompletions = nil;
        for (void (^loadCompletion)(BOOL) in completions) loadCompletion(self.asset != nil);
    }];
}

- (NSTimeInterval)duration {
    return self.end - self.start;
}

- (CMTimeRange)range {
    return CMTimeRangeMake(CMTimeMakeWithSeconds(self.start - self.clip.offset, 600), CMTimeMakeWithSeconds(self.duration, 600));
}

- (AVAudioMix *)audioMix {
    CMTimeRange range = self.range;
    CMTime fadeIn = CMTimeMakeWithSeconds(kFadeIn, 600), fadeOut = CMTimeMakeWithSeconds(kFadeOut, 600);
    AVMutableAudioMixInputParameters *parameters = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:[self.asset tracksWithMediaType:AVMediaTypeAudio].firstObject];
    [parameters setVolumeRampFromStartVolume:0 toEndVolume:1 timeRange:CMTimeRangeMake(range.start, fadeIn)];
    [parameters setVolumeRampFromStartVolume:1 toEndVolume:0 timeRange:CMTimeRangeMake(CMTimeSubtract(CMTimeRangeGetEnd(range), fadeOut), fadeOut)];
    AVMutableAudioMix *mix = [AVMutableAudioMix audioMix];
    mix.inputParameters = @[parameters];
    return mix;
}

- (void)exportWithProgress:(void (^)(float))progress completion:(void (^)(NSURL *, BOOL))completion {
    if (self.exportedURL) return completion(self.exportedURL, NO);
    [self cancelExport];
    YTMULyricsVideoExport *export = [[YTMULyricsVideoExport alloc] init];
    export.progress = progress;
    self.export = export;

    [self loadWithCompletion:^(BOOL success) {
        if (export.isCancelled) return completion(nil, YES);
        if (!success) {
            self.export = nil;
            return completion(nil, NO);
        }

        if (!self.directory) self.directory = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:[@"ytmu_video_" stringByAppendingString:[NSUUID UUID].UUIDString]];
        // Each in its own, the last one may still be read
        NSURL *directory = [self.directory URLByAppendingPathComponent:[NSUUID UUID].UUIDString];
        [[NSFileManager defaultManager] createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:nil];
        export.url = [directory URLByAppendingPathComponent:[self.name stringByAppendingString:@".mp4"]];
        export.layout = self.layout;
        export.asset = self.asset;
        export.audioMix = self.audioMix;
        export.range = self.range;
        export.start = self.start;
        export.duration = self.duration;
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

@interface YTMULyricsVideoTicker : NSObject // A display link would keep the view
@property (nonatomic, weak) YTMULyricsVideoView *view;
@end

@interface YTMULyricsVideoView ()
@property (nonatomic, strong) YTMULyricsVideo *video;
@property (nonatomic, strong) UIView *content; // In the size of the design
@property (nonatomic, strong) CALayer *linesLayer;
@property (nonatomic, copy) NSArray<CALayer *> *lineLayers;
@property (nonatomic, strong) CALayer *barLayer;
@property (nonatomic, strong) UIView *overlay; // While it doesn't play
@property (nonatomic, strong) UIImageView *icon;
@property (nonatomic, strong) UIActivityIndicatorView *indicator;
@property (nonatomic, strong) UILabel *errorLabel;
@property (nonatomic, strong) AVPlayer *player;
@property (nonatomic, strong) CADisplayLink *displayLink;
@property (nonatomic) BOOL shouldPlay; // Once it is loaded
@property (nonatomic) BOOL isPlaying;
@property (nonatomic) BOOL isLoading;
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

    self.content = [[UIView alloc] initWithFrame:CGRectMake(0, 0, YTMULyricsDesignWidth, kMaxHeight)];
    self.content.layer.cornerRadius = 20;
    self.content.layer.masksToBounds = YES;
    self.content.userInteractionEnabled = NO;
    [self addSubview:self.content];

    self.overlay = [[UIView alloc] init];
    self.overlay.userInteractionEnabled = NO;
    self.overlay.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.55];
    self.overlay.layer.cornerRadius = 32;
    self.icon = [[UIImageView alloc] init];
    self.icon.tintColor = [UIColor whiteColor];
    self.icon.contentMode = UIViewContentModeCenter;
    self.indicator = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.indicator.color = [UIColor whiteColor];
    self.errorLabel = [[UILabel alloc] init];
    self.errorLabel.textColor = [UIColor whiteColor];
    self.errorLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    self.errorLabel.textAlignment = NSTextAlignmentCenter;
    self.errorLabel.numberOfLines = 0;
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[self.indicator, self.icon, self.errorLabel]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 10;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    self.overlay.translatesAutoresizingMaskIntoConstraints = NO;
    [self.overlay addSubview:stack];
    [self addSubview:self.overlay];
    [NSLayoutConstraint activateConstraints:@[
        [self.overlay.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [self.overlay.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [self.overlay.widthAnchor constraintGreaterThanOrEqualToConstant:64],
        [self.overlay.heightAnchor constraintGreaterThanOrEqualToConstant:64],
        [self.overlay.widthAnchor constraintLessThanOrEqualToAnchor:self.widthAnchor constant:-48],
        [stack.centerXAnchor constraintEqualToAnchor:self.overlay.centerXAnchor],
        [stack.centerYAnchor constraintEqualToAnchor:self.overlay.centerYAnchor],
        [stack.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.overlay.leadingAnchor constant:18],
        [stack.topAnchor constraintGreaterThanOrEqualToAnchor:self.overlay.topAnchor constant:18]
    ]];

    [self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(toggle)]];
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(pause) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [center addObserver:self selector:@selector(sessionDidChange:) name:AVAudioSessionInterruptionNotification object:nil];
    [center addObserver:self selector:@selector(sessionDidChange:) name:AVAudioSessionRouteChangeNotification object:nil];
    [self refresh];
    return self;
}

- (void)dealloc {
    [_displayLink invalidate];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize size = self.content.bounds.size;
    CGFloat scale = MAX(0.01, MIN(CGRectGetWidth(self.bounds) / size.width, CGRectGetHeight(self.bounds) / size.height));
    self.content.transform = CGAffineTransformMakeScale(scale, scale);
    self.content.center = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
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

#pragma mark - Picture

static CALayer *layerWithImage(UIImage *image, CGRect frame) {
    CALayer *layer = [CALayer layer];
    layer.contents = (id)image.CGImage;
    layer.contentsScale = image.scale;
    layer.frame = frame;
    return layer;
}

// The same as drawAtTime:progress:, but iOS puts it together
- (void)refresh {
    YTMULyricsVideoLayout *layout = self.video.layout;
    for (CALayer *layer in [self.content.layer.sublayers copy]) [layer removeFromSuperlayer];
    if (!layout) return;
    self.content.bounds = CGRectMake(0, 0, YTMULyricsDesignWidth, layout.height);
    [self setNeedsLayout];
    [self.content.layer addSublayer:layerWithImage(layout.background, self.content.bounds)];

    CGRect area = layout.linesFrame;
    CALayer *areaLayer = [CALayer layer];
    areaLayer.frame = area;
    areaLayer.masksToBounds = YES;
    [self.content.layer addSublayer:areaLayer];
    self.linesLayer = [CALayer layer];
    self.linesLayer.anchorPoint = CGPointZero;
    [areaLayer addSublayer:self.linesLayer];
    NSMutableArray<CALayer *> *lineLayers = [NSMutableArray array];
    for (NSUInteger i = 0; i < layout.lines.count; i++) {
        CALayer *layer = layerWithImage(layout.lines[i], layout.frames[i].CGRectValue);
        [self.linesLayer addSublayer:layer];
        [lineLayers addObject:layer];
    }
    self.lineLayers = lineLayers;
    if (layout.topFade) {
        [areaLayer addSublayer:layerWithImage(layout.topFade, CGRectMake(0, 0, CGRectGetWidth(area), kFadeHeight))];
        [areaLayer addSublayer:layerWithImage(layout.bottomFade, CGRectMake(0, CGRectGetHeight(area) - kFadeHeight, CGRectGetWidth(area), kFadeHeight))];
    }

    self.barLayer = [CALayer layer];
    self.barLayer.backgroundColor = layout.color.CGColor;
    self.barLayer.cornerRadius = kBarHeight / 2;
    [self.content.layer addSublayer:self.barLayer];
    [self tick];
}

- (void)tick {
    BOOL isPlaying = self.isPlaying;
    if (isPlaying) {
        // Such as from the lock screen
        BOOL isOtherPlaying = [YTMUOfflinePlayer sharedInstance].isPlaying || [YTMUAutoDownloader sharedInstance].isAppPlaying;
        if (!isOtherPlaying) self.areOthersPaused = YES;
        else if (self.areOthersPaused) [self pause];
    }

    YTMULyricsVideoLayout *layout = self.video.layout;
    NSTimeInterval position = self.player.currentItem ? CMTimeGetSeconds(CMTimeSubtract(self.player.currentTime, self.video.range.start)) : 0;
    if (!isfinite(position)) position = 0;
    position = MAX(0, MIN(self.video.duration, position));
    NSTimeInterval time = self.video.start + position;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.linesLayer.position = CGPointMake(0, -[layout offsetAtTime:time]);
    for (NSUInteger i = 0; i < self.lineLayers.count; i++) self.lineLayers[i].opacity = [layout alphaOfLine:i atTime:time];
    CGRect bar = YTMULyricsVideoLayout.barFrame;
    bar.size.width = MAX(kBarHeight, CGRectGetWidth(bar) * position / self.video.duration);
    self.barLayer.frame = bar;
    [CATransaction commit];
    [self updateOverlay];
}

- (void)updateOverlay {
    BOOL isPlaying = self.isPlaying, hasFailed = self.errorLabel.text.length > 0;
    BOOL isHidden = isPlaying && !self.isLoading;
    if (self.overlay.hidden != isHidden) self.overlay.hidden = isHidden;
    if (self.isLoading != self.indicator.isAnimating) self.isLoading ? [self.indicator startAnimating] : [self.indicator stopAnimating];
    if (self.icon.hidden != self.isLoading) self.icon.hidden = self.isLoading;
    if (self.errorLabel.hidden == hasFailed) self.errorLabel.hidden = !hasFailed;
    NSString *name = hasFailed ? @"arrow.clockwise" : @"play.fill";
    if (![self.icon.accessibilityIdentifier isEqualToString:name]) {
        self.icon.accessibilityIdentifier = name;
        self.icon.image = [UIImage systemImageNamed:name withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:24 weight:UIImageSymbolWeightBold]];
    }
    self.accessibilityLabel = hasFailed ? self.errorLabel.text : LOC(isPlaying ? @"PAUSE" : @"PLAY");
}

#pragma mark - Playing

- (void)toggle {
    self.isPlaying || self.shouldPlay ? [self pause] : [self play];
}

- (void)play {
    self.shouldPlay = YES;
    if (self.isLoading) return;
    if (self.player) return [self start];

    self.isLoading = YES;
    self.errorLabel.text = nil;
    __weak YTMULyricsVideoView *weakSelf = self;
    [self.video loadWithCompletion:^(BOOL success) {
        [weakSelf didLoad:success];
    }];
}

- (void)didLoad:(BOOL)success {
    self.isLoading = NO;
    if (!success) {
        self.shouldPlay = NO;
        self.errorLabel.text = LOC(@"VIDEO_SONG_FAILED");
        return;
    }
    AVPlayerItem *item = [AVPlayerItem playerItemWithAsset:self.video.asset];
    item.audioMix = self.video.audioMix;
    item.forwardPlaybackEndTime = CMTimeRangeGetEnd(self.video.range);
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(didReachEnd) name:AVPlayerItemDidPlayToEndTimeNotification object:item];
    self.player = [AVPlayer playerWithPlayerItem:item];
    [self.player seekToTime:self.video.range.start toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
    if (self.shouldPlay) [self start];
}

- (void)start {
    self.shouldPlay = NO;
    [self takeOver];
    self.isPlaying = YES;
    [self.player play];
}

- (void)didReachEnd {
    dispatch_async(dispatch_get_main_queue(), ^{
        AVPlayer *player = self.player;
        __weak YTMULyricsVideoView *weakSelf = self;
        [player seekToTime:self.video.range.start toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL finished) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (finished && weakSelf.isPlaying) [player play];
            });
        }];
    });
}

- (void)pause {
    self.shouldPlay = NO;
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
    [self.player seekToTime:self.video.range.start toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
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
