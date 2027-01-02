#import "YTMUAudioRoute.h"
#import "YTMUSoundLog.h"
#import <AVFoundation/AVFoundation.h>

// AirPlay usually gets the sound at the moment it is needed, so that each pause of the Wi-Fi is heard as noise.
// The sound of music apps can be sent many seconds in advance instead. The app only does that if its server says so.

static const CFTimeInterval kNoteInterval = 1; // The volume changes many times while the user slides

static NSMapTable<AVRouteDetector *, NSNumber *> *detectors; // Whether the app wants them to search, used with a lock

static BOOL isWanted(AVRouteDetector *detector) {
    @synchronized (detectors) {
        return [[detectors objectForKey:detector] boolValue];
    }
}

static void noteVolume(float volume) {
    static _Atomic double lastNote;
    double now = CACurrentMediaTime();
    if (now - lastNote < kNoteInterval) return;
    lastNote = now;
    YTMUSoundNote("volume", volume);
}

%group AirPlay
%hook MLAudioSession
- (BOOL)setAudioSessionCategory:(AVAudioSessionCategory)category mode:(AVAudioSessionMode)mode routeSharingPolicy:(AVAudioSessionRouteSharingPolicy)policy options:(AVAudioSessionCategoryOptions)options error:(NSError **)error {
    BOOL isMusic = policy == AVAudioSessionRouteSharingPolicyDefault && options == 0 && [category isEqualToString:AVAudioSessionCategoryPlayback];
    if (!isMusic) return %orig;
    BOOL didChange = %orig(category, mode, AVAudioSessionRouteSharingPolicyLongFormAudio, options, NULL);
    if (didChange) return YES;
    YTMUSoundNote("no long form", 0);
    return %orig;
}
%end

// The app adapts the song to the volume of the phone, which says nothing about the one of the TV. iOS may have
// to send what it has already sent again after this.
%hook HAMSampleBufferAudioTrackRenderer
- (void)systemOutputVolumeDidChangeFromVolume:(float)oldVolume toVolume:(float)newVolume {
    noteVolume(newVolume);
    if (!YTMUAudioRoute.isAirPlay) %orig;
}
%end

// Without lowering the vocals of online songs
%hook HAMSBARAudioTrackRenderer
- (void)systemOutputVolumeDidChangeFromVolume:(float)oldVolume toVolume:(float)newVolume {
    noteVolume(newVolume);
    if (!YTMUAudioRoute.isAirPlay) %orig;
}
%end

// The app never stops to search for other speakers and TVs, which also uses the Wi-Fi that the sound is sent
// with. The list that the user can open has its own search.
%hook AVRouteDetector
- (void)setRouteDetectionEnabled:(BOOL)isEnabled {
    @synchronized (detectors) {
        [detectors setObject:@(isEnabled) forKey:self];
    }
    %orig(isEnabled && !YTMUAudioRoute.isAirPlay);
}

- (BOOL)multipleRoutesDetected {
    return %orig || (YTMUAudioRoute.isAirPlay && isWanted(self));
}
%end
%end

%ctor {
    if (![[[NSUserDefaults standardUserDefaults] dictionaryForKey:@"YTMUltimate"][@"YTMUltimateIsEnabled"] boolValue]) return;
    detectors = [NSMapTable weakToStrongObjectsMapTable];
    %init(AirPlay);
    [[NSNotificationCenter defaultCenter] addObserverForName:YTMUAudioRouteDidChange object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *notification) {
        NSArray<AVRouteDetector *> *all;
        @synchronized (detectors) {
            all = detectors.keyEnumerator.allObjects;
        }
        for (AVRouteDetector *detector in all) detector.routeDetectionEnabled = isWanted(detector);
    }];
}
