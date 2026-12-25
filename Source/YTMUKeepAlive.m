#import "YTMUKeepAlive.h"
#import "YTMUMediaControl.h"

static AVAudioPlayer *silencePlayer;
static NSTimer *watchdog;

// One second of 16 bit mono samples at 8 kHz, all zero
static NSData *silentWAV() {
    const uint32_t sampleRate = 8000, dataSize = sampleRate * 2;
    struct __attribute__((packed)) {
        char riff[4]; uint32_t riffSize; char wave[4];
        char fmt[4]; uint32_t fmtSize; uint16_t format, channels; uint32_t rate, byteRate; uint16_t blockAlign, bits;
        char data[4]; uint32_t dataSize;
    } header = {
        {'R', 'I', 'F', 'F'}, 36 + dataSize, {'W', 'A', 'V', 'E'},
        {'f', 'm', 't', ' '}, 16, 1, 1, sampleRate, sampleRate * 2, 2, 16,
        {'d', 'a', 't', 'a'}, dataSize
    };

    NSMutableData *wav = [NSMutableData dataWithBytes:&header length:sizeof(header)];
    [wav increaseLengthBy:dataSize];
    return wav;
}

@implementation YTMUKeepAlive

+ (void)start {
    if (watchdog) return;

    if (!silencePlayer) {
        silencePlayer = [[AVAudioPlayer alloc] initWithData:silentWAV() error:nil];
        silencePlayer.numberOfLoops = -1;
    }
    [self play];

    // Phone calls and media service resets stop it
    watchdog = [NSTimer scheduledTimerWithTimeInterval:5 repeats:YES block:^(NSTimer *timer) {
        if (!silencePlayer.isPlaying) [self play];
    }];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(didInterrupt:) name:AVAudioSessionInterruptionNotification object:nil];
}

+ (void)play {
    [YTMUMediaControl takeSessionWithOptions:AVAudioSessionCategoryOptionMixWithOthers];
    [silencePlayer play];
}

+ (void)didInterrupt:(NSNotification *)notification {
    if ([notification.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue] != AVAudioSessionInterruptionTypeEnded) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (watchdog) [self play];
    });
}

+ (void)stop {
    if (!watchdog) return;

    [[NSNotificationCenter defaultCenter] removeObserver:self name:AVAudioSessionInterruptionNotification object:nil];
    [watchdog invalidate];
    watchdog = nil;
    [silencePlayer stop];
    [YTMUMediaControl returnSession];
}

@end
