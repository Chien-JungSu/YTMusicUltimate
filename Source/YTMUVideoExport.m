#import "YTMUVideoExport.h"
#import <unistd.h>

static const int32_t kFrameRate = 30;

@interface YTMUVideoExport ()
@property (atomic) BOOL isInBackground;
@property (atomic) BOOL isInterrupted; // Was in the background since it started
@end

@implementation YTMUVideoExport

- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    self.isInBackground = [UIApplication sharedApplication].applicationState == UIApplicationStateBackground;
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(didEnterBackground) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [center addObserver:self selector:@selector(willEnterForeground) name:UIApplicationWillEnterForegroundNotification object:nil];
    return self;
}

- (void)didEnterBackground {
    self.isInBackground = self.isInterrupted = YES;
}

- (void)willEnterForeground {
    self.isInBackground = NO;
}

- (BOOL)canAppendTo:(AVAssetWriterInput *)input of:(AVAssetWriter *)writer {
    while (!self.isCancelled && !self.isInterrupted && writer.status == AVAssetWriterStatusWriting) {
        if (input.isReadyForMoreMediaData) return YES;
        usleep(4000);
    }
    return NO;
}

- (CVPixelBufferRef)newPictureFromPool:(CVPixelBufferPoolRef)pool background:(CGContextRef)background atTime:(NSTimeInterval)time {
    CVPixelBufferRef buffer = NULL;
    if (!pool || CVPixelBufferPoolCreatePixelBuffer(NULL, pool, &buffer) != kCVReturnSuccess) return NULL;
    CVPixelBufferLockBaseAddress(buffer, 0);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(CVPixelBufferGetBaseAddress(buffer), CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer), 8, CVPixelBufferGetBytesPerRow(buffer), space, (CGBitmapInfo)kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    if (context) {
        if (background) {
            size_t rowSize = CVPixelBufferGetBytesPerRow(buffer), backgroundRowSize = CGBitmapContextGetBytesPerRow(background);
            uint8_t *rows = CVPixelBufferGetBaseAddress(buffer), *backgroundRows = CGBitmapContextGetData(background);
            for (size_t row = 0; row < CVPixelBufferGetHeight(buffer); row++) memcpy(rows + row * rowSize, backgroundRows + row * backgroundRowSize, MIN(rowSize, backgroundRowSize));
        }
        CGContextTranslateCTM(context, 0, CVPixelBufferGetHeight(buffer));
        CGContextScaleCTM(context, self.scale, -self.scale);
        UIGraphicsPushContext(context);
        self.drawing(time);
        UIGraphicsPopContext();
        CGContextRelease(context);
    }
    CVPixelBufferUnlockBaseAddress(buffer, 0);
    return buffer;
}

// Copying it is much faster than drawing it for each picture
- (CGContextRef)newBackground {
    if (!self.background) return NULL;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(NULL, lround(self.size.width * self.scale), lround(self.size.height * self.scale), 8, 0, space, (CGBitmapInfo)kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    if (context) CGContextDrawImage(context, CGRectMake(0, 0, CGBitmapContextGetWidth(context), CGBitmapContextGetHeight(context)), self.background.CGImage);
    return context;
}

- (BOOL)run {
    while (!self.isCancelled) {
        if (self.isInBackground) {
            usleep(100000);
            continue;
        }
        self.isInterrupted = NO;
        [[NSFileManager defaultManager] removeItemAtURL:self.url error:nil];
        if ([self write]) return YES;
        if (!self.isInterrupted) return NO;
        NSLog(@"[YTMusicUltimate] The video starts over, the app was in the background");
        usleep(100000);
    }
    return NO;
}

- (BOOL)write {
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

    NSInteger width = lround(self.size.width * self.scale), height = lround(self.size.height * self.scale);
    AVAssetWriterInput *video = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:@{
        AVVideoCodecKey: AVVideoCodecTypeH264, AVVideoWidthKey: @(width), AVVideoHeightKey: @(height),
        AVVideoColorPropertiesKey: @{
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
            AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
        },
        AVVideoCompressionPropertiesKey: @{AVVideoAverageBitRateKey: @(self.bitRate), AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel, AVVideoExpectedSourceFrameRateKey: @(kFrameRate)}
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

    NSInteger frameCount = ceil(CMTimeGetSeconds(self.range.duration) * kFrameRate);
    NSInteger frame = 0;
    CGContextRef background = [self newBackground];
    while (frame < frameCount && [self canAppendTo:video of:writer]) {
        @autoreleasepool {
            CVPixelBufferRef buffer = [self newPictureFromPool:adaptor.pixelBufferPool background:background atTime:(NSTimeInterval)frame / kFrameRate];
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
    CGContextRelease(background);
    [video markAsFinished];
    dispatch_group_wait(group, DISPATCH_TIME_FOREVER);

    if (frame < frameCount || !hasAudio || writer.status != AVAssetWriterStatusWriting) {
        [reader cancelReading];
        if (writer.error.code == AVErrorOperationInterrupted) self.isInterrupted = YES; // Sometimes before the notification
        if (writer.status == AVAssetWriterStatusWriting) [writer cancelWriting];
        return NO;
    }
    [writer endSessionAtSourceTime:CMTimeRangeGetEnd(self.range)];
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    [writer finishWritingWithCompletionHandler:^{
        dispatch_semaphore_signal(semaphore);
    }];
    dispatch_semaphore_wait(semaphore, DISPATCH_TIME_FOREVER);
    if (writer.error.code == AVErrorOperationInterrupted) self.isInterrupted = YES;
    return writer.status == AVAssetWriterStatusCompleted;
}

@end
