#import "Headers/YTMBrowseViewController.h"
#import "Headers/YTPivotBarView.h"
#import "Headers/YTIPivotBarSupportedRenderers.h"
#import "Headers/YTAssetLoader.h"
#import "Prefs/YTMDownloads.h"

static BOOL YTMU(NSString *key) {
    NSDictionary *YTMUltimateDict = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"YTMUltimate"];
    return [YTMUltimateDict[key] boolValue];
}

%hook YTMPivotBarItemStyle
- (UIImage *)pivotBarItemIconImageWithIconType:(int)type color:(UIColor *)color useNewIcons:(BOOL)isNew selected:(BOOL)isSelected {
    if (type == 1 || type == 2) {
        NSString *imageName = isSelected ? @"icons/downloads_selected" : @"icons/downloads";
        if (type == 2) imageName = isSelected ? @"icons/downloads_cairo_selected" : @"icons/downloads_cairo";

        YTAssetLoader *al = [[%c(YTAssetLoader) alloc] initWithBundle:NSBundle.ytmu_defaultBundle];
        return [al imageNamed:imageName];
    }

    return %orig;
}
%end

// https://gist.github.com/BandarHL/dce564ab717bed93d479fe849d654c75
static void addDownloadsTab(YTIPivotBarRenderer *renderer) {
    for (YTIPivotBarSupportedRenderers *item in renderer.itemsArray) {
        if ([item.pivotBarItemRenderer.pivotIdentifier isEqualToString:@"FEytmu_downloads"]) return;
    }

    if (YTMU(@"YTMUltimateIsEnabled") && !YTMU(@"hideDownloadsTab")) {
        YTIIcon *ytmuIcon = [%c(YTIIcon) new];
        ytmuIcon.iconType = 1;

        if ([[renderer description] containsString:@"TAB_BOOKMARK"]) {
            ytmuIcon.iconType = 2;
        }

        YTIBrowseEndpoint *ytmuBrowseEndpoint = [%c(YTIBrowseEndpoint) new];
        ytmuBrowseEndpoint.browseId = @"FEytmu_downloads";

        YTICommand *ytmuCommand = [%c(YTICommand) new];
        ytmuCommand.browseEndpoint = ytmuBrowseEndpoint;

        YTIAccessibilityData *ytmuData = [%c(YTIAccessibilityData) new];
        ytmuData.label = LOC(@"DOWNLOADS");

        YTIAccessibilitySupportedDatas *ytmuAccessibility = [%c(YTIAccessibilitySupportedDatas) new];
        ytmuAccessibility.accessibilityData = ytmuData;

        YTIPivotBarItemRenderer *barItem = [[%c(YTIPivotBarItemRenderer) alloc] init];
        barItem.pivotIdentifier = @"FEytmu_downloads";
        barItem.targetId = @"pivot-ytmu-downloads";
        barItem.title = [%c(YTIFormattedString) formattedStringWithString:LOC(@"DOWNLOADS")];
        barItem.icon = ytmuIcon;
        barItem.navigationEndpoint = ytmuCommand;
        barItem.accessibility = ytmuAccessibility;

        YTIPivotBarSupportedRenderers *ytmuRenderer = [%c(YTIPivotBarSupportedRenderers) new];
        ytmuRenderer.pivotBarItemRenderer = barItem;

        [renderer.itemsArray addObject:ytmuRenderer];
    }
}

%hook YTPivotBarView
- (void)setRenderer:(YTIPivotBarRenderer *)renderer {
    addDownloadsTab(renderer);
    %orig(renderer);
}
%end

// See FloatingTabBar.x
%hook YTFloatingPivotBarView
- (void)setRenderer:(YTIPivotBarRenderer *)renderer {
    addDownloadsTab(renderer);
    %orig(renderer);
}
%end

%hook YTMBrowseViewController
- (void)viewDidLoad {
    %orig;

    if (YTMU(@"YTMUltimateIsEnabled") && !YTMU(@"hideDownloadsTab")) {
        YTICommand *navEndpoint = nil;

        if (class_getInstanceVariable([self class], "_navEndpoint") != NULL) {
            navEndpoint = [self valueForKey:@"_navEndpoint"];
        }

        if (class_getInstanceVariable([self class], "_navigationEndpoint") != NULL) {
            navEndpoint = [self valueForKey:@"_navigationEndpoint"];
        }

        if (navEndpoint) {
            if ([navEndpoint.browseEndpoint.browseId isEqualToString:@"FEytmu_downloads"]) {
                YTMDownloads *ytmuDownloadsVC = [[YTMDownloads alloc] init];
                [self addChildViewController:ytmuDownloadsVC];
                [ytmuDownloadsVC.view setFrame:CGRectMake(0.0f, 0.0f, self.view.frame.size.width, self.view.frame.size.height)];
                [self.view addSubview:ytmuDownloadsVC.view];
                [self.view endEditing:YES];
                [ytmuDownloadsVC didMoveToParentViewController:self];
            }
        }
    }
}

// The app calls one of these when the tab that is already open is tapped, but only knows its own pages
- (void)scrollToTop {
    if (![self ytmu_scrollDownloadsToTop]) %orig;
}

- (void)scrollToTopAndPullToRefresh {
    if (![self ytmu_scrollDownloadsToTop]) %orig;
}

%new
- (BOOL)ytmu_scrollDownloadsToTop {
    for (UIViewController *controller in self.childViewControllers) {
        if (![controller isKindOfClass:[YTMDownloads class]]) continue;
        [(YTMDownloads *)controller scrollToTop];
        return YES;
    }
    return NO;
}
%end
