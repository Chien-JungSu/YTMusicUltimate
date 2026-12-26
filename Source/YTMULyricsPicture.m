#import "YTMULyricsPicture.h"
#import "YTMUNowLyrics.h"
#import "YTMUOfflineBar.h"
#import "YTMUOfflinePlayer.h"
#import <AVKit/AVKit.h>

static const CGSize kPictureSize = {960, 360};

@interface YTMULyricsPictureView : UIView
@end

@implementation YTMULyricsPictureView
+ (Class)layerClass {
    return [AVSampleBufferDisplayLayer class];
}
@end

API_AVAILABLE(ios(15.0))
@interface YTMULyricsPictureController : NSObject <AVPictureInPictureControllerDelegate, AVPictureInPictureSampleBufferPlaybackDelegate>
@property (nonatomic, strong) YTMULyricsPictureView *view;
@property (nonatomic, strong) AVPictureInPictureController *controller;
@property (nonatomic, copy) NSString *shownText;
@property (nonatomic, strong) NSDate *drawDate;
@property (nonatomic, strong) NSDate *pauseDate;
@end

@implementation YTMULyricsPictureController

- (instancetype)init {
    self = [super init];
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(update) name:YTMUNowLyricsDidChange object:nil];
    [center addObserver:self selector:@selector(playerDidChange) name:YTMUOfflinePlayerDidChange object:nil];
    [center addObserver:self selector:@selector(playerDidProgress) name:YTMUOfflinePlayerDidProgress object:nil];
    [center addObserver:self selector:@selector(didEnterBackground) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [center addObserver:self selector:@selector(didBecomeActive) name:UIApplicationDidBecomeActiveNotification object:nil];
    return self;
}

- (AVSampleBufferDisplayLayer *)layer {
    return (AVSampleBufferDisplayLayer *)self.view.layer;
}

- (void)update {
    // Songs without lyrics keep it open, so that it is still there for the next one
    BOOL isOn = [YTMUNowLyrics isOn:YTMULyricsInPictureInPicture] && [YTMUOfflinePlayer sharedInstance].isActive;
    BOOL isActive = self.controller.isPictureInPictureActive;
    if (isOn && !self.controller) [self setUp];
    self.controller.canStartPictureInPictureAutomaticallyFromInline = isOn && YTMUNowLyrics.isAvailable;
    if (!isOn && isActive) [self.controller stopPictureInPicture];
    if (isOn) [self drawIfNeeded];
}

- (void)setUp {
    UIView *superview = YTMUOfflineBar.view.superview;
    if (!superview || ![AVPictureInPictureController isPictureInPictureSupported]) return;

    // It has to be in the window. The pages of the app are above it.
    CGFloat width = CGRectGetWidth(superview.bounds) ?: 320;
    self.view = [[YTMULyricsPictureView alloc] initWithFrame:CGRectMake(0, 120, width, width * kPictureSize.height / kPictureSize.width)];
    self.view.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.view.userInteractionEnabled = NO;
    self.view.accessibilityElementsHidden = YES;
    [superview insertSubview:self.view atIndex:0];

    AVPictureInPictureControllerContentSource *source = [[AVPictureInPictureControllerContentSource alloc] initWithSampleBufferDisplayLayer:[self layer] playbackDelegate:self];
    self.controller = [[AVPictureInPictureController alloc] initWithContentSource:source];
    self.controller.delegate = self;
    self.controller.requiresLinearPlayback = YES; // Without buttons to skip some seconds
}

- (void)playerDidChange {
    [self update];
    [self.controller invalidatePlaybackState];
}

// What was drawn can get lost when the app goes to the background
- (void)playerDidProgress {
    if (self.controller.isPictureInPictureActive && -self.drawDate.timeIntervalSinceNow > 2) [self draw];
}

- (void)didEnterBackground {
    if (self.controller.canStartPictureInPictureAutomaticallyFromInline && !self.controller.isPictureInPictureActive && [YTMUOfflinePlayer sharedInstance].isPlaying) {
        [self.controller startPictureInPicture];
    }
}

- (void)didBecomeActive {
    if (self.controller.isPictureInPictureActive) [self.controller stopPictureInPicture];
}

#pragma mark - Drawing

- (NSString *)firstText {
    return YTMUNowLyrics.isAvailable ? YTMUNowLyrics.line : [YTMUOfflinePlayer sharedInstance].currentSong.title ?: @"";
}

- (NSString *)secondText {
    return YTMUNowLyrics.isAvailable ? YTMUNowLyrics.nextLine : [YTMUOfflinePlayer sharedInstance].currentSong.artist ?: @"";
}

- (void)drawIfNeeded {
    NSString *text = [NSString stringWithFormat:@"%@\n%@", [self firstText], [self secondText]];
    if (![text isEqualToString:self.shownText]) [self draw];
}

// As large as possible in at most two lines
static void drawText(NSString *text, CGRect rect, CGFloat size, CGFloat minimumSize, UIFontWeight weight, UIColor *color) {
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.alignment = NSTextAlignmentCenter;
    NSStringDrawingOptions options = NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading | NSStringDrawingTruncatesLastVisibleLine;

    NSDictionary *attributes;
    CGFloat height;
    while (true) {
        UIFont *font = [UIFont systemFontOfSize:size weight:weight];
        attributes = @{NSFontAttributeName: font, NSForegroundColorAttributeName: color, NSParagraphStyleAttributeName: style};
        height = ceil(CGRectGetHeight([text boundingRectWithSize:CGSizeMake(CGRectGetWidth(rect), CGFLOAT_MAX) options:options attributes:attributes context:nil]));
        if ((height <= CGRectGetHeight(rect) && height < font.lineHeight * 2.5) || size <= minimumSize) break;
        size -= 4;
    }
    height = MIN(height, CGRectGetHeight(rect));
    rect.origin.y += (CGRectGetHeight(rect) - height) / 2;
    rect.size.height = height;
    [text drawWithRect:rect options:options attributes:attributes context:nil];
}

- (void)draw {
    AVSampleBufferDisplayLayer *layer = [self layer];
    if (!layer) return;

    CVPixelBufferRef buffer = NULL;
    NSDictionary *attributes = @{(id)kCVPixelBufferIOSurfacePropertiesKey: @{}, (id)kCVPixelBufferCGImageCompatibilityKey: @YES, (id)kCVPixelBufferCGBitmapContextCompatibilityKey: @YES};
    if (CVPixelBufferCreate(NULL, kPictureSize.width, kPictureSize.height, kCVPixelFormatType_32BGRA, (__bridge CFDictionaryRef)attributes, &buffer) != kCVReturnSuccess) return;

    CVPixelBufferLockBaseAddress(buffer, 0);
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(CVPixelBufferGetBaseAddress(buffer), kPictureSize.width, kPictureSize.height, 8, CVPixelBufferGetBytesPerRow(buffer), colorSpace, (CGBitmapInfo)kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(colorSpace);
    if (context) {
        CGContextTranslateCTM(context, 0, kPictureSize.height);
        CGContextScaleCTM(context, 1, -1);
        UIGraphicsPushContext(context);
        [[UIColor colorWithWhite:0.07 alpha:1.0] setFill];
        UIRectFill(CGRectMake(0, 0, kPictureSize.width, kPictureSize.height));
        drawText([self firstText], CGRectMake(40, 30, kPictureSize.width - 80, 200), 76, 44, UIFontWeightBold, [UIColor whiteColor]);
        drawText([self secondText], CGRectMake(40, 240, kPictureSize.width - 80, 90), 42, 30, UIFontWeightMedium, [UIColor colorWithWhite:0.62 alpha:1.0]);
        UIGraphicsPopContext();
        CGContextRelease(context);
    }
    CVPixelBufferUnlockBaseAddress(buffer, 0);

    CMVideoFormatDescriptionRef format = NULL;
    CMSampleBufferRef sample = NULL;
    CMSampleTimingInfo timing = {kCMTimeInvalid, CMClockGetTime(CMClockGetHostTimeClock()), kCMTimeInvalid};
    if (CMVideoFormatDescriptionCreateForImageBuffer(NULL, buffer, &format) == noErr) {
        CMSampleBufferCreateReadyWithImageBuffer(NULL, buffer, format, &timing, &sample);
    }
    if (sample) {
        CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sample, true);
        if (attachments && CFArrayGetCount(attachments) > 0) {
            CFDictionarySetValue((CFMutableDictionaryRef)CFArrayGetValueAtIndex(attachments, 0), kCMSampleAttachmentKey_DisplayImmediately, kCFBooleanTrue);
        }
        if (layer.status == AVQueuedSampleBufferRenderingStatusFailed || layer.requiresFlushToResumeDecoding) [layer flush];
        [layer enqueueSampleBuffer:sample];
        self.shownText = [NSString stringWithFormat:@"%@\n%@", [self firstText], [self secondText]];
        self.drawDate = [NSDate date];
        CFRelease(sample);
    }
    if (format) CFRelease(format);
    CVPixelBufferRelease(buffer);
}

#pragma mark - Delegates

- (void)pictureInPictureController:(AVPictureInPictureController *)controller setPlaying:(BOOL)playing {
    if (playing) {
        [[YTMUOfflinePlayer sharedInstance] play];
        return;
    }
    self.pauseDate = [YTMUOfflinePlayer sharedInstance].isPlaying ? [NSDate date] : nil;
    [[YTMUOfflinePlayer sharedInstance] pause];
}

- (CMTimeRange)pictureInPictureControllerTimeRangeForPlayback:(AVPictureInPictureController *)controller {
    return CMTimeRangeMake(kCMTimeNegativeInfinity, kCMTimePositiveInfinity);
}

- (BOOL)pictureInPictureControllerIsPlaybackPaused:(AVPictureInPictureController *)controller {
    return ![YTMUOfflinePlayer sharedInstance].isPlaying;
}

- (void)pictureInPictureController:(AVPictureInPictureController *)controller didTransitionToRenderSize:(CMVideoDimensions)size {
}

- (void)pictureInPictureController:(AVPictureInPictureController *)controller skipByInterval:(CMTime)interval completionHandler:(void (^)(void))completionHandler {
    completionHandler();
}

- (void)pictureInPictureControllerDidStartPictureInPicture:(AVPictureInPictureController *)controller {
    [self draw];
}

// Closing the window pauses it as well, but only the lyrics are meant to be closed
- (void)pictureInPictureControllerDidStopPictureInPicture:(AVPictureInPictureController *)controller {
    if (self.pauseDate && -self.pauseDate.timeIntervalSinceNow < 1) [[YTMUOfflinePlayer sharedInstance] play];
    self.pauseDate = nil;
}

- (void)pictureInPictureController:(AVPictureInPictureController *)controller failedToStartPictureInPictureWithError:(NSError *)error {
    NSLog(@"[YTMusicUltimate] Picture in Picture: %@", error);
}

- (void)pictureInPictureController:(AVPictureInPictureController *)controller restoreUserInterfaceForPictureInPictureStopWithCompletionHandler:(void (^)(BOOL))completionHandler {
    completionHandler(YES);
}

@end

@implementation YTMULyricsPicture

+ (void)start {
    if (@available(iOS 15.0, *)) {
        static YTMULyricsPictureController *controller;
        if (!controller) controller = [[YTMULyricsPictureController alloc] init];
    }
}

@end
