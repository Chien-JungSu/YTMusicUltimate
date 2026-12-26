#import "YTMULyricsPicture.h"
#import "YTMULyricsLineView.h"
#import "YTMUNowLyrics.h"
#import "YTMUOfflineBar.h"
#import "YTMUOfflinePlayer.h"
#import "Headers/Localization.h"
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
@property (nonatomic, strong) YTMULyricsLineView *lineView; // Only draws into the picture
@property (nonatomic, copy) NSString *shownText;
@property (nonatomic, strong) NSDate *drawDate;
@property (nonatomic, strong) NSDate *pauseDate;
@property (nonatomic) BOOL isOpening; // By hand, once it is possible
@property (nonatomic) BOOL isStarting;
@property (nonatomic) BOOL wasOpenedByHand;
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
    // It has to be in the window, which doesn't exist yet when the app starts. Everything else is above it.
    UIWindow *window = YTMUOfflineBar.view.window;
    if (!window || ![AVPictureInPictureController isPictureInPictureSupported]) return;

    CGFloat width = CGRectGetWidth(window.bounds);
    self.view = [[YTMULyricsPictureView alloc] initWithFrame:CGRectMake(0, 120, width, width * kPictureSize.height / kPictureSize.width)];
    self.view.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.view.userInteractionEnabled = NO;
    self.view.accessibilityElementsHidden = YES;
    [window insertSubview:self.view atIndex:0];

    AVPictureInPictureControllerContentSource *source = [[AVPictureInPictureControllerContentSource alloc] initWithSampleBufferDisplayLayer:[self layer] playbackDelegate:self];
    self.controller = [[AVPictureInPictureController alloc] initWithContentSource:source];
    self.controller.delegate = self;
    self.controller.requiresLinearPlayback = YES; // Without buttons to skip some seconds
    [self.controller addObserver:self forKeyPath:@"pictureInPicturePossible" options:0 context:NULL];
}

- (void)open {
    [self update];
    if (self.controller.isPictureInPictureActive) return;
    self.isOpening = YES;
    self.isStarting = NO;
    [self draw];
    [self openIfPossible];

    // It takes a moment after it was set up
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!self.isOpening) return;
        self.isOpening = NO;
        BOOL isSupported = [AVPictureInPictureController isPictureInPictureSupported];
        [self showError:[NSString stringWithFormat:@"supported: %d, window: %d, possible: %d, layer: %ld %@", isSupported, self.view.window != nil, self.controller.isPictureInPicturePossible, (long)[self layer].status, [self layer].error.localizedDescription ?: @""]];
    });
}

- (void)openIfPossible {
    if (!self.isOpening || self.isStarting || !self.controller.isPictureInPicturePossible) return;
    self.isStarting = YES;
    [self.controller startPictureInPicture];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self openIfPossible];
    });
}

- (void)showError:(NSString *)message {
    UIViewController *controller = self.view.window.rootViewController ?: YTMUOfflineBar.view.window.rootViewController;
    while (controller.presentedViewController && !controller.presentedViewController.isBeingDismissed) controller = controller.presentedViewController;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:LOC(@"PIP_FAILED") message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [controller presentViewController:alert animated:YES completion:nil];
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
    if (self.controller.isPictureInPictureActive && !self.wasOpenedByHand) [self.controller stopPictureInPicture];
}

#pragma mark - Drawing

- (NSString *)firstText {
    return YTMUNowLyrics.isAvailable ? YTMUNowLyrics.line : [YTMUOfflinePlayer sharedInstance].currentSong.title ?: @"";
}

- (NSString *)secondText {
    return YTMUNowLyrics.isAvailable ? YTMUNowLyrics.nextLine : [YTMUOfflinePlayer sharedInstance].currentSong.artist ?: @"";
}

- (NSString *)shownState {
    return [NSString stringWithFormat:@"%@\n%@\n%@\n%d", [self firstText], [self secondText], YTMUNowLyrics.romaji, YTMUNowLyrics.showsFurigana];
}

- (void)drawIfNeeded {
    if (![[self shownState] isEqualToString:self.shownText]) [self draw];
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

    if (!self.lineView) {
        self.lineView = [[YTMULyricsLineView alloc] initWithFrame:CGRectMake(0, 0, kPictureSize.width - 80, 215)];
        self.lineView.fontSize = 72;
        self.lineView.minimumFontSize = 32;
        self.lineView.isCentered = YES;
    }
    [YTMUNowLyrics setUpLineView:self.lineView];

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
        if (YTMUNowLyrics.isAvailable && (YTMUNowLyrics.showsFurigana || YTMUNowLyrics.showsRomaji)) {
            CGContextSaveGState(context);
            CGContextTranslateCTM(context, 40, 20);
            [self.lineView drawRect:self.lineView.bounds];
            CGContextRestoreGState(context);
        } else drawText([self firstText], CGRectMake(40, 30, kPictureSize.width - 80, 200), 76, 44, UIFontWeightBold, [UIColor whiteColor]);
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
        self.shownText = [self shownState];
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
    self.wasOpenedByHand = self.isOpening;
    self.isOpening = NO;
    [self draw];
}

// Closing the window pauses it as well, but only the lyrics are meant to be closed
- (void)pictureInPictureControllerDidStopPictureInPicture:(AVPictureInPictureController *)controller {
    if (self.pauseDate && -self.pauseDate.timeIntervalSinceNow < 1) [[YTMUOfflinePlayer sharedInstance] play];
    self.pauseDate = nil;
}

- (void)pictureInPictureController:(AVPictureInPictureController *)controller failedToStartPictureInPictureWithError:(NSError *)error {
    NSLog(@"[YTMusicUltimate] Picture in Picture: %@", error);
    if (!self.isOpening) return;
    self.isOpening = NO;
    [self showError:[NSString stringWithFormat:@"%@ (%@ %ld)", error.localizedDescription, error.domain, (long)error.code]];
}

- (void)pictureInPictureController:(AVPictureInPictureController *)controller restoreUserInterfaceForPictureInPictureStopWithCompletionHandler:(void (^)(BOOL))completionHandler {
    completionHandler(YES);
}

@end

@implementation YTMULyricsPicture

+ (YTMULyricsPictureController *)controller API_AVAILABLE(ios(15.0)) {
    static YTMULyricsPictureController *controller;
    if (!controller) controller = [[YTMULyricsPictureController alloc] init];
    return controller;
}

+ (void)start {
    if (@available(iOS 15.0, *)) [self controller];
}

+ (void)open {
    if (@available(iOS 15.0, *)) [[self controller] open];
}

@end
