#import "YTMUVocals.h"
#import "YTMUVocalsUnit.h"
#import "YTMUGlass.h"
#import "Headers/Localization.h"
#import <MediaToolbox/MediaToolbox.h>
#import <os/lock.h>
#import <stdatomic.h>

// Shared with the threads that load the model and process the audio
static _Atomic float currentLevel = 1;
static _Atomic UInt32 lastLatency; // So that the original already starts with it
static _Atomic(const char *) failedStep; // nil if it works
static _Atomic OSStatus failedStatus;

static MTAudioProcessingTapRef currentTap;

static void setFailure(const char *step, OSStatus status) {
    failedStatus = status;
    failedStep = step;
}

// Apple Music's model is part of iOS, in a directory of this framework or the framework itself
static NSString *modelDirectory(void) {
    static NSString *directory;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *framework = @"/System/Library/PrivateFrameworks/MediaPlaybackCore.framework";
        NSArray<NSString *> *names = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:framework error:nil];
        // This one is in iOS 17 to 26, if the names can't be read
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

#pragma mark - Audio

typedef struct {
    os_unfair_lock lock; // Not for processing, which only happens while it is prepared
    BOOL isPrepared;
    NSUInteger generation;
    Float64 sampleRate;
    YTMUVocalsMixer *mixer;
    _Atomic(YTMUVocalsUnit *) unit; // Once it is needed. Stays until the end of the song.
} Tap;

// Takes a while, so the song goes on with its vocals until it is done
static void loadUnit(Tap *storage) {
    os_unfair_lock_lock(&storage->lock);
    BOOL isNeeded = storage->isPrepared && storage->mixer && !storage->unit;
    NSUInteger generation = storage->generation;
    Float64 sampleRate = storage->sampleRate;
    os_unfair_lock_unlock(&storage->lock);
    if (!isNeeded) return;

    YTMUVocalsError error;
    YTMUVocalsUnit *unit = YTMUVocalsUnitCreate(sampleRate, modelDirectory().fileSystemRepresentation, &error);
    if (!unit) return setFailure(error.step, error.status);
    lastLatency = YTMUVocalsUnitGetLatency(unit);

    os_unfair_lock_lock(&storage->lock);
    if (storage->isPrepared && storage->generation == generation && !storage->unit) {
        storage->unit = unit;
        unit = NULL;
    }
    os_unfair_lock_unlock(&storage->lock);
    YTMUVocalsUnitFree(unit);
}

static void initTap(MTAudioProcessingTapRef tap, void *context, void **storageOut) {
    Tap *storage = calloc(1, sizeof(Tap));
    if (storage) storage->lock = OS_UNFAIR_LOCK_INIT;
    *storageOut = storage;
}

static void finalizeTap(MTAudioProcessingTapRef tap) {
    free(MTAudioProcessingTapGetStorage(tap));
}

static void unprepareTap(MTAudioProcessingTapRef tap) {
    Tap *storage = MTAudioProcessingTapGetStorage(tap);
    if (!storage) return;
    os_unfair_lock_lock(&storage->lock);
    storage->isPrepared = NO;
    storage->generation++;
    YTMUVocalsUnit *unit = atomic_exchange(&storage->unit, NULL);
    YTMUVocalsMixer *mixer = storage->mixer;
    storage->mixer = NULL;
    os_unfair_lock_unlock(&storage->lock);
    YTMUVocalsUnitFree(unit);
    YTMUVocalsMixerFree(mixer);
}

static void prepareTap(MTAudioProcessingTapRef tap, CMItemCount maxFrames, const AudioStreamBasicDescription *format) {
    Tap *storage = MTAudioProcessingTapGetStorage(tap);
    if (!storage) return;
    unprepareTap(tap);
    YTMUVocalsMixer *mixer = YTMUVocalsMixerCreate(format, lastLatency);
    if (!mixer) return setFailure("audio", kAudioUnitErr_FormatNotSupported);
    os_unfair_lock_lock(&storage->lock);
    storage->mixer = mixer;
    storage->sampleRate = format->mSampleRate;
    storage->isPrepared = YES;
    os_unfair_lock_unlock(&storage->lock);
    if (currentLevel < 1) loadUnit(storage); // Otherwise the song would start with its vocals
}

static void processTap(MTAudioProcessingTapRef tap, CMItemCount frames, MTAudioProcessingTapFlags flags, AudioBufferList *buffers, CMItemCount *framesOut, MTAudioProcessingTapFlags *flagsOut) {
    if (MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, NULL, framesOut) != noErr) return;
    Tap *storage = MTAudioProcessingTapGetStorage(tap);
    if (!storage || !storage->mixer || *framesOut <= 0) return;

    if ((flags | *flagsOut) & kMTAudioProcessingTapFlag_StartOfStream) YTMUVocalsMixerReset(storage->mixer);
    float level = currentLevel;
    // The square sounds more even
    OSStatus status = YTMUVocalsMixerProcess(storage->mixer, storage->unit, buffers, (UInt32)*framesOut, level * level);
    if (status != noErr) setFailure("render", status);
}

@implementation YTMUVocals

+ (BOOL)isAvailable {
    if (@available(iOS 16.0, *)) return modelDirectory() != nil;
    return NO;
}

+ (float)level {
    return currentLevel;
}

+ (void)setLevel:(float)level {
    BOOL wasOn = self.isOn;
    currentLevel = MIN(MAX(level, 0), 1);
    if (wasOn || !self.isOn || !currentTap) return;

    static dispatch_queue_t queue;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        queue = dispatch_queue_create("YTMUVocals", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    });
    MTAudioProcessingTapRef tap = (MTAudioProcessingTapRef)CFRetain(currentTap);
    dispatch_async(queue, ^{
        Tap *storage = MTAudioProcessingTapGetStorage(tap);
        if (storage) loadUnit(storage);
        CFRelease(tap);
    });
}

+ (BOOL)isOn {
    return currentLevel < 1;
}

+ (void)setItem:(AVPlayerItem *)item {
    if (currentTap) CFRelease(currentTap);
    currentTap = NULL;
    setFailure(NULL, noErr);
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
    if (status != noErr || !tap) return setFailure("tap", status);
    currentTap = tap;

    AVMutableAudioMixInputParameters *parameters = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:track];
    parameters.audioTapProcessor = tap;
    AVMutableAudioMix *mix = [AVMutableAudioMix audioMix];
    mix.inputParameters = @[parameters];
    item.audioMix = mix;
}

+ (NSString *)failure {
    const char *step = failedStep;
    return self.isOn && step ? [NSString stringWithFormat:@"%@ (%s %d)", LOC(@"VOCALS_FAILED"), step, (int)failedStatus] : nil;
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
    [_slider addTarget:self action:@selector(refresh) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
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
    NSString *text = YTMUVocals.failure ?: LOC(@"VOCALS");
    if (![_label.text isEqualToString:text]) _label.text = text;
}

- (void)didSlide {
    // The end is hard to reach exactly, and only the original needs no calculations
    YTMUVocals.level = _slider.value > 0.97 ? 1 : _slider.value;
    [self refresh];
    if (self.didChange) self.didChange();
}

@end
