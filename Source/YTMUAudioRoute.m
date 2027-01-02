#import "YTMUAudioRoute.h"
#import "YTMUSoundLog.h"
#import <AVFoundation/AVFoundation.h>
#import <stdatomic.h>

// AirPlay and CarPlay get the sound over the network and keep about two seconds of it. What comes later is
// not heard at all.
static const double kStreamedLatency = 2;
static const double kStreamedReserve = 4;
static const double kBluetoothReserve = 0.1;
static const double kMaxAge = 2; // iOS may only know the latency once it plays

static _Atomic bool isAirPlay;
static _Atomic double lead;
static _Atomic double lastUpdate;

static double leadOfPort(AVAudioSessionPort port, double latency) {
    latency = MAX(latency, 0);
    NSArray<AVAudioSessionPort> *bluetooth = @[AVAudioSessionPortBluetoothA2DP, AVAudioSessionPortBluetoothLE, AVAudioSessionPortBluetoothHFP];
    if ([bluetooth containsObject:port]) return 1.5 * latency + kBluetoothReserve;
    NSArray<AVAudioSessionPort> *direct = @[AVAudioSessionPortBuiltInSpeaker, AVAudioSessionPortBuiltInReceiver, AVAudioSessionPortHeadphones, AVAudioSessionPortLineOut, AVAudioSessionPortUSBAudio];
    if ([direct containsObject:port]) return latency;
    return MAX(latency, kStreamedLatency) + kStreamedReserve;
}

static void update(void) {
    lastUpdate = NSProcessInfo.processInfo.systemUptime;
    AVAudioSession *session = [AVAudioSession sharedInstance];
    double latency = session.outputLatency, newLead = latency;
    BOOL usesAirPlay = NO;
    for (AVAudioSessionPortDescription *port in session.currentRoute.outputs) {
        newLead = MAX(newLead, leadOfPort(port.portType, latency));
        if ([port.portType isEqualToString:AVAudioSessionPortAirPlay]) usesAirPlay = YES;
    }
    if (fabs(newLead - lead) > 0.05) YTMUSoundNote(usesAirPlay ? "airplay" : "route", newLead);
    lead = newLead;
    isAirPlay = usesAirPlay;
}

@implementation YTMUAudioRoute

+ (void)updateIfNeeded {
    static dispatch_queue_t queue;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        queue = dispatch_queue_create("YTMUAudioRoute", DISPATCH_QUEUE_SERIAL);
        [[NSNotificationCenter defaultCenter] addObserverForName:AVAudioSessionRouteChangeNotification object:nil queue:nil usingBlock:^(NSNotification *notification) {
            dispatch_async(queue, ^{
                update();
            });
        }];
    });
    double now = NSProcessInfo.processInfo.systemUptime, last = lastUpdate;
    if (now - last < kMaxAge || !atomic_compare_exchange_strong(&lastUpdate, &last, now)) return;
    dispatch_async(queue, ^{
        update();
    });
}

+ (BOOL)isAirPlay {
    [self updateIfNeeded];
    return isAirPlay;
}

+ (double)lead {
    [self updateIfNeeded];
    return lead;
}

@end
