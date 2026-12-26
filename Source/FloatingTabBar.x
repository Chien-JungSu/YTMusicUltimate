#import "YTMUGlass.h"
#import "YTMUTabBar.h"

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

// The system's tab bar is a bit higher than the app's
static double heightOfBar(double height) {
    return YTMUGlass.isTabBarEnabled ? MAX(height, 58) : height; // The app adds 4
}

%hook YTMLayoutStyle
- (double)pivotBarHeight {
    return heightOfBar(%orig);
}
%end

%hook YTFloatingPivotBarView
- (void)layoutSubviews {
    %orig;
    if (YTMUGlass.isTabBarEnabled) [YTMUTabBar updateInPivotBar:(UIView *)self];
}

- (void)setRenderer:(id)renderer {
    %orig;
    [(UIView *)self setNeedsLayout];
}

- (void)selectItemWithPivotIdentifier:(NSString *)identifier {
    %orig;
    if (YTMUGlass.isTabBarEnabled) [YTMUTabBar updateInPivotBar:(UIView *)self];
}

- (void)setPivotBarItemStyle:(int)style pivotIdentifier:(NSString *)identifier {
    %orig;
    [(UIView *)self setNeedsLayout];
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return %orig || [YTMUTabBar pivotBar:(UIView *)self containsPoint:point];
}
%end
