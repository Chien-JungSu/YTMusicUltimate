#import "YTMUDelay.h"
#import "YTMUAudioRoute.h"
#import "YTMUAutoDownloader.h"
#import "YTMUDelayTones.h"
#import "YTMUMediaControl.h"
#import "YTMUOfflinePlayer.h"
#import "YTMUSoundLog.h"
#import <stdatomic.h>

NSNotificationName const YTMUDelayDidChange = @"YTMUDelayDidChange";

static NSString *const kSettingsKey = @"YTMUltimateDelays";
static const NSTimeInterval kLowest = -1, kHighest = 3;
static const NSTimeInterval kConnectTime = 6; // The device may have to connect again for the other kind of session
static const NSTimeInterval kInterval = 0.05;
static const NSTimeInterval kSteadyTime = 1.5; // Of the tones, until the clock of the player is right
static const double kMaxClockChange = 0.03;
static const double kSampleRate = 44100;

static double secondsOfHostTime(uint64_t hostTime) {
    return [AVAudioTime secondsForHostTime:hostTime];
}

@interface YTMUDelayMeter : NSObject
@property (nonatomic, copy) void (^progress)(float progress);
@property (nonatomic, copy) void (^completion)(YTMUDelayResult result, NSTimeInterval delay);
- (void)start;
- (void)stop;
@end

static YTMUDelayMeter *currentMeter;

@implementation YTMUDelayMeter {
    NSString *_device, *_deviceName;
    NSURL *_url;
    AVPlayer *_player;
    AVAudioEngine *_engine;
    NSTimer *_timer;
    CFTimeInterval _startDate;
    BOOL _wasOfflinePlaying, _wasAppPlaying, _didTakeSession, _isStarted, _isStopped;

    NSMutableData *_recording;
    double _rate;
    _Atomic size_t _recordedCount;
    _Atomic double _recordingStart; // Seconds of the host clock, 0 before anything was recorded
    NSMutableArray<NSNumber *> *_clocks; // When the tones started according to the player
}

- (void)start {
    _isStarted = YES;
    _clocks = [NSMutableArray array];
    _device = YTMUAudioRoute.deviceID;
    _deviceName = YTMUAudioRoute.deviceName;
    _startDate = CACurrentMediaTime();

    // First, so that pausing the app's player doesn't deactivate the session
    _wasOfflinePlaying = [YTMUOfflinePlayer sharedInstance].isPlaying;
    _wasAppPlaying = [YTMUAutoDownloader sharedInstance].isAppPlaying;
    _didTakeSession = !YTMUMediaControl.isSessionTaken;
    [YTMUMediaControl takeSessionForRecordingWithOptions:AVAudioSessionCategoryOptionAllowAirPlay | AVAudioSessionCategoryOptionAllowBluetoothA2DP];
    AVAudioSession *session = [AVAudioSession sharedInstance];
    for (AVAudioSessionPortDescription *port in session.availableInputs) {
        if ([port.portType isEqualToString:AVAudioSessionPortBuiltInMic]) [session setPreferredInput:port error:nil];
    }
    [self pauseOthers];

    _url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"YTMUDelay.caf"]];
    if (![self writeTones]) return [self endWithResult:YTMUDelayFailed delay:0];
    __weak YTMUDelayMeter *weakSelf = self;
    _timer = [NSTimer scheduledTimerWithTimeInterval:kInterval repeats:YES block:^(NSTimer *timer) {
        if (!weakSelf) return [timer invalidate];
        [weakSelf update];
    }];
}

- (void)pauseOthers {
    YTMUOfflinePlayer *offlinePlayer = [YTMUOfflinePlayer sharedInstance];
    YTMUAutoDownloader *app = [YTMUAutoDownloader sharedInstance];
    if (offlinePlayer.isPlaying) [offlinePlayer pause];
    if (app.isAppPlaying) [app pauseApp];
}

- (BOOL)writeTones {
    AVAudioFormat *format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:kSampleRate channels:1];
    AVAudioFrameCount count = (AVAudioFrameCount)YTMUTonesCount(kSampleRate);
    AVAudioPCMBuffer *buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:count];
    if (!buffer) return NO;
    buffer.frameLength = count;
    YTMUTonesMake(buffer.floatChannelData[0], kSampleRate);
    [[NSFileManager defaultManager] removeItemAtURL:_url error:nil];
    AVAudioFile *file = [[AVAudioFile alloc] initForWriting:_url settings:@{AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @(kSampleRate), AVNumberOfChannelsKey: @1, AVLinearPCMBitDepthKey: @16} error:nil];
    return [file writeFromBuffer:buffer error:nil];
}

- (BOOL)isOnDevice {
    for (AVAudioSessionPortDescription *port in [AVAudioSession sharedInstance].currentRoute.outputs) {
        if ([port.UID isEqualToString:_device] || [port.portName isEqualToString:_deviceName]) return YES;
    }
    return NO;
}

- (void)update {
    [self pauseOthers];
    if (!_player) {
        if (CACurrentMediaTime() - _startDate > kConnectTime) return [self endWithResult:YTMUDelayFailed delay:0];
        if ([self isOnDevice] && ![self startRecording]) [self endWithResult:YTMUDelayFailed delay:0];
        return;
    }

    double time = CMTimeGetSeconds(_player.currentTime), end = YTMUTonesEnd();
    BOOL isLate = CACurrentMediaTime() - _startDate > kConnectTime + end + 10;
    if (isLate || _player.currentItem.status == AVPlayerItemStatusFailed || !_engine.isRunning || ![self isOnDevice]) return [self endWithResult:YTMUDelayFailed delay:0];
    if (!isfinite(time)) return;
    if (self.progress) self.progress(MIN(1, MAX(0, time / end)));
    CMTimebaseRef timebase = _player.currentItem.timebase;
    if (time > kSteadyTime && timebase && CMTimebaseGetRate(timebase) > 0) {
        double clock = CMTimeGetSeconds(CMSyncConvertTime(kCMTimeZero, timebase, CMClockGetHostTimeClock()));
        if (isfinite(clock)) [_clocks addObject:@(clock)];
    }
    if (time >= end) [self findTones];
}

- (BOOL)startRecording {
    _engine = [[AVAudioEngine alloc] init];
    @try {
        AVAudioInputNode *input = _engine.inputNode;
        AVAudioFormat *format = [input outputFormatForBus:0];
        if (format.sampleRate <= 0 || format.channelCount == 0) return NO;
        _rate = format.sampleRate;
        size_t capacity = (size_t)((kConnectTime + YTMUTonesEnd() + 15) * _rate);
        _recording = [NSMutableData dataWithLength:capacity * sizeof(float)];
        if (!_recording) return NO;
        float *samples = _recording.mutableBytes;
        __block AVAudioFramePosition firstPosition = 0;
        [input installTapOnBus:0 bufferSize:4096 format:format block:^(AVAudioPCMBuffer *buffer, AVAudioTime *when) {
            if (!buffer.floatChannelData || !when.isHostTimeValid || !when.isSampleTimeValid) return;
            if (self->_recordingStart == 0) {
                firstPosition = when.sampleTime;
                self->_recordingStart = secondsOfHostTime(when.hostTime);
            }
            // Something may be missing in between
            AVAudioFramePosition position = when.sampleTime - firstPosition;
            if (position < 0 || position + buffer.frameLength > (AVAudioFramePosition)capacity) return;
            memcpy(samples + position, buffer.floatChannelData[0], buffer.frameLength * sizeof(float));
            self->_recordedCount = position + buffer.frameLength;
        }];
        [_engine prepare];
        NSError *error;
        if (![_engine startAndReturnError:&error]) {
            NSLog(@"[YTMusicUltimate] Delay: %@", error);
            return NO;
        }
    } @catch (NSException *exception) {
        NSLog(@"[YTMusicUltimate] Delay: %@", exception);
        return NO;
    }

    _player = [AVPlayer playerWithURL:_url];
    _player.allowsExternalPlayback = NO; // The TV would play the file itself
    _player.automaticallyWaitsToMinimizeStalling = NO;
    [_player play];
    return YES;
}

- (void)findTones {
    double inputLatency = [AVAudioSession sharedInstance].inputLatency;
    [self stopAudio];
    NSArray<NSNumber *> *clocks = [_clocks sortedArrayUsingSelector:@selector(compare:)];
    double recordingStart = _recordingStart;
    if (clocks.count == 0 || recordingStart == 0) return [self endWithResult:YTMUDelayFailed delay:0];
    double clock = clocks[clocks.count / 2].doubleValue, change = clocks[clocks.count * 9 / 10].doubleValue - clocks[clocks.count / 10].doubleValue;
    YTMUSoundNote("clock change", change);
    if (change > kMaxClockChange) return [self endWithResult:YTMUDelayFailed delay:0];

    NSData *recording = _recording;
    size_t count = _recordedCount;
    double rate = _rate, start = clock - (recordingStart - inputLatency);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        double delay = 0;
        BOOL isFound = YTMUTonesFind(recording.bytes, count, rate, start, &delay);
        dispatch_async(dispatch_get_main_queue(), ^{
            [self endWithResult:isFound ? YTMUDelayMeasured : YTMUDelayNotHeard delay:delay];
        });
    });
}

- (void)stopAudio {
    [_timer invalidate];
    _timer = nil;
    [_player pause];
    [_engine.inputNode removeTapOnBus:0]; // It also keeps self
    [_engine stop];
}

- (void)stop {
    if (!_isStarted || _isStopped) return;
    _isStopped = YES;
    if (_engine) [self stopAudio];
    [_timer invalidate];
    _player = nil;
    _engine = nil;
    if (_url) [[NSFileManager defaultManager] removeItemAtURL:_url error:nil];
    [[AVAudioSession sharedInstance] setPreferredInput:nil error:nil];
    if (_didTakeSession) [YTMUMediaControl returnSession];
    else [YTMUMediaControl takeSessionWithOptions:0]; // Of the offline player, not for recording anymore
    if (_wasOfflinePlaying) [[YTMUOfflinePlayer sharedInstance] play];
    else if (_wasAppPlaying) [[YTMUAutoDownloader sharedInstance] resumeApp];
}

- (void)endWithResult:(YTMUDelayResult)result delay:(NSTimeInterval)delay {
    if (_isStopped) return;
    [self stop];
    YTMUSoundNote(result == YTMUDelayMeasured ? "delay" : "no delay", result == YTMUDelayMeasured ? delay : result);
    if (currentMeter == self) currentMeter = nil;
    if (self.completion) self.completion(result, delay);
}

@end

@implementation YTMUDelay

+ (void)initialize {
    if (self != [YTMUDelay class]) return;
    [[NSNotificationCenter defaultCenter] addObserverForName:YTMUAudioRouteDidChange object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *notification) {
        [[NSNotificationCenter defaultCenter] postNotificationName:YTMUDelayDidChange object:nil];
    }];
}

+ (NSString *)deviceName {
    return YTMUAudioRoute.deviceName;
}

+ (NSTimeInterval)delay {
    NSString *device = YTMUAudioRoute.deviceID;
    return device ? [[[NSUserDefaults standardUserDefaults] dictionaryForKey:kSettingsKey][device] doubleValue] : 0;
}

+ (void)setDelay:(NSTimeInterval)delay {
    NSString *device = YTMUAudioRoute.deviceID;
    if (!device) return;
    delay = round(MAX(kLowest, MIN(kHighest, delay)) * 100) / 100;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary *settings = [NSMutableDictionary dictionaryWithDictionary:[defaults dictionaryForKey:kSettingsKey]];
    settings[device] = delay != 0 ? @(delay) : nil;
    [defaults setObject:settings forKey:kSettingsKey];
    [[NSNotificationCenter defaultCenter] postNotificationName:YTMUDelayDidChange object:nil];
}

+ (void)measureWithProgress:(void (^)(float))progress completion:(void (^)(YTMUDelayResult, NSTimeInterval))completion {
    [self cancel];
    YTMUDelayMeter *meter = [[YTMUDelayMeter alloc] init];
    meter.progress = progress;
    meter.completion = completion;
    currentMeter = meter;
    [[AVAudioSession sharedInstance] requestRecordPermission:^(BOOL isGranted) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (currentMeter != meter) return;
            if (isGranted) return [meter start];
            currentMeter = nil;
            completion(YTMUDelayNoMicrophone, 0);
        });
    }];
}

+ (void)cancel {
    YTMUDelayMeter *meter = currentMeter;
    currentMeter = nil;
    meter.completion = nil;
    [meter stop];
}

@end
