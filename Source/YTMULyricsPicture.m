#import "YTMULyricsPicture.h"
#import "YTMULyricsLineView.h"
#import "YTMUNowLyrics.h"
#import "YTMUOfflineBar.h"
#import "YTMUOfflinePlayer.h"
#import "Headers/Localization.h"
#import <AVFoundation/AVFoundation.h>
#import <AVKit/AVKit.h>
#import <OSLog/OSLog.h>
#import <dlfcn.h>

static const CGSize kPictureSize = {960, 240};
static const NSTimeInterval kOpenInterval = 0.05;
static const NSUInteger kOpenAttempts = 120;
static const NSUInteger kAttemptsPerRequest = 6; // Several in a row can keep AVKit from saying that it started
static NSString *const kKindKey = @"YTMUltimateLyricsPictureKind";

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
// Two ways to show it: a video whose frames are the lyrics, or a view like in video calls, which has no buttons.
// There is only ever one controller of each, as AVKit crashes with several for the same layer.
@property (nonatomic, strong) AVPictureInPictureController *controller; // One of the others
@property (nonatomic, strong) AVPictureInPictureController *videoController;
@property (nonatomic, strong) AVPictureInPictureController *callController;
@property (nonatomic, strong) UIImageView *callImageView;
@property (nonatomic, strong) NSDate *openDate;
@property (nonatomic, strong) YTMULyricsLineView *lineView; // Only draws into the picture
@property (nonatomic, copy) NSString *shownText;
@property (nonatomic, strong) NSDate *drawDate;
@property (nonatomic, strong) NSDate *pauseDate;
@property (nonatomic) BOOL isOpening; // By hand, once it is possible
@property (nonatomic) BOOL isStarting;
@property (nonatomic) BOOL isShown; // From the start of its animation, AVKit doesn't always say that it ended
@property (nonatomic) NSUInteger openAttempt;
@property (nonatomic) NSUInteger lastRequest; // The attempt it was in
@property (nonatomic) NSUInteger startCount;
@property (nonatomic, strong) NSError *startError;
@property (nonatomic) BOOL wasOpenedByHand;
@property (nonatomic) BOOL isRestoring; // Tapped to get back to the app, not closed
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

- (BOOL)isActive {
    return self.isShown || self.controller.isPictureInPictureActive;
}

- (void)update {
    // Songs without lyrics keep it open, so that it is still there for the next one
    BOOL isOn = [YTMUNowLyrics isOn:YTMULyricsInPictureInPicture] && [YTMUOfflinePlayer sharedInstance].isActive;
    if (isOn && !self.controller) [self setUp];
    self.controller.canStartPictureInPictureAutomaticallyFromInline = isOn && YTMUNowLyrics.isAvailable;
    if (!isOn && self.isActive) {
        [self.controller stopPictureInPicture];
        self.isShown = NO;
    }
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

    [self draw]; // Its size has to be known
    [self useCallController:[[NSUserDefaults standardUserDefaults] boolForKey:kKindKey]];
}

- (void)useCallController:(BOOL)usesCall {
    self.controller.canStartPictureInPictureAutomaticallyFromInline = NO;
    if (usesCall && !self.callController) {
        AVPictureInPictureVideoCallViewController *content = [[AVPictureInPictureVideoCallViewController alloc] init];
        content.preferredContentSize = kPictureSize;
        self.callImageView = [[UIImageView alloc] initWithFrame:content.view.bounds];
        self.callImageView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.callImageView.contentMode = UIViewContentModeScaleAspectFit;
        self.callImageView.backgroundColor = [UIColor colorWithWhite:0.07 alpha:1.0];
        [content.view addSubview:self.callImageView];
        [self draw];
        AVPictureInPictureControllerContentSource *source = [[AVPictureInPictureControllerContentSource alloc] initWithActiveVideoCallSourceView:self.view contentViewController:content];
        self.callController = [[AVPictureInPictureController alloc] initWithContentSource:source];
        self.callController.delegate = self;
    } else if (!usesCall && !self.videoController) {
        AVPictureInPictureControllerContentSource *source = [[AVPictureInPictureControllerContentSource alloc] initWithSampleBufferDisplayLayer:[self layer] playbackDelegate:self];
        self.videoController = [[AVPictureInPictureController alloc] initWithContentSource:source];
        self.videoController.delegate = self;
        self.videoController.requiresLinearPlayback = YES; // Without buttons to skip some seconds
    }
    self.controller = usesCall ? self.callController : self.videoController;
    self.controller.canStartPictureInPictureAutomaticallyFromInline = YTMUNowLyrics.isAvailable;
}

- (void)open {
    [self update];
    if (self.isOpening || self.isActive) return;
    self.isOpening = YES;
    self.isStarting = NO;
    self.openAttempt = 0;
    self.lastRequest = 0;
    self.startCount = 0;
    self.startError = nil;
    self.openDate = [NSDate date];
    if (self.controller) [self draw];
    [self tryToOpen];
}

// AVKit says that it is possible before the system is ready, and then ignores the request without an error.
// So it is repeated until it starts.
- (void)tryToOpen {
    if (!self.isOpening) return;
    if (![YTMUNowLyrics isOn:YTMULyricsInPictureInPicture]) { // Turned off again
        self.isOpening = NO;
        return;
    }
    if (self.controller.isPictureInPictureActive && self.openAttempt > self.lastRequest + 20) { // Nothing failed for a second
        [self didOpen];
        return;
    }
    if (self.openAttempt++ >= kOpenAttempts) {
        if (self.isStarting) { // It is there, or there would have been an error
            [self didOpen];
        } else {
            self.isOpening = NO;
            [self showOpenError];
        }
        return;
    }

    if (!self.isStarting) {
        if (!self.controller) [self setUp];
        else if (self.openAttempt == kOpenAttempts / 2) [self useCallController:self.controller != self.callController]; // Maybe the other one works
        BOOL isWaiting = self.lastRequest > 0 && self.openAttempt - self.lastRequest < kAttemptsPerRequest;
        if (self.controller.isPictureInPicturePossible && !isWaiting && !self.isActive) {
            self.startCount++;
            self.lastRequest = self.openAttempt;
            [self.controller startPictureInPicture];
        }
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kOpenInterval * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self tryToOpen];
    });
}

- (void)didOpen {
    self.isOpening = NO;
    self.isStarting = NO;
    [[NSUserDefaults standardUserDefaults] setBool:self.controller == self.callController forKey:kKindKey]; // This one works
    [self draw];
}

- (void)showOpenError {
    NSError *error = self.startError;
    AVAudioSession *session = [AVAudioSession sharedInstance];
    NSString *state = [NSString stringWithFormat:@"supported %d, window %d, scene %ld, possible %d, requests %lu, starting %d, call %d, layer %ld, audio %@ %lu",
        [AVPictureInPictureController isPictureInPictureSupported], self.view.window != nil, (long)self.view.window.windowScene.activationState,
        self.controller.isPictureInPicturePossible, (unsigned long)self.startCount, self.isStarting, self.controller == self.callController, (long)[self layer].status, session.category, (unsigned long)session.categoryOptions];
    if (error) state = [NSString stringWithFormat:@"%@ (%@ %ld)\n%@", error.localizedDescription, error.domain, (long)error.code, state];
    NSDate *date = self.openDate;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *log = [YTMULyricsPictureController systemLogSince:date];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self showError:state log:log];
        });
    });
}

// What iOS says about it in this app's own log, as it doesn't tell the reason otherwise
+ (NSString *)systemLogSince:(NSDate *)date {
    dlopen("/System/Library/Frameworks/OSLog.framework/OSLog", RTLD_LAZY);
    OSLogStore *store = [NSClassFromString(@"OSLogStore") storeWithScope:OSLogStoreCurrentProcessIdentifier error:nil];
    NSEnumerator<OSLogEntry *> *entries = [store entriesEnumeratorWithOptions:0 position:[store positionWithDate:date] predicate:nil error:nil];

    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (OSLogEntry *entry in entries) {
        if (![entry conformsToProtocol:@protocol(OSLogEntryFromProcess)] || [entry.date compare:date] == NSOrderedAscending) continue;
        NSString *sender = [(id<OSLogEntryFromProcess>)entry sender] ?: @"";
        NSString *subsystem = [entry conformsToProtocol:@protocol(OSLogEntryWithPayload)] ? [(id<OSLogEntryWithPayload>)entry subsystem] ?: @"" : @"";
        NSString *text = [NSString stringWithFormat:@"%@ %@", sender, entry.composedMessage];
        BOOL isRelevant = NO;
        for (NSString *word in @[@"AVKit", @"Pegasus", @"PictureInPicture", @"Picture in Picture"]) {
            if ([[subsystem stringByAppendingFormat:@" %@", text] rangeOfString:word options:NSCaseInsensitiveSearch].location != NSNotFound) isRelevant = YES;
        }
        if (isRelevant && ![lines containsObject:text]) [lines addObject:text]; // The attempts repeat them
        if (lines.count >= 150) break;
    }
    return [lines componentsJoinedByString:@"\n"];
}

- (void)showError:(NSString *)message log:(NSString *)log {
    NSString *text = [NSString stringWithFormat:@"%@\n\n%@", message, log];
    UIViewController *controller = self.view.window.rootViewController ?: YTMUOfflineBar.view.window.rootViewController;
    while (controller.presentedViewController && !controller.presentedViewController.isBeingDismissed) controller = controller.presentedViewController;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:LOC(@"PIP_FAILED") message:text.length > 900 ? [[text substringToIndex:900] stringByAppendingString:@"…"] : text preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:LOC(@"COPY") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [UIPasteboard generalPasteboard].string = text;
    }]];
    [controller presentViewController:alert animated:YES completion:nil];
}

- (void)playerDidChange {
    [self update];
    if (self.controller == self.videoController) [self.controller invalidatePlaybackState];
}

// What was drawn can get lost when the app goes to the background
- (void)playerDidProgress {
    if (self.isActive && -self.drawDate.timeIntervalSinceNow > 2) [self draw];
}

- (void)didEnterBackground {
    if (self.controller.canStartPictureInPictureAutomaticallyFromInline && !self.isActive && [YTMUOfflinePlayer sharedInstance].isPlaying) {
        [self.controller startPictureInPicture];
    }
}

- (void)didBecomeActive {
    if (self.isActive && !self.wasOpenedByHand) [self.controller stopPictureInPicture];
}

#pragma mark - Drawing

- (NSString *)firstText {
    return YTMUNowLyrics.isAvailable ? YTMUNowLyrics.line : [YTMUOfflinePlayer sharedInstance].currentSong.title ?: @"";
}

// Only for songs without lyrics, to keep it small
- (NSString *)secondText {
    return YTMUNowLyrics.isAvailable ? @"" : [YTMUOfflinePlayer sharedInstance].currentSong.artist ?: @"";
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
        self.lineView = [[YTMULyricsLineView alloc] initWithFrame:CGRectMake(0, 0, kPictureSize.width - 80, 204)];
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
            CGContextTranslateCTM(context, 40, 18);
            [self.lineView drawRect:self.lineView.bounds];
            CGContextRestoreGState(context);
        } else if (YTMUNowLyrics.isAvailable) {
            drawText([self firstText], CGRectMake(40, 18, kPictureSize.width - 80, 204), 76, 44, UIFontWeightBold, [UIColor whiteColor]);
        } else {
            drawText([self firstText], CGRectMake(40, 18, kPictureSize.width - 80, 130), 68, 40, UIFontWeightBold, [UIColor whiteColor]);
            drawText([self secondText], CGRectMake(40, 152, kPictureSize.width - 80, 70), 42, 30, UIFontWeightMedium, [UIColor colorWithWhite:0.62 alpha:1.0]);
        }
        UIGraphicsPopContext();
        if (self.callImageView) {
            CGImageRef image = CGBitmapContextCreateImage(context);
            if (image) self.callImageView.image = [UIImage imageWithCGImage:image];
            CGImageRelease(image);
        }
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

- (void)pictureInPictureControllerWillStartPictureInPicture:(AVPictureInPictureController *)controller {
    self.isStarting = YES;
    self.isShown = YES;
    self.isRestoring = NO;
    self.wasOpenedByHand = self.isOpening;
}

- (void)pictureInPictureControllerDidStartPictureInPicture:(AVPictureInPictureController *)controller {
    self.isShown = YES;
    [self didOpen];
    if (![YTMUNowLyrics isOn:YTMULyricsInPictureInPicture]) [controller stopPictureInPicture]; // Turned off in the meantime
}

// Closing the window pauses it as well, but only the lyrics are meant to be closed
- (void)pictureInPictureControllerDidStopPictureInPicture:(AVPictureInPictureController *)controller {
    self.isShown = NO;
    self.isStarting = NO;
    if (self.pauseDate && -self.pauseDate.timeIntervalSinceNow < 1) [[YTMUOfflinePlayer sharedInstance] play];
    self.pauseDate = nil;

    // A tap goes back to the app and closes it, but it was opened there to stay
    BOOL opensAgain = self.isRestoring && self.wasOpenedByHand;
    self.isRestoring = NO;
    if (!opensAgain) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if ([YTMUNowLyrics isOn:YTMULyricsInPictureInPicture] && [YTMUOfflinePlayer sharedInstance].isActive) [self open];
    });
}

- (void)pictureInPictureController:(AVPictureInPictureController *)controller failedToStartPictureInPictureWithError:(NSError *)error {
    NSLog(@"[YTMusicUltimate] Picture in Picture: %@", error);
    self.isStarting = NO; // Tried again
    self.isShown = NO;
    self.startError = error;
}

- (void)pictureInPictureController:(AVPictureInPictureController *)controller restoreUserInterfaceForPictureInPictureStopWithCompletionHandler:(void (^)(BOOL))completionHandler {
    self.isRestoring = YES;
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
