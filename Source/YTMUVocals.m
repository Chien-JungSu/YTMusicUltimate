#import "YTMUVocals.h"
#import "YTMUVocalsStream.h"
#import "YTMUAudioRoute.h"
#import "YTMUSoundLog.h"
#import "YTMUGlass.h"
#import "Headers/Localization.h"
#import <MediaToolbox/MediaToolbox.h>

static MTAudioProcessingTapRef currentTap;

#pragma mark - Audio

typedef struct {
    YTMUVocalsStream *stream;
    double endTime; // In the song, of the last audio
} YTMUVocalsTap;

static YTMUVocalsStream *streamOfTap(MTAudioProcessingTapRef tap) {
    YTMUVocalsTap *storage = MTAudioProcessingTapGetStorage(tap);
    return storage ? storage->stream : NULL;
}

static void initTap(MTAudioProcessingTapRef tap, void *context, void **storageOut) {
    YTMUVocalsTap *storage = calloc(1, sizeof(YTMUVocalsTap));
    if (storage) {
        storage->stream = YTMUVocalsStreamCreate();
        storage->endTime = NAN;
    }
    *storageOut = storage;
}

static void finalizeTap(MTAudioProcessingTapRef tap) {
    YTMUVocalsStreamFree(streamOfTap(tap));
    free(MTAudioProcessingTapGetStorage(tap));
}

static void prepareTap(MTAudioProcessingTapRef tap, CMItemCount maxFrames, const AudioStreamBasicDescription *format) {
    YTMUVocalsStream *stream = streamOfTap(tap);
    if (stream) YTMUVocalsStreamPrepare(stream, format, true);
}

static void unprepareTap(MTAudioProcessingTapRef tap) {
    YTMUVocalsStream *stream = streamOfTap(tap);
    if (stream) YTMUVocalsStreamUnprepare(stream);
}

static void processTap(MTAudioProcessingTapRef tap, CMItemCount frames, MTAudioProcessingTapFlags flags, AudioBufferList *buffers, CMItemCount *framesOut, MTAudioProcessingTapFlags *flagsOut) {
    CMTimeRange range = kCMTimeRangeInvalid;
    if (MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, &range, framesOut) != noErr) return;
    YTMUVocalsTap *storage = MTAudioProcessingTapGetStorage(tap);
    YTMUVocalsStream *stream = streamOfTap(tap);
    if (!stream || *framesOut <= 0) return;

    // What is still delayed would be heard after seeking. iOS doesn't always tell that with the flag.
    bool isStart = (flags | *flagsOut) & kMTAudioProcessingTapFlag_StartOfStream;
    if (CMTIMERANGE_IS_VALID(range)) {
        double difference = CMTimeGetSeconds(range.start) - storage->endTime;
        if (fabs(difference) > 0.05) isStart = true; // Not if one of them is unknown
        storage->endTime = CMTimeGetSeconds(CMTimeRangeGetEnd(range));
    }
    if (isStart) YTMUVocalsStreamReset(stream);
    YTMUVocalsStreamProcess(stream, buffers, (UInt32)*framesOut);
}

@implementation YTMUVocals

+ (BOOL)isAvailable {
    if (@available(iOS 16.0, *)) return YTMUVocalsModelDirectory() != NULL;
    return NO;
}

+ (float)level {
    return YTMUVocalsGetLevel();
}

+ (void)setLevel:(float)level {
    BOOL wasOn = self.isOn;
    YTMUVocalsSetLevel(level);
    if (wasOn || !self.isOn || !currentTap) return;

    static dispatch_queue_t queue;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        queue = dispatch_queue_create("YTMUVocals", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    });
    MTAudioProcessingTapRef tap = (MTAudioProcessingTapRef)CFRetain(currentTap);
    dispatch_async(queue, ^{
        YTMUVocalsStream *stream = streamOfTap(tap);
        if (stream && YTMUVocalsStreamNeedsModel(stream)) YTMUVocalsStreamLoadModel(stream);
        CFRelease(tap);
    });
}

+ (BOOL)isOn {
    return YTMUVocalsGetLevel() < 1;
}

+ (void)setItem:(AVPlayerItem *)item {
    if (currentTap) CFRelease(currentTap);
    currentTap = NULL;
    YTMUVocalsSetFailure(NULL, noErr);
    // Adding it while the song plays would interrupt it, so this can't wait. The file is on the device.
    AVAssetTrack *track = item && self.isAvailable ? [item.asset tracksWithMediaType:AVMediaTypeAudio].firstObject : nil;
    if (!track) return;

    MTAudioProcessingTapCallbacks callbacks = {
        .version = kMTAudioProcessingTapCallbacksVersion_0,
        .init = initTap,
        .finalize = finalizeTap,
        .prepare = prepareTap,
        .unprepare = unprepareTap,
        .process = processTap
    };
    MTAudioProcessingTapRef tap = NULL;
    OSStatus status = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PreEffects, &tap);
    if (status != noErr || !tap) return YTMUVocalsSetFailure("tap", status);
    currentTap = tap;

    AVMutableAudioMixInputParameters *parameters = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:track];
    parameters.audioTapProcessor = tap;
    AVMutableAudioMix *mix = [AVMutableAudioMix audioMix];
    mix.inputParameters = @[parameters];
    item.audioMix = mix;
}

+ (NSString *)failure {
    YTMUVocalsError error = YTMUVocalsGetFailure();
    return self.isOn && error.step ? [NSString stringWithFormat:@"%@ (%s %d)", LOC(@"VOCALS_FAILED"), error.step, (int)error.status] : nil;
}

@end

#pragma mark - Slider

@interface YTMUVocalsView () <UIGestureRecognizerDelegate>
@end

@implementation YTMUVocalsView {
    UISlider *_slider;
    UILabel *_label;
    NSDate *_copyDate; // Of the log
    UITapGestureRecognizer *_outsideTap; // Of the superview
}

- (UIImageView *)iconNamed:(NSString *)name {
    UIImageSymbolConfiguration *configuration = [UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightMedium];
    UIImageView *view = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:name withConfiguration:configuration]];
    view.tintColor = [UIColor whiteColor];
    view.contentMode = UIViewContentModeCenter;
    [view.widthAnchor constraintEqualToConstant:22].active = YES;
    return view;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;

    _slider = [[UISlider alloc] init];
    _slider.minimumTrackTintColor = [UIColor whiteColor];
    _slider.maximumTrackTintColor = [UIColor colorWithWhite:1.0 alpha:0.25];
    _slider.value = YTMUVocals.level;
    _slider.accessibilityLabel = LOC(@"VOCALS");
    [_slider addTarget:self action:@selector(didSlide) forControlEvents:UIControlEventValueChanged];
    [_slider addTarget:self action:@selector(didStopSliding) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[[self iconNamed:@"mic.slash.fill"], _slider, [self iconNamed:@"mic.fill"]]];
    row.spacing = 10;

    _label = [[UILabel alloc] init];
    _label.font = [UIFont systemFontOfSize:12];
    _label.textColor = [UIColor colorWithWhite:1.0 alpha:0.8];
    _label.textAlignment = NSTextAlignmentCenter;
    _label.numberOfLines = 2;
    _label.userInteractionEnabled = YES;
    [_label addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(didHoldLabel:)]];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[row, _label]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 2;
    stack.translatesAutoresizingMaskIntoConstraints = NO;

    UIView *content = self;
    UIVisualEffectView *glass = [YTMUGlass viewWithRadius:26];
    if (glass) {
        glass.translatesAutoresizingMaskIntoConstraints = YES;
        glass.frame = self.bounds;
        glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:glass];
        content = glass.contentView;
    } else {
        self.backgroundColor = [UIColor colorWithWhite:0.13 alpha:0.95];
        self.layer.cornerRadius = 16;
    }
    [content addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:self.topAnchor constant:10],
        [stack.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-10],
        [stack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:18],
        [stack.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-18]
    ]];
    [self refresh];
    return self;
}

- (void)didMoveToSuperview {
    [super didMoveToSuperview];
    if (!_outsideTap) {
        _outsideTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(didTapSuperview)];
        _outsideTap.delegate = self;
    }
    if (_outsideTap.view == self.superview) return;
    [_outsideTap.view removeGestureRecognizer:_outsideTap];
    [self.superview addGestureRecognizer:_outsideTap];
}

- (void)didTapSuperview {
    if (self.didTapOutside) self.didTapOutside();
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldReceiveTouch:(UITouch *)touch {
    if (self.hidden || [touch.view isDescendantOfView:self]) return NO;
    // Some buttons of the app are no controls, but all of them are below the slider
    BOOL isBelow = [touch locationInView:self].y > CGRectGetMaxY(self.bounds);
    Class nodeView = NSClassFromString(@"_ASDisplayView");
    for (UIView *view = touch.view; view && view != self.superview; view = view.superview) {
        if ([view isKindOfClass:[UIControl class]] || (isBelow && nodeView && [view isKindOfClass:nodeView])) return NO;
    }
    return YES;
}

// The tap does nothing else, like on the cover
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)other {
    return !self.hidden && [other isKindOfClass:[UITapGestureRecognizer class]];
}

// The first change would take longer otherwise
- (void)setHidden:(BOOL)hidden {
    [super setHidden:hidden];
    if (!hidden) YTMUVocalsPreloadModel();
    else if (!YTMUVocals.isOn) YTMUVocalsFreeUnusedModels();
}

- (void)refresh {
    if (!_slider.isTracking && _slider.value != YTMUVocals.level) _slider.value = YTMUVocals.level;
    _slider.enabled = !self.isCasting;
    NSString *text = YTMUVocals.failure ?: YTMUAudioRoute.isAirPlay ? LOC(@"VOCALS_AIRPLAY") : LOC(@"VOCALS");
    if (self.isCasting) text = LOC(@"VOCALS_CASTING");
    if (YTMUSoundHadTrouble() && !YTMUVocals.failure && !self.isCasting && !_slider.isTracking) text = LOC(@"VOCALS_TROUBLE");
    if (_copyDate && -_copyDate.timeIntervalSinceNow < 2) text = @"✓ Log";
    if (![_label.text isEqualToString:text]) _label.text = text;
}

- (void)didHoldLabel:(UILongPressGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateBegan) return;
    [UIPasteboard generalPasteboard].string = YTMUSoundLog();
    _copyDate = [NSDate date];
    [self refresh];
}

- (void)didStopSliding {
    YTMUSoundNote("level", YTMUVocals.level);
    [self refresh];
}

- (void)didSlide {
    // The end is hard to reach exactly, and only the original needs no calculations
    YTMUVocals.level = _slider.value > 0.97 ? 1 : _slider.value;
    [self refresh];
    if (self.didChange) self.didChange();
}

@end
