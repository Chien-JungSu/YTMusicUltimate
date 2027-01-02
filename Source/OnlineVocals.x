#import "YTMUVocals.h"
#import "YTMUVocalsStream.h"
#import "YTMUAudioRoute.h"
#import "YTMUSoundLog.h"
#import "YTMUPlayerIcons.h"
#import "YTMUOnlineLyrics.h"
#import "Headers/Localization.h"
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import <pthread.h>
#import <pthread/qos.h>
#import <stdatomic.h>

// The app usually gives the compressed audio to iOS. It has another way to play songs, which decodes them
// itself and can process the result, but doesn't use it. This is turned on here with an own processor.
static const NSUInteger kSliceFrames = 4096;
static const double kLead = 0.35; // Seconds that are processed before they are heard, at least
static const double kMaxPause = 0.5;
static const double kMoreLead = 0.2, kMaxMoreLead = 1; // If that wasn't enough
static const double kMoreStreamedLead = 2, kMaxMoreStreamedLead = 8;
static const double kSteadyTime = 0.3; // Seconds a song has to go on for before iOS gets less in advance
static const uint64_t kLoopInterval = 50 * NSEC_PER_MSEC;
static const CGFloat kButtonSize = 44;

static _Atomic bool isInBackground;
static _Atomic double moreLead;

static double neededLead(void) {
    return kLead + YTMUAudioRoute.lead + moreLead;
}

// Over the network, where much more is needed anyway
static BOOL isStreamed(void) {
    return YTMUAudioRoute.lead > kMaxMoreLead;
}

// Each time the song nearly stopped or the model took too long. Until another speaker is used.
static void raiseLead(void) {
    moreLead = isStreamed() ? MIN(moreLead + kMoreStreamedLead, kMaxMoreStreamedLead) : MIN(moreLead + kMoreLead, kMaxMoreLead);
    YTMUSoundNote("lead", neededLead());
}

#pragma mark - Audio

typedef struct {
    double sampleRate;
    unsigned int channelCount;
} YTMUAudioFormat;

// Has the methods of the app's processors, which are all called on the same queue. The samples of the
// channels alternate.
@interface YTMUVocalsProcessor : NSObject
- (BOOL)configureWithFormat:(YTMUAudioFormat)format; // For each song. It isn't used if this returns NO.
- (BOOL)isActiveForSampleBuffer:(id)sampleBuffer;
- (long long)latencyFrames;
// Returns how many frames it has put out. The app moves them to the right time if they were less before.
- (long long)processInput:(const float *)input frameCount:(long long)frameCount output:(float *)output forSampleBuffer:(id)sampleBuffer;
// The remaining frames, at the end of a song
- (long long)drainToOutput:(float *)output capacity:(long long)capacity;
- (void)reset;
@end

@implementation YTMUVocalsProcessor {
    YTMUVocalsStream *_stream;
    YTMUAudioFormat _format;
    float *_samples[2];
    long long _heldFrames; // Which went in, but not out
    long long _framesToDrop; // That come out before the song
    CFTimeInterval _lastTime; // When it processed anything
    _Atomic bool _isLoading;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _stream = YTMUVocalsStreamCreate();
        for (int i = 0; i < 2; i++) _samples[i] = calloc(kSliceFrames, sizeof(float));
    }
    return self;
}

- (void)dealloc {
    YTMUVocalsStreamFree(_stream);
    for (int i = 0; i < 2; i++) free(_samples[i]);
}

- (BOOL)configureWithFormat:(YTMUAudioFormat)format {
    if (!_stream || !_samples[0] || !_samples[1]) return NO;
    _format = format;
    YTMUVocalsSetFailure(NULL, noErr);
    AudioStreamBasicDescription description = {
        .mSampleRate = format.sampleRate,
        .mFormatID = kAudioFormatLinearPCM,
        .mFormatFlags = kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved,
        .mBytesPerPacket = sizeof(float),
        .mFramesPerPacket = 1,
        .mBytesPerFrame = sizeof(float),
        .mChannelsPerFrame = format.channelCount,
        .mBitsPerChannel = 32
    };
    // The next song also starts while the last one plays
    BOOL isPlaying = CACurrentMediaTime() - _lastTime < 1;
    if (!YTMUVocalsStreamPrepare(_stream, &description, !isPlaying)) return NO;
    _framesToDrop = YTMUVocalsStreamGetDelay(_stream);
    _heldFrames = 0;
    return YES;
}

// Always, because a change would interrupt the song
- (BOOL)isActiveForSampleBuffer:(id)sampleBuffer {
    return YES;
}

- (long long)latencyFrames {
    return _stream ? YTMUVocalsStreamGetDelay(_stream) : 0;
}

- (void)loadModelIfNeeded {
    if (!YTMUVocalsStreamNeedsModel(_stream) || atomic_exchange(&_isLoading, true)) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        YTMUVocalsStreamLoadModel(self->_stream);
        self->_isLoading = false;
    });
}

// Without an input, there is silence
- (long long)processInput:(const float *)input frameCount:(long long)frameCount output:(float *)output {
    NSUInteger channels = _format.channelCount;
    struct {
        AudioBufferList list;
        AudioBuffer second;
    } buffers = {.list.mNumberBuffers = (UInt32)channels};
    AudioBuffer *list = buffers.list.mBuffers;

    long long written = 0;
    for (long long offset = 0; offset < frameCount;) {
        NSUInteger frames = MIN((NSUInteger)(frameCount - offset), kSliceFrames);
        for (NSUInteger channel = 0; channel < channels; channel++) {
            float *samples = _samples[channel];
            for (NSUInteger i = 0; i < frames; i++) samples[i] = input ? input[(offset + i) * channels + channel] : 0;
            list[channel] = (AudioBuffer){.mNumberChannels = 1, .mDataByteSize = (UInt32)(frames * sizeof(float)), .mData = samples};
        }
        YTMUVocalsStreamProcess(_stream, &buffers.list, (UInt32)frames);

        NSUInteger dropped = MIN((NSUInteger)_framesToDrop, frames);
        for (NSUInteger channel = 0; channel < channels; channel++) {
            float *destination = output + written * channels + channel;
            const float *samples = _samples[channel] + dropped;
            for (NSUInteger i = 0; i < frames - dropped; i++) destination[i * channels] = samples[i];
        }
        _framesToDrop -= dropped;
        written += frames - dropped;
        offset += frames;
    }
    return written;
}

- (long long)processInput:(const float *)input frameCount:(long long)frameCount output:(float *)output forSampleBuffer:(id)sampleBuffer {
    [self loadModelIfNeeded];
    YTMUVocalsStreamSetReserve(_stream, neededLead());
    // The queue isn't as important to iOS as the sound is
    pthread_override_t override = YTMUVocals.isOn ? pthread_override_qos_class_start_np(pthread_self(), QOS_CLASS_USER_INTERACTIVE, 0) : NULL;
    BOOL wasResting = YTMUVocalsStreamIsResting(_stream);
    long long written = [self processInput:input frameCount:frameCount output:output];
    if (!wasResting && YTMUVocalsStreamIsResting(_stream) && !isStreamed()) raiseLead();
    if (override) pthread_override_qos_class_end_np(override);
    _lastTime = CACurrentMediaTime();
    _heldFrames += frameCount - written;
    return written;
}

- (long long)drainToOutput:(float *)output capacity:(long long)capacity {
    long long frames = MIN(_heldFrames, capacity);
    _heldFrames = 0;
    return [self processInput:NULL frameCount:frames output:output];
}

- (void)reset {
    YTMUVocalsStreamReset(_stream);
}

@end

@interface HAMSBARAudioRenderer : NSObject
- (AVSampleBufferAudioRenderer *)underlyingRenderer;
@end

@interface HAMPlayerInternal : NSObject
@end

typedef struct {
    uint64_t interval, leeway;
} YTMULoopTimer;

@interface MLHAMPlayerItem : NSObject
@property (nonatomic, readonly) BOOL videoTrackDisabled;
@end

@interface MLHAMPlayerItemClip : NSObject
@property (nonatomic, readonly) MLHAMPlayerItem *playerItem;
@end

@interface MLAudioSession : NSObject
@property (nonatomic, readonly) BOOL outputRouteUsesAirPlay;
@property (nonatomic, readonly) BOOL outputRouteUsesHDMI;
@end

@interface MLHAMQueuePlayer : NSObject
@end

static NSHashTable<HAMPlayerInternal *> *players; // Only used with a lock

// The app gives new audio to iOS each time its timer fires. More often, less audio is needed in advance.
static void updateLoopTimer(HAMPlayerInternal *player) {
    static ptrdiff_t offset;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Ivar ivar = class_getInstanceVariable([player class], "_configuration");
        if (ivar) offset = ivar_getOffset(ivar);
    });
    dispatch_source_t timer = [player valueForKey:@"_playerTimer"];
    if (offset == 0 || !timer) return;
    YTMULoopTimer usual;
    memcpy(&usual, (const char *)(__bridge const void *)player + offset, sizeof(usual));
    if (usual.interval <= kLoopInterval) return;
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, isInBackground ? usual.interval : kLoopInterval, isInBackground ? usual.leeway : kLoopInterval / 5);
}

static void updateLoopTimers(void) {
    NSArray<HAMPlayerInternal *> *all;
    @synchronized (players) {
        all = players.allObjects;
    }
    for (HAMPlayerInternal *player in all) {
        dispatch_queue_t queue = [player valueForKey:@"_playerQueue"]; // Where the app ends the timer
        if (queue) dispatch_async(queue, ^{
            updateLoopTimer(player);
        });
    }
}

// Whether a song really goes on. iOS only starts it, also after seeking, once it has enough of it. If it got
// less then, both would wait for each other and the song would be stuck.
@interface YTMUPlaybackProgress : NSObject
- (BOOL)isSteadyAtTime:(double)time now:(double)now; // Of the song, called regularly while it plays
- (double)longestPause; // Between these calls
- (BOOL)isLead:(double)lead tooShortFor:(double)needed; // After it was enough. At most once each second.
- (void)reset;
@end

@implementation YTMUPlaybackProgress {
    double _lastCall, _lastTime, _lastMove, _startTime, _longestPause, _lastNote;
    BOOL _hadEnough;
}

- (BOOL)isSteadyAtTime:(double)time now:(double)now {
    BOOL isFirst = _lastCall == 0;
    double pause = isFirst ? 0 : now - _lastCall;
    double step = time - _lastTime;
    if (isFirst || step != 0) _lastMove = now;
    BOOL didJump = step < 0 || step > 4 * pause + 0.2; // The song can be played faster
    if (isFirst || didJump || now - _lastMove > 0.15) _startTime = time;
    _lastCall = now;
    _lastTime = time;
    _longestPause = MIN(MAX(pause, _longestPause * 0.999), kMaxPause);
    return time - _startTime >= kSteadyTime;
}

- (double)longestPause {
    return _longestPause;
}

- (BOOL)isLead:(double)lead tooShortFor:(double)needed {
    if (lead > 0.8 * needed) _hadEnough = YES;
    if (!_hadEnough || lead > needed / 3 || _lastCall - _lastNote < 1) return NO;
    _lastNote = _lastCall;
    YTMUSoundNote("late", lead);
    return YES;
}

- (void)reset {
    _lastCall = 0;
    _hadEnough = NO;
}
@end

static YTMUPlaybackProgress *progressOfRenderer(HAMSBARAudioRenderer *renderer) {
    static const void *kKey = &kKey;
    @synchronized (renderer) {
        YTMUPlaybackProgress *progress = objc_getAssociatedObject(renderer, kKey);
        if (!progress) {
            progress = [[YTMUPlaybackProgress alloc] init];
            objc_setAssociatedObject(renderer, kKey, progress, OBJC_ASSOCIATION_RETAIN);
        }
        return progress;
    }
}

// Seconds that iOS already has, or NAN while it doesn't play
static double leadOfRenderer(HAMSBARAudioRenderer *renderer) {
    static ptrdiff_t offset;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Ivar ivar = class_getInstanceVariable([renderer class], "_nextRenderingPresentationTimeWithOffset");
        if (ivar) offset = ivar_getOffset(ivar);
    });
    CMTimebaseRef timebase = renderer.underlyingRenderer.timebase;
    if (offset == 0 || !timebase || CMTimebaseGetRate(timebase) <= 0) return NAN;

    CMTime end;
    memcpy(&end, (const char *)(__bridge const void *)renderer + offset, sizeof(end));
    if (!CMTIME_IS_NUMERIC(end)) return NAN;
    double lead = (CMTimeGetSeconds(end) - CMTimeGetSeconds(CMTimebaseGetTime(timebase))) / CMTimebaseGetRate(timebase);
    return lead >= 0 && lead < 60 ? lead : NAN; // Otherwise it is about to change its time
}

%group OnlineVocals
%hook YTHotConfigIosClientGlobalConfigImpl
- (BOOL)hamplayerEnableSampleBufferAudioTrackRenderer {
    return YES;
}

// Otherwise it only decodes what iOS can't play
- (BOOL)hamplayerPreferSampleBufferAudioTrackRendererDecoding {
    return YES;
}
%end

%hook HAMSBARAudioRenderer
- (id)initWithQueue:(id)queue sampleBufferDeliveryQueue:(id)deliveryQueue timeAdapter:(id)timeAdapter delegate:(id)delegate audioProcessors:(NSArray *)processors {
    YTMUVocalsProcessor *processor = [[YTMUVocalsProcessor alloc] init];
    return %orig(queue, deliveryQueue, timeAdapter, delegate, processors ? [processors arrayByAddingObject:processor] : @[processor]);
}

// iOS takes many seconds in advance, the slider would only be heard after them. This is asked regularly.
- (BOOL)readyForMoreMediaData {
    BOOL isReady = %orig;
    YTMUPlaybackProgress *progress = progressOfRenderer(self);
    double lead = leadOfRenderer(self);
    if (isnan(lead) || isInBackground) {
        [progress reset];
        return isReady;
    }

    double time = CMTimeGetSeconds(CMTimebaseGetTime(self.underlyingRenderer.timebase));
    if (![progress isSteadyAtTime:time now:CACurrentMediaTime()]) return isReady;
    double needed = neededLead();
    if ([progress isLead:lead tooShortFor:needed]) raiseLead();
    return isReady && lead < needed + 2 * progress.longestPause;
}

// After seeking
- (void)flush {
    YTMUSoundNote("flush", 0);
    [progressOfRenderer(self) reset];
    %orig;
}

// By iOS, for example if the connection to the speaker was interrupted. The app continues by seeking.
- (void)rendererWasFlushedAutomatically:(NSNotification *)notification {
    YTMUSoundNote("automatic flush", 0);
    raiseLead();
    %orig;
}
%end

%hook HAMPlayerInternal
- (void)prepare {
    %orig;
    @synchronized (players) {
        [players addObject:self];
    }
    updateLoopTimer(self);
}

// If there is no more audio, and until there is enough again
- (void)enterBufferingState {
    YTMUSoundNote("stop", 0);
    %orig;
}
%end

%hook MLHAMQueuePlayer
// The app may let iOS play the whole song for AirPlay, which needs that for videos. It can't be processed then.
- (void)maybeSwitchToAVPlayer {
    MLAudioSession *session = [self valueForKey:@"_audioSession"];
    MLHAMPlayerItemClip *clip = [self valueForKey:@"_currentClip"];
    if (session.outputRouteUsesAirPlay && !session.outputRouteUsesHDMI && clip.playerItem.videoTrackDisabled) return;
    %orig;
}
%end
%end

#pragma mark - Player

@interface YTMNowPlayingView : UIView
- (void)ytmu_toggleVocals;
@end

@interface YTMWatchView : UIView
@end

@interface YTMWatchViewController : UIViewController
@property (nonatomic, readonly) BOOL isMDXActive; // Whether a TV plays the song
@end

static const void *kButtonKey = &kButtonKey;
static YTMUVocalsView *vocalsView; // Above the title of the song, once it was opened
static __weak YTMNowPlayingView *vocalsOwner;

static void refreshButton(YTMNowPlayingView *view) {
    UIButton *button = objc_getAssociatedObject(view, kButtonKey);
    BOOL isOn = YTMUVocals.isOn;
    BOOL isOpen = vocalsOwner == view && !vocalsView.hidden;
    button.tintColor = isOn ? YTMUPlayerIcons.activeColor : [UIColor whiteColor];
    button.alpha = isOn || isOpen ? 1.0 : 0.4;
    button.accessibilityTraits = UIAccessibilityTraitButton | (isOn ? UIAccessibilityTraitSelected : 0);
}

static void layoutVocalsView(void) {
    UIView *container = vocalsView.superview;
    UIView *header = [vocalsOwner valueForKey:@"_headerView"];
    if (!container || !header.superview) return;
    CGRect frame = [header.superview convertRect:header.frame toView:container];
    CGFloat height = [vocalsView systemLayoutSizeFittingSize:UILayoutFittingCompressedSize].height;
    vocalsView.frame = CGRectMake(CGRectGetMinX(frame), CGRectGetMinY(frame) - YTMUOnlineLyrics.height - 8 - height, CGRectGetWidth(frame), height);
}

static void refreshVocalsView(void) {
    UIResponder *responder = vocalsView;
    while (responder && ![responder isKindOfClass:%c(YTMWatchViewController)]) responder = responder.nextResponder;
    vocalsView.isCasting = ((YTMWatchViewController *)responder).isMDXActive;
    [vocalsView refresh];
}

static void hideVocalsView(void) {
    if (!vocalsView || vocalsView.hidden) return;
    vocalsView.hidden = YES;
    refreshButton(vocalsOwner);
}

%group OnlineVocalsPlayer
%hook YTMNowPlayingView
// The title gets shorter for the button. The app has already set the frame of its container.
- (void)layoutHeaderSubviews:(BOOL)isCompact {
    UIView *header = [self valueForKey:@"_headerView"];
    CGRect frame = header.frame;
    if (!header || CGRectGetWidth(frame) < 4 * kButtonSize) return %orig;

    BOOL isRightToLeft = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    CGRect titleFrame = frame;
    titleFrame.size.width -= kButtonSize;
    header.frame = titleFrame;
    %orig;
    titleFrame.origin.x += kButtonSize;
    header.frame = isRightToLeft ? titleFrame : frame;

    UIButton *button = objc_getAssociatedObject(self, kButtonKey);
    if (!button) {
        button = [UIButton buttonWithType:UIButtonTypeSystem];
        UIImageSymbolConfiguration *configuration = [UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightMedium];
        [button setImage:[UIImage systemImageNamed:@"music.mic" withConfiguration:configuration] forState:UIControlStateNormal];
        button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentTrailing;
        button.accessibilityLabel = LOC(@"VOCALS");
        [button addTarget:self action:@selector(ytmu_toggleVocals) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:button];
        objc_setAssociatedObject(self, kButtonKey, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CGRect area = [header.superview convertRect:frame toView:self];
    button.frame = CGRectMake(isRightToLeft ? CGRectGetMinX(area) : CGRectGetMaxX(area) - kButtonSize, CGRectGetMidY(area) - kButtonSize / 2, kButtonSize, kButtonSize);
    refreshButton(self);
    if (vocalsOwner == self && !vocalsView.hidden) layoutVocalsView();
}

- (void)setMediaTime:(double)time {
    %orig;
    if (vocalsOwner != self || vocalsView.hidden) return;
    refreshVocalsView();
    layoutVocalsView(); // The lyrics below may have appeared
}

%new
- (void)ytmu_toggleVocals {
    if (vocalsOwner == self && !vocalsView.hidden) return hideVocalsView();

    UIView *watchView = self;
    while (watchView && ![watchView isKindOfClass:%c(YTMWatchView)]) watchView = watchView.superview;
    if (!watchView) return;
    if (!vocalsView) {
        vocalsView = [[YTMUVocalsView alloc] init];
        vocalsView.didChange = ^{
            refreshButton(vocalsOwner);
        };
        vocalsView.didTapOutside = ^{
            hideVocalsView();
        };
    }
    vocalsOwner = self;
    vocalsView.hidden = NO;
    [watchView addSubview:vocalsView]; // The view of the title doesn't get touches above it
    refreshVocalsView();
    layoutVocalsView();
    refreshButton(self);
}
%end

%hook YTMWatchView
- (void)updateColorsBeforeLayoutChangeTo:(NSInteger)layout {
    hideVocalsView();
    %orig;
}
%end
%end

%ctor {
    NSDictionary *settings = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"YTMUltimate"];
    if (![settings[@"YTMUltimateIsEnabled"] boolValue] || !YTMUVocals.isAvailable) return;
    YTMUVocalsMeasureDelay();
    if (![settings[@"onlineVocals"] boolValue]) return;
    players = [NSHashTable weakObjectsHashTable];
    %init(OnlineVocals);
    %init(OnlineVocalsPlayer);

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserverForName:YTMUAudioRouteDidChange object:nil queue:nil usingBlock:^(NSNotification *notification) {
        moreLead = 0;
    }];
    [center addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:nil usingBlock:^(NSNotification *notification) {
        isInBackground = true;
        YTMUSoundNote("background", 1);
        updateLoopTimers();
    }];
    [center addObserverForName:UIApplicationWillEnterForegroundNotification object:nil queue:nil usingBlock:^(NSNotification *notification) {
        isInBackground = false;
        YTMUSoundNote("background", 0);
        updateLoopTimers();
    }];
}
