#import "YTMUKTVEngine.h"
#import "YTMUKTVEcho.h"
#import "YTMUKTVKey.h"
#import "YTMUMediaControl.h"
#import <AVFoundation/AVFoundation.h>
#import <mach/mach_time.h>
#import <stdatomic.h>

static const NSTimeInterval kFadeIn = 0.05, kVoiceFade = 0.25; // Of the part, and where the recording ends
static const NSTimeInterval kClick = 0.06;
static const NSTimeInterval kMaxDrift = 0.04; // Something was lost if the microphone is further away than that
static const int64_t kCut = 220; // Frames, so that a cut doesn't click
static const AVAudioFrameCount kOfflineFrames = 4096;
static NSString *const kCloseKey = @"YTMUKTVCloseToPhone";

static double hostSeconds(uint64_t time) {
    return [AVAudioTime secondsForHostTime:time];
}

#pragma mark - Playing, on the audio thread

// All frames are counted from the start of the song
typedef struct {
    const int16_t *song;
    int64_t songFrames;
    const int16_t *music; // From the start of the part, NULL to only play the song
    const int16_t *vocals; // The same, only in another key. NULL if they are what the song has and the music doesn't.
    float keyLevel; // Of the music and vocals
    const int16_t *voice; // Also from the start of the part, with one channel
    int64_t start, end; // Nothing is heard before and after, only the clicks
    BOOL hasFades;
    int64_t fadeOut, voiceFrames; // How long the one at the end is, and how much of the voice there is
    int16_t *played; // What is heard, from the start of the part with one channel, to take it out of the recording. Or NULL.
    const YTMUKTVClick *clicks;
    size_t clickCount;

    _Atomic(int64_t) position; // Of the next frame
    int64_t voicePosition;
    _Atomic(double) clock; // The host time that the song started at, in seconds
    _Atomic(bool) hasClock;
    _Atomic(float) vocalsLevel, musicLevel, voiceLevel;
    _Atomic(int64_t) voiceDelay;
    float currentVocalsLevel, currentMusicLevel, currentVoiceLevel; // Move to the others
} Playback;

// Keeps what is played for as long as a node may use it
@interface YTMUKTVPlayback : NSObject {
@public
    Playback _state;
}
@property (nonatomic, copy) NSArray<NSData *> *data;
@end

@implementation YTMUKTVPlayback
@end

static inline float fadeAt(const Playback *state, int64_t frame) {
    if (frame < state->start || frame >= state->end) return 0;
    if (!state->hasFades) return 1;
    float in = (frame - state->start) / (float)(kFadeIn * YTMUKTVSampleRate), out = (state->end - frame) / (float)state->fadeOut;
    return fminf(1, fminf(in, out));
}

static inline float approach(float value, float target) {
    const float step = 1.0f / (0.03f * YTMUKTVSampleRate);
    return value < target ? fminf(target, value + step) : fmaxf(target, value - step);
}

static void addClicks(const Playback *state, int64_t position, UInt32 frames, float *left, float *right) {
    const int64_t length = kClick * YTMUKTVSampleRate;
    size_t first = 0, last = state->clickCount;
    while (first < last) {
        size_t middle = (first + last) / 2;
        if (state->clicks[middle].frame + length <= position) first = middle + 1;
        else last = middle;
    }
    for (size_t i = first; i < state->clickCount && state->clicks[i].frame < position + frames; i++) {
        YTMUKTVClick click = state->clicks[i];
        float speed = 2 * (float)M_PI * (click.isAccent ? 1760 : 1174.7f) / YTMUKTVSampleRate;
        for (int64_t frame = MAX(0, click.frame - position); frame < MIN(frames, click.frame + length - position); frame++) {
            float time = frame + position - click.frame;
            float value = 0.5f * sinf(speed * time) * expf(-time / (0.012f * YTMUKTVSampleRate)) * fminf(1, time / 40);
            left[frame] += value;
            right[frame] += value;
        }
    }
}

static void playMusic(Playback *state, UInt32 frames, float *left, float *right) {
    int64_t position = atomic_load_explicit(&state->position, memory_order_relaxed);
    float vocalsLevel = atomic_load_explicit(&state->vocalsLevel, memory_order_relaxed), musicLevel = atomic_load_explicit(&state->musicLevel, memory_order_relaxed);
    for (UInt32 i = 0; i < frames; i++) {
        int64_t frame = position + i;
        float vocals = state->currentVocalsLevel = approach(state->currentVocalsLevel, vocalsLevel);
        float level = state->currentMusicLevel = approach(state->currentMusicLevel, musicLevel);
        level *= fadeAt(state, frame) / 32768;
        if (level <= 0 || frame < 0 || frame >= state->songFrames) {
            left[i] = right[i] = 0;
            continue;
        }
        float values[2];
        for (int channel = 0; channel < 2; channel++) {
            float original = state->song[2 * frame + channel];
            float music = state->music ? state->music[2 * (frame - state->start) + channel] : original;
            float singer = state->vocals ? state->vocals[2 * (frame - state->start) + channel] : original - music;
            values[channel] = level * state->keyLevel * (music + vocals * singer);
        }
        left[i] = values[0];
        right[i] = values[1];
    }
    if (state->clickCount > 0) addClicks(state, position, frames, left, right);
    if (state->played) {
        // The same from both speakers, so that there is only one way to the microphone
        for (UInt32 i = 0; i < frames; i++) {
            float value = left[i] = right[i] = fmaxf(-1, fminf(1, (left[i] + right[i]) / 2));
            int64_t frame = position + i;
            if (frame >= state->start && frame < state->end) state->played[frame - state->start] = (int16_t)lrintf(value * 32767);
        }
    }
    atomic_store_explicit(&state->position, position + frames, memory_order_release);
}

static void playVoice(Playback *state, UInt32 frames, float *output) {
    int64_t position = state->voicePosition, delay = atomic_load_explicit(&state->voiceDelay, memory_order_relaxed);
    float voiceLevel = atomic_load_explicit(&state->voiceLevel, memory_order_relaxed);
    for (UInt32 i = 0; i < frames; i++) {
        int64_t frame = position + i, source = frame - state->start - delay;
        float level = state->currentVoiceLevel = approach(state->currentVoiceLevel, voiceLevel);
        BOOL isThere = source >= 0 && source < state->end - state->start;
        level *= fmaxf(0, fminf(1, (state->voiceFrames - source) / (float)(kVoiceFade * YTMUKTVSampleRate)));
        output[i] = isThere ? level * fadeAt(state, frame) * state->voice[source] / 32768 : 0;
    }
    state->voicePosition = position + frames;
}

static void updateClock(Playback *state, const AudioTimeStamp *time, int64_t position) {
    BOOL isValid = time->mFlags & kAudioTimeStampHostTimeValid;
    double start = hostSeconds(isValid ? time->mHostTime : mach_absolute_time()) - (double)position / YTMUKTVSampleRate;
    if (atomic_load_explicit(&state->hasClock, memory_order_relaxed)) {
        // The times that iOS gives aren't quite even
        double clock = atomic_load_explicit(&state->clock, memory_order_relaxed), difference = start - clock;
        if (fabs(difference) < kMaxDrift) start = clock + 0.05 * difference;
    }
    atomic_store_explicit(&state->clock, start, memory_order_relaxed);
    atomic_store_explicit(&state->hasClock, true, memory_order_release);
}

#pragma mark - Recording, on the thread of the microphone

typedef struct {
    int16_t *voice; // From the start of the part
    int64_t start, end, recordingStart;
    double step; // Frames of the microphone in one of the song
    double anchor; // The frame of the song that the next ones start with
    BOOL hasAnchor;
    int64_t next; // To be written
    float history[4]; // The last ones, to calculate what is in between
    _Atomic(bool) isOn;
    _Atomic(double) latency; // Seconds until the song is heard and the voice arrives
    _Atomic(float) level;
    _Atomic(int64_t) recordedEnd;
    int64_t voiceEnd; // Fades out before it
    BOOL hasSong; // The song is still in it
} Recording;

static float voiceLevelAt(const Recording *state, int64_t frame) {
    const float fade = 0.25f * YTMUKTVSampleRate;
    return fmaxf(0, fminf(1, (state->voiceEnd - frame) / fade));
}

@interface YTMUKTVRecording : NSObject {
@public
    Recording _state;
}
@property (nonatomic, strong) NSMutableData *voice;
@end

@implementation YTMUKTVRecording
@end

#pragma mark - Removing the song from the recording, on its own queue

// Turns what was recorded while the speaker played into the voice, a bit later
@interface YTMUKTVCleaner : NSObject
- (instancetype)initWithRecording:(YTMUKTVRecording *)recording playback:(YTMUKTVPlayback *)playback voice:(NSMutableData *)voice start:(int64_t)start;
@property (nonatomic, readonly) int64_t end; // Of the voice, from the start of the song
- (void)cleanWithEcho:(YTMUKTVEcho *)echo isLast:(BOOL)isLast;
@end

@implementation YTMUKTVCleaner {
    YTMUKTVRecording *_recording;
    YTMUKTVPlayback *_playback;
    NSMutableData *_voice;
    int64_t _start, _next; // Where the voice starts, and the next frame, both from the start of the part
    _Atomic(int64_t) _cleanEnd;
}

- (instancetype)initWithRecording:(YTMUKTVRecording *)recording playback:(YTMUKTVPlayback *)playback voice:(NSMutableData *)voice start:(int64_t)start {
    self = [super init];
    if (!self) return nil;
    _recording = recording;
    _playback = playback;
    _voice = voice;
    _start = MAX(0, start - recording->_state.start);
    // The song before it already shows how it sounds in the room
    _next = MAX(0, recording->_state.recordingStart - recording->_state.start) - YTMUKTVEchoWindow;
    atomic_init(&_cleanEnd, 0);
    return self;
}

- (int64_t)end {
    return atomic_load_explicit(&_cleanEnd, memory_order_acquire) + _recording->_state.start;
}

static void readFrames(const int16_t *samples, int64_t first, int64_t end, float *output) {
    for (int i = 0; i < YTMUKTVEchoWindow; i++) output[i] = first + i >= 0 && first + i < end ? samples[first + i] / 32768.0f : 0;
}

- (void)cleanWithEcho:(YTMUKTVEcho *)echo isLast:(BOOL)isLast {
    Playback *playing = &_playback->_state;
    Recording *state = &_recording->_state;
    int64_t frames = _voice.length / sizeof(int16_t);
    int64_t recorded = MIN(frames, atomic_load_explicit(&state->recordedEnd, memory_order_acquire) - state->start);
    int64_t played = MIN(frames, atomic_load_explicit(&playing->position, memory_order_acquire) - playing->start);
    int16_t *voice = _voice.mutableBytes;
    float microphone[YTMUKTVEchoWindow], song[YTMUKTVEchoWindow], output[YTMUKTVEchoStep], peak = 0;
    while (_next < recorded) {
        BOOL hasAll = _next + YTMUKTVEchoWindow <= recorded && _next + YTMUKTVEchoWindow + YTMUKTVEchoAhead <= played;
        if (!hasAll && !isLast) break;
        readFrames(state->voice, _next, recorded, microphone);
        readFrames(playing->played, _next + YTMUKTVEchoAhead, played, song);
        YTMUKTVEchoRemove(echo, microphone, song, output);
        for (int i = 0; i < YTMUKTVEchoStep; i++) {
            int64_t frame = _next + i;
            if (frame < _start || frame >= recorded) continue;
            float value = fmaxf(-1, fminf(1, output[i])) * fminf(1, (frame - _start) / (float)kCut) * voiceLevelAt(state, frame + state->start);
            peak = fmaxf(peak, fabsf(value));
            voice[frame] = (int16_t)lrintf(value * 32767);
        }
        _next += YTMUKTVEchoStep;
        if (_next > _start) atomic_store_explicit(&_cleanEnd, MIN(_next, recorded), memory_order_release);
    }
    if (peak > atomic_load(&state->level)) atomic_store(&state->level, peak);
}

@end

static void record(Recording *state, const float *input, UInt32 frames, double position) {
    float peak = 0;
    for (UInt32 i = 0; i < frames; i++) peak = fmaxf(peak, fabsf(input[i]));
    if (!state->hasSong && peak > atomic_load(&state->level)) atomic_store(&state->level, peak);
    if (!atomic_load(&state->isOn) || frames < 4) return;

    // The latency may still change before it matters
    if (!state->hasAnchor || state->next < state->recordingStart || fabs(position - state->anchor) > kMaxDrift * YTMUKTVSampleRate) {
        state->anchor = position;
        state->next = (int64_t)ceil(position);
        state->hasAnchor = YES;
        memset(state->history, 0, sizeof(state->history));
    }
    #define INPUT(i) ((i) < 0 ? state->history[4 + (i)] : input[i])
    for (;; state->next++) {
        double source = (state->next - state->anchor) * state->step;
        long i = lrint(floor(source));
        if (i + 2 >= (long)frames) break;
        if (i < -3 || state->next < state->recordingStart || state->next < state->start || state->next >= state->end) continue;
        float x = source - i, a = INPUT(i - 1), b = INPUT(i), c = INPUT(i + 1), d = INPUT(i + 2);
        float value = b + 0.5f * x * (c - a + x * (2 * a - 5 * b + 4 * c - d + x * (3 * (b - c) + d - a)));
        value *= fminf(1, (state->next - state->recordingStart) / (float)kCut);
        if (!state->hasSong) value *= voiceLevelAt(state, state->next); // Otherwise only the song would be missing in it
        state->voice[state->next - state->start] = (int16_t)lrintf(fmaxf(-1, fminf(1, value)) * 32767);
        atomic_store_explicit(&state->recordedEnd, state->next + 1, memory_order_release);
    }
    #undef INPUT
    memcpy(state->history, input + frames - 4, sizeof(state->history));
    state->anchor += frames / state->step;
}

#pragma mark - Engine

@interface YTMUKTVEngine ()
@property (nonatomic, strong) YTMUKTVSong *song;
@property (nonatomic, strong) AVAudioEngine *engine; // A new one each time, the headphones may be others
@property (nonatomic, strong) YTMUKTVPlayback *playback;
@property (nonatomic, strong) YTMUKTVRecording *recording;
@property (nonatomic, strong) YTMUKTVCleaner *cleaner; // If the song has to be removed here and not by iOS
@property (nonatomic, strong) dispatch_source_t cleanTimer;
@property (nonatomic, strong) dispatch_queue_t cleanQueue;
@property (nonatomic) YTMUKTVEcho *echo; // Only used on that queue, stays the same for the next recording
@property (nonatomic, strong) AVAudioMixerNode *monitor;
@property (nonatomic, strong) AVAudioUnitReverb *reverbNode;
@property (nonatomic, strong) AVAudioUnitTimePitch *pitchNode;
@property (nonatomic, strong) NSMutableData *voiceData;
@property (nonatomic) int64_t recordedFrames; // From the start of the part
@property (nonatomic) NSTimeInterval pausedTime;
@property (nonatomic) NSTimeInterval outputLatency;
@property (nonatomic) NSTimeInterval playDate;
@property (nonatomic) YTMUKTVRoute playRoute; // That it was started with
@property (nonatomic) BOOL isPlaying;
@property (nonatomic) float voiceGain; // So that it is as loud as the original one
@end

@implementation YTMUKTVEngine

- (instancetype)initWithSong:(YTMUKTVSong *)song {
    self = [super init];
    if (!self) return nil;
    self.song = song;
    _vocalsLevel = 0.3;
    _voiceLevel = _musicLevel = _voiceGain = 1;
    _reverb = 0.25;
    _voiceEnd = INFINITY;
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(sessionDidChange:) name:AVAudioSessionInterruptionNotification object:nil];
    [center addObserver:self selector:@selector(sessionDidChange:) name:AVAudioSessionRouteChangeNotification object:nil];
    [center addObserver:self selector:@selector(engineDidChange:) name:AVAudioEngineConfigurationChangeNotification object:nil];
    [center addObserver:self selector:@selector(stopByItself) name:UIApplicationDidEnterBackgroundNotification object:nil];
    return self;
}

- (void)dealloc {
    [_engine stop];
    YTMUKTVEcho *echo = _echo;
    if (_cleanTimer) dispatch_source_cancel(_cleanTimer);
    if (echo) dispatch_async(_cleanQueue, ^{
        YTMUKTVEchoFree(echo);
    });
}

+ (BOOL)isCloseToPhone {
    return [[NSUserDefaults standardUserDefaults] boolForKey:kCloseKey];
}

+ (void)setIsCloseToPhone:(BOOL)isCloseToPhone {
    [[NSUserDefaults standardUserDefaults] setBool:isCloseToPhone forKey:kCloseKey];
}

+ (YTMUKTVRoute)route {
    for (AVAudioSessionPortDescription *port in [AVAudioSession sharedInstance].currentRoute.outputs) {
        if ([@[AVAudioSessionPortBluetoothA2DP, AVAudioSessionPortBluetoothLE, AVAudioSessionPortBluetoothHFP, AVAudioSessionPortAirPlay] containsObject:port.portType]) return YTMUKTVRouteWireless;
        if ([port.portType isEqualToString:AVAudioSessionPortHeadphones] || [port.portType isEqualToString:AVAudioSessionPortUSBAudio]) return YTMUKTVRouteWired;
    }
    return YTMUKTVRouteSpeaker;
}

static int64_t frameAt(NSTimeInterval time) {
    return llround(time * YTMUKTVSampleRate);
}

- (YTMUKTVPlayback *)playbackFrom:(NSTimeInterval)time {
    YTMUKTVPlayback *playback = [[YTMUKTVPlayback alloc] init];
    NSData *samples = self.song.samples;
    playback.data = @[samples];
    playback->_state = (Playback){
        .song = samples.bytes, .songFrames = samples.length / (2 * sizeof(int16_t)),
        .start = 0, .end = INT64_MAX, .voicePosition = frameAt(time),
        .currentVocalsLevel = 1, .currentMusicLevel = 1, .keyLevel = 1
    };
    atomic_store(&playback->_state.position, frameAt(time));
    atomic_store(&playback->_state.vocalsLevel, 1);
    atomic_store(&playback->_state.musicLevel, 1);
    return playback;
}

- (void)setClicks:(NSData *)clicks of:(YTMUKTVPlayback *)playback {
    if (clicks.length == 0) return;
    playback.data = [playback.data arrayByAddingObject:clicks];
    playback->_state.clicks = clicks.bytes;
    playback->_state.clickCount = clicks.length / sizeof(YTMUKTVClick);
}

- (BOOL)hasMusic {
    return self.song.music && (self.song.key == 0 || (self.song.musicInKey && self.song.vocalsInKey));
}

- (void)setPartOf:(YTMUKTVPlayback *)playback {
    NSData *music = self.song.music, *vocals;
    if (self.song.key != 0) {
        music = self.song.musicInKey;
        vocals = self.song.vocalsInKey;
        playback.data = [playback.data arrayByAddingObject:vocals];
        playback->_state.vocals = vocals.bytes;
        playback->_state.keyLevel = 1 / YTMUKTVKeyLevel;
    }
    playback.data = [playback.data arrayByAddingObject:music];
    playback->_state.music = music.bytes;
    playback->_state.start = frameAt(self.song.start);
    playback->_state.end = playback->_state.start + music.length / (2 * sizeof(int16_t));
}

+ (AVAudioFormat *)formatWithChannels:(AVAudioChannelCount)channels {
    return [[AVAudioFormat alloc] initStandardFormatWithSampleRate:YTMUKTVSampleRate channels:channels];
}

+ (AVAudioSourceNode *)musicNodeOf:(YTMUKTVPlayback *)playback {
    Playback *state = &playback->_state;
    return [[AVAudioSourceNode alloc] initWithFormat:[self formatWithChannels:2] renderBlock:^OSStatus(BOOL *isSilence, const AudioTimeStamp *time, AVAudioFrameCount frames, AudioBufferList *output) {
        (void)playback; // Has to stay
        if (output->mNumberBuffers < 2) return kAudioUnitErr_FormatNotSupported;
        updateClock(state, time, atomic_load_explicit(&state->position, memory_order_relaxed));
        playMusic(state, frames, output->mBuffers[0].mData, output->mBuffers[1].mData);
        return noErr;
    }];
}

+ (AVAudioSourceNode *)voiceNodeOf:(YTMUKTVPlayback *)playback {
    Playback *state = &playback->_state;
    return [[AVAudioSourceNode alloc] initWithFormat:[self formatWithChannels:1] renderBlock:^OSStatus(BOOL *isSilence, const AudioTimeStamp *time, AVAudioFrameCount frames, AudioBufferList *output) {
        (void)playback;
        playVoice(state, frames, output->mBuffers[0].mData);
        return noErr;
    }];
}

+ (AVAudioUnitEffect *)effect:(OSType)type {
    return [[AVAudioUnitEffect alloc] initWithAudioComponentDescription:(AudioComponentDescription){.componentType = kAudioUnitType_Effect, .componentSubType = type, .componentManufacturer = kAudioUnitManufacturer_Apple}];
}

#pragma mark - Playing

// NO if iOS doesn't allow it at the moment, such as during a call
- (BOOL)startEngine:(AVAudioEngine *)engine {
    NSError *error;
    [self updateLatency]; // The microphone may be faster than what is below
    @try {
        [engine prepare];
        if (![engine startAndReturnError:&error]) {
            NSLog(@"[YTMusicUltimate] KTV: %@", error);
            return NO;
        }
    } @catch (NSException *exception) {
        NSLog(@"[YTMusicUltimate] KTV: %@", exception);
        return NO;
    }
    self.engine = engine;
    self.isPlaying = YES;
    self.playDate = CACurrentMediaTime();
    self.playRoute = YTMUKTVEngine.route;
    [self updateLatency];
    // Bluetooth only tells it a bit later
    __weak YTMUKTVEngine *weakSelf = self;
    __weak AVAudioEngine *weakEngine = engine;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (weakEngine && weakSelf.engine == weakEngine) [weakSelf updateLatency];
    });
    return YES;
}

- (void)updateLatency {
    AVAudioSession *session = [AVAudioSession sharedInstance];
    self.outputLatency = session.outputLatency;
    if (self.recording) atomic_store(&self.recording->_state.latency, session.outputLatency + session.inputLatency);
}

- (BOOL)playSongFrom:(NSTimeInterval)time clicks:(NSData *)clicks {
    [self stop];
    [YTMUMediaControl takeSessionWithOptions:0];
    self.pausedTime = time;
    self.playback = [self playbackFrom:time];
    [self setClicks:clicks of:self.playback];
    return [self playMusicThrough:nil];
}

- (BOOL)playSongInKeyFrom:(NSTimeInterval)time {
    [self stop];
    [YTMUMediaControl takeSessionWithOptions:0];
    self.pausedTime = time;
    self.playback = [self playbackFrom:time];
    AVAudioUnitTimePitch *pitch = [[AVAudioUnitTimePitch alloc] init];
    pitch.pitch = 100 * self.song.key;
    if (![self playMusicThrough:pitch]) return NO;
    self.pitchNode = pitch;
    return YES;
}

- (void)keyDidChange {
    self.pitchNode.pitch = 100 * self.song.key;
}

- (BOOL)playMusicThrough:(AVAudioNode *)effect {
    AVAudioEngine *engine = [[AVAudioEngine alloc] init];
    AVAudioSourceNode *node = [YTMUKTVEngine musicNodeOf:self.playback];
    AVAudioFormat *format = [YTMUKTVEngine formatWithChannels:2];
    @try {
        [engine attachNode:node];
        if (effect) {
            [engine attachNode:effect];
            [engine connect:node to:effect format:format];
        }
        [engine connect:effect ?: node to:engine.mainMixerNode format:format];
    } @catch (NSException *exception) {
        return NO;
    }
    return [self startEngine:engine];
}

- (NSTimeInterval)time {
    if (!self.isPlaying) return self.pausedTime;
    Playback *state = &self.playback->_state;
    if (!atomic_load_explicit(&state->hasClock, memory_order_acquire)) return self.pausedTime;
    NSTimeInterval time = hostSeconds(mach_absolute_time()) - atomic_load(&state->clock) - self.outputLatency;
    return MAX(self.pausedTime, time);
}

- (void)pause {
    if (!self.isPlaying) return;
    self.pausedTime = self.time;
    [self stop];
}

- (void)stop {
    AVAudioEngine *engine = self.engine;
    self.engine = nil;
    self.isPlaying = NO;
    if (self.recording) {
        atomic_store(&self.recording->_state.isOn, false);
        [engine.inputNode removeTapOnBus:0];
        [self stopCleaning];
        self.recordedFrames = MAX(self.recordedFrames, self.newEnd - self.recording->_state.start);
        self.recording = nil;
        self.cleaner = nil;
    }
    [engine stop];
    self.monitor = nil;
    self.reverbNode = nil;
    self.pitchNode = nil;
}

- (void)stopByItself {
    if (!self.isPlaying) return;
    [self pause];
    if (self.didStop) self.didStop();
}

- (void)sessionDidChange:(NSNotification *)notification {
    BOOL isInterruption = [notification.name isEqualToString:AVAudioSessionInterruptionNotification];
    NSUInteger value = [notification.userInfo[isInterruption ? AVAudioSessionInterruptionTypeKey : AVAudioSessionRouteChangeReasonKey] unsignedIntegerValue];
    if (isInterruption ? value != AVAudioSessionInterruptionTypeBegan : value != AVAudioSessionRouteChangeReasonOldDeviceUnavailable && value != AVAudioSessionRouteChangeReasonNewDeviceAvailable) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        // Turning the microphone on may also look like other headphones
        if (isInterruption || YTMUKTVEngine.route != self.playRoute) [self stopByItself];
    });
}

// Stopped by iOS, for example because of another sample rate. That also happens when the microphone is turned on.
- (void)engineDidChange:(NSNotification *)notification {
    AVAudioEngine *engine = notification.object;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (engine != self.engine || engine.isRunning) return;
        if (CACurrentMediaTime() - self.playDate < 1.5) {
            @try {
                [engine prepare];
                if ([engine startAndReturnError:nil]) return;
            } @catch (NSException *exception) {
            }
        }
        [self stopByItself];
    });
}

#pragma mark - Recording

- (NSData *)voice {
    return self.voiceData;
}

// Of what is recorded at the moment
- (int64_t)newEnd {
    return self.cleaner ? self.cleaner.end : atomic_load_explicit(&self.recording->_state.recordedEnd, memory_order_acquire);
}

- (NSTimeInterval)recordedEnd {
    int64_t frames = self.recordedFrames;
    if (self.recording) frames = MAX(frames, self.newEnd - self.recording->_state.start);
    return self.song.start + (NSTimeInterval)frames / YTMUKTVSampleRate;
}

- (void)removeRecording {
    [self pause];
    self.voiceData = nil;
    self.recordedFrames = 0;
}

- (BOOL)isRecording {
    return self.recording != nil;
}

// What comes after it was wrong
- (void)cutRecordingAt:(NSTimeInterval)time {
    int64_t frames = self.song.music.length / (2 * sizeof(int16_t));
    if ((int64_t)(self.voiceData.length / sizeof(int16_t)) != frames) self.voiceData = [NSMutableData dataWithLength:frames * sizeof(int16_t)];
    int64_t first = MAX(0, MIN(frames, frameAt(time) - frameAt(self.song.start)));
    int16_t *voice = self.voiceData.mutableBytes;
    for (int64_t i = MAX(0, first - kCut); i < first; i++) voice[i] = voice[i] * (first - i) / kCut;
    if (self.recordedFrames > first) memset(voice + first, 0, (self.recordedFrames - first) * sizeof(int16_t));
    self.recordedFrames = MIN(self.recordedFrames, first);
}

- (BOOL)prepareCleaning {
    if (!self.cleanQueue) self.cleanQueue = dispatch_queue_create("YTMUKTVCleaner", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    if (!self.echo) self.echo = YTMUKTVEchoCreate();
    return self.echo != NULL;
}

- (void)startCleaning {
    YTMUKTVEcho *echo = self.echo;
    YTMUKTVCleaner *cleaner = self.cleaner;
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self.cleanQueue);
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC, 5 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(timer, ^{
        [cleaner cleanWithEcho:echo isLast:NO];
    });
    dispatch_async(self.cleanQueue, ^{
        YTMUKTVEchoRestart(echo);
    });
    self.cleanTimer = timer;
    dispatch_resume(timer);
}

- (void)stopCleaning {
    if (!self.cleanTimer) return;
    dispatch_source_cancel(self.cleanTimer);
    self.cleanTimer = nil;
    YTMUKTVEcho *echo = self.echo;
    YTMUKTVCleaner *cleaner = self.cleaner;
    dispatch_sync(self.cleanQueue, ^{
        [cleaner cleanWithEcho:echo isLast:YES];
    });
}

- (BOOL)recordFrom:(NSTimeInterval)time recordingStart:(NSTimeInterval)recordingStart clicks:(NSData *)clicks {
    [self stop];
    if (![self hasMusic]) return NO;
    [self cutRecordingAt:recordingStart];
    self.pausedTime = time;

    // Never the microphone of Bluetooth headphones, they would change to the quality of a phone call
    AVAudioSession *session = [AVAudioSession sharedInstance];
    [YTMUMediaControl takeSessionForRecordingWithOptions:AVAudioSessionCategoryOptionAllowBluetoothA2DP | AVAudioSessionCategoryOptionDefaultToSpeaker];
    YTMUKTVRoute route = YTMUKTVEngine.route;
    AVAudioSessionPortDescription *microphone;
    for (AVAudioSessionPortDescription *port in session.availableInputs) {
        if (route == YTMUKTVRouteWireless && [port.portType isEqualToString:AVAudioSessionPortBuiltInMic]) microphone = port;
    }
    [session setPreferredInput:microphone error:nil];
    [session setPreferredIOBufferDuration:route == YTMUKTVRouteWired ? 0.005 : 0.01 error:nil];

    BOOL isSpeaker = route == YTMUKTVRouteSpeaker;
    // iOS takes a quiet voice for the song, but sounds better for one that is close
    if (isSpeaker && YTMUKTVEngine.isCloseToPhone && [self recordFrom:time recordingStart:recordingStart clicks:clicks removesEcho:YES cleans:NO canMonitor:NO]) return YES;
    return [self recordFrom:time recordingStart:recordingStart clicks:clicks removesEcho:NO cleans:isSpeaker && [self prepareCleaning] canMonitor:route == YTMUKTVRouteWired];
}

- (BOOL)recordFrom:(NSTimeInterval)time recordingStart:(NSTimeInterval)recordingStart clicks:(NSData *)clicks removesEcho:(BOOL)removesEcho cleans:(BOOL)cleans canMonitor:(BOOL)canMonitor {
    YTMUKTVPlayback *playback = [self playbackFrom:time];
    [self setPartOf:playback];
    [self setClicks:clicks of:playback];
    playback->_state.currentVocalsLevel = self.vocalsLevel;
    atomic_store(&playback->_state.vocalsLevel, self.vocalsLevel);

    YTMUKTVRecording *recording = [[YTMUKTVRecording alloc] init];
    recording.voice = self.voiceData;
    recording->_state = (Recording){
        .voice = self.voiceData.mutableBytes, .start = playback->_state.start, .end = playback->_state.end,
        .recordingStart = MAX(playback->_state.start, frameAt(cleans ? time : recordingStart)), .hasSong = cleans,
        .voiceEnd = isfinite(self.voiceEnd) ? frameAt(self.voiceEnd) : INT64_MAX / 2
    };
    YTMUKTVCleaner *cleaner;
    if (cleans) {
        NSMutableData *microphone = [NSMutableData dataWithLength:self.voiceData.length], *played = [NSMutableData dataWithLength:self.voiceData.length];
        if (!microphone || !played) return NO;
        recording.voice = microphone;
        recording->_state.voice = microphone.mutableBytes;
        playback.data = [playback.data arrayByAddingObject:played];
        playback->_state.played = played.mutableBytes;
        cleaner = [[YTMUKTVCleaner alloc] initWithRecording:recording playback:playback voice:self.voiceData start:MAX(playback->_state.start, frameAt(recordingStart))];
    }

    AVAudioEngine *engine = [[AVAudioEngine alloc] init];
    AVAudioSourceNode *node = [YTMUKTVEngine musicNodeOf:playback];
    @try {
        AVAudioInputNode *input = engine.inputNode;
        if (removesEcho) {
            NSError *error;
            if (![input setVoiceProcessingEnabled:YES error:&error]) {
                NSLog(@"[YTMusicUltimate] KTV: %@", error);
                return NO;
            }
            input.voiceProcessingAGCEnabled = NO; // The voice should get louder and quieter
        }
        AVAudioFormat *format = [input outputFormatForBus:0];
        if (format.sampleRate <= 0 || format.channelCount == 0) return NO;
        recording->_state.step = format.sampleRate / YTMUKTVSampleRate;

        [engine attachNode:node];
        [engine connect:node to:engine.mainMixerNode format:[YTMUKTVEngine formatWithChannels:2]];
        if (canMonitor) {
            self.monitor = [[AVAudioMixerNode alloc] init];
            [engine attachNode:self.monitor];
            [engine connect:input to:self.monitor format:format];
            [engine connect:self.monitor to:engine.mainMixerNode format:nil];
            self.monitor.outputVolume = self.isMonitoring ? 1 : 0;
        }

        Playback *playing = &playback->_state;
        Recording *state = &recording->_state;
        [input installTapOnBus:0 bufferSize:1024 format:format block:^(AVAudioPCMBuffer *buffer, AVAudioTime *when) {
            (void)playback;
            (void)recording;
            if (!buffer.floatChannelData || !when.isHostTimeValid) return;
            if (!atomic_load_explicit(&playing->hasClock, memory_order_acquire)) return;
            double clock = atomic_load(&playing->clock);
            // The user sang to what was heard at that time
            double position = (hostSeconds(when.hostTime) - clock - atomic_load(&state->latency)) * YTMUKTVSampleRate;
            record(state, buffer.floatChannelData[0], buffer.frameLength, position);
        }];
    } @catch (NSException *exception) {
        NSLog(@"[YTMusicUltimate] KTV: %@", exception);
        self.monitor = nil;
        return NO;
    }
    self.playback = playback;
    self.recording = recording;
    self.cleaner = cleaner;
    atomic_store(&recording->_state.isOn, true);
    if ([self startEngine:engine]) {
        if (cleaner) [self startCleaning];
        return YES;
    }
    self.recording = nil;
    self.cleaner = nil;
    self.monitor = nil;
    return NO;
}

- (void)setVocalsLevel:(float)vocalsLevel {
    _vocalsLevel = vocalsLevel;
    if (self.recording) atomic_store(&self.playback->_state.vocalsLevel, vocalsLevel);
}

- (void)setIsMonitoring:(BOOL)isMonitoring {
    _isMonitoring = isMonitoring;
    self.monitor.outputVolume = isMonitoring ? 1 : 0;
}

- (float)inputLevel {
    return self.recording ? MIN(1, atomic_exchange(&self.recording->_state.level, 0)) : 0;
}

- (NSData *)peaksOfVoice:(NSUInteger)count {
    NSMutableData *peaks = [NSMutableData dataWithLength:count * sizeof(float)];
    int64_t frames = MIN((int64_t)(self.voiceData.length / sizeof(int16_t)), frameAt(self.song.videoEnd) - frameAt(self.song.start));
    size_t values = frames / YTMUKTVEnvelopeStep;
    if (values == 0 || count == 0) return peaks;
    NSMutableData *loudness = [NSMutableData dataWithLength:values * sizeof(float)];
    YTMUKTVGetLoudness(self.voiceData.bytes, NULL, 1, values * YTMUKTVEnvelopeStep, loudness.mutableBytes);
    const float *input = loudness.bytes;
    float *output = peaks.mutableBytes;
    float highest = 0.01;
    for (size_t i = 0; i < count; i++) {
        for (size_t j = i * values / count; j < MAX(i * values / count + 1, (i + 1) * values / count); j++) output[i] = MAX(output[i], input[MIN(j, values - 1)]);
        highest = MAX(highest, output[i]);
    }
    for (size_t i = 0; i < count; i++) output[i] = sqrtf(output[i] / highest);
    return peaks;
}

#pragma mark - Mix

- (NSData *)loudnessOfVoice {
    size_t frames = self.voiceData.length / sizeof(int16_t);
    NSMutableData *loudness = [NSMutableData dataWithLength:frames / YTMUKTVEnvelopeStep * sizeof(float)];
    if (loudness.length > 0) YTMUKTVGetLoudness(self.voiceData.bytes, NULL, 1, frames, loudness.mutableBytes);
    return loudness;
}

- (void)prepareMix {
    NSData *voice = [self loudnessOfVoice], *vocals = self.song.vocals;
    float loudness = YTMUKTVTypicalLoudness(voice.bytes, self.recordedFrames / YTMUKTVEnvelopeStep);
    float original = YTMUKTVTypicalLoudness(vocals.bytes, vocals.length / sizeof(float));
    // Songs without vocals, or silence
    self.voiceGain = loudness > 0.0005 ? MAX(0.3, MIN(16, MAX(original, 0.08) / loudness)) : 1;
}

- (NSTimeInterval)findVoiceDelay {
    NSData *voice = [self loudnessOfVoice], *vocals = self.song.vocals;
    size_t count = MIN(MIN(voice.length, vocals.length) / sizeof(float), (size_t)(self.recordedFrames / YTMUKTVEnvelopeStep));
    double delay = count > 0 ? YTMUKTVFindDelay(vocals.bytes, voice.bytes, count, 0.4) : NAN;
    return -delay;
}

- (YTMUKTVPlayback *)mixFrom:(NSTimeInterval)time {
    YTMUKTVPlayback *playback = [self playbackFrom:time];
    [self setPartOf:playback];
    playback.data = [playback.data arrayByAddingObject:self.voiceData];
    Playback *state = &playback->_state;
    state->end = MIN(state->end, frameAt(self.song.videoEnd));
    state->voice = self.voiceData.bytes;
    state->hasFades = YES;
    state->fadeOut = frameAt(self.song.videoFadeOut);
    state->voiceFrames = self.recordedFrames;
    state->currentVocalsLevel = 0;
    state->currentMusicLevel = self.musicLevel;
    state->currentVoiceLevel = self.voiceLevel * self.voiceGain;
    atomic_store(&state->vocalsLevel, 0);
    atomic_store(&state->musicLevel, state->currentMusicLevel);
    atomic_store(&state->voiceLevel, state->currentVoiceLevel);
    atomic_store(&state->voiceDelay, frameAt(self.voiceDelay));
    return playback;
}

// The voice without what is below it, more even, with a room around it, which is returned.
- (AVAudioUnitReverb *)connectMix:(YTMUKTVPlayback *)playback in:(AVAudioEngine *)engine {
    AVAudioFormat *stereo = [YTMUKTVEngine formatWithChannels:2], *mono = [YTMUKTVEngine formatWithChannels:1];
    AVAudioSourceNode *music = [YTMUKTVEngine musicNodeOf:playback], *voice = [YTMUKTVEngine voiceNodeOf:playback];
    AVAudioUnitEQ *equalizer = [[AVAudioUnitEQ alloc] initWithNumberOfBands:1];
    equalizer.bands[0].filterType = AVAudioUnitEQFilterTypeHighPass;
    equalizer.bands[0].frequency = 90;
    equalizer.bands[0].bypass = NO;
    AVAudioUnitEffect *compressor = [YTMUKTVEngine effect:kAudioUnitSubType_DynamicsProcessor], *limiter = [YTMUKTVEngine effect:kAudioUnitSubType_PeakLimiter];
    AVAudioUnitReverb *reverb = [[AVAudioUnitReverb alloc] init];
    [reverb loadFactoryPreset:AVAudioUnitReverbPresetMediumHall];
    reverb.wetDryMix = 60 * self.reverb;
    AVAudioMixerNode *widener = [[AVAudioMixerNode alloc] init], *sum = [[AVAudioMixerNode alloc] init];

    for (AVAudioNode *node in @[music, voice, equalizer, compressor, widener, reverb, sum, limiter]) [engine attachNode:node];
    [engine connect:music to:sum format:stereo];
    [engine connect:voice to:equalizer format:mono];
    [engine connect:equalizer to:compressor format:mono];
    [engine connect:compressor to:widener format:mono];
    [engine connect:widener to:reverb format:stereo];
    [engine connect:reverb to:sum format:stereo];
    // Both together may be too loud
    [engine connect:sum to:limiter format:stereo];
    [engine connect:limiter to:engine.mainMixerNode format:stereo];

    AudioUnitSetParameter(compressor.audioUnit, kDynamicsProcessorParam_Threshold, kAudioUnitScope_Global, 0, -20, 0);
    AudioUnitSetParameter(compressor.audioUnit, kDynamicsProcessorParam_HeadRoom, kAudioUnitScope_Global, 0, 8, 0);
    AudioUnitSetParameter(compressor.audioUnit, kDynamicsProcessorParam_AttackTime, kAudioUnitScope_Global, 0, 0.005, 0);
    AudioUnitSetParameter(compressor.audioUnit, kDynamicsProcessorParam_ReleaseTime, kAudioUnitScope_Global, 0, 0.12, 0);
    return reverb;
}

- (BOOL)playMixFrom:(NSTimeInterval)time {
    [self stop];
    if (![self hasMusic] || !self.voiceData) return NO;
    [YTMUMediaControl takeSessionWithOptions:0];
    self.pausedTime = time;
    self.playback = [self mixFrom:time];
    AVAudioEngine *engine = [[AVAudioEngine alloc] init];
    AVAudioUnitReverb *reverb;
    @try {
        reverb = [self connectMix:self.playback in:engine];
    } @catch (NSException *exception) {
        NSLog(@"[YTMusicUltimate] KTV: %@", exception);
        return NO;
    }
    if (![self startEngine:engine]) return NO;
    self.reverbNode = reverb;
    return YES;
}

- (void)updateMix {
    if (!self.reverbNode) return;
    Playback *state = &self.playback->_state;
    atomic_store(&state->musicLevel, self.musicLevel);
    atomic_store(&state->voiceLevel, self.voiceLevel * self.voiceGain);
    atomic_store(&state->voiceDelay, frameAt(self.voiceDelay));
    self.reverbNode.wetDryMix = 60 * self.reverb;
}

- (void)setMusicLevel:(float)musicLevel {
    _musicLevel = musicLevel;
    [self updateMix];
}

- (void)setVoiceLevel:(float)voiceLevel {
    _voiceLevel = voiceLevel;
    [self updateMix];
}

- (void)setReverb:(float)reverb {
    _reverb = reverb;
    [self updateMix];
}

- (void)setVoiceDelay:(NSTimeInterval)voiceDelay {
    _voiceDelay = voiceDelay;
    [self updateMix];
}

- (void)writeMixToURL:(NSURL *)url completion:(void (^)(BOOL))completion {
    if (![self hasMusic] || !self.voiceData) return completion(NO);
    YTMUKTVPlayback *playback = [self mixFrom:self.song.start];
    AVAudioEngine *engine = [[AVAudioEngine alloc] init];
    AVAudioFormat *format = [YTMUKTVEngine formatWithChannels:2];
    int64_t total = playback->_state.end - playback->_state.start;
    @try {
        NSError *error;
        if (![engine enableManualRenderingMode:AVAudioEngineManualRenderingModeOffline format:format maximumFrameCount:kOfflineFrames error:&error]) {
            NSLog(@"[YTMusicUltimate] KTV: %@", error);
            return completion(NO);
        }
        [self connectMix:playback in:engine];
        if (![engine startAndReturnError:&error]) {
            NSLog(@"[YTMusicUltimate] KTV: %@", error);
            return completion(NO);
        }
    } @catch (NSException *exception) {
        NSLog(@"[YTMusicUltimate] KTV: %@", exception);
        return completion(NO);
    }

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL isOK = [YTMUKTVEngine render:total framesOf:engine toURL:url];
        [engine stop];
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(isOK);
        });
    });
}

+ (BOOL)render:(int64_t)total framesOf:(AVAudioEngine *)engine toURL:(NSURL *)url {
    AVAudioFormat *format = engine.manualRenderingFormat;
    AVAudioPCMBuffer *buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:kOfflineFrames];
    NSError *error;
    AVAudioFile *file = [[AVAudioFile alloc] initForWriting:url settings:@{
        AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @(format.sampleRate), AVNumberOfChannelsKey: @(format.channelCount),
        AVLinearPCMBitDepthKey: @16, AVLinearPCMIsFloatKey: @NO, AVLinearPCMIsBigEndianKey: @NO
    } commonFormat:format.commonFormat interleaved:format.isInterleaved error:&error];
    if (!file || !buffer) return NO;
    int retries = 0;
    for (int64_t frames = 0; frames < total;) {
        @autoreleasepool {
            AVAudioEngineManualRenderingStatus status = [engine renderOffline:(AVAudioFrameCount)MIN(kOfflineFrames, total - frames) toBuffer:buffer error:&error];
            if (status == AVAudioEngineManualRenderingStatusCannotDoInCurrentContext && retries++ < 100) continue;
            if (status != AVAudioEngineManualRenderingStatusSuccess || ![file writeFromBuffer:buffer error:&error] || buffer.frameLength == 0) {
                NSLog(@"[YTMusicUltimate] KTV: %ld %@", (long)status, error);
                return NO;
            }
            frames += buffer.frameLength;
        }
    }
    return YES;
}

@end
