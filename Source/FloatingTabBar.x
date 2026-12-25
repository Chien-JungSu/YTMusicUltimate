#import "YTMUGlass.h"

// The app has a floating tab bar with Liquid Glass, and its player and pages know about it. It is
// only turned off by the server.
%hook YTFloatingBarExperiment
+ (BOOL)enableFloatingBottomBar {
    return YTMUGlass.isTabBarEnabled ? YES : %orig;
}
%end

// What some parts of the app read instead
%hook YTColdConfigCrossPlatformCoreClientGlobalConfigImpl
- (BOOL)iosEnableFloatingBottomBar {
    return YTMUGlass.isTabBarEnabled ? YES : %orig;
}
%end
