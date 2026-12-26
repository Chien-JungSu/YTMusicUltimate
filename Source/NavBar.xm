#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

static BOOL YTMU(NSString *key) {
    NSDictionary *YTMUltimateDict = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"YTMUltimate"];
    return [YTMUltimateDict[key] boolValue];
}

@interface YTMNavigationBarView : UIView
- (id)appHeaderRenderer;
- (NSUInteger)leftButtonsCount;
- (void)setMusicLogoVisible:(BOOL)isVisible;
- (void)ytmu_showLogo;
@end

@interface QTMButton : UIButton
@property (nonatomic, copy, readwrite) NSString *accessibilityIdentifier;
@end

%hook QTMButton
- (void)layoutSubviews {
    %orig;
    if (YTMU(@"YTMUltimateIsEnabled") && YTMU(@"hideHistoryButton")) {
        if ([self.accessibilityIdentifier isEqualToString:@"id.navigation.history.button"]) {
            self.hidden = YES;
        }
    }
    if (YTMU(@"YTMUltimateIsEnabled") && YTMU(@"hideCastButton")) {
        if ([self.accessibilityIdentifier isEqualToString:@"id.mdx.playbackroute.button"]) {
            self.hidden = YES;
        }
    }
}
%end

static BOOL hidesFilterButton() {
    return YTMU(@"YTMUltimateIsEnabled") && YTMU(@"hideFilterButton");
}

// The Library/Downloads button. It must not be added at all, the app adds and lays it out again otherwise.
%hook YTMNavigationBarView
- (NSArray *)addSortFilterLeftButtonForRenderer:(id)renderer asHeader:(BOOL)isHeader {
    return hidesFilterButton() ? @[] : %orig;
}

- (void)setLeftButtonsFromAppHeaderRenderer {
    %orig;
    [self ytmu_showLogo];
}

- (void)setLibraryAccountSwitcherLeftButton {
    %orig;
    [self ytmu_showLogo];
}

// The app hides it for the button
%new
- (void)ytmu_showLogo {
    if (hidesFilterButton() && self.appHeaderRenderer && self.leftButtonsCount == 0) [self setMusicLogoVisible:YES];
}
%end

// Newer versions of the library also have it as chips above the songs. Without them it is the button again.
%hook YTColdConfigMusicClientConfigImpl
- (BOOL)enableLibraryContentSourceChipsClientChanges {
    return hidesFilterButton() ? NO : %orig;
}
%end
