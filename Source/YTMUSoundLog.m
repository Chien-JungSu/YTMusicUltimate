#import "YTMUSoundLog.h"
#import <stdatomic.h>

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

void YTMUSoundNote(const char *event, double value) {
    Note *note = &notes[atomic_fetch_add(&noteCount, 1) % kCapacity];
    atomic_store(&note->event, NULL);
    note->time = CFAbsoluteTimeGetCurrent();
    note->value = value;
    atomic_store(&note->event, event);
}

NSString *YTMUSoundLog(void) {
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.dateFormat = @"HH:mm:ss.SSS";
    unsigned int count = noteCount;
    NSMutableArray<NSString *> *lines = [NSMutableArray arrayWithObject:[NSString stringWithFormat:@"YTMusicUltimate %@, iOS %@, %@", @(OS_STRINGIFY(TWEAK_VERSION)), [NSProcessInfo processInfo].operatingSystemVersionString, [formatter stringFromDate:[NSDate date]]]];
    [lines addObject:[NSString stringWithFormat:@"heat %d, low power %d", (int)[NSProcessInfo processInfo].thermalState, [NSProcessInfo processInfo].lowPowerModeEnabled]];
    for (unsigned int i = count > kCapacity ? count - kCapacity : 0; i < count; i++) {
        Note *note = &notes[i % kCapacity];
        const char *event = atomic_load(&note->event);
        if (!event) continue;
        [lines addObject:[NSString stringWithFormat:@"%@ %s %.4g", [formatter stringFromDate:[NSDate dateWithTimeIntervalSinceReferenceDate:note->time]], event, note->value]];
    }
    return [lines componentsJoinedByString:@"\n"];
}
