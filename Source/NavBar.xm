#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "YTMULibraryChips.h"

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

@interface YTIElementRenderer : NSObject
@property (nonatomic, copy, readwrite) NSData *trackingParams;
- (instancetype)initWithElementData:(NSData *)data;
- (NSData *)elementData;
@end

@interface YTIChipCloudSupportedRenderers : NSObject
- (NSData *)data;
@end

@interface YTIChipCloudRenderer : NSObject
@property (nonatomic, strong, readwrite) NSMutableArray<YTIChipCloudSupportedRenderers *> *chipsArray;
@end

@interface YTICommand : NSObject
+ (YTICommand *)ytm_musicLibraryLandingNavigationEndpoint;
- (NSData *)data;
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

// The downloads are on the account page, too. The app would crash without a button, so it is removed afterwards.
static __weak UIView *accountDownloadsButton;

%hook YTMAvatarAccountViewController
- (UIView *)offlineButton {
    UIView *button = %orig;
    accountDownloadsButton = button;
    return button;
}

- (NSArray *)accountUpperButtons {
    NSArray *buttons = %orig;
    UIView *button = accountDownloadsButton;
    if (!hidesFilterButton() || !button || ![buttons containsObject:button]) return buttons;
    NSMutableArray *otherButtons = [buttons mutableCopy];
    [otherButtons removeObjectIdenticalTo:button];
    return otherButtons;
}
%end

// The server sends chips as well, one of them for the downloads
%hook YTMSubheaderElementsView
- (void)setEntry:(YTIElementRenderer *)entry {
    if (hidesFilterButton() && [entry isKindOfClass:%c(YTIElementRenderer)]) {
        NSData *data = [entry elementData];
        NSData *newData = [data isKindOfClass:[NSData class]] ? [YTMULibraryChips withoutDownloads:data] : nil;
        if (newData) {
            YTIElementRenderer *newEntry = [[%c(YTIElementRenderer) alloc] initWithElementData:newData];
            newEntry.trackingParams = entry.trackingParams;
            if (newEntry) entry = newEntry;
        }
    }
    %orig(entry);
}
%end

%hook YTMChipCloudView
- (void)setEntry:(YTIChipCloudRenderer *)entry {
    if (hidesFilterButton() && [entry isKindOfClass:%c(YTIChipCloudRenderer)]) {
        NSIndexSet *downloads = [entry.chipsArray indexesOfObjectsPassingTest:^BOOL(YTIChipCloudSupportedRenderers *chip, NSUInteger index, BOOL *stop) {
            return [YTMULibraryChips isDownloads:[chip data]];
        }];
        // All of them are if this is the page of the downloads itself
        if (downloads.count > 0 && downloads.count < entry.chipsArray.count) [entry.chipsArray removeObjectsAtIndexes:downloads];
    }
    %orig;
}
%end

// The app opens the library where it was left, without the chip there would be no way back
%hook YTMPivotBarViewController
- (id)libraryLaunchNavigationCommandFromFallbackCommand:(id)fallback {
    YTICommand *command = %orig;
    if (!hidesFilterButton() || ![command isKindOfClass:%c(YTICommand)] || ![YTMULibraryChips isDownloads:[command data]]) return command;
    return [%c(YTICommand) ytm_musicLibraryLandingNavigationEndpoint] ?: command;
}
%end
