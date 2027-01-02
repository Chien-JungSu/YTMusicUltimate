#import "YTMUSoundLog.h"
#import "YTMUAudioRoute.h"
#import "YTMUFreezes.h"
#import "YTMUTV.h"
#import <AVFoundation/AVFoundation.h>
#import <stdatomic.h>
#import <sys/resource.h>

enum {
    kCapacity = 256
};

typedef struct {
    _Atomic(const char *) event; // The last one that is written
    CFAbsoluteTime time;
    double value;
} Note;

static Note notes[kCapacity];
static _Atomic unsigned int noteCount;
static const CFTimeInterval kTroubleTime = 600;
static _Atomic CFAbsoluteTime lastTrouble;

void YTMUSoundNote(const char *event, double value) {
    Note *note = &notes[atomic_fetch_add(&noteCount, 1) % kCapacity];
    atomic_store(&note->event, NULL);
    note->time = CFAbsoluteTimeGetCurrent();
    note->value = value;
    atomic_store(&note->event, event);
}

void YTMUSoundTrouble(const char *event, double value) {
    lastTrouble = CFAbsoluteTimeGetCurrent();
    YTMUSoundNote(event, value);
}

BOOL YTMUSoundHadTrouble(void) {
    return fabs(CFAbsoluteTimeGetCurrent() - lastTrouble) < kTroubleTime;
}

static double seconds(struct timeval time) {
    return time.tv_sec + time.tv_usec / 1e6;
}

void YTMUSoundNoteLoad(void) {
    static _Atomic double lastUse, lastDate;
    struct rusage usage;
    if (getrusage(RUSAGE_SELF, &usage) != 0) return;
    double use = seconds(usage.ru_utime) + seconds(usage.ru_stime), date = CFAbsoluteTimeGetCurrent();
    double time = date - atomic_exchange(&lastDate, date), used = use - atomic_exchange(&lastUse, use);
    if (time > 0 && time < 600) YTMUSoundNote("cpu", used / time);
}

NSString *YTMUSoundLog(void) {
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.dateFormat = @"HH:mm:ss.SSS";
    unsigned int count = noteCount;
    NSMutableArray<NSString *> *lines = [NSMutableArray arrayWithObject:[NSString stringWithFormat:@"YTMusicUltimate %@, iOS %@, %@", @(OS_STRINGIFY(TWEAK_VERSION)), [NSProcessInfo processInfo].operatingSystemVersionString, [formatter stringFromDate:[NSDate date]]]];
    AVAudioSession *session = [AVAudioSession sharedInstance];
    [lines addObject:[NSString stringWithFormat:@"heat %d, low power %d, airplay %d, tv %d, long form %d, latency %.2f", (int)[NSProcessInfo processInfo].thermalState, [NSProcessInfo processInfo].lowPowerModeEnabled, YTMUAudioRoute.isAirPlay, YTMUTV.isShown, session.routeSharingPolicy == AVAudioSessionRouteSharingPolicyLongFormAudio, session.outputLatency]];
    for (unsigned int i = count > kCapacity ? count - kCapacity : 0; i < count; i++) {
        Note *note = &notes[i % kCapacity];
        const char *event = atomic_load(&note->event);
        if (!event) continue;
        [lines addObject:[NSString stringWithFormat:@"%@ %s %.4g", [formatter stringFromDate:[NSDate dateWithTimeIntervalSinceReferenceDate:note->time]], event, note->value]];
    }
    [lines addObjectsFromArray:YTMUFreezes()];
    return [lines componentsJoinedByString:@"\n"];
}
