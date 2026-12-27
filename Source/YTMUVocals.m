#import "YTMUVocals.h"
#import "YTMUVocalsUnit.h"
#import "YTMUGlass.h"
#import "Headers/Localization.h"
#import <MediaToolbox/MediaToolbox.h>
#import <QuartzCore/QuartzCore.h>
#import <stdatomic.h>

typedef NS_ENUM(int, YTMUVocalsState) {
    YTMUVocalsWaiting,
    YTMUVocalsRunning,
    YTMUVocalsFailed
};

// Shared with the thread that the audio is processed on
static _Atomic float currentLevel = 1;
static _Atomic float currentLoad; // How much of the time is spent, playback stutters at 1
static _Atomic int currentState;
static _Atomic int currentModel;
static _Atomic bool currentDirect;
static _Atomic bool allowsHighQuality = true;
static _Atomic double currentRate;
static _Atomic(const char *) failedStep;
static _Atomic int failedStatus;

static const float kHighLoad = 0.7;

static __weak AVPlayerItem *playedItem;

#pragma mark - Audio

typedef struct {
    YTMUVocalsUnit *unit;
    Float64 sampleRate;
    float load;
    UInt32 count;
} Tap;

static void setFailure(const char *step, OSStatus status) {
    failedStep = step;
    failedStatus = status;
    currentState = YTMUVocalsFailed;
}

// Apple Music's model is part of iOS, in a directory of this framework or the framework itself
static NSString *musicDirectory(void) {
    static NSString *directory;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *framework = @"/System/Library/PrivateFrameworks/MediaPlaybackCore.framework";
        NSArray<NSString *> *names = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:framework error:nil];
        // The one of iOS 17 to 26, if the names can't be read
        for (NSString *name in [@[@"", @"czutbtg4y9"] arrayByAddingObjectsFromArray:names ?: @[]]) {
            NSString *path = [framework stringByAppendingPathComponent:name];
            NSDictionary *model = [NSDictionary dictionaryWithContentsOfFile:[path stringByAppendingPathComponent:@"aufx-nnet-appl.plist"]];
            // Those for speech only have one channel
            if (!model || [model[@"NumberOfInputChannels"] integerValue] == 1 || [model[@"NumberOfOutputChannels"] integerValue] == 1) continue;
            directory = path;
            break;
        }
    });
    return directory;
}

static void initTap(MTAudioProcessingTapRef tap, void *context, void **storage) {
    *storage = calloc(1, sizeof(Tap));
}

static void finalizeTap(MTAudioProcessingTapRef tap) {
    free(MTAudioProcessingTapGetStorage(tap));
}

static void unprepareTap(MTAudioProcessingTapRef tap) {
    Tap *storage = MTAudioProcessingTapGetStorage(tap);
    if (!storage) return;
    YTMUVocalsUnitFree(storage->unit);
    storage->unit = NULL;
}

static void prepareTap(MTAudioProcessingTapRef tap, CMItemCount maxFrames, const AudioStreamBasicDescription *format) {
    Tap *storage = MTAudioProcessingTapGetStorage(tap);
    if (!storage) return;
    unprepareTap(tap);
    YTMUVocalsError error = {NULL, noErr}, firstError = {NULL, noErr};
    for (YTMUVocalsModel model = YTMUVocalsModelMusic; model <= YTMUVocalsModelVoice && !storage->unit; model++) {
        if (model == YTMUVocalsModelVoiceHigh && !allowsHighQuality) continue;
        storage->unit = YTMUVocalsUnitCreate(format, (UInt32)maxFrames, model, musicDirectory().fileSystemRepresentation, &error);
        if (!storage->unit && !firstError.step) firstError = error;
        currentModel = model;
    }
    currentRate = format->mSampleRate;
    storage->sampleRate = format->mSampleRate;
    storage->load = 0;
    storage->count = 0;
    currentLoad = 0;
    failedStep = firstError.step;
    failedStatus = firstError.status;
    if (!storage->unit) return setFailure(firstError.step, firstError.status);
    currentDirect = YTMUVocalsUnitIsDirect(storage->unit);
    currentState = YTMUVocalsRunning;
}

static void processTap(MTAudioProcessingTapRef tap, CMItemCount frames, MTAudioProcessingTapFlags flags, AudioBufferList *buffers, CMItemCount *framesOut, MTAudioProcessingTapFlags *flagsOut) {
    if (MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, NULL, framesOut) != noErr) return;
    Tap *storage = MTAudioProcessingTapGetStorage(tap);
    if (!storage || !storage->unit || *framesOut <= 0) return;

    if ((flags | *flagsOut) & kMTAudioProcessingTapFlag_StartOfStream) YTMUVocalsUnitReset(storage->unit);
    CFTimeInterval start = CACurrentMediaTime();
    float level = currentLevel;
    OSStatus status = YTMUVocalsUnitProcess(storage->unit, buffers, (UInt32)*framesOut, level * level); // Sounds more even
    if (status != noErr) {
        // The song goes on as it is. The unit is freed later, that could take too long here.
        if (currentState != YTMUVocalsFailed) setFailure("render", status);
        return;
    }

    float load = (CACurrentMediaTime() - start) * storage->sampleRate / *framesOut;
    storage->count++;
    storage->load += (load - storage->load) / (storage->count < 50 ? storage->count : 50);
    currentLoad = storage->count < 20 ? 0 : storage->load; // The first ones take longer
}

@implementation YTMUVocals

+ (BOOL)isAvailable {
    if (@available(iOS 16.0, *)) return YES;
    return NO;
}

+ (float)level {
    return currentLevel;
}

+ (void)setLevel:(float)level {
    currentLevel = MIN(MAX(level, 0), 1);
    if (self.isOn && playedItem && !playedItem.audioMix) [self attach];
}

+ (BOOL)isOn {
    return currentLevel < 1;
}

+ (void)setItem:(AVPlayerItem *)item {
    playedItem = item;
    currentState = YTMUVocalsWaiting;
    currentLoad = 0;
    if (self.isOn) [self attach];
}

+ (void)update {
    if (self.isOn) return;
    playedItem.audioMix = nil;
    currentState = YTMUVocalsWaiting;
}

+ (void)attach {
    if (!self.isAvailable) return;
    AVPlayerItem *item = playedItem;
    currentState = YTMUVocalsWaiting;
    [item.asset loadValuesAsynchronouslyForKeys:@[@"tracks"] completionHandler:^{
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!item || item != playedItem || !self.isOn || item.audioMix) return;
            AVAssetTrack *track = [item.asset tracksWithMediaType:AVMediaTypeAudio].firstObject;
            if (!track) return setFailure("track", 0);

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
            if (status != noErr || !tap) return setFailure("tap", status);

            AVMutableAudioMixInputParameters *parameters = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:track];
            parameters.audioTapProcessor = tap;
            CFRelease(tap);
            AVMutableAudioMix *mix = [AVMutableAudioMix audioMix];
            mix.inputParameters = @[parameters];
            item.audioMix = mix;
        });
    }];
}

// The better model may be too much for an older or a hot device
+ (void)didProgress {
    if (!self.isOn || currentState != YTMUVocalsRunning || currentModel != YTMUVocalsModelVoiceHigh || currentLoad < kHighLoad) return;
    allowsHighQuality = false;
    currentLoad = 0;
    playedItem.audioMix = nil;
    [self attach];
}

+ (NSString *)status {
    if (!self.isOn) return nil;
    if (currentState == YTMUVocalsFailed) {
        const char *step = failedStep;
        return [NSString stringWithFormat:@"%@ (%s %d)", LOC(@"VOCALS_FAILED"), step ?: "", failedStatus];
    }
    if (currentState != YTMUVocalsRunning) return nil;
    NSString *load = [NSString stringWithFormat:@"%.1f kHz · %.0f %%", currentRate / 1000, currentLoad * 100];
    if (currentModel == YTMUVocalsModelMusic) return [NSString stringWithFormat:@"Sing · %@", load];
    const char *step = failedStep; // Why it isn't the first model
    return [NSString stringWithFormat:@"%@ · %@ · %@ (%s %d)", currentModel == YTMUVocalsModelVoiceHigh ? @"HQ" : @"SQ", currentDirect ? @"direct" : @"subtract", load, step ?: "", failedStatus];
}

@end

#pragma mark - Slider

@implementation YTMUVocalsView {
    UISlider *_slider;
    UILabel *_label;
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
    [_slider addTarget:self action:@selector(didEndSliding) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[[self iconNamed:@"mic.slash.fill"], _slider, [self iconNamed:@"mic.fill"]]];
    row.spacing = 10;

    _label = [[UILabel alloc] init];
    _label.font = [UIFont systemFontOfSize:12];
    _label.textColor = [UIColor colorWithWhite:1.0 alpha:0.8];
    _label.textAlignment = NSTextAlignmentCenter;
    _label.numberOfLines = 2;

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

- (void)refresh {
    if (!_slider.isTracking && _slider.value != YTMUVocals.level) _slider.value = YTMUVocals.level;
    NSString *text = YTMUVocals.status ?: LOC(@"VOCALS");
    if (![_label.text isEqualToString:text]) _label.text = text;
}

- (void)didSlide {
    // Hard to reach exactly, and only the original needs no calculations
    YTMUVocals.level = _slider.value > 0.97 ? 1 : _slider.value;
    [self refresh];
    if (self.didChange) self.didChange();
}

- (void)didEndSliding {
    [YTMUVocals update];
    [self refresh];
    if (self.didChange) self.didChange();
}

@end
