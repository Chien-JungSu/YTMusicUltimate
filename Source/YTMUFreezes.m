#import "YTMUFreezes.h"
#import "YTMUSoundLog.h"
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <mach/mach.h>
#import <os/lock.h>
#import <pthread.h>
#import <stdatomic.h>

static const double kFreezeTime = 0.35;
static const double kLongTime = 1;
static const int64_t kStartTime = 10 * NSEC_PER_SEC; // The launch always takes long
static const uint64_t kInterval = 200 * NSEC_PER_MSEC;

enum {
    kMaxFrames = 40,
    kMaxFreezes = 8
};

typedef struct {
    CFAbsoluteTime date;
    int count;
    uintptr_t addresses[kMaxFrames];
} Freeze;

static _Atomic double busyDate; // When the main thread began what it does now, 0 while it waits
static _Atomic double frozenDate; // The same of the last one that took too long
static thread_t mainThread;
static dispatch_source_t timer;
static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
static Freeze freezes[kMaxFreezes];
static unsigned int freezeCount;

#if defined(__arm64__)
// Nothing may be allocated here, the main thread could have the lock for that
static int readStack(uintptr_t *addresses) {
    if (thread_suspend(mainThread) != KERN_SUCCESS) return 0;
    arm_thread_state64_t state;
    mach_msg_type_number_t size = ARM_THREAD_STATE64_COUNT;
    int count = 0;
    if (thread_get_state(mainThread, ARM_THREAD_STATE64, (thread_state_t)&state, &size) == KERN_SUCCESS) {
        addresses[count++] = arm_thread_state64_get_pc(state);
        addresses[count++] = arm_thread_state64_get_lr(state);
        uintptr_t frame = arm_thread_state64_get_fp(state);
        while (count < kMaxFrames && frame != 0 && frame % 8 == 0) {
            uintptr_t next[2]; // The frame and the address of the caller
            vm_size_t readSize = 0;
            if (vm_read_overwrite(mach_task_self(), frame, sizeof(next), (vm_address_t)next, &readSize) != KERN_SUCCESS || readSize != sizeof(next)) break;
            if (next[1] == 0) break;
            addresses[count++] = next[1];
            if (next[0] <= frame) break; // They only get higher
            frame = next[0];
        }
    }
    thread_resume(mainThread);
    return count;
}
#else
static int readStack(uintptr_t *addresses) {
    return 0;
}
#endif

static void look(void) {
    double date = busyDate, now = CFAbsoluteTimeGetCurrent();
    if (date == 0 || now - date < kFreezeTime || date == frozenDate) return;
    Freeze freeze = {.date = now};
    freeze.count = readStack(freeze.addresses);
    if (busyDate != date) return; // It just went on
    frozenDate = date;
    os_unfair_lock_lock(&lock);
    freezes[freezeCount++ % kMaxFreezes] = freeze;
    os_unfair_lock_unlock(&lock);
}

static void didStep(CFRunLoopActivity activity) {
    double last = atomic_exchange(&busyDate, activity == kCFRunLoopBeforeWaiting ? 0 : CFAbsoluteTimeGetCurrent());
    if (last == 0 || last != frozenDate) return;
    double time = CFAbsoluteTimeGetCurrent() - last;
    if (time > kLongTime) YTMUSoundTrouble("freeze", time);
    else YTMUSoundNote("freeze", time);
}

static void setActive(BOOL isActive) {
    static BOOL wasActive;
    if (isActive == wasActive) return;
    wasActive = isActive;
    busyDate = 0;
    if (isActive) dispatch_resume(timer);
    else dispatch_suspend(timer);
}

static void start(void) {
    mainThread = pthread_mach_thread_np(pthread_self());
    dispatch_queue_t queue = dispatch_queue_create("YTMUFreezes", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, kInterval, kInterval / 4);
    dispatch_source_set_event_handler(timer, ^{
        look();
    });

    // Before and after everything else, so that the time of other observers counts as well
    CFRunLoopActivity steps = kCFRunLoopAfterWaiting | kCFRunLoopBeforeTimers | kCFRunLoopBeforeSources;
    void (^observe)(CFRunLoopObserverRef, CFRunLoopActivity) = ^(CFRunLoopObserverRef observer, CFRunLoopActivity activity) {
        didStep(activity);
    };
    CFRunLoopObserverRef first = CFRunLoopObserverCreateWithHandler(NULL, steps, true, LONG_MIN, observe);
    CFRunLoopObserverRef last = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting, true, LONG_MAX, observe);
    for (id observer in @[(__bridge id)first, (__bridge id)last]) CFRunLoopAddObserver(CFRunLoopGetMain(), (__bridge CFRunLoopObserverRef)observer, kCFRunLoopCommonModes);
    CFRelease(first);
    CFRelease(last);

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil usingBlock:^(NSNotification *notification) {
        setActive(YES);
    }];
    [center addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil usingBlock:^(NSNotification *notification) {
        setActive(NO);
    }];
    setActive([UIApplication sharedApplication].applicationState == UIApplicationStateActive);
}

__attribute__((constructor)) static void startLater(void) {
    NSDictionary *settings = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"YTMUltimate"];
    if (![settings[@"YTMUltimateIsEnabled"] boolValue]) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kStartTime), dispatch_get_main_queue(), ^{
        start();
    });
}

NSArray<NSString *> *YTMUFreezes(void) {
    os_unfair_lock_lock(&lock);
    unsigned int count = freezeCount;
    Freeze copies[kMaxFreezes];
    memcpy(copies, freezes, sizeof(copies));
    os_unfair_lock_unlock(&lock);

    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.dateFormat = @"HH:mm:ss.SSS";
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (unsigned int i = count > kMaxFreezes ? count - kMaxFreezes : 0; i < count; i++) {
        Freeze *freeze = &copies[i % kMaxFreezes];
        NSMutableArray<NSString *> *frames = [NSMutableArray array];
        for (int j = 0; j < freeze->count; j++) {
            uintptr_t address = freeze->addresses[j] & 0x7fffffffffULL; // Without a signature
            Dl_info info;
            if (!dladdr((void *)address, &info) || !info.dli_fname) {
                [frames addObject:@"?"];
                continue;
            }
            NSString *name = @(info.dli_fname).lastPathComponent;
            [frames addObject:[NSString stringWithFormat:@"%@+%lx", name, (unsigned long)(address - (uintptr_t)info.dli_fbase)]];
        }
        [lines addObject:[NSString stringWithFormat:@"%@ frozen at %@", [formatter stringFromDate:[NSDate dateWithTimeIntervalSinceReferenceDate:freeze->date]], [frames componentsJoinedByString:@" "]]];
    }
    return lines;
}
